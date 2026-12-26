import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:adlos/core/session/user_session.dart';
import 'package:adlos/core/network/pocketbase_manager.dart';
import 'package:adlos/core/events/app_events.dart';
import 'package:adlos/core/notifications/notification_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('UserSession Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      UserSession.instance.setUsername("", notify: false);
      UserSession.instance.setContactId("", notify: false);
      UserSession.instance.setUsernameHistory([], notify: false);
    });

    test('UserSession updates username, records history and notifies listeners', () async {
      final session = UserSession();
      int notifyCount = 0;
      session.addListener(() {
        notifyCount++;
      });

      await session.updateUsername('Kai');

      expect(session.username, equals('Kai'));
      expect(session.usernameHistory, contains('Kai'));
      expect(notifyCount, greaterThan(0));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('username'), equals('Kai'));
    });

    test('isMeSender correctly identifies current user, aliases and history', () async {
      final session = UserSession();
      session.setUsername('Kai', notify: false);
      session.setContactId('kai_id_123', notify: false);
      session.setUsernameHistory(['AlterName', 'Kai'], notify: false);

      expect(session.isMeSender('Du'), isTrue);
      expect(session.isMeSender('du'), isTrue);
      expect(session.isMeSender('Kai'), isTrue);
      expect(session.isMeSender('kai'), isTrue);
      expect(session.isMeSender('kai_id_123'), isTrue);
      expect(session.isMeSender('AlterName'), isTrue);
      expect(session.isMeSender('Fremder'), isFalse);
    });

    test('clearSession clears in-memory state and persisted preferences', () async {
      final session = UserSession();
      await session.updateUsername('Kai');
      session.setContactId('cid_1', notify: false);

      expect(session.username, equals('Kai'));

      await session.clearSession();

      expect(session.username, isEmpty);
      expect(session.contactId, isEmpty);
      expect(session.isAuthenticated, isFalse);
    });

    test('getOrCreateDeviceSyncId creates a consistent unique 32-char hex ID', () async {
      final session = UserSession();
      final id1 = await session.getOrCreateDeviceSyncId();
      final id2 = await session.getOrCreateDeviceSyncId();

      expect(id1.length, equals(32));
      expect(id1, equals(id2));
    });
  });

  group('PocketBaseManager Tests', () {
    test('provides defaultClient and caches clients per URL', () {
      final manager = PocketBaseManager(initialServerUrl: 'https://your-pocketbase.example.com');
      final client1 = manager.defaultClient;
      final client2 = manager.getClientForUrl();

      expect(client1, equals(client2));

      final clientOther = manager.getClientForUrl('https://other.server.org');
      expect(clientOther.baseURL, equals('https://other.server.org'));

      final clientOtherCached = manager.getClientForUrl('https://other.server.org');
      expect(identical(clientOther, clientOtherCached), isTrue);
    });

    test('updateBaseServerUrl updates defaultClient', () {
      final manager = PocketBaseManager(initialServerUrl: 'https://initial.server.org');
      expect(manager.baseServerUrl, equals('https://initial.server.org'));

      manager.updateBaseServerUrl('https://updated.server.org');
      expect(manager.baseServerUrl, equals('https://updated.server.org'));
      expect(manager.defaultClient.baseURL, equals('https://updated.server.org'));
    });
  });

  group('AppEventBus Tests', () {
    test('emits and receives message events on broadcast stream', () async {
      final bus = AppEventBus();
      final completer = Completer<RecordModel>();

      final sub = bus.onMessage.listen((record) {
        completer.complete(record);
      });

      final testRecord = RecordModel({
        'id': 'rec_test_1',
        'collectionId': 'col_msgs',
        'collectionName': 'messages',
        'text': 'Hello EventBus',
      });

      bus.emitMessage(testRecord);

      final received = await completer.future.timeout(const Duration(seconds: 2));
      expect(received.id, equals('rec_test_1'));
      expect(received.data['text'], equals('Hello EventBus'));

      await sub.cancel();
      bus.dispose();
    });
  });

  group('AppNotificationService Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('tracks foreground state and active chat room', () {
      final service = AppNotificationService();
      expect(service.isAppInForeground, isTrue);

      service.setForegroundState(false);
      expect(service.isAppInForeground, isFalse);

      service.setActiveChatRoom('room_123');
      expect(service.currentlyOpenChatRoomId, equals('room_123'));
    });

    test('shouldNotifyAndMarkMessage deduplicates message notifications', () async {
      final service = AppNotificationService();
      final shouldNotifyFirst = await service.shouldNotifyAndMarkMessage('msg_unique_1');
      expect(shouldNotifyFirst, isTrue);

      // Zweiter Aufruf mit der gleichen ID muss false liefern (dedupliziert)
      final shouldNotifyDuplicate = await service.shouldNotifyAndMarkMessage('msg_unique_1');
      expect(shouldNotifyDuplicate, isFalse);

      // Leere ID liefert false
      final emptyResult = await service.shouldNotifyAndMarkMessage('');
      expect(emptyResult, isFalse);
    });

    test('chatNotificationIdForRoom is deterministic and avoids reserved IDs', () {
      final id1 = chatNotificationIdForRoom('alice_bob');
      final id2 = chatNotificationIdForRoom('alice_bob');
      final idOther = chatNotificationIdForRoom('group_baustelle_1');

      expect(id1, equals(id2));
      expect(id1, isNot(equals(idOther)));
      expect(id1, greaterThanOrEqualTo(100000));
      expect(id1, isNot(equals(CALL_NOTIFICATION_ID)));
      expect(id1, isNot(equals(WORK_TIMER_NOTIFICATION_ID)));
    });

    test('trackActiveChatNotification and clearNotificationsForRoom clean up stored IDs', () async {
      final service = AppNotificationService();
      final notifId = chatNotificationIdForRoom('alice__bob');
      await AppNotificationService.trackActiveChatNotification('alice__bob', notifId);

      // Clearing via single-underscore alias also removes the double-underscore tracked entry
      await service.clearNotificationsForRoom('alice_bob');
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('active_chat_notif_ids_v1') ?? '{}';
      expect(raw.contains('alice__bob'), isFalse);
    });
  });
}
