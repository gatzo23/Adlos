import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:adlos/encryption_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Handshake & Message Delivery Tests', () {
    final contactA = 'bs2tqvgl5r46nj0'; // Pixel (Kai)
    final contactB = 'waextoohu1e5fe2'; // Samsung

    test('deriveRoomId is strictly symmetric and deterministic', () {
      final roomAB = EncryptionHelper.deriveRoomId(contactA, contactB);
      final roomBA = EncryptionHelper.deriveRoomId(contactB, contactA);

      expect(roomAB, equals(roomBA));
      expect(roomAB.length, equals(15));
      expect(roomAB, equals('c16e4cfc181e2c4'));
    });

    test('E2EE message encryption & decryption roundtrip', () {
      final roomKey = '8UvQO1vU6TRbH7OHtelegdUdL4W5dHZEL534nd_1bY4=';
      final originalText = 'Hallo von Kai an Samsung! 🚀';

      final encrypted = EncryptionHelper.encryptText(originalText, roomKey);
      expect(encrypted.contains(':'), isTrue);
      expect(encrypted != originalText, isTrue);

      final decrypted = EncryptionHelper.decryptText(
        encrypted,
        roomKey,
        roomId: 'c16e4cfc181e2c4',
        contactId: contactA,
      );

      expect(decrypted, equals(originalText));
    });

    test('Handshake payload structure matches expected schema', () {
      final roomKey = EncryptionHelper.generateRandomKey();
      final handshakePayload = jsonEncode({
        'type': 'handshake',
        'sender_id': contactA,
        'sender_name': 'Kai',
        'room_key': roomKey,
        'server_url': 'https://your-pocketbase.example.com',
      });

      final decoded = jsonDecode(handshakePayload);
      expect(decoded['type'], equals('handshake'));
      expect(decoded['sender_id'], equals(contactA));
      expect(decoded['sender_name'], equals('Kai'));
      expect(decoded['room_key'], equals(roomKey));
      expect(decoded['server_url'], equals('https://your-pocketbase.example.com'));
    });
  });
}
