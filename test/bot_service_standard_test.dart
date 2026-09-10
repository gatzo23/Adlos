import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:adlos/database_helper.dart';
import 'package:adlos/domain/models/contact.dart';
import 'package:adlos/domain/models/bot_scan_result.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Adlos Universal Bot / Service Standard Tests', () {
    test('Contact model serializes and deserializes bot properties correctly', () {
      final bot = Contact(
        id: 'bot_proxmox',
        name: 'Proxmox Server',
        serverUrl: 'https://proxmox.lan:8006/api/webhook',
        isBot: true,
        botUrl: 'https://proxmox.lan:8006/api/webhook',
        botToken: 'secret_bearer_token',
        botKey: 'dGVzdF9rZXlfY2JjX2FlczI1Ng==',
      );

      final jsonMap = bot.toJson();
      expect(jsonMap['is_bot'], isTrue);
      expect(jsonMap['bot_url'], equals('https://proxmox.lan:8006/api/webhook'));
      expect(jsonMap['bot_token'], equals('secret_bearer_token'));
      expect(jsonMap['bot_key'], equals('dGVzdF9rZXlfY2JjX2FlczI1Ng=='));

      final restored = Contact.fromJson(jsonMap);
      expect(restored.id, equals('bot_proxmox'));
      expect(restored.name, equals('Proxmox Server'));
      expect(restored.isBot, isTrue);
      expect(restored.botUrl, equals('https://proxmox.lan:8006/api/webhook'));
      expect(restored.botToken, equals('secret_bearer_token'));
      expect(restored.botKey, equals('dGVzdF9rZXlfY2JjX2FlczI1Ng=='));
    });

    test('Regular contacts cleanly default isBot to false', () {
      final regular = Contact.fromJson({
        'id': 'contact_alice',
        'name': 'Alice',
        'server_url': 'https://pocket.example.com',
      });
      expect(regular.isBot, isFalse);
      expect(regular.botUrl, isNull);
    });

    test('parseBotPayload parses adlos_bot standard JSON payload (Proxmox example)', () {
      final jsonStr = jsonEncode({
        'action': 'adlos_bot',
        'name': 'Proxmox',
        'id': 'bot_proxmox_node1',
        'url': 'https://pve.home.lab:8006/api2/adlos',
        'token': 'pve_user_token_123',
        'key': 'base64_aes_encryption_key',
      });

      final result = parseBotPayload(jsonStr);
      expect(result, isNotNull);
      expect(result!.name, equals('Proxmox'));
      expect(result.id, equals('bot_proxmox_node1'));
      expect(result.url, equals('https://pve.home.lab:8006/api2/adlos'));
      expect(result.token, equals('pve_user_token_123'));
      expect(result.encryptionKey, equals('base64_aes_encryption_key'));
    });

    test('parseBotPayload parses adlos://bot URI format', () {
      const uriStr = 'adlos://bot?name=Nextcloud&id=bot_nextcloud&url=https%3A%2F%2Fcloud.lan%2Fwebhook&token=my_secret_token';
      final result = parseBotPayload(uriStr);
      expect(result, isNotNull);
      expect(result!.name, equals('Nextcloud'));
      expect(result.id, equals('bot_nextcloud'));
      expect(result.url, equals('https://cloud.lan/webhook'));
      expect(result.token, equals('my_secret_token'));
    });

    test('parseBotPayload auto-generates deterministic bot ID from name when missing', () {
      final jsonStr = jsonEncode({
        'action': 'adlos_bot',
        'name': 'Smart Garden',
        'url': 'https://garden.lan/webhook',
      });

      final result = parseBotPayload(jsonStr);
      expect(result, isNotNull);
      expect(result!.name, equals('Smart Garden'));
      expect(result.id, equals('bot_smart_garden'));
    });

    test('parseBotPayload ignores non-bot actions like adlos_contact or adlos_invite', () {
      final contactJson = jsonEncode({
        'action': 'adlos_contact',
        'id': 'user_bob',
        'name': 'Bob',
      });
      expect(parseBotPayload(contactJson), isNull);

      final inviteJson = jsonEncode({
        'action': 'adlos_invite',
        'invite_id': 'inv_12345',
      });
      expect(parseBotPayload(inviteJson), isNull);

      expect(parseBotPayload('ADLOS_PAIR:some_encrypted_data'), isNull);
    });

    test('parseBotPayload backwards compatibility with legacy Home Assistant format', () {
      final legacyHaJson = jsonEncode({
        'type': 'adlos_ha',
        'ha_url': 'https://ha.home:8123',
        'ha_token': 'ha_long_lived_token',
        'webhook_id': 'wh_abc123',
        'encryption_key': 'ha_room_crypto_key',
      });

      final result = parseBotPayload(legacyHaJson);
      expect(result, isNotNull);
      expect(result!.name, equals('Home Assistant'));
      expect(result.id, equals('homeassistant_bot'));
      expect(result.url, equals('https://ha.home:8123'));
      expect(result.token, equals('ha_long_lived_token'));
      expect(result.webhookId, equals('wh_abc123'));
      expect(result.encryptionKey, equals('ha_room_crypto_key'));
    });

    test('Multi-room bot database query returns messages for any custom bot ID and name', () async {
      final msg1 = LocalChatMessage(
        id: 'bot_msg_001',
        roomId: 'bot_proxmox_node1',
        sender: 'Proxmox',
        type: 'text',
        text: 'Backup für VM 100 erfolgreich beendet',
        created: '2026-09-06T15:00:00Z',
        updated: '2026-09-06T15:00:00Z',
        isMe: 0,
        isRead: 0,
      );

      final msg2 = LocalChatMessage(
        id: 'bot_msg_002',
        roomId: 'bot_proxmox_node1',
        sender: 'Kai',
        type: 'text',
        text: 'Starte VM 101 neu',
        created: '2026-09-06T15:01:00Z',
        updated: '2026-09-06T15:01:00Z',
        isMe: 1,
        isRead: 1,
      );

      await ChatDatabaseHelper.instance.insertOrUpdateMessage(msg1);
      await ChatDatabaseHelper.instance.insertOrUpdateMessage(msg2);

      final results = await ChatDatabaseHelper.instance.getMessagesForRoomsAndSenders(
        ['bot_proxmox_node1'],
        senders: ['Proxmox'],
      );

      expect(results.any((m) => m.id == 'bot_msg_001'), isTrue);
      expect(results.any((m) => m.id == 'bot_msg_002'), isTrue);

      final unread = await ChatDatabaseHelper.instance.getUnreadCountForRoomsAndSenders(
        ['bot_proxmox_node1'],
        senders: ['Proxmox'],
      );
      expect(unread, greaterThanOrEqualTo(1));

      await ChatDatabaseHelper.instance.markRoomsAndSendersAsRead(
        ['bot_proxmox_node1'],
        senders: ['Proxmox'],
      );

      final unreadAfter = await ChatDatabaseHelper.instance.getUnreadCountForRoomsAndSenders(
        ['bot_proxmox_node1'],
        senders: ['Proxmox'],
      );
      expect(unreadAfter, equals(0));
    });
  });
}
