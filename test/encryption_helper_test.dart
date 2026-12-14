import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:adlos/encryption_helper.dart';
import 'package:adlos/core/crypto/secure_key_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SecureKeyStore.useInMemoryForTesting(clear: true);
    await EncryptionHelper.clearAllRoomKeys();
  });

  group('EncryptionHelper v2 AES-256-GCM & SecureKeyStore Tests', () {
    test('deriveRoomId generates consistent 15 char hash', () {
      final id1 = EncryptionHelper.deriveRoomId('userA', 'userB');
      final id2 = EncryptionHelper.deriveRoomId('userB', 'userA');
      expect(id1, equals(id2));
      expect(id1.length, equals(15));
      expect(id1, matches(r'^[a-z0-9]+$'));
    });

    test('encryptText uses v2 AES-256-GCM and roundtrips cleanly', () {
      final key = EncryptionHelper.generateRandomKey();
      const plainText = 'Hallo Home Assistant! 🔒🚀';
      final encrypted = EncryptionHelper.encryptText(plainText, key);

      expect(encrypted, startsWith('v2:'));
      expect(encrypted, isNot(equals(plainText)));
      expect(EncryptionHelper.looksEncrypted(encrypted), isTrue);

      final decrypted = EncryptionHelper.decryptText(encrypted, key);
      expect(decrypted, equals(plainText));
    });

    test('v2 AES-256-GCM rejects tampered ciphertext (AEAD integrity)', () {
      final key = EncryptionHelper.generateRandomKey();
      final encrypted = EncryptionHelper.encryptText('Geheime Nachricht', key);
      final parts = encrypted.split(':');
      expect(parts.length, equals(3));

      // Flip a bit in the ciphertext/tag
      final ctBytes = base64.decode(parts[2]);
      ctBytes[0] ^= 0x01;
      final tampered = '${parts[0]}:${parts[1]}:${base64.encode(ctBytes)}';

      // Must fail authentication and NOT return plaintext
      final result = EncryptionHelper.decryptText(tampered, key);
      expect(result, equals(tampered));
    });

    test('decryptText stays backwards-compatible with legacy v1 AES-256-CBC', () {
      final key = EncryptionHelper.generateRandomKey();
      const plainText = 'Legacy v1 Nachricht';
      final legacyCipher = EncryptionHelper.encryptTextLegacyCbc(plainText, key);

      expect(legacyCipher.startsWith('v2:'), isFalse);
      expect(EncryptionHelper.looksEncrypted(legacyCipher), isTrue);
      expect(EncryptionHelper.decryptText(legacyCipher, key), equals(plainText));
    });

    test('decryptText falls back gracefully on unencrypted plain text', () {
      final key = EncryptionHelper.generateRandomKey();
      const plainText = 'Dies ist ein unverschlüsselter Text';
      final decrypted = EncryptionHelper.decryptText(plainText, key);
      expect(decrypted, equals(plainText));
    });

    test('getRoomKey never falls back to predictable deterministic key', () async {
      const unknownRoom = 'room_without_handshake_123';
      final key = await EncryptionHelper.getRoomKey(unknownRoom);
      expect(key, isEmpty);
    });

    test('getRoomKey auto-generates random keys for sync_ and self_ rooms', () async {
      final syncKey1 = await EncryptionHelper.getRoomKey('sync_user123');
      final syncKey2 = await EncryptionHelper.getRoomKey('sync_user123');
      expect(syncKey1, isNotEmpty);
      expect(syncKey1, equals(syncKey2));

      final selfKey = await EncryptionHelper.getRoomKey('self_user123');
      expect(selfKey, isNotEmpty);
      expect(selfKey, isNot(equals(syncKey1)));
    });

    test('SecureKeyStore migrates legacy SharedPreferences room_key_ and deletes plaintext copy', () async {
      final legacyKey = EncryptionHelper.generateRandomKey();
      SharedPreferences.setMockInitialValues({'room_key_legacy_room_1': legacyKey});
      SecureKeyStore.useInMemoryForTesting(clear: true);

      final loaded = await EncryptionHelper.getRoomKey('legacy_room_1');
      expect(loaded, equals(legacyKey));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('room_key_legacy_room_1'), isFalse);
    });

    test('encryptBytes uses v2 ADG2 AES-256-GCM, roundtrips and detects tampering', () {
      final key = EncryptionHelper.generateRandomKey();
      final originalBytes = Uint8List.fromList(List<int>.generate(64, (i) => i));
      final encryptedBytes = EncryptionHelper.encryptBytes(originalBytes, key);

      expect(EncryptionHelper.hasV2BinaryHeader(encryptedBytes), isTrue);
      expect(encryptedBytes, isNot(equals(originalBytes)));

      final decryptedBytes = EncryptionHelper.decryptBytes(encryptedBytes, key);
      expect(decryptedBytes, equals(originalBytes));

      // Tamper with ciphertext byte
      final tampered = Uint8List.fromList(encryptedBytes);
      tampered[tampered.length - 1] ^= 0xFF;
      final tamperedResult = EncryptionHelper.decryptBytes(tampered, key);
      expect(tamperedResult, equals(tampered));
    });

    test('decryptBytes stays backwards-compatible with legacy v1 CBC bytes', () {
      final key = EncryptionHelper.generateRandomKey();
      final originalBytes = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20]);
      final legacyBytes = EncryptionHelper.encryptBytesLegacyCbc(originalBytes, key);

      expect(EncryptionHelper.hasV2BinaryHeader(legacyBytes), isFalse);
      final decrypted = EncryptionHelper.decryptBytes(legacyBytes, key);
      expect(decrypted, equals(originalBytes));
    });

    test('decryptImageBytesFast handles both v2 GCM and legacy v1 CBC JPEG payloads', () {
      final key = EncryptionHelper.generateRandomKey();
      final wrongKey = EncryptionHelper.generateRandomKey();
      final fakeJpeg = Uint8List.fromList([
        0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46,
        0x49, 0x46, 0x00, 0x01, 0x01, 0x01, 0x00, 0x60,
        0x00, 0x60, 0x00, 0x00, 0xFF, 0xD9,
      ]);

      final v2Enc = EncryptionHelper.encryptBytes(fakeJpeg, key);
      final v2Dec = EncryptionHelper.decryptImageBytesFast({
        'bytes': v2Enc,
        'keys': [wrongKey, key],
      });
      expect(v2Dec, equals(fakeJpeg));

      final v1Enc = EncryptionHelper.encryptBytesLegacyCbc(fakeJpeg, key);
      final v1Dec = EncryptionHelper.decryptImageBytesFast({
        'bytes': v1Enc,
        'keys': [wrongKey, key],
      });
      expect(v1Dec, equals(fakeJpeg));
    });

    test('encryptWithPassword uses v2p PBKDF2+GCM and rejects wrong password', () {
      const secret = '{"username":"kai","room_keys":{"r1":"abc"}}';
      final encrypted = EncryptionHelper.encryptWithPassword(secret, 'MyS3cretPin!');

      expect(encrypted, startsWith('v2p:'));
      expect(EncryptionHelper.decryptWithPassword(encrypted, 'MyS3cretPin!'), equals(secret));
      expect(EncryptionHelper.decryptWithPassword(encrypted, 'WrongPin'), isNull);
    });

    test('decryptBytes falls back gracefully on unencrypted/corrupt bytes', () {
      final key = EncryptionHelper.generateRandomKey();
      final plainBytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x01, 0x00, 0x60, 0x00, 0x60]);
      final decrypted = EncryptionHelper.decryptBytes(plainBytes, key);
      expect(decrypted, equals(plainBytes));
    });
  });
}
