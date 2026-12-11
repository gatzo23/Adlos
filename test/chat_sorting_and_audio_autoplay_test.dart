import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:adlos/core/events/app_events.dart';
import 'package:adlos/core/services/audio_autoplay_service.dart';
import 'package:adlos/core/utils/message_timestamp_utils.dart';
import 'package:adlos/domain/models/chat_message.dart';
import 'package:adlos/domain/models/contact.dart';
import 'package:adlos/domain/repositories/i_contact_repository.dart';
import 'package:adlos/domain/repositories/i_message_repository.dart';
import 'package:adlos/presentation/screens/chat/view_models/chat_room_view_model.dart';

class _FakeMessageRepo implements IMessageRepository {
  final List<ChatMessage> stored;
  _FakeMessageRepo(this.stored);

  @override
  Future<void> deleteMessage(String id) async => stored.removeWhere((m) => m.id == id);

  @override
  Future<List<ChatMessage>> getMediaForRoom(String roomId) async => [];

  @override
  Future<ChatMessage?> getMessageById(String id) async => null;

  @override
  Future<List<ChatMessage>> getMessagesForRoom(String roomId, {int limit = 100, int offset = 0}) async =>
      stored.where((m) => m.roomId == roomId).toList();

  @override
  Future<List<ChatMessage>> getMessagesForRoomsAndSenders(
    List<String> roomIds, {
    List<String> senders = const [],
    int limit = 100,
    int offset = 0,
  }) async =>
      [];

  @override
  Future<void> saveMessage(ChatMessage message) async => stored.add(message);

  @override
  Future<ChatMessage?> sendTextMessage({
    required String roomId,
    required String text,
    String? roomKey,
    String? sender,
    bool isSelfRoom = false,
  }) async =>
      null;

  @override
  Future<void> updateMessageText(String id, String newText) async {}
}

class _FakeContactRepo implements IContactRepository {
  @override
  Future<List<Contact>> getContacts() async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('Timestamp normalization & deterministic sorting', () {
    test('normalizeUtcTimestamp normalizes PocketBase UTC & offsets to fixed-width UTC ISO-8601', () {
      expect(
        normalizeUtcTimestamp('2026-12-10 09:50:00.123Z'),
        '2026-12-10T09:50:00.123000Z',
      );
      expect(
        normalizeUtcTimestamp('2026-12-10T10:50:00.123456+01:00'),
        '2026-12-10T09:50:00.123456Z',
      );

      // Fixed-width fractional seconds ensure lexicographical order matches chronological order
      final earlier = normalizeUtcTimestamp('2026-12-10 09:50:00.123Z');
      final later = normalizeUtcTimestamp('2026-12-10T09:50:00.123456Z');
      expect(later.compareTo(earlier), greaterThan(0));
    });

    test('compareTimestampsDesc orders newest first with deterministic ID fallback', () {
      final list = [
        RecordModel.fromJson({'id': 'msg_a', 'created': '2026-12-10 09:50:00.500Z'}),
        RecordModel.fromJson({'id': 'msg_c', 'created': '2026-12-10 09:50:01.000Z'}),
        RecordModel.fromJson({'id': 'msg_b', 'created': '2026-12-10 09:50:00.500Z'}),
      ];

      sortRecordModelsDesc(list);
      expect(list.map((e) => e.id).toList(), ['msg_c', 'msg_b', 'msg_a']);
    });

    test('ChatRoomViewModel keeps messages sorted when media arrives out-of-order', () async {
      SharedPreferences.setMockInitialValues({});
      final vm = ChatRoomViewModel(
        roomId: 'room_ha',
        roomName: 'Home Assistant',
        serverUrl: 'http://localhost',
        messageRepository: _FakeMessageRepo([]),
        contactRepository: _FakeContactRepo(),
        eventBus: AppEventBus.instance,
      );

      await vm.init();

      // Audio message (newer: 09:50:02) arrives FIRST because it finished downloading faster
      final audioMsg = RecordModel.fromJson({
        'id': 'audio_2',
        'room': 'room_ha',
        'type': 'audio',
        'created': '2026-12-10 09:50:02.000Z',
      });
      // Camera image (older: 09:50:01) arrives SECOND due to larger download
      final imageMsg = RecordModel.fromJson({
        'id': 'img_1',
        'room': 'room_ha',
        'type': 'image',
        'created': '2026-12-10 09:50:01.000Z',
      });

      AppEventBus.instance.emitMessage(audioMsg);
      AppEventBus.instance.emitMessage(imageMsg);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // Newest first (for reverse ListView): audio_2 must stay at index 0, img_1 at index 1
      expect(vm.messages.map((m) => m.id).toList(), ['audio_2', 'img_1']);

      vm.dispose();
    });
  });

  group('AdlosAudioMeta parsing', () {
    test('parses valid adlos_audio_meta JSON with autoplay & urgent flags', () {
      final raw = jsonEncode({
        'adlos_audio_meta': true,
        'autoplay': true,
        'urgent': true,
        'text': 'Rauchmelder im Keller ausgelöst!',
      });

      final meta = AdlosAudioMeta.parse(raw);
      expect(meta.hasMeta, isTrue);
      expect(meta.autoplay, isTrue);
      expect(meta.urgent, isTrue);
      expect(meta.displayText, 'Rauchmelder im Keller ausgelöst!');
    });

    test('returns plain text untouched when not adlos_audio_meta JSON', () {
      final meta = AdlosAudioMeta.parse('Normale Sprachnachricht');
      expect(meta.hasMeta, isFalse);
      expect(meta.autoplay, isFalse);
      expect(meta.urgent, isFalse);
      expect(meta.displayText, 'Normale Sprachnachricht');
    });

    test('ignores unrelated JSON objects without adlos_audio_meta flag', () {
      final meta = AdlosAudioMeta.parse('{"foo": "bar"}');
      expect(meta.hasMeta, isFalse);
      expect(meta.autoplay, isFalse);
      expect(meta.urgent, isFalse);
      expect(meta.displayText, '{"foo": "bar"}');
    });
  });

  group('Audio format detection', () {
    test('detects WAV, MP3, OGG, M4A headers and filename fallback', () {
      final wavBytes = Uint8List.fromList([
        0x52, 0x49, 0x46, 0x46, 0x00, 0x00, 0x00, 0x00, 0x57, 0x41, 0x56, 0x45,
      ]);
      final oggBytes = Uint8List.fromList([0x4F, 0x67, 0x67, 0x53, 0x00, 0x02]);
      final mp3Id3Bytes = Uint8List.fromList([0x49, 0x44, 0x33, 0x03, 0x00, 0x00]);
      final mp3SyncBytes = Uint8List.fromList([0xFF, 0xFB, 0x90, 0x00]);
      final m4aBytes = Uint8List.fromList([0x00, 0x00, 0x00, 0x20, 0x66, 0x74, 0x79, 0x70]);
      final unknownBytes = Uint8List.fromList([0x11, 0x22, 0x33, 0x44]);

      expect(isKnownPlainAudioBytes(wavBytes), isTrue);
      expect(detectAudioExtension(wavBytes), '.wav');

      expect(isKnownPlainAudioBytes(oggBytes), isTrue);
      expect(detectAudioExtension(oggBytes), '.ogg');

      expect(isKnownPlainAudioBytes(mp3Id3Bytes), isTrue);
      expect(detectAudioExtension(mp3Id3Bytes), '.mp3');

      expect(detectAudioExtension(mp3SyncBytes), '.mp3');

      expect(isKnownPlainAudioBytes(m4aBytes), isTrue);
      expect(detectAudioExtension(m4aBytes), '.m4a');

      expect(isKnownPlainAudioBytes(unknownBytes), isFalse);
      expect(detectAudioExtension(unknownBytes, fileNameOrUrl: 'tts_msg.mp3.enc'), '.mp3');
      expect(detectAudioExtension(unknownBytes, fileNameOrUrl: 'clip.m4a'), '.m4a');
      expect(detectAudioExtension(unknownBytes), '.wav');
    });
  });

  group('AudioAutoplayService deduplication & per-contact setting', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      AudioAutoplayService.resetInMemoryState();
    });

    test('claims each message ID at most once', () async {
      expect(await AudioAutoplayService.hasBeenAutoplayed('msg_1'), isFalse);
      expect(await AudioAutoplayService.claimMessageForAutoplay('msg_1'), isTrue);
      expect(await AudioAutoplayService.hasBeenAutoplayed('msg_1'), isTrue);
      expect(await AudioAutoplayService.claimMessageForAutoplay('msg_1'), isFalse);

      // Even after clearing in-memory cache (simulating separate background isolate)
      AudioAutoplayService.resetInMemoryState();
      expect(await AudioAutoplayService.claimMessageForAutoplay('msg_1'), isFalse);
    });

    test('persists per-contact autoplay setting', () async {
      expect(
        await AudioAutoplayService.isAutoplayEnabledForContact(
          roomId: 'room_1',
          contactId: 'contact_1',
        ),
        isFalse,
      );

      await AudioAutoplayService.setAutoplayEnabledForContact(
        roomId: 'room_1',
        contactId: 'contact_1',
        enabled: true,
      );

      expect(
        await AudioAutoplayService.isAutoplayEnabledForContact(
          roomId: 'room_1',
          contactId: 'contact_1',
        ),
        isTrue,
      );

      await AudioAutoplayService.setAutoplayEnabledForContact(
        roomId: 'room_1',
        contactId: 'contact_1',
        enabled: false,
      );

      expect(
        await AudioAutoplayService.isAutoplayEnabledForContact(
          roomId: 'room_1',
          contactId: 'contact_1',
        ),
        isFalse,
      );
    });
  });
}
