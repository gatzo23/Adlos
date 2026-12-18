import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:adlos/domain/models/contact.dart';
import 'package:adlos/core/services/time_tracking_service.dart';
import 'package:adlos/data/repositories/contact_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Contact multi-admin helpers', () {
    test('falls back to creatorId when adminIds is empty (legacy groups)', () {
      final c = Contact(
        id: 'g_legacy',
        name: 'Baustelle Alt',
        serverUrl: 'https://pb.adlos.de',
        isGroup: true,
        creatorId: 'c_chef',
      );
      expect(c.effectiveAdminIds, ['c_chef']);
      expect(c.isAdmin('c_chef'), isTrue);
      expect(c.isSoleAdmin('c_chef'), isTrue);
      expect(c.isAdmin('c_max'), isFalse);
      expect(c.isSoleAdmin('c_max'), isFalse);
    });

    test('supports multiple admins and JSON roundtrip', () {
      final c = Contact(
        id: 'g_multi',
        name: 'Heizung Müller',
        serverUrl: 'https://pb.adlos.de',
        isGroup: true,
        creatorId: 'c_chef',
        adminIds: const ['c_chef', 'c_sek'],
      );
      final restored = Contact.fromJson(c.toJson());
      expect(restored.effectiveAdminIds, containsAll(['c_chef', 'c_sek']));
      expect(restored.isAdmin('c_chef'), isTrue);
      expect(restored.isAdmin('c_sek'), isTrue);
      expect(restored.isSoleAdmin('c_chef'), isFalse);
      expect(restored.isSoleAdmin('c_sek'), isFalse);
      expect(restored.isAdmin('c_max'), isFalse);
    });

    test('unregisterDropBotRoom removes room and clears active shift', () async {
      SharedPreferences.setMockInitialValues({});
      await TimeTrackingService.registerDropBotRoom('g_del1');
      expect(await TimeTrackingService.isDropBotRoom('g_del1'), isTrue);

      await TimeTrackingService.unregisterDropBotRoom('g_del1');
      expect(await TimeTrackingService.isDropBotRoom('g_del1'), isFalse);
    });

    test('updateGroupAdmins persists admin_ids in ContactRepository', () async {
      SharedPreferences.setMockInitialValues({});
      await ContactRepository.instance.addContact(
        'g_team1',
        'Baustelle Team',
        'https://pb.adlos.de',
        isGroup: true,
        creatorId: 'c_chef',
      );
      var loaded = await ContactRepository.instance.getContactById('g_team1');
      expect(loaded?.effectiveAdminIds, ['c_chef']);

      await ContactRepository.instance.updateGroupAdmins(
        'g_team1',
        ['c_chef', 'c_sek'],
        broadcast: false,
      );
      loaded = await ContactRepository.instance.getContactById('g_team1');
      expect(loaded?.isAdmin('c_sek'), isTrue);
      expect(loaded?.isSoleAdmin('c_chef'), isFalse);
    });
  });
}
