import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:adlos/encryption_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EncryptionHelper Tests', () {
    test('deriveRoomId generates consistent 15 char hash', () {
      final id1 = EncryptionHelper.deriveRoomId('userA', 'userB');
      final id2 = EncryptionHelper.deriveRoomId('userB', 'userA');
      expect(id1, equals(id2));
      expect(id1.length, equals(15));
      expect(id1, matches(r'^[a-z0-9]+$'));
    });

    test('deriveDeterministicRoomKey produces key', () {
      final key1 = EncryptionHelper.deriveDeterministicRoomKey('homeassistant_bot');
      final key2 = EncryptionHelper.deriveDeterministicRoomKey('homeassistant_bot');
      expect(key1, equals(key2));
      expect(key1.isNotEmpty, isTrue);
    });

    test('encryptText and decryptText with room key', () {
      final key = EncryptionHelper.generateRandomKey();
      const plainText = 'Hallo Home Assistant!';
      final encrypted = EncryptionHelper.encryptText(plainText, key);

      expect(encrypted, isNot(equals(plainText)));
      expect(encrypted.contains(':'), isTrue);

      final decrypted = EncryptionHelper.decryptText(encrypted, key);
      expect(decrypted, equals(plainText));
    });

    test('decryptText falls back gracefully on unencrypted plain text', () {
      final key = EncryptionHelper.generateRandomKey();
      const plainText = 'Dies ist ein unverschlüsselter Text';
      final decrypted = EncryptionHelper.decryptText(plainText, key);
      expect(decrypted, equals(plainText));
    });

    test('decryptText falls back to deterministic room key if key is null', () {
      const roomId = 'homeassistant_bot';
      final detKey = EncryptionHelper.deriveDeterministicRoomKey(roomId);
      const message = 'Sensor ausgelöst: Bewegung im Flur';
      final encrypted = EncryptionHelper.encryptText(message, detKey);

      final decrypted = EncryptionHelper.decryptText(encrypted, null, roomId: roomId);
      expect(decrypted, equals(message));
    });

    test('encryptBytes and decryptBytes roundtrip', () {
      final key = EncryptionHelper.generateRandomKey();
      final originalBytes = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20]);
      final encryptedBytes = EncryptionHelper.encryptBytes(originalBytes, key);

      expect(encryptedBytes, isNot(equals(originalBytes)));
      expect(encryptedBytes.length, greaterThan(16));

      final decryptedBytes = EncryptionHelper.decryptBytes(encryptedBytes, key);
      expect(decryptedBytes, equals(originalBytes));
    });

    test('decryptBytes falls back gracefully on unencrypted/corrupt bytes', () {
      final key = EncryptionHelper.generateRandomKey();
      // Raw unencrypted bytes (e.g. standard JPEG header: FF D8 FF E0 ...)
      final plainBytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x01, 0x00, 0x60, 0x00, 0x60]);
      final decrypted = EncryptionHelper.decryptBytes(plainBytes, key);
      expect(decrypted, equals(plainBytes));
    });
  });
}
