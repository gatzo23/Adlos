import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:adlos/domain/models/chat_message.dart';
import 'package:adlos/domain/models/task_model.dart';
import 'package:adlos/domain/repositories/i_task_repository.dart';
import 'package:adlos/domain/repositories/i_contact_repository.dart';
import 'package:adlos/domain/repositories/i_message_repository.dart';
import 'package:adlos/data/repositories/task_repository.dart';
import 'package:adlos/data/repositories/contact_repository.dart';
import 'package:adlos/data/repositories/message_repository.dart';
import 'package:adlos/data/datasources/local/database_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ChatMessage & LocalChatMessage Tests', () {
    test('ChatMessage toMap and fromMap roundtrip', () {
      final msg = ChatMessage(
        id: 'msg_123',
        roomId: 'room_abc',
        sender: 'Kai',
        type: 'text',
        text: 'Hallo Welt',
        fileLocalPath: '/path/to/file.jpg',
        created: '2026-09-07T12:00:00Z',
        updated: '2026-09-07T12:00:00Z',
        isMe: 1,
        isRead: 1,
        extraJson: '{"key":"value"}',
      );

      final map = msg.toMap();
      final reconstructed = ChatMessage.fromMap(map);

      expect(reconstructed.id, equals('msg_123'));
      expect(reconstructed.roomId, equals('room_abc'));
      expect(reconstructed.sender, equals('Kai'));
      expect(reconstructed.type, equals('text'));
      expect(reconstructed.text, equals('Hallo Welt'));
      expect(reconstructed.fileLocalPath, equals('/path/to/file.jpg'));
      expect(reconstructed.isMe, equals(1));
      expect(reconstructed.isRead, equals(1));
      expect(reconstructed.extraJson, equals('{"key":"value"}'));
    });

    test('LocalChatMessage alias is identical to ChatMessage', () {
      final LocalChatMessage localMsg = LocalChatMessage(
        id: 'alias_1',
        roomId: 'room_1',
        sender: 'Test',
        type: 'text',
        text: 'Alias test',
        created: '2026-09-07T10:00:00',
        updated: '2026-09-07T10:00:00',
      );

      expect(localMsg, isA<ChatMessage>());
      expect(localMsg.toRecordModel().id, equals('alias_1'));
    });
  });

  group('TaskModel Domain Model Tests', () {
    test('TaskModel serializes and deserializes correctly', () {
      final task = TaskModel(
        id: 'task_001',
        title: 'Rasen mähen',
        date: '2026-09-08',
        time: '14:00',
        endTime: '15:30',
        durationMode: 'custom',
        durationMinutes: 90,
        isAllDay: false,
        recurrence: 'weekly',
        recurrenceEndDate: '2026-10-08',
        assignedTo: ['Kai', 'Max'],
        assignedToIds: ['id_kai', 'id_max'],
        hasPhoto: true,
        fileUrl: 'https://example.com/photo.jpg',
        sender: 'Kai',
        isDone: false,
      );

      final jsonStr = task.toJson();
      final fromJson = TaskModel.fromJson(jsonStr);

      expect(fromJson.id, equals('task_001'));
      expect(fromJson.title, equals('Rasen mähen'));
      expect(fromJson.date, equals('2026-09-08'));
      expect(fromJson.time, equals('14:00'));
      expect(fromJson.endTime, equals('15:30'));
      expect(fromJson.durationMinutes, equals(90));
      expect(fromJson.recurrence, equals('weekly'));
      expect(fromJson.assignedTo, contains('Kai'));
      expect(fromJson.assignedTo, contains('Max'));
      expect(fromJson.hasPhoto, isTrue);
      expect(fromJson.isDone, isFalse);
    });

    test('TaskModel copyWith updates fields cleanly', () {
      final task = TaskModel(
        id: 'task_002',
        title: 'Original Title',
        date: '2026-09-08',
      );

      final updated = task.copyWith(
        title: 'Updated Title',
        isDone: true,
      );

      expect(updated.id, equals('task_002'));
      expect(updated.title, equals('Updated Title'));
      expect(updated.isDone, isTrue);
      expect(updated.date, equals('2026-09-08'));
    });
  });

  group('TaskRepository Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('implements ITaskRepository contract cleanly', () {
      final repo = TaskRepository();
      expect(repo, isA<ITaskRepository>());
      expect(TaskRepository.instance, isA<ITaskRepository>());
    });

    test('saveTask and getScheduledTasks roundtrip via instance', () async {
      final ITaskRepository repo = TaskRepository();
      final task = TaskModel(
        id: 't_1',
        title: 'Müll rausbringen',
        date: '2026-09-09',
        time: '08:00',
      );

      await repo.saveTask(task);
      final tasks = await repo.getScheduledTasks();

      expect(tasks.length, equals(1));
      expect(tasks.first.id, equals('t_1'));
      expect(tasks.first.title, equals('Müll rausbringen'));

      // Delete task
      await repo.deleteTask('t_1');
      final remaining = await repo.getScheduledTasks();
      expect(remaining.isEmpty, isTrue);
    });

    test('saveIncomingTaskForCalendar correctly populates and parses task payload', () async {
      final ITaskRepository repo = TaskRepository.instance;
      final payload = {
        'id': 'inc_100',
        'title': 'Einkaufen',
        'date': '2026-09-10',
        'time': '16:00',
        'isAllDay': false,
        'assignedTo': ['Familie'],
      };

      await repo.saveIncomingTaskForCalendar(
        payload,
        'rec_123',
        'Mama',
      );

      final tasks = await repo.getScheduledTasks();
      expect(tasks.length, equals(1));
      expect(tasks.first.title, equals('Einkaufen'));
      expect(tasks.first.date, equals('2026-09-10'));
      expect(tasks.first.time, equals('16:00'));
      expect(tasks.first.sender, equals('Mama'));
    });
  });

  group('ContactRepository Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('implements IContactRepository contract cleanly', () {
      final repo = ContactRepository();
      expect(repo, isA<IContactRepository>());
      expect(ContactRepository.instance, isA<IContactRepository>());
    });

    test('addContact, getContacts and removeContact roundtrip via instance', () async {
      final IContactRepository repo = ContactRepository.instance;

      final added = await repo.addContact(
        'c_100',
        'Alice',
        'https://example.com',
      );
      expect(added, isTrue);

      final contacts = await repo.getContacts();
      expect(contacts.any((c) => c.id == 'c_100' && c.name == 'Alice'), isTrue);

      final found = await repo.getContactById('c_100');
      expect(found, isNotNull);
      expect(found!.name, equals('Alice'));

      await repo.removeContact('c_100');
      final afterRemove = await repo.getContactById('c_100');
      expect(afterRemove, isNull);
    });
  });

  group('MessageRepository Tests', () {
    test('implements IMessageRepository contract cleanly', () async {
      final repo = MessageRepository();
      expect(repo, isA<IMessageRepository>());
      expect(MessageRepository.instance, isA<IMessageRepository>());
    });
  });
}
