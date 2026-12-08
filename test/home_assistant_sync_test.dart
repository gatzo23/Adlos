import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:adlos/database_helper.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:adlos/data/services/home_assistant_service.dart';


void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Home Assistant v1.4.2 Integration Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('extractMediaFromHaJson correctly extracts camera proxy and local URLs', () {
      // 1. Direct image field with camera_proxy
      final payload1 = {
        'id': 'ha_1724867890123_a1b2c3d4',
        'message': 'Bewegung erkannt!',
        'image': '/api/camera_proxy/camera.hauseingang',
        'timestamp': 1724867890123,
      };
      expect(extractMediaFromHaJson(payload1), equals('/api/camera_proxy/camera.hauseingang'));
      expect(extractTextFromHaJson(payload1), equals('Bewegung erkannt!'));

      // 2. Attachment map format
      final payload2 = {
        'id': 'ha_1724867890124_b2c3d4e5',
        'message': 'Garten Kamera',
        'attachment': {
          'type': 'image',
          'url': '/api/camera_proxy/camera.garten',
          'camera': 'camera.garten',
        },
        'timestamp': 1724867890124,
      };
      expect(extractMediaFromHaJson(payload2), equals('/api/camera_proxy/camera.garten'));

      // 3. Local media path
      final payload3 = {
        'message': 'Klingel Snapshot',
        'data': {
          'image': '/local/doorbell.jpg',
        }
      };
      expect(extractMediaFromHaJson(payload3), equals('/local/doorbell.jpg'));
    });

    test('SSE keepalive ping line handling ignores comment lines', () {
      final lines = [
        ': ping\n\n',
        ': ping',
        ': keepalive',
        'data: {"id": "ha_test_1", "message": "Echte Nachricht", "timestamp": 1724867890000}',
        '',
      ];

      final processedMessages = <String>[];

      for (final line in lines) {
        final trimmed = line.trim();
        if (trimmed.isEmpty || trimmed.startsWith(':')) {
          // Ignored keepalive
          continue;
        }
        if (trimmed.startsWith('data:')) {
          final jsonStr = trimmed.substring(5).trim();
          final parsed = jsonDecode(jsonStr);
          processedMessages.add(parsed['message']);
        }
      }

      expect(processedMessages.length, equals(1));
      expect(processedMessages.first, equals('Echte Nachricht'));
    });

    test('Message deduplication using unique ID and timestamp', () async {
      final msg1 = LocalChatMessage(
        id: 'ha_1724867890123_a1b2c3d4',
        roomId: 'homeassistant_bot',
        sender: 'Home Assistant',
        type: 'text',
        text: 'Temperatur 21.5°C',
        created: DateTime.fromMillisecondsSinceEpoch(1724867890123, isUtc: true).toIso8601String(),
        updated: DateTime.fromMillisecondsSinceEpoch(1724867890123, isUtc: true).toIso8601String(),
      );

      // Insert once
      await ChatDatabaseHelper.instance.insertOrUpdateMessage(msg1);

      final retrieved = await ChatDatabaseHelper.instance.getMessageById('ha_1724867890123_a1b2c3d4');
      expect(retrieved, isNotNull);
      expect(retrieved!.text, equals('Temperatur 21.5°C'));
      expect(retrieved.roomId, equals('homeassistant_bot'));

      // Check if duplicate check prevents re-processing
      final isAlreadyPresent = await ChatDatabaseHelper.instance.getMessageById('ha_1724867890123_a1b2c3d4');
      expect(isAlreadyPresent, isNotNull);
    });

    test('Backlog JSON array parsing produces valid message lists', () {
      const backlogJson = '''
      [
        {
          "id": "ha_1724867890001_1",
          "message": "Erste Nachricht",
          "timestamp": 1724867890001
        },
        {
          "id": "ha_1724867890002_2",
          "message": "Zweite Nachricht",
          "image": "/api/camera_proxy/camera.eingang",
          "timestamp": 1724867890002
        }
      ]
      ''';

      final List items = jsonDecode(backlogJson);
      expect(items.length, equals(2));

      final first = items[0] as Map<String, dynamic>;
      expect(first['id'], equals('ha_1724867890001_1'));
      expect(extractTextFromHaJson(first), equals('Erste Nachricht'));

      final second = items[1] as Map<String, dynamic>;
      expect(second['id'], equals('ha_1724867890002_2'));
      expect(extractMediaFromHaJson(second), equals('/api/camera_proxy/camera.eingang'));
    });

    test('Recipient matching correctly matches username and contactId', () {
      expect(matchesLocalRecipient({'target': 'Kai'}, '0z9upx664o2e94e', 'Kai'), isTrue);
      expect(matchesLocalRecipient({'recipient': 'kai'}, '0z9upx664o2e94e', 'Kai'), isTrue);
      expect(matchesLocalRecipient({'user': '0z9upx664o2e94e'}, '0z9upx664o2e94e', 'Kai'), isTrue);
      expect(matchesLocalRecipient({'targets': ['Bob', 'Kai']}, '0z9upx664o2e94e', 'Kai'), isTrue);
      expect(matchesLocalRecipient({'target': 'all'}, '0z9upx664o2e94e', 'Kai'), isTrue);
      expect(matchesLocalRecipient({}, '0z9upx664o2e94e', 'Kai'), isTrue); // No target filter -> broadcast

      // Negative matches
      expect(matchesLocalRecipient({'target': 'Alice'}, '0z9upx664o2e94e', 'Kai'), isFalse);
    });

    test('getMessagesForRoomsAndSenders fetches messages across multiple HA rooms and sender filter', () async {
      final msgA = LocalChatMessage(
        id: 'msg_ha_room1',
        roomId: '322590c86f38827',
        sender: 'Home Assistant',
        type: 'text',
        text: 'Bewegung erkannt',
        created: '2026-09-06T12:00:00Z',
        updated: '2026-09-06T12:00:00Z',
        isMe: 0,
        isRead: 0,
      );
      final msgB = LocalChatMessage(
        id: 'msg_ha_room2',
        roomId: 'homeassistant_bot',
        sender: 'Home Assistant',
        type: 'text',
        text: 'Kamera Garten aktiv',
        created: '2026-09-06T12:01:00Z',
        updated: '2026-09-06T12:01:00Z',
        isMe: 0,
        isRead: 0,
      );
      final msgC = LocalChatMessage(
        id: 'msg_other_contact',
        roomId: 'other_room_123',
        sender: 'Alice',
        type: 'text',
        text: 'Hallo Kai',
        created: '2026-09-06T12:02:00Z',
        updated: '2026-09-06T12:02:00Z',
        isMe: 0,
        isRead: 0,
      );

      await ChatDatabaseHelper.instance.insertOrUpdateMessage(msgA);
      await ChatDatabaseHelper.instance.insertOrUpdateMessage(msgB);
      await ChatDatabaseHelper.instance.insertOrUpdateMessage(msgC);

      // Query across HA rooms and sender filter
      final haMessages = await ChatDatabaseHelper.instance.getMessagesForRoomsAndSenders(
        ['322590c86f38827', 'homeassistant_bot'],
        senders: ['Home Assistant'],
      );

      expect(haMessages.any((m) => m.id == 'msg_ha_room1'), isTrue);
      expect(haMessages.any((m) => m.id == 'msg_ha_room2'), isTrue);
      expect(haMessages.any((m) => m.id == 'msg_other_contact'), isFalse);

      final unreadCount = await ChatDatabaseHelper.instance.getUnreadCountForRoomsAndSenders(
        ['322590c86f38827', 'homeassistant_bot'],
        senders: ['Home Assistant'],
      );
      expect(unreadCount, greaterThanOrEqualTo(2));

      await ChatDatabaseHelper.instance.markRoomsAndSendersAsRead(
        ['322590c86f38827', 'homeassistant_bot'],
        senders: ['Home Assistant'],
      );

      final unreadAfter = await ChatDatabaseHelper.instance.getUnreadCountForRoomsAndSenders(
        ['322590c86f38827', 'homeassistant_bot'],
        senders: ['Home Assistant'],
      );
      expect(unreadAfter, equals(0));
    });
  });
}

bool matchesLocalRecipient(dynamic payload, String myId, String myName) {
  if (payload == null) return true;

  final targets = <String>[];

  void collectTargets(dynamic item) {
    if (item == null) return;
    if (item is String && item.trim().isNotEmpty) {
      for (final s in item.split(',')) {
        final t = s.trim().toLowerCase();
        if (t.isNotEmpty) targets.add(t);
      }
    } else if (item is List) {
      for (final el in item) {
        collectTargets(el);
      }
    } else if (item is Map) {
      collectTargets(item['target']);
      collectTargets(item['targets']);
      collectTargets(item['recipient']);
      collectTargets(item['recipients']);
      collectTargets(item['receiver']);
      collectTargets(item['user']);
      collectTargets(item['users']);
      collectTargets(item['person']);
      collectTargets(item['persons']);
      collectTargets(item['contact_id']);
      collectTargets(item['contactId']);
      collectTargets(item['to']);
      if (item.containsKey('data') && item['data'] is Map) {
        collectTargets(item['data']);
      }
      if (item.containsKey('notification') && item['notification'] is Map) {
        collectTargets(item['notification']);
      }
      if (item.containsKey('payload') && item['payload'] is Map) {
        collectTargets(item['payload']);
      }
    }
  }

  collectTargets(payload);

  if (targets.isEmpty) {
    return true;
  }

  final cleanId = myId.trim().toLowerCase();
  final cleanName = myName.trim().toLowerCase();

  for (final t in targets) {
    if (t == 'all' || t == 'everyone' || t == 'broadcast' || t == '*' || t == 'alle') {
      return true;
    }
    if (cleanId.isNotEmpty && (t == cleanId || t.contains(cleanId))) {
      return true;
    }
    if (cleanName.isNotEmpty && (t == cleanName || cleanName.contains(t) || t.contains(cleanName))) {
      return true;
    }
  }

  return false;
}
