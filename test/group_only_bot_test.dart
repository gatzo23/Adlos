import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:adlos/domain/models/bot_scan_result.dart';
import 'package:adlos/domain/models/contact.dart';
import 'package:adlos/data/repositories/contact_repository.dart';

void main() {
  group('group_only bot support', () {
    test('parseBotPayload parses group_only flag from JSON and URI', () {
      final jsonQr = jsonEncode({
        'action': 'adlos_bot',
        'id': 'adlos_drop_bot',
        'name': 'Adlos Drop',
        'home_server': 'https://pb.example.com',
        'encryption_key': 'dGVzdGtleTEyMzQ1Njc4OTAxMjM0NTY3ODkwMTI=',
        'group_only': true,
      });

      final parsedJson = parseBotPayload(jsonQr);
      expect(parsedJson, isNotNull);
      expect(parsedJson!.id, 'adlos_drop_bot');
      expect(parsedJson.name, 'Adlos Drop');
      expect(parsedJson.groupOnly, isTrue);
      expect(parsedJson.encryptionKey, 'dGVzdGtleTEyMzQ1Njc4OTAxMjM0NTY3ODkwMTI=');

      final parsedUri = parseBotPayload(
        'adlos://bot?id=adlos_drop_bot&name=Adlos%20Drop&home_server=https://pb.example.com&group_only=true',
      );
      expect(parsedUri, isNotNull);
      expect(parsedUri!.groupOnly, isTrue);

      final normalBot = parseBotPayload(jsonEncode({
        'action': 'adlos_bot',
        'id': 'normal_bot',
        'name': 'Normal Bot',
        'home_server': 'https://pb.example.com',
      }));
      expect(normalBot, isNotNull);
      expect(normalBot!.groupOnly, isFalse);
    });

    test('Contact preserves isGroupOnly through JSON serialization', () {
      final contact = Contact(
        id: 'adlos_drop_bot',
        name: 'Adlos Drop',
        serverUrl: 'https://pb.example.com',
        isBot: true,
        isGroupOnly: true,
        botKey: 'abc123',
      );
      final roundtrip = Contact.fromJson(contact.toJson());
      expect(roundtrip.isGroupOnly, isTrue);
      expect(roundtrip.isBot, isTrue);
      expect(roundtrip.botKey, 'abc123');
    });

    test('addContact with isGroupOnly keeps connector out of active_chats', () async {
      SharedPreferences.setMockInitialValues({
        'active_chats': ['adlos_drop_bot', 'other_user'],
      });

      final repo = ContactRepository.instance;
      await repo.addContact(
        'adlos_drop_bot',
        'Adlos Drop',
        'https://pb.example.com',
        isBot: true,
        isGroupOnly: true,
        botKey: 'test_key',
      );

      final prefs = await SharedPreferences.getInstance();
      final activeChats = prefs.getStringList('active_chats') ?? [];
      expect(activeChats.contains('adlos_drop_bot'), isFalse);
      expect(activeChats.contains('other_user'), isTrue);

      final contacts = await repo.getContacts();
      final drop = contacts.firstWhere((c) => c.id == 'adlos_drop_bot');
      expect(drop.isGroupOnly, isTrue);
      expect(drop.isBot, isTrue);
    });
  });
}
