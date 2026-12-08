import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:adlos/domain/models/contact.dart';
import 'package:adlos/domain/models/chat_message.dart';
import 'package:adlos/presentation/screens/chat/view_models/chat_room_view_model.dart';
import 'package:adlos/presentation/screens/home/view_models/home_view_model.dart';
import 'package:adlos/core/session/user_session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ChatRoomViewModel Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({
        'app_pin': '1234',
        'locked_room_ids': ['locked_room_1'],
      });
      UserSession.instance.setUsername('TestUser', notify: false);
      UserSession.instance.setContactId('user_1', notify: false);
    });

    test('ChatRoomViewModel respects locked state and unlocks with correct PIN', () async {
      final vm = ChatRoomViewModel(
        roomId: 'locked_room_1',
        roomName: 'Geheimer Raum',
        serverUrl: 'https://test.server',
      );

      await vm.init();
      expect(vm.isUnlocked, isFalse);

      // Wrong PIN
      final wrongRes = await vm.unlockWithPin('9999');
      expect(wrongRes, isFalse);
      expect(vm.isUnlocked, isFalse);

      // Correct PIN
      final correctRes = await vm.unlockWithPin('1234');
      expect(correctRes, isTrue);
      expect(vm.isUnlocked, isTrue);

      vm.dispose();
    });

    test('ChatRoomViewModel unlocked by default for unlocked rooms', () async {
      final vm = ChatRoomViewModel(
        roomId: 'open_room_1',
        roomName: 'Offener Raum',
        serverUrl: 'https://test.server',
      );

      await vm.init();
      expect(vm.isUnlocked, isTrue);

      vm.dispose();
    });

    test('ChatRoomViewModel upload progress and editing message state', () {
      final vm = ChatRoomViewModel(
        roomId: 'room_1',
        roomName: 'Test',
        serverUrl: 'https://test.server',
      );

      expect(vm.isUploading, isFalse);
      vm.setUploadProgress(isUploading: true, progress: 0.5, statusText: 'Uploading...');
      expect(vm.isUploading, isTrue);
      expect(vm.uploadProgress, equals(0.5));
      expect(vm.uploadStatusText, equals('Uploading...'));

      vm.dispose();
    });
  });

  group('HomeViewModel Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({
        'my_contact_id': 'my_id_123',
        'username': 'Kai',
        'contacts_list': '[{"id":"c_1","name":"Contact 1","serverUrl":"https://test","isGroup":false},{"id":"c_2","name":"Contact 2","serverUrl":"https://test","isGroup":false}]',
        'active_chats': ['c_1', 'c_2'],
      });
      UserSession.instance.setUsername('Kai', notify: false);
      UserSession.instance.setContactId('my_id_123', notify: false);
    });

    test('HomeViewModel computes room IDs consistently', () {
      final vm = HomeViewModel();

      final selfContact = Contact(id: 'my_id_123', name: 'Kai (Du)', serverUrl: 'https://test', isSelf: true);
      expect(vm.getRoomIdForContact(selfContact), equals('self_my_id_123'));

      final groupContact = Contact(id: 'group_xyz', name: 'Family Group', serverUrl: 'https://test', isGroup: true);
      expect(vm.getRoomIdForContact(groupContact), equals('group_xyz'));

      final peerContact = Contact(id: 'peer_456', name: 'Bob', serverUrl: 'https://test');
      expect(vm.getRoomIdForContact(peerContact).length, equals(15));

      vm.dispose();
    });

    test('HomeViewModel removeChat updates activeChatContactIds', () async {
      final vm = HomeViewModel();
      await vm.loadContactsAndChats();

      expect(vm.activeChatContactIds.contains('c_1'), isTrue);

      await vm.removeChat('c_1');
      expect(vm.activeChatContactIds.contains('c_1'), isFalse);

      vm.dispose();
    });
  });
}
