import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';
import 'package:crypto/crypto.dart';

class EncryptionHelper {
  /// Berechnet eine deterministische 15-stellige PocketBase-kompatible Room-ID für zwei Kontakte
  static String deriveRoomId(String idA, String idB) {
    final sorted = [idA, idB]..sort();
    final combined = sorted.join('_');
    final bytes = utf8.encode(combined);
    final hash = sha256.convert(bytes).toString();
    // Gibt die ersten 15 Hex-Zeichen zurück (garantiert kleingeschrieben und alphanumerisch)
    return hash.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toLowerCase().substring(0, 15);
  }

  /// Alternative Ableitung mit '__' für maximale Kompatibilität mit Integrationen
  static String deriveRoomIdAlt(String idA, String idB) {
    final sorted = [idA, idB]..sort();
    final combined = sorted.join('__');
    final bytes = utf8.encode(combined);
    final hash = sha256.convert(bytes).toString();
    return hash.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toLowerCase().substring(0, 15);
  }

  /// Generiert einen zufälligen 32-Byte-Schlüssel und codiert ihn als Base64Url
  static String generateRandomKey() {
    final random = Random.secure();
    final values = List<int>.generate(32, (i) => random.nextInt(256));
    return base64Url.encode(values);
  }

  /// Generiert einen deterministischen E2EE-Schlüssel für einen Raum als Fallback
  static String deriveDeterministicRoomKey(String roomId) {
    final bytes = utf8.encode('adlos_e2ee_secret_v1_$roomId');
    final hash = sha256.convert(bytes);
    return base64Url.encode(hash.bytes);
  }

  static final Map<String, String> _roomKeyCache = {};

  static void cacheRoomKey(String roomId, String key) {
    if (key.trim().isNotEmpty) {
      _roomKeyCache[roomId] = key.trim();
    }
  }

  /// Holt den Verschlüsselungsschlüssel für einen Raum (prüft gespeicherten Schlüssel, sonst deterministischer Fallback)
  static Future<String> getRoomKey(String roomId) async {
    final prefs = await SharedPreferences.getInstance();
    final key = prefs.getString('room_key_$roomId');
    if (key != null && key.trim().isNotEmpty) {
      final clean = key.trim();
      cacheRoomKey(roomId, clean);
      return clean;
    }

    // HA fallback keys
    final isHa = roomId == 'homeassistant_bot' || 
                 roomId == 'home_assistant_local' || 
                 roomId == '322590c86f38827' || 
                 roomId == '2bca4626a423e82' || 
                 roomId == 'aa4abf373424cbc' ||
                 roomId.startsWith('ha_');
    if (isHa) {
      final haContactId = prefs.getString('ha_contact_id');
      final haFallbacks = [
        'homeassistant_bot',
        '322590c86f38827',
        '2bca4626a423e82',
        'aa4abf373424cbc',
        if (haContactId != null && haContactId.isNotEmpty) haContactId,
      ];
      for (final fb in haFallbacks) {
        if (fb != roomId) {
          final fbKey = prefs.getString('room_key_$fb');
          if (fbKey != null && fbKey.trim().isNotEmpty) {
            final clean = fbKey.trim();
            cacheRoomKey(roomId, clean);
            return clean;
          }
        }
      }
    }

    final derived = deriveDeterministicRoomKey(roomId);
    cacheRoomKey(roomId, derived);
    return derived;
  }

  static Uint8List _decodeKeyBytes(String keyStr) {
    String normalized = keyStr.trim();
    try {
      return Uint8List.fromList(base64Url.decode(normalized));
    } catch (_) {
      try {
        normalized = normalized.replaceAll('-', '+').replaceAll('_', '/');
        while (normalized.length % 4 != 0) {
          normalized += '=';
        }
        return Uint8List.fromList(base64.decode(normalized));
      } catch (_) {
        final bytes = utf8.encode(keyStr.padRight(32, '0').substring(0, 32));
        return Uint8List.fromList(bytes);
      }
    }
  }

  /// Speichert den Verschlüsselungsschlüssel für einen Raum in den SharedPreferences
  static Future<void> saveRoomKey(String roomId, String keyBase64) async {
    final clean = keyBase64.trim();
    cacheRoomKey(roomId, clean);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('room_key_$roomId', clean);

    final isHa = roomId == 'homeassistant_bot' || 
                 roomId == 'home_assistant_local' || 
                 roomId == '322590c86f38827' || 
                 roomId == '2bca4626a423e82' || 
                 roomId == 'aa4abf373424cbc' ||
                 roomId.startsWith('ha_');
    if (isHa) {
      if (roomId != 'homeassistant_bot') {
        await prefs.setString('room_key_homeassistant_bot', clean);
        cacheRoomKey('homeassistant_bot', clean);
      }
      final haContactId = prefs.getString('ha_contact_id');
      if (haContactId != null && haContactId.isNotEmpty && roomId != haContactId) {
        await prefs.setString('room_key_$haContactId', clean);
        cacheRoomKey(haContactId, clean);
      }
    }
  }

  /// Löscht alle gespeicherten und gecachten Schlüssel für die angegebenen Raum-IDs
  static Future<void> clearRoomKeys(Iterable<String> roomIds) async {
    final prefs = await SharedPreferences.getInstance();
    for (final raw in roomIds) {
      final rId = raw.trim();
      if (rId.isEmpty) continue;
      _roomKeyCache.remove(rId);
      await prefs.remove('room_key_$rId');
    }
  }

  /// Erkennt, ob ein Text noch im unentschlüsselten `iv_base64:ciphertext_base64`-Format vorliegt
  static bool looksEncrypted(String text) {
    final trimmed = text.trim();
    if (trimmed.length < 36 || trimmed.contains(' ') || trimmed.contains('\n')) {
      return false;
    }
    final parts = trimmed.split(':');
    if (parts.length != 2) return false;
    final ivPart = parts[0];
    final ctPart = parts[1];
    if (ivPart.length < 20 || ivPart.length > 28 || ctPart.length < 20) {
      return false;
    }
    final b64Re = RegExp(r'^[A-Za-z0-9+/=_-]+$');
    if (!b64Re.hasMatch(ivPart) || !b64Re.hasMatch(ctPart)) {
      return false;
    }
    try {
      final ivBytes = base64Decode(ivPart);
      return ivBytes.length == 16;
    } catch (_) {
      return false;
    }
  }

  /// Verschlüsselt einen Klartext mit dem übergebenen Base64-Schlüssel (AES-256-CBC mit zufälligem IV)
  /// Das Ergebnis hat das Format: iv_base64:ciphertext_base64
  static String encryptText(String plainText, String keyBase64) {
    if (plainText.isEmpty) return plainText;
    try {
      final keyBytes = _decodeKeyBytes(keyBase64);
      final key = enc.Key(Uint8List.fromList(keyBytes));
      
      final iv = enc.IV.fromSecureRandom(16);
      final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
      
      final encrypted = encrypter.encrypt(plainText, iv: iv);
      return "${iv.base64}:${encrypted.base64}";
    } catch (e) {
      debugPrint("Verschlüsselungsfehler: $e");
      return plainText;
    }
  }

  /// Entschlüsselt einen Text mit dem übergebenen Base64-Schlüssel (mit Fallback)
  static String decryptText(String encryptedText, String? keyBase64, {String? roomId, String? contactId}) {
    if (encryptedText.isEmpty) return encryptedText;
    
    final parts = encryptedText.split(':');
    if (parts.length != 2) {
      return encryptedText;
    }

    final ivStr = parts[0].trim();
    if (ivStr.isEmpty || ivStr.contains(' ') || ivStr.contains('\n')) {
      return encryptedText;
    }

    try {
      final iv = enc.IV.fromBase64(ivStr);
      final ciphertext = parts[1].trim();

      String? tryDecrypt(String kStr) {
        if (kStr.trim().isEmpty) return null;
        try {
          final keyBytes = _decodeKeyBytes(kStr);
          final key = enc.Key(Uint8List.fromList(keyBytes));
          final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
          final decryptedBytes = encrypter.decryptBytes(enc.Encrypted.fromBase64(ciphertext), iv: iv);
          final decoded = utf8.decode(decryptedBytes, allowMalformed: false);
          for (final codeUnit in decoded.codeUnits) {
            if (codeUnit < 0x20 && codeUnit != 0x09 && codeUnit != 0x0A && codeUnit != 0x0D) {
              return null;
            }
          }
          return decoded;
        } catch (_) {
          return null;
        }
      }

      if (keyBase64 != null && keyBase64.isNotEmpty) {
        final res = tryDecrypt(keyBase64);
        if (res != null) return res;
      }

      if (roomId != null && roomId.isNotEmpty) {
        final cached = _roomKeyCache[roomId];
        if (cached != null) {
          final res = tryDecrypt(cached);
          if (res != null) return res;
        }
        final res = tryDecrypt(deriveDeterministicRoomKey(roomId));
        if (res != null) return res;
      }

      // Additional Fallback for Home Assistant bots and pairwise direct rooms
      final candidateRooms = <String>[
        'homeassistant_bot',
        'home_assistant_local',
        'homeassistant',
      ];
      if (contactId != null && contactId.isNotEmpty) {
        for (final haRoom in ['homeassistant_bot', 'home_assistant_local', 'homeassistant']) {
          candidateRooms.add(deriveRoomId(haRoom, contactId));
        }
      }
      if (roomId != null && roomId.isNotEmpty && contactId != null && contactId.isNotEmpty) {
        candidateRooms.add(deriveRoomId(roomId, contactId));
      }

      for (final candidate in candidateRooms) {
        final cached = _roomKeyCache[candidate];
        if (cached != null) {
          final res = tryDecrypt(cached);
          if (res != null) return res;
        }
        final res = tryDecrypt(deriveDeterministicRoomKey(candidate));
        if (res != null) return res;
      }

      // Check any other cached room keys
      for (final k in _roomKeyCache.values) {
        final res = tryDecrypt(k);
        if (res != null) return res;
      }
    } catch (_) {}

    return encryptedText;
  }

  /// Verschlüsselt Daten mit einem Passwort (Schlüssel wird per SHA-256 erzeugt)
  static String encryptWithPassword(String plainText, String password) {
    final bytes = sha256.convert(utf8.encode(password)).bytes;
    final key = enc.Key(Uint8List.fromList(bytes));
    
    final iv = enc.IV.fromSecureRandom(16);
    final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
    
    final encrypted = encrypter.encrypt(plainText, iv: iv);
    return "${iv.base64}:${encrypted.base64}";
  }

  /// Entschlüsselt Daten mit einem Passwort (Schlüssel wird per SHA-256 erzeugt)
  static String? decryptWithPassword(String encryptedText, String password) {
    try {
      final parts = encryptedText.split(':');
      if (parts.length != 2) return null;

      final bytes = sha256.convert(utf8.encode(password)).bytes;
      final key = enc.Key(Uint8List.fromList(bytes));

      final iv = enc.IV.fromBase64(parts[0]);
      final ciphertext = parts[1];

      final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
      return encrypter.decrypt64(ciphertext, iv: iv);
    } catch (e) {
      debugPrint("Fehler bei Passwort-Entschlüsselung: $e");
      return null;
    }
  }

  /// Verschlüsselt eine Datei (Bytes) mit dem übergebenen Base64-Schlüssel.
  /// Das Ergebnis enthält die ersten 16 Bytes als IV gefolgt von den verschlüsselten Daten.
  static Uint8List encryptBytes(Uint8List fileBytes, String keyBase64) {
    try {
      final keyBytes = _decodeKeyBytes(keyBase64);
      final key = enc.Key(Uint8List.fromList(keyBytes));
      final iv = enc.IV.fromSecureRandom(16);
      final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
      
      final encrypted = encrypter.encryptBytes(fileBytes, iv: iv);
      
      final builder = BytesBuilder();
      builder.add(iv.bytes);
      builder.add(encrypted.bytes);
      return builder.toBytes();
    } catch (e) {
      debugPrint("Fehler bei der Dateiverschlüsselung: $e");
      return fileBytes;
    }
  }

  /// Entschlüsselt eine Datei (Bytes) mit dem übergebenen Base64-Schlüssel.
  /// Erwartet, dass die ersten 16 Bytes der IV entsprechen.
  static Uint8List decryptBytes(Uint8List encryptedFileBytes, String keyBase64, {String? roomId, String? contactId}) {
    if (encryptedFileBytes.length <= 16) return encryptedFileBytes;
    try {
      final ivBytes = encryptedFileBytes.sublist(0, 16);
      final cipherBytes = encryptedFileBytes.sublist(16);
      final iv = enc.IV(ivBytes);
      final encrypted = enc.Encrypted(cipherBytes);

      Uint8List? tryDecrypt(String kStr) {
        if (kStr.trim().isEmpty) return null;
        try {
          final keyBytes = _decodeKeyBytes(kStr);
          final key = enc.Key(Uint8List.fromList(keyBytes));
          final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
          final decrypted = encrypter.decryptBytes(encrypted, iv: iv);
          return Uint8List.fromList(decrypted);
        } catch (_) {
          return null;
        }
      }

      if (keyBase64.isNotEmpty) {
        final res = tryDecrypt(keyBase64);
        if (res != null) return res;
      }

      if (roomId != null && roomId.isNotEmpty) {
        final cached = _roomKeyCache[roomId];
        if (cached != null) {
          final res = tryDecrypt(cached);
          if (res != null) return res;
        }
        final res = tryDecrypt(deriveDeterministicRoomKey(roomId));
        if (res != null) return res;
      }

      final candidateRooms = <String>[
        'homeassistant_bot',
        'home_assistant_local',
        'homeassistant',
        '2bca4626a423e82',
        '322590c86f38827',
      ];
      if (contactId != null && contactId.isNotEmpty) {
        for (final haRoom in ['homeassistant_bot', 'home_assistant_local', 'homeassistant']) {
          candidateRooms.add(deriveRoomId(haRoom, contactId));
          candidateRooms.add(deriveRoomIdAlt(haRoom, contactId));
        }
      }
      if (roomId != null && roomId.isNotEmpty && contactId != null && contactId.isNotEmpty) {
        candidateRooms.add(deriveRoomId(roomId, contactId));
        candidateRooms.add(deriveRoomIdAlt(roomId, contactId));
      }

      for (final candidate in candidateRooms) {
        final cached = _roomKeyCache[candidate];
        if (cached != null) {
          final res = tryDecrypt(cached);
          if (res != null) return res;
        }
        final res = tryDecrypt(deriveDeterministicRoomKey(candidate));
        if (res != null) return res;
      }

      // Check all other cached room keys (essential for multi-device sync and bot keys)
      for (final k in _roomKeyCache.values) {
        final res = tryDecrypt(k);
        if (res != null) return res;
      }

      return encryptedFileBytes;
    } catch (e) {
      debugPrint("Fehler bei der Dateientschlüsselung: $e");
      return encryptedFileBytes;
    }
  }

  /// Prüft ob Bytes mit einem bekannten Bild-Header (JPEG, PNG, GIF, WEBP) beginnen
  static bool hasImageMagicBytes(Uint8List bytes) {
    return (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) || // JPEG
        (bytes.length >= 4 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) || // PNG
        (bytes.length >= 3 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) || // GIF
        (bytes.length >= 4 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46); // WEBP
  }

  /// Schnelle Bild-Entschlüsselung über eine deduplizierte Liste von Schlüssel-Kandidaten.
  /// Prüft pro Key zuerst nur den ersten 16-Byte-AES-Block auf gültige Bild-Magic-Bytes
  /// (Mikrosekunden statt Megabyte-Entschlüsselung) und entschlüsselt nur bei Treffer voll.
  /// Kann sicher in einem Background-Isolate via `compute()` aufgerufen werden.
  static Uint8List? decryptImageBytesFast(Map<String, dynamic> args) {
    final Uint8List encryptedFileBytes = args['bytes'] as Uint8List;
    final List<String> candidateKeys = (args['keys'] as List).cast<String>();

    if (hasImageMagicBytes(encryptedFileBytes)) return encryptedFileBytes;
    if (encryptedFileBytes.length < 32) return null;

    final ivBytes = encryptedFileBytes.sublist(0, 16);
    final firstBlock = encryptedFileBytes.sublist(16, 32);
    final iv = enc.IV(ivBytes);
    final firstBlockEnc = enc.Encrypted(firstBlock);
    final seenKeys = <String>{};

    for (final rawKey in candidateKeys) {
      final kStr = rawKey.trim();
      if (kStr.isEmpty || !seenKeys.add(kStr)) continue;
      try {
        final keyBytes = _decodeKeyBytes(kStr);
        final key = enc.Key(Uint8List.fromList(keyBytes));
        // 1. O(1) first-block header probe (16 bytes only, no padding)
        final probeEncrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc, padding: null));
        final firstPlain = Uint8List.fromList(probeEncrypter.decryptBytes(firstBlockEnc, iv: iv));
        if (!hasImageMagicBytes(firstPlain)) continue;

        // 2. Full decryption only for the matching key
        final fullEncrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
        final cipherBytes = encryptedFileBytes.sublist(16);
        final fullPlain = Uint8List.fromList(fullEncrypter.decryptBytes(enc.Encrypted(cipherBytes), iv: iv));
        if (hasImageMagicBytes(fullPlain)) {
          return fullPlain;
        }
      } catch (_) {}
    }
    return null;
  }
}
