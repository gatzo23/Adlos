import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../crypto/encryption_helper.dart';
import '../network/pocketbase_manager.dart';
import '../session/user_session.dart';

/// Decrypted Adlos profile discovered via zero-knowledge phone hash lookup.
class AdlosPhoneProfile {
  final String e164;
  final String contactId;
  final String name;
  final String serverUrl;

  const AdlosPhoneProfile({
    required this.e164,
    required this.contactId,
    required this.name,
    required this.serverUrl,
  });
}

/// Zero-knowledge phone number discovery service.
///
/// Phone numbers are NEVER sent or stored in plaintext on the relay server:
/// - `dirRoom = "pdir_" + sha256("adlos_phone_room_v1:<e164>").substring(0, 16)`
/// - `dirKey  = base64Url(sha256("adlos_phone_key_v1:<e164>"))` (AES-256-GCM)
/// Only peers who already possess a user's phone number can compute the room ID
/// and decrypt their Adlos contact card (`contact_id`, `name`, `server_url`).
class PhoneDirectoryService {
  static const String prefMyPhone = 'my_phone_number';
  static const String prefMyPhoneRecordId = 'my_phone_profile_record_id';

  /// Normalizes a raw phone number into canonical E.164 format (e.g. `+491701234567`).
  /// Returns an empty string if the input is not a plausible phone number.
  static String normalizePhoneNumber(
    String raw, {
    String defaultCountryCode = '+49',
  }) {
    var s = raw.trim();
    if (s.isEmpty) return '';

    // Remove trunk zero in parentheses like "+49 (0) 170 1234567"
    s = s.replaceAll(RegExp(r'\(\s*0\s*\)'), '');
    // Strip everything except digits and leading '+'
    final hasLeadingPlus = s.startsWith('+');
    final digits = s.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length < 7) return '';

    String e164;
    if (hasLeadingPlus) {
      e164 = '+$digits';
    } else if (digits.startsWith('00') && digits.length > 8) {
      e164 = '+${digits.substring(2)}';
    } else if (digits.startsWith('0')) {
      final cc = defaultCountryCode.startsWith('+') ? defaultCountryCode : '+$defaultCountryCode';
      e164 = '$cc${digits.substring(1)}';
    } else {
      final cc = defaultCountryCode.startsWith('+') ? defaultCountryCode : '+$defaultCountryCode';
      e164 = '$cc$digits';
    }

    final finalDigits = e164.substring(1);
    if (finalDigits.length < 7 || finalDigits.length > 15) {
      return '';
    }
    return e164;
  }

  /// Derives the opaque PocketBase directory room ID for an E.164 phone number.
  static String deriveDirectoryRoom(String e164) {
    final hash = sha256.convert(utf8.encode('adlos_phone_room_v1:$e164')).toString();
    return 'pdir_${hash.substring(0, 16)}';
  }

  /// Derives a 32-byte Base64Url AES-256 key from an E.164 phone number.
  static String deriveDirectoryKey(String e164) {
    final digest = sha256.convert(utf8.encode('adlos_phone_key_v1:$e164')).bytes;
    return base64UrlEncode(digest);
  }

  static Future<String> getSavedPhoneNumber([SharedPreferences? prefs]) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    return p.getString(prefMyPhone)?.trim() ?? '';
  }

  /// Publishes (or updates) this user's encrypted phone discovery profile on the relay.
  /// Returns the normalized E.164 number on success, or throws on invalid number / network error.
  static Future<String> registerMyPhoneNumber(
    String rawPhone, {
    String defaultCountryCode = '+49',
  }) async {
    final e164 = normalizePhoneNumber(rawPhone, defaultCountryCode: defaultCountryCode);
    if (e164.isEmpty) {
      throw const FormatException('Ungültige Telefonnummer');
    }

    final prefs = await SharedPreferences.getInstance();
    final oldPhone = prefs.getString(prefMyPhone) ?? '';
    final oldRecordId = prefs.getString(prefMyPhoneRecordId) ?? '';
    final curContactId = myContactId.isNotEmpty ? myContactId : (prefs.getString('my_contact_id') ?? '');
    final curName = myUsername.isNotEmpty ? myUsername : (prefs.getString('username') ?? 'Adlos');
    if (curContactId.isEmpty) {
      throw StateError('Keine Kontakt-ID vorhanden');
    }

    final client = PocketBaseManager.getClient(serverUrl);

    // Clean up previous record if replacing an existing registration
    if (oldRecordId.isNotEmpty) {
      try {
        await client.collection('messages').delete(oldRecordId);
      } catch (_) {}
    }

    final dirRoom = deriveDirectoryRoom(e164);
    final dirKey = deriveDirectoryKey(e164);

    // Also remove any stale records for this sender in the same directory room
    try {
      final existing = await client.collection('messages').getList(
        filter: '(room = "$dirRoom") && (type = "phone_profile") && (sender = "$curContactId")',
        perPage: 10,
      );
      for (final rec in existing.items) {
        try {
          await client.collection('messages').delete(rec.id);
        } catch (_) {}
      }
    } catch (_) {}

    final payload = jsonEncode({
      'v': 1,
      'contact_id': curContactId,
      'name': curName,
      'server_url': serverUrl,
    });
    final encrypted = EncryptionHelper.encryptText(payload, dirKey);

    final created = await client.collection('messages').create(body: {
      'room': dirRoom,
      'type': 'phone_profile',
      'sender': curContactId,
      'text': encrypted,
    });

    await prefs.setString(prefMyPhone, e164);
    await prefs.setString(prefMyPhoneRecordId, created.id);
    if (oldPhone.isNotEmpty && oldPhone != e164) {
      debugPrint('PhoneDirectory: updated phone registration to $dirRoom');
    }
    return e164;
  }

  /// Removes this user's phone discovery profile from the relay and local preferences.
  static Future<void> unregisterMyPhoneNumber() async {
    final prefs = await SharedPreferences.getInstance();
    final oldPhone = prefs.getString(prefMyPhone) ?? '';
    final oldRecordId = prefs.getString(prefMyPhoneRecordId) ?? '';
    final curContactId = myContactId.isNotEmpty ? myContactId : (prefs.getString('my_contact_id') ?? '');
    final client = PocketBaseManager.getClient(serverUrl);

    if (oldRecordId.isNotEmpty) {
      try {
        await client.collection('messages').delete(oldRecordId);
      } catch (_) {}
    }
    if (oldPhone.isNotEmpty && curContactId.isNotEmpty) {
      final dirRoom = deriveDirectoryRoom(oldPhone);
      try {
        final existing = await client.collection('messages').getList(
          filter: '(room = "$dirRoom") && (type = "phone_profile") && (sender = "$curContactId")',
          perPage: 10,
        );
        for (final rec in existing.items) {
          try {
            await client.collection('messages').delete(rec.id);
          } catch (_) {}
        }
      } catch (_) {}
    }
    await prefs.remove(prefMyPhone);
    await prefs.remove(prefMyPhoneRecordId);
  }

  /// Looks up a batch of raw/E.164 phone numbers against the relay using opaque room hashes.
  /// Returns a map of normalized E.164 -> [AdlosPhoneProfile] for contacts reachable on Adlos.
  static Future<Map<String, AdlosPhoneProfile>> lookupPhoneNumbers(
    Iterable<String> rawNumbers, {
    String defaultCountryCode = '+49',
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final myPhone = prefs.getString(prefMyPhone) ?? '';
    final curContactId = myContactId.isNotEmpty ? myContactId : (prefs.getString('my_contact_id') ?? '');

    final roomToE164 = <String, String>{};
    for (final raw in rawNumbers) {
      final e164 = normalizePhoneNumber(raw, defaultCountryCode: defaultCountryCode);
      if (e164.isEmpty || e164 == myPhone) continue;
      roomToE164[deriveDirectoryRoom(e164)] = e164;
    }
    if (roomToE164.isEmpty) return const {};

    final client = PocketBaseManager.getClient(serverUrl);
    final rooms = roomToE164.keys.toList();
    final results = <String, AdlosPhoneProfile>{};

    const chunkSize = 25;
    for (var i = 0; i < rooms.length; i += chunkSize) {
      final chunk = rooms.sublist(i, i + chunkSize > rooms.length ? rooms.length : i + chunkSize);
      final roomFilter = chunk.map((r) => 'room = "$r"').join(' || ');
      try {
        final page = await client.collection('messages').getList(
          filter: '(type = "phone_profile") && ($roomFilter)',
          sort: '-created',
          perPage: 100,
        );
        for (final rec in page.items) {
          final room = rec.getStringValue('room');
          final e164 = roomToE164[room];
          if (e164 == null || results.containsKey(e164)) continue;

          final dirKey = deriveDirectoryKey(e164);
          final plain = EncryptionHelper.decryptText(rec.getStringValue('text'), dirKey);
          try {
            final parsed = jsonDecode(plain);
            if (parsed is Map<String, dynamic>) {
              final cid = parsed['contact_id']?.toString().trim() ?? '';
              final name = parsed['name']?.toString().trim() ?? '';
              final srv = parsed['server_url']?.toString().trim() ?? serverUrl;
              if (cid.isNotEmpty && cid != curContactId) {
                results[e164] = AdlosPhoneProfile(
                  e164: e164,
                  contactId: cid,
                  name: name.isNotEmpty ? name : e164,
                  serverUrl: srv.isNotEmpty ? srv : serverUrl,
                );
              }
            }
          } catch (_) {
            // Decryption failed or incompatible payload — ignore safely.
          }
        }
      } catch (e) {
        debugPrint('PhoneDirectory lookup batch failed: $e');
      }
    }
    return results;
  }

  /// Looks up a single phone number directly (even if not saved in the device phonebook).
  static Future<AdlosPhoneProfile?> lookupSinglePhoneNumber(
    String rawPhone, {
    String defaultCountryCode = '+49',
  }) async {
    final e164 = normalizePhoneNumber(rawPhone, defaultCountryCode: defaultCountryCode);
    if (e164.isEmpty) return null;
    final found = await lookupPhoneNumbers([e164], defaultCountryCode: defaultCountryCode);
    return found[e164];
  }
}
