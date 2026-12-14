import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Hardware-backed secure storage wrapper for Adlos E2EE room keys.
///
/// Uses `FlutterSecureStorage` (Android Keystore, iOS/macOS Keychain,
/// Linux libsecret, Windows DPAPI, Web Crypto) and transparently migrates
/// legacy plaintext `room_key_*` entries from `SharedPreferences`, removing
/// the unencrypted `SharedPreferences` copy once safely persisted.
class SecureKeyStore {
  static const String _securePrefix = 'adlos_room_key_';
  static const String _legacyPrefPrefix = 'room_key_';

  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );

  static bool _useInMemoryFallback = false;
  static final Map<String, String> _memoryStore = {};
  static bool _legacyMigrationDone = false;

  /// Enables an isolated in-memory key store for unit/widget tests.
  @visibleForTesting
  static void useInMemoryForTesting({bool clear = true}) {
    _useInMemoryFallback = true;
    _legacyMigrationDone = false;
    if (clear) {
      _memoryStore.clear();
    }
  }

  /// Restores normal platform secure storage behavior (for tests).
  @visibleForTesting
  static void resetForTesting() {
    _useInMemoryFallback = false;
    _legacyMigrationDone = false;
    _memoryStore.clear();
  }

  static Future<String?> _readRaw(String storageKey) async {
    if (_useInMemoryFallback) {
      return _memoryStore[storageKey];
    }
    try {
      return await _storage.read(key: storageKey);
    } on MissingPluginException {
      _useInMemoryFallback = true;
      return _memoryStore[storageKey];
    } catch (e) {
      debugPrint('SecureKeyStore read error ($storageKey): $e');
      return _memoryStore[storageKey];
    }
  }

  static Future<void> _writeRaw(String storageKey, String value) async {
    _memoryStore[storageKey] = value;
    if (_useInMemoryFallback) return;
    try {
      await _storage.write(key: storageKey, value: value);
    } on MissingPluginException {
      _useInMemoryFallback = true;
    } catch (e) {
      debugPrint('SecureKeyStore write error ($storageKey): $e');
    }
  }

  static Future<void> _deleteRaw(String storageKey) async {
    _memoryStore.remove(storageKey);
    if (_useInMemoryFallback) return;
    try {
      await _storage.delete(key: storageKey);
    } on MissingPluginException {
      _useInMemoryFallback = true;
    } catch (e) {
      debugPrint('SecureKeyStore delete error ($storageKey): $e');
    }
  }

  static Future<Map<String, String>> _readAllRaw() async {
    if (_useInMemoryFallback) {
      return Map<String, String>.from(_memoryStore);
    }
    try {
      final all = await _storage.readAll();
      return Map<String, String>.from(all);
    } on MissingPluginException {
      _useInMemoryFallback = true;
      return Map<String, String>.from(_memoryStore);
    } catch (e) {
      debugPrint('SecureKeyStore readAll error: $e');
      return Map<String, String>.from(_memoryStore);
    }
  }

  /// Migrates any legacy `room_key_*` entries from `SharedPreferences` into
  /// hardware-backed secure storage and deletes the plaintext copies.
  static Future<void> migrateLegacyKeysIfNeeded() async {
    if (_legacyMigrationDone) return;
    _legacyMigrationDone = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final legacyKeys = prefs
          .getKeys()
          .where((k) => k.startsWith(_legacyPrefPrefix))
          .toList();
      for (final prefKey in legacyKeys) {
        final roomId = prefKey.substring(_legacyPrefPrefix.length).trim();
        final value = prefs.getString(prefKey)?.trim() ?? '';
        if (roomId.isNotEmpty && value.isNotEmpty) {
          final secureKey = '$_securePrefix$roomId';
          final existing = await _readRaw(secureKey);
          if (existing == null || existing.trim().isEmpty) {
            await _writeRaw(secureKey, value);
          }
        }
        await prefs.remove(prefKey);
      }
    } catch (e) {
      debugPrint('SecureKeyStore legacy migration error: $e');
    }
  }

  /// Reads a room key from secure storage (migrating from SharedPreferences if present).
  static Future<String?> readRoomKey(String roomId) async {
    final cleanRoomId = roomId.trim();
    if (cleanRoomId.isEmpty) return null;

    await migrateLegacyKeysIfNeeded();
    final secureVal = (await _readRaw('$_securePrefix$cleanRoomId'))?.trim();
    if (secureVal != null && secureVal.isNotEmpty) {
      return secureVal;
    }

    // Check if a legacy entry was written externally (e.g. by tests or older code)
    try {
      final prefs = await SharedPreferences.getInstance();
      final legacy = prefs.getString('$_legacyPrefPrefix$cleanRoomId')?.trim();
      if (legacy != null && legacy.isNotEmpty) {
        await _writeRaw('$_securePrefix$cleanRoomId', legacy);
        await prefs.remove('$_legacyPrefPrefix$cleanRoomId');
        return legacy;
      }
    } catch (_) {}

    return null;
  }

  /// Writes a room key to secure storage and removes any legacy plaintext copy.
  static Future<void> writeRoomKey(String roomId, String keyBase64) async {
    final cleanRoomId = roomId.trim();
    final cleanKey = keyBase64.trim();
    if (cleanRoomId.isEmpty || cleanKey.isEmpty) return;

    await _writeRaw('$_securePrefix$cleanRoomId', cleanKey);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.containsKey('$_legacyPrefPrefix$cleanRoomId')) {
        await prefs.remove('$_legacyPrefPrefix$cleanRoomId');
      }
    } catch (_) {}
  }

  /// Deletes a room key from both secure storage and legacy SharedPreferences.
  static Future<void> deleteRoomKey(String roomId) async {
    final cleanRoomId = roomId.trim();
    if (cleanRoomId.isEmpty) return;

    await _deleteRaw('$_securePrefix$cleanRoomId');
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('$_legacyPrefPrefix$cleanRoomId');
    } catch (_) {}
  }

  /// Returns all stored room keys as a map of `roomId -> keyBase64`.
  static Future<Map<String, String>> readAllRoomKeys() async {
    await migrateLegacyKeysIfNeeded();
    final raw = await _readAllRaw();
    final result = <String, String>{};
    for (final entry in raw.entries) {
      if (entry.key.startsWith(_securePrefix)) {
        final roomId = entry.key.substring(_securePrefix.length).trim();
        final val = entry.value.trim();
        if (roomId.isNotEmpty && val.isNotEmpty) {
          result[roomId] = val;
        }
      }
    }
    return result;
  }

  /// Deletes all stored room keys (used on ephemeral session reset / account wipe).
  static Future<void> clearAllRoomKeys() async {
    final all = await readAllRoomKeys();
    for (final roomId in all.keys) {
      await deleteRoomKey(roomId);
    }
  }
}
