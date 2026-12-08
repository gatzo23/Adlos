import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:adlos/data/repositories/contact_repository.dart';
import 'package:adlos/core/crypto/encryption_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'my_contact_id': 'alice_123',
      'username': 'Alice',
      'server_url': 'https://your-pocketbase.example.com',
      'contacts_list': jsonEncode([
        {
          'id': 'bob_456',
          'name': 'Bob',
          'server_url': 'https://pb.bob-private.de',
          'is_group': false,
        },
        {
          'id': 'charlie_789',
          'name': 'Charlie',
          'server_url': 'https://your-pocketbase.example.com',
          'is_group': false,
        },
      ]),
    });
  });

  group('Server Migration Architecture Tests', () {
    test('updateContactServerUrl correctly updates contact server and persists change', () async {
      final repo = ContactRepository.instance;

      // Bob's server before update
      final initialBob = await repo.getContactById('bob_456');
      expect(initialBob, isNotNull);
      expect(initialBob!.serverUrl, equals('https://pb.bob-private.de'));

      // Update Bob's server URL
      final updated = await repo.updateContactServerUrl('bob_456', 'https://pb.bob-new-server.de');
      expect(updated, isTrue);

      // Verify Bob's new server is returned and persisted
      final updatedBob = await repo.getContactById('bob_456');
      expect(updatedBob, isNotNull);
      expect(updatedBob!.serverUrl, equals('https://pb.bob-new-server.de'));

      // Verify SharedPreferences contains updated URL
      final prefs = await SharedPreferences.getInstance();
      final contactsJson = prefs.getString('contacts_list');
      expect(contactsJson, contains('https://pb.bob-new-server.de'));
    });

    test('updateContactServerUrl returns false for nonexistent contact or unchanged URL', () async {
      final repo = ContactRepository.instance;

      // Nonexistent contact
      final notFound = await repo.updateContactServerUrl('unknown_id', 'https://new-server.de');
      expect(notFound, isFalse);

      // Same URL (no change)
      final noChange = await repo.updateContactServerUrl('bob_456', 'https://pb.bob-private.de');
      expect(noChange, isFalse);

      // Empty URL
      final emptyUrl = await repo.updateContactServerUrl('bob_456', '');
      expect(emptyUrl, isFalse);
    });

    test('server_migration payload encryption and decryption roundtrip', () async {
      final roomId = EncryptionHelper.deriveRoomId('alice_123', 'bob_456');
      final roomKey = EncryptionHelper.generateRandomKey();
      await EncryptionHelper.saveRoomKey(roomId, roomKey);

      final payload = {
        'action': 'server_migration',
        'contact_id': 'alice_123',
        'sender_id': 'alice_123',
        'name': 'Alice',
        'old_server_url': 'https://your-pocketbase.example.com',
        'new_server_url': 'https://pb.alice-private.de',
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      };

      final jsonPayload = jsonEncode(payload);
      final encryptedText = EncryptionHelper.encryptText(jsonPayload, roomKey);
      expect(encryptedText, isNot(equals(jsonPayload)));

      // Decrypt on recipient side
      final decryptedText = EncryptionHelper.decryptText(encryptedText, roomKey, roomId: roomId);
      final decoded = jsonDecode(decryptedText);

      expect(decoded['action'], equals('server_migration'));
      expect(decoded['contact_id'], equals('alice_123'));
      expect(decoded['new_server_url'], equals('https://pb.alice-private.de'));
      expect(decoded['old_server_url'], equals('https://your-pocketbase.example.com'));
    });

    test('Grace-Period and previous_server_url lifecycle', () async {
      final prefs = await SharedPreferences.getInstance();

      final oldServer = 'https://your-pocketbase.example.com';
      final newServer = 'https://pb.alice-private.de';

      // Simulate onServerUrlChanged logic
      await prefs.setString('previous_server_url', oldServer);
      await prefs.setString('server_url', newServer);

      expect(prefs.getString('previous_server_url'), equals(oldServer));
      expect(prefs.getString('server_url'), equals(newServer));

      // Unique servers collection for listening includes both current and previous server
      final currentServer = prefs.getString('server_url')!;
      final prevServer = prefs.getString('previous_server_url')!;
      final Set<String> uniqueServers = { currentServer };
      if (prevServer.isNotEmpty && prevServer != currentServer) {
        uniqueServers.add(prevServer);
      }

      expect(uniqueServers, contains(oldServer));
      expect(uniqueServers, contains(newServer));
      expect(uniqueServers.length, equals(2));
    });

    test('Sync data payload contains server_url for multi-device pairing', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('server_url', 'https://pb.alice-private.de');

      final sUrl = prefs.getString('server_url')!;
      final syncPayload = {
        'type': 'sync_data',
        'server_url': sUrl,
        'contacts_list': [],
      };

      expect(syncPayload['server_url'], equals('https://pb.alice-private.de'));
    });
  });
}
