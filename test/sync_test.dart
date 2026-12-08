import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:adlos/encryption_helper.dart';
import 'package:adlos/database_helper.dart';

import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  group('Multi-Device Synchronization Tests', () {
    const myContactId = 'zxfi5ui5m5d3n4k';
    final syncRoom = 'sync_$myContactId';

    test('Deterministic sync room key is consistent across companion devices', () async {
      final key1 = await EncryptionHelper.getRoomKey(syncRoom);
      final key2 = await EncryptionHelper.getRoomKey(syncRoom);

      expect(key1, equals(key2));
      expect(key1.isNotEmpty, isTrue);
    });

    test('Sync data payload encryption and decryption roundtrip', () async {
      final syncKey = await EncryptionHelper.getRoomKey(syncRoom);

      final payloadMap = {
        'type': 'sync_data',
        'device_id': 'device_pixel_123',
        'contacts_list': [
          {
            'id': 'shneb2jrcq6wnaj',
            'name': 'Samsung',
            'server_url': 'https://your-pocketbase.example.com',
            'is_group': false,
            'is_self': false,
          },
        ],
        'active_chats': ['shneb2jrcq6wnaj'],
        'room_keys': {
          '5b3e4d77e454e96': 'FbyL_uMnVzmGwLNVZtO0uKq363HRQCBLYSzD0ln4OuQ=',
        },
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      };

      final jsonStr = jsonEncode(payloadMap);
      final encrypted = EncryptionHelper.encryptText(jsonStr, syncKey);

      expect(encrypted.contains(':'), isTrue);
      expect(encrypted != jsonStr, isTrue);

      final decrypted = EncryptionHelper.decryptText(encrypted, syncKey, roomId: syncRoom);
      final decoded = jsonDecode(decrypted) as Map<String, dynamic>;

      expect(decoded['type'], equals('sync_data'));
      expect(decoded['device_id'], equals('device_pixel_123'));
      expect((decoded['contacts_list'] as List).length, equals(1));
      expect((decoded['contacts_list'] as List).first['name'], equals('Samsung'));
      expect(decoded['room_keys']['5b3e4d77e454e96'], equals('FbyL_uMnVzmGwLNVZtO0uKq363HRQCBLYSzD0ln4OuQ='));
    });

    test('Sync contact merging merges new contacts without duplicates', () {
      final existingContacts = [
        {'id': 'ha_b1dcf8d89e4c', 'name': 'Home Assistant', 'server_url': 'https://your-pocketbase.example.com'},
      ];

      final incomingContacts = [
        {'id': 'ha_b1dcf8d89e4c', 'name': 'Home Assistant', 'server_url': 'https://your-pocketbase.example.com'},
        {'id': 'shneb2jrcq6wnaj', 'name': 'Samsung', 'server_url': 'https://your-pocketbase.example.com'},
      ];

      final merged = List<Map<String, dynamic>>.from(existingContacts);
      for (final inc in incomingContacts) {
        final idx = merged.indexWhere((c) => c['id'] == inc['id']);
        if (idx < 0) {
          merged.add(inc);
        } else {
          merged[idx] = inc;
        }
      }

      expect(merged.length, equals(2));
      expect(merged.any((c) => c['name'] == 'Samsung'), isTrue);
      expect(merged.any((c) => c['name'] == 'Home Assistant'), isTrue);
    });

    test('Device ID filter prevents processing own broadcast echo', () {
      const myDeviceId = 'desktop_instance_999';
      final incomingMessage = {
        'type': 'sync_data',
        'device_id': 'desktop_instance_999',
      };

      final isOwnEcho = incomingMessage['device_id'] == myDeviceId;
      expect(isOwnEcho, isTrue);

      final foreignMessage = {
        'type': 'sync_data',
        'device_id': 'phone_instance_111',
      };
      final isForeign = foreignMessage['device_id'] != myDeviceId;
      expect(isForeign, isTrue);
    });

    test('sync_message_mirror payload and media encryption roundtrip', () async {
      final syncKey = await EncryptionHelper.getRoomKey(syncRoom);

      final mirrorPayload = {
        'type': 'sync_message_mirror',
        'device_id': 'desktop_123',
        'target_room_id': '5b3e4d77e454e96',
        'message_id': 'msg_abc_999',
        'message_type': 'image',
        'sender': 'Kai',
        'text': '',
        'file_name': 'photo.jpg',
        'created': DateTime.now().toUtc().toIso8601String(),
      };

      final jsonStr = jsonEncode(mirrorPayload);
      final encryptedText = EncryptionHelper.encryptText(jsonStr, syncKey);
      final decryptedText = EncryptionHelper.decryptText(encryptedText, syncKey, roomId: syncRoom);
      final decoded = jsonDecode(decryptedText) as Map<String, dynamic>;

      expect(decoded['type'], equals('sync_message_mirror'));
      expect(decoded['target_room_id'], equals('5b3e4d77e454e96'));
      expect(decoded['message_type'], equals('image'));
      expect(decoded['file_name'], equals('photo.jpg'));

      // Test media bytes encryption roundtrip with syncKey
      final originalImageBytes = utf8.encode('FAKE_JPEG_IMAGE_DATA_12345');
      final encryptedBytes = EncryptionHelper.encryptBytes(originalImageBytes, syncKey);
      final decryptedBytes = EncryptionHelper.decryptBytes(encryptedBytes, syncKey);

      expect(decryptedBytes, equals(originalImageBytes));
    });

    test('LocalChatMessage copyWith and toRecordModel retain file_local_path', () {
      final msg = LocalChatMessage(
        id: 'msg_test_123',
        roomId: 'room_1',
        sender: 'Kai',
        type: 'image',
        text: '',
        fileLocalPath: '/path/to/image.jpg',
        created: '2026-09-06T12:00:00.000Z',
        updated: '2026-09-06T12:00:00.000Z',
      );

      final updated = msg.copyWith(text: 'new caption');
      expect(updated.fileLocalPath, equals('/path/to/image.jpg'));
      expect(updated.text, equals('new caption'));

      final record = updated.toRecordModel();
      expect(record.getStringValue('file_local_path'), equals('/path/to/image.jpg'));
      expect(record.getStringValue('file'), equals('/path/to/image.jpg'));
    });

    test('Deleted contact IDs propagate and filter out deleted contacts on companion devices', () {
      final existingContacts = [
        {'id': 'ha_b1dcf8d89e4c', 'name': 'Home Assistant', 'server_url': 'https://your-pocketbase.example.com'},
        {'id': 'shneb2jrcq6wnaj', 'name': 'Samsung', 'server_url': 'https://your-pocketbase.example.com'},
      ];

      final incomingDeleted = ['ha_b1dcf8d89e4c'];
      final localDeleted = <String>['old_deleted_contact'];
      for (final delId in incomingDeleted) {
        if (!localDeleted.contains(delId)) {
          localDeleted.add(delId);
        }
      }

      final currentContacts = List<Map<String, dynamic>>.from(existingContacts);
      currentContacts.removeWhere((c) => localDeleted.contains(c['id']));

      expect(currentContacts.length, equals(1));
      expect(currentContacts.first['id'], equals('shneb2jrcq6wnaj'));
      expect(currentContacts.any((c) => c['id'] == 'ha_b1dcf8d89e4c'), isFalse);
    });
  });
}
