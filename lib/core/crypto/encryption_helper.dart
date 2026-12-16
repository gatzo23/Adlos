import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:pointycastle/export.dart' as pc;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';
import 'package:crypto/crypto.dart';
import 'secure_key_store.dart';

class EncryptionHelper {
  /// Prefix for authenticated AES-256-GCM text payloads (`v2:<nonce_b64>:<ct_tag_b64>`).
  static const String v2TextPrefix = 'v2:';

  /// Prefix for PBKDF2-HMAC-SHA256 + AES-256-GCM password payloads (`v2p:<salt_b64>:<nonce_b64>:<ct_tag_b64>`).
  static const String v2PasswordPrefix = 'v2p:';

  /// 4-byte magic header (`ADG2`) for authenticated AES-256-GCM binary file/media payloads.
  static final Uint8List v2BinaryMagic = Uint8List.fromList([0x41, 0x44, 0x47, 0x32]);

  static const int _gcmNonceLength = 12;
  static const int _gcmTagBits = 128;
  static const int _gcmTagBytes = 16;
  static const int _pbkdf2SaltLength = 16;
  static const int _pbkdf2Iterations = 100000;

  static Uint8List _secureRandomBytes(int length) {
    final random = Random.secure();
    return Uint8List.fromList(List<int>.generate(length, (_) => random.nextInt(256)));
  }

  static bool hasV2BinaryHeader(Uint8List bytes) {
    return bytes.length >= 4 + _gcmNonceLength + _gcmTagBytes &&
        bytes[0] == v2BinaryMagic[0] &&
        bytes[1] == v2BinaryMagic[1] &&
        bytes[2] == v2BinaryMagic[2] &&
        bytes[3] == v2BinaryMagic[3];
  }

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
    return base64Url.encode(_secureRandomBytes(32));
  }

  static final Map<String, String> _roomKeyCache = {};

  static void cacheRoomKey(String roomId, String key) {
    if (key.trim().isNotEmpty) {
      _roomKeyCache[roomId] = key.trim();
    }
  }

  /// Holt den gespeicherten Verschlüsselungsschlüssel für einen Raum aus dem
  /// hardware-geschützten SecureKeyStore.
  ///
  /// Für eigene interne Räume (`sync_*`, `self_*`) wird bei erstmaliger Nutzung
  /// automatisch ein kryptographisch zufälliger 32-Byte-Schlüssel erzeugt und
  /// sicher gespeichert. Für alle anderen Räume wird niemals ein vorhersagbarer
  /// deterministischer Fallback-Schlüssel erzeugt (gibt `''` zurück, falls noch
  /// kein Handshake-Schlüssel existiert).
  static Future<String> getRoomKey(String roomId) async {
    final cleanRoomId = roomId.trim();
    if (cleanRoomId.isEmpty) return '';

    final stored = await SecureKeyStore.readRoomKey(cleanRoomId);
    if (stored != null && stored.trim().isNotEmpty) {
      final clean = stored.trim();
      cacheRoomKey(cleanRoomId, clean);
      return clean;
    }

    // HA alias lookup (only for explicitly stored/paired keys, never deterministic)
    final isHa = cleanRoomId == 'homeassistant_bot' ||
        cleanRoomId == 'home_assistant_local' ||
        cleanRoomId == '322590c86f38827' ||
        cleanRoomId == '2bca4626a423e82' ||
        cleanRoomId == 'aa4abf373424cbc' ||
        cleanRoomId.startsWith('ha_');
    if (isHa) {
      final prefs = await SharedPreferences.getInstance();
      final haContactId = prefs.getString('ha_contact_id');
      final haFallbacks = [
        if (haContactId != null && haContactId.isNotEmpty) haContactId,
        'homeassistant_bot',
        '322590c86f38827',
        '2bca4626a423e82',
        'aa4abf373424cbc',
      ];
      for (final fb in haFallbacks) {
        if (fb != cleanRoomId) {
          final fbKey = await SecureKeyStore.readRoomKey(fb);
          if (fbKey != null && fbKey.trim().isNotEmpty) {
            final clean = fbKey.trim();
            cacheRoomKey(cleanRoomId, clean);
            return clean;
          }
        }
      }
    }

    // Internal self/sync channels get a cryptographically random key on first use
    if (cleanRoomId.startsWith('sync_') || cleanRoomId.startsWith('self_')) {
      final generated = generateRandomKey();
      await saveRoomKey(cleanRoomId, generated);
      return generated;
    }

    return '';
  }

  /// Gibt alle sicher gespeicherten Raum-Schlüssel zurück (z. B. für Sync/Export).
  static Future<Map<String, String>> getAllRoomKeys() async {
    final keys = await SecureKeyStore.readAllRoomKeys();
    for (final entry in keys.entries) {
      cacheRoomKey(entry.key, entry.value);
    }
    return keys;
  }

  static Uint8List _decodeKeyBytes(String keyStr) {
    String normalized = keyStr.trim();
    try {
      final decoded = base64Url.decode(normalized);
      if (decoded.length == 32) return Uint8List.fromList(decoded);
    } catch (_) {}
    try {
      normalized = normalized.replaceAll('-', '+').replaceAll('_', '/');
      while (normalized.length % 4 != 0) {
        normalized += '=';
      }
      final decoded = base64.decode(normalized);
      if (decoded.length == 32) return Uint8List.fromList(decoded);
    } catch (_) {}
    final bytes = utf8.encode(keyStr.padRight(32, '0').substring(0, 32));
    return Uint8List.fromList(bytes);
  }

  static Uint8List? _decodeFlexibleBase64(String input) {
    final s = input.trim();
    if (s.isEmpty) return null;
    try {
      return Uint8List.fromList(base64.decode(s));
    } catch (_) {}
    try {
      String normalized = s.replaceAll('-', '+').replaceAll('_', '/');
      while (normalized.length % 4 != 0) {
        normalized += '=';
      }
      return Uint8List.fromList(base64.decode(normalized));
    } catch (_) {
      return null;
    }
  }

  static Uint8List _aesGcmEncrypt(Uint8List plainBytes, Uint8List keyBytes, Uint8List nonce) {
    final cipher = pc.GCMBlockCipher(pc.AESEngine())
      ..init(
        true,
        pc.AEADParameters(pc.KeyParameter(keyBytes), _gcmTagBits, nonce, Uint8List(0)),
      );
    return cipher.process(plainBytes);
  }

  static Uint8List? _aesGcmDecrypt(Uint8List cipherWithTag, Uint8List keyBytes, Uint8List nonce) {
    if (cipherWithTag.length < _gcmTagBytes) return null;
    try {
      final cipher = pc.GCMBlockCipher(pc.AESEngine())
        ..init(
          false,
          pc.AEADParameters(pc.KeyParameter(keyBytes), _gcmTagBits, nonce, Uint8List(0)),
        );
      return cipher.process(cipherWithTag);
    } catch (_) {
      return null;
    }
  }

  static Uint8List _derivePbkdf2Key(String password, Uint8List salt) {
    final derivator = pc.PBKDF2KeyDerivator(pc.HMac(pc.SHA256Digest(), 64))
      ..init(pc.Pbkdf2Parameters(salt, _pbkdf2Iterations, 32));
    return derivator.process(Uint8List.fromList(utf8.encode(password)));
  }

  /// Speichert den Verschlüsselungsschlüssel für einen Raum im hardware-geschützten SecureKeyStore.
  static Future<void> saveRoomKey(String roomId, String keyBase64) async {
    final cleanRoomId = roomId.trim();
    final clean = keyBase64.trim();
    if (cleanRoomId.isEmpty || clean.isEmpty) return;

    cacheRoomKey(cleanRoomId, clean);
    await SecureKeyStore.writeRoomKey(cleanRoomId, clean);

    final isHa = cleanRoomId == 'homeassistant_bot' ||
        cleanRoomId == 'home_assistant_local' ||
        cleanRoomId == '322590c86f38827' ||
        cleanRoomId == '2bca4626a423e82' ||
        cleanRoomId == 'aa4abf373424cbc' ||
        cleanRoomId.startsWith('ha_');
    if (isHa) {
      if (cleanRoomId != 'homeassistant_bot') {
        await SecureKeyStore.writeRoomKey('homeassistant_bot', clean);
        cacheRoomKey('homeassistant_bot', clean);
      }
      final prefs = await SharedPreferences.getInstance();
      final haContactId = prefs.getString('ha_contact_id');
      if (haContactId != null && haContactId.isNotEmpty && cleanRoomId != haContactId) {
        await SecureKeyStore.writeRoomKey(haContactId, clean);
        cacheRoomKey(haContactId, clean);
      }
    }
  }

  /// Löscht alle gespeicherten und gecachten Schlüssel für die angegebenen Raum-IDs
  static Future<void> clearRoomKeys(Iterable<String> roomIds) async {
    for (final raw in roomIds) {
      final rId = raw.trim();
      if (rId.isEmpty) continue;
      _roomKeyCache.remove(rId);
      await SecureKeyStore.deleteRoomKey(rId);
    }
  }

  /// Löscht alle gespeicherten und gecachten Raum-Schlüssel (z. B. beim Session-Reset).
  static Future<void> clearAllRoomKeys() async {
    _roomKeyCache.clear();
    await SecureKeyStore.clearAllRoomKeys();
  }

  /// Erkennt, ob ein Text im verschlüsselten v2-GCM (`v2:<nonce>:<ct_tag>`) oder
  /// Legacy-v1-CBC (`<iv>:<ct>`) Format vorliegt.
  static bool looksEncrypted(String text) {
    final trimmed = text.trim();
    if (trimmed.contains(' ') || trimmed.contains('\n')) {
      return false;
    }

    if (trimmed.startsWith(v2TextPrefix)) {
      final parts = trimmed.split(':');
      if (parts.length != 3) return false;
      final nonce = _decodeFlexibleBase64(parts[1]);
      final ct = _decodeFlexibleBase64(parts[2]);
      return nonce != null && nonce.length == _gcmNonceLength && ct != null && ct.length >= _gcmTagBytes;
    }

    if (trimmed.length < 36) return false;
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

  /// Verschlüsselt einen Klartext authentifiziert mit AES-256-GCM (v2).
  /// Format: `v2:<nonce_12b_base64>:<ciphertext_and_tag16_base64>`
  static String encryptText(String plainText, String keyBase64) {
    if (plainText.isEmpty || keyBase64.trim().isEmpty) return plainText;
    try {
      final keyBytes = _decodeKeyBytes(keyBase64);
      final nonce = _secureRandomBytes(_gcmNonceLength);
      final plainBytes = Uint8List.fromList(utf8.encode(plainText));
      final ctWithTag = _aesGcmEncrypt(plainBytes, keyBytes, nonce);
      return '$v2TextPrefix${base64.encode(nonce)}:${base64.encode(ctWithTag)}';
    } catch (e) {
      debugPrint('Verschlüsselungsfehler (GCM): $e');
      return plainText;
    }
  }

  /// Legacy AES-256-CBC Textverschlüsselung (nur für Abwärtskompatibilitäts-Tests).
  @visibleForTesting
  static String encryptTextLegacyCbc(String plainText, String keyBase64) {
    if (plainText.isEmpty || keyBase64.trim().isEmpty) return plainText;
    final keyBytes = _decodeKeyBytes(keyBase64);
    final key = enc.Key(Uint8List.fromList(keyBytes));
    final iv = enc.IV.fromSecureRandom(16);
    final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
    final encrypted = encrypter.encrypt(plainText, iv: iv);
    return '${iv.base64}:${encrypted.base64}';
  }

  /// Sammelt deduplizierte gespeicherte Schlüssel-Kandidaten (niemals deterministische Fallbacks).
  static List<String> _collectCandidateKeys(String? keyBase64, {String? roomId, String? contactId}) {
    final candidates = <String>[];
    void addIfPresent(String? k) {
      final clean = k?.trim() ?? '';
      if (clean.isNotEmpty && !candidates.contains(clean)) {
        candidates.add(clean);
      }
    }

    addIfPresent(keyBase64);
    if (roomId != null && roomId.isNotEmpty) {
      addIfPresent(_roomKeyCache[roomId]);
    }

    final candidateRooms = <String>[
      'homeassistant_bot',
      'home_assistant_local',
      'homeassistant',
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
      addIfPresent(_roomKeyCache[candidate]);
    }
    for (final k in _roomKeyCache.values) {
      addIfPresent(k);
    }
    return candidates;
  }

  /// Entschlüsselt einen Text (unterstützt v2 AES-256-GCM und Legacy v1 AES-256-CBC).
  static String decryptText(String encryptedText, String? keyBase64, {String? roomId, String? contactId}) {
    if (encryptedText.isEmpty) return encryptedText;
    final trimmed = encryptedText.trim();

    // 1. v2: AES-256-GCM (AEAD)
    if (trimmed.startsWith(v2TextPrefix)) {
      final parts = trimmed.split(':');
      if (parts.length != 3) return encryptedText;
      final nonce = _decodeFlexibleBase64(parts[1]);
      final ctWithTag = _decodeFlexibleBase64(parts[2]);
      if (nonce == null || nonce.length != _gcmNonceLength || ctWithTag == null || ctWithTag.length < _gcmTagBytes) {
        return encryptedText;
      }

      for (final kStr in _collectCandidateKeys(keyBase64, roomId: roomId, contactId: contactId)) {
        final plainBytes = _aesGcmDecrypt(ctWithTag, _decodeKeyBytes(kStr), nonce);
        if (plainBytes != null) {
          try {
            return utf8.decode(plainBytes, allowMalformed: false);
          } catch (_) {}
        }
      }
      return encryptedText;
    }

    // 2. Legacy v1: AES-256-CBC (<iv_base64>:<ciphertext_base64>)
    final parts = encryptedText.split(':');
    if (parts.length != 2) {
      return encryptedText;
    }

    final ivStr = parts[0].trim();
    if (ivStr.isEmpty || ivStr.contains(' ') || ivStr.contains('\n')) {
      return encryptedText;
    }

    try {
      final ivBytes = _decodeFlexibleBase64(ivStr);
      if (ivBytes == null || ivBytes.length != 16) return encryptedText;
      final iv = enc.IV(ivBytes);
      final ciphertext = parts[1].trim();
      final ctBytes = _decodeFlexibleBase64(ciphertext);
      if (ctBytes == null || ctBytes.isEmpty || ctBytes.length % 16 != 0) return encryptedText;

      String? tryDecryptCbc(String kStr) {
        if (kStr.trim().isEmpty) return null;
        try {
          final keyBytes = _decodeKeyBytes(kStr);
          final key = enc.Key(Uint8List.fromList(keyBytes));
          final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
          final decryptedBytes = encrypter.decryptBytes(enc.Encrypted(ctBytes), iv: iv);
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

      for (final kStr in _collectCandidateKeys(keyBase64, roomId: roomId, contactId: contactId)) {
        final res = tryDecryptCbc(kStr);
        if (res != null) return res;
      }
    } catch (_) {}

    return encryptedText;
  }

  /// Verschlüsselt Daten mit einem Passwort (PBKDF2-HMAC-SHA256 + AES-256-GCM).
  /// Format: `v2p:<salt_16b_b64>:<nonce_12b_b64>:<ciphertext_and_tag16_b64>`
  static String encryptWithPassword(String plainText, String password) {
    final salt = _secureRandomBytes(_pbkdf2SaltLength);
    final keyBytes = _derivePbkdf2Key(password, salt);
    final nonce = _secureRandomBytes(_gcmNonceLength);
    final ctWithTag = _aesGcmEncrypt(Uint8List.fromList(utf8.encode(plainText)), keyBytes, nonce);
    return '$v2PasswordPrefix${base64.encode(salt)}:${base64.encode(nonce)}:${base64.encode(ctWithTag)}';
  }

  /// Entschlüsselt passwortgeschützte Daten (v2p PBKDF2+GCM und Legacy v1 SHA-256+CBC).
  static String? decryptWithPassword(String encryptedText, String password) {
    try {
      final trimmed = encryptedText.trim();
      if (trimmed.startsWith(v2PasswordPrefix)) {
        final parts = trimmed.split(':');
        if (parts.length != 4) return null;
        final salt = _decodeFlexibleBase64(parts[1]);
        final nonce = _decodeFlexibleBase64(parts[2]);
        final ctWithTag = _decodeFlexibleBase64(parts[3]);
        if (salt == null || nonce == null || nonce.length != _gcmNonceLength || ctWithTag == null) {
          return null;
        }
        final keyBytes = _derivePbkdf2Key(password, salt);
        final plainBytes = _aesGcmDecrypt(ctWithTag, keyBytes, nonce);
        if (plainBytes == null) return null;
        return utf8.decode(plainBytes, allowMalformed: false);
      }

      // Legacy v1 fallback: SHA-256(password) + AES-256-CBC
      final parts = trimmed.split(':');
      if (parts.length != 2) return null;

      final bytes = sha256.convert(utf8.encode(password)).bytes;
      final key = enc.Key(Uint8List.fromList(bytes));

      final iv = enc.IV.fromBase64(parts[0]);
      final ciphertext = parts[1];

      final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
      return encrypter.decrypt64(ciphertext, iv: iv);
    } catch (e) {
      debugPrint('Fehler bei Passwort-Entschlüsselung: $e');
      return null;
    }
  }

  /// Verschlüsselt eine Datei (Bytes) authentifiziert mit AES-256-GCM (v2).
  /// Format: `ADG2` (4 Bytes) + Nonce (12 Bytes) + Ciphertext + AuthTag (16 Bytes).
  static Uint8List encryptBytes(Uint8List fileBytes, String keyBase64) {
    if (keyBase64.trim().isEmpty) return fileBytes;
    try {
      final keyBytes = _decodeKeyBytes(keyBase64);
      final nonce = _secureRandomBytes(_gcmNonceLength);
      final ctWithTag = _aesGcmEncrypt(fileBytes, keyBytes, nonce);

      final builder = BytesBuilder(copy: false);
      builder.add(v2BinaryMagic);
      builder.add(nonce);
      builder.add(ctWithTag);
      return builder.toBytes();
    } catch (e) {
      debugPrint('Fehler bei der Dateiverschlüsselung (GCM): $e');
      return fileBytes;
    }
  }

  /// Legacy AES-256-CBC Dateiverschlüsselung (nur für Abwärtskompatibilitäts-Tests).
  @visibleForTesting
  static Uint8List encryptBytesLegacyCbc(Uint8List fileBytes, String keyBase64) {
    final keyBytes = _decodeKeyBytes(keyBase64);
    final key = enc.Key(Uint8List.fromList(keyBytes));
    final iv = enc.IV.fromSecureRandom(16);
    final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
    final encrypted = encrypter.encryptBytes(fileBytes, iv: iv);
    final builder = BytesBuilder(copy: false);
    builder.add(iv.bytes);
    builder.add(encrypted.bytes);
    return builder.toBytes();
  }

  /// Entschlüsselt eine Datei (unterstützt v2 `ADG2` AES-256-GCM und Legacy v1 AES-256-CBC).
  static Uint8List decryptBytes(Uint8List encryptedFileBytes, String keyBase64, {String? roomId, String? contactId}) {
    if (encryptedFileBytes.length <= 16) return encryptedFileBytes;

    // 1. v2: ADG2 + 12-byte nonce + ciphertext + 16-byte GCM tag
    if (hasV2BinaryHeader(encryptedFileBytes)) {
      final nonce = encryptedFileBytes.sublist(4, 4 + _gcmNonceLength);
      final ctWithTag = encryptedFileBytes.sublist(4 + _gcmNonceLength);
      for (final kStr in _collectCandidateKeys(keyBase64, roomId: roomId, contactId: contactId)) {
        final plain = _aesGcmDecrypt(ctWithTag, _decodeKeyBytes(kStr), nonce);
        if (plain != null) return plain;
      }
      return encryptedFileBytes;
    }

    // 2. Legacy v1: 16-byte IV + AES-256-CBC ciphertext
    try {
      final ivBytes = encryptedFileBytes.sublist(0, 16);
      final cipherBytes = encryptedFileBytes.sublist(16);
      if (cipherBytes.isEmpty || cipherBytes.length % 16 != 0) {
        return encryptedFileBytes;
      }
      final iv = enc.IV(ivBytes);
      final encrypted = enc.Encrypted(cipherBytes);

      Uint8List? tryDecryptCbc(String kStr) {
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

      for (final kStr in _collectCandidateKeys(keyBase64, roomId: roomId, contactId: contactId)) {
        final res = tryDecryptCbc(kStr);
        if (res != null) return res;
      }

      return encryptedFileBytes;
    } catch (e) {
      debugPrint('Fehler bei der Dateientschlüsselung: $e');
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
  /// Unterstützt v2 (`ADG2` AES-256-GCM) und Legacy v1 (16-Byte-AES-CBC-Probe).
  /// Kann sicher in einem Background-Isolate via `compute()` aufgerufen werden.
  static Uint8List? decryptImageBytesFast(Map<String, dynamic> args) {
    final Uint8List encryptedFileBytes = args['bytes'] as Uint8List;
    final List<String> candidateKeys = (args['keys'] as List).cast<String>();

    if (hasImageMagicBytes(encryptedFileBytes)) return encryptedFileBytes;
    if (encryptedFileBytes.length < 32) return null;

    final seenKeys = <String>{};

    // 1. v2 AES-256-GCM
    if (hasV2BinaryHeader(encryptedFileBytes)) {
      final nonce = encryptedFileBytes.sublist(4, 4 + _gcmNonceLength);
      final ctWithTag = encryptedFileBytes.sublist(4 + _gcmNonceLength);
      for (final rawKey in candidateKeys) {
        final kStr = rawKey.trim();
        if (kStr.isEmpty || !seenKeys.add(kStr)) continue;
        final plain = _aesGcmDecrypt(ctWithTag, _decodeKeyBytes(kStr), nonce);
        if (plain != null && hasImageMagicBytes(plain)) {
          return plain;
        }
      }
      return null;
    }

    // 2. Legacy v1 AES-256-CBC with O(1) first-block header probe
    final ivBytes = encryptedFileBytes.sublist(0, 16);
    final firstBlock = encryptedFileBytes.sublist(16, 32);
    final iv = enc.IV(ivBytes);
    final firstBlockEnc = enc.Encrypted(firstBlock);

    for (final rawKey in candidateKeys) {
      final kStr = rawKey.trim();
      if (kStr.isEmpty || !seenKeys.add(kStr)) continue;
      try {
        final keyBytes = _decodeKeyBytes(kStr);
        final key = enc.Key(Uint8List.fromList(keyBytes));
        final probeEncrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc, padding: null));
        final firstPlain = Uint8List.fromList(probeEncrypter.decryptBytes(firstBlockEnc, iv: iv));
        if (!hasImageMagicBytes(firstPlain)) continue;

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
