import 'package:flutter_test/flutter_test.dart';
import 'package:adlos/core/l10n/app_localizations.dart';
import 'package:adlos/presentation/screens/chat/widgets/slash_command_overlay.dart';

void main() {
  group('Multilingual App Parity (18 languages)', () {
    test('supports all 18 Adlos Work languages', () {
      final codes = AppLanguage.supportedLanguages.map((l) => l.code).toList();
      expect(codes, containsAll([
        'de', 'en', 'tr', 'sq', 'ar',
        'fr', 'es', 'it', 'pl', 'cs', 'sk', 'nl', 'pt', 'ro', 'hr', 'hu', 'bg', 'uk',
      ]));
      expect(codes.length, 18);
    });

    test('translates UI labels in all 18 languages', () {
      for (final lang in AppLanguage.supportedLanguages.map((l) => l.code)) {
        appLanguageNotifier.value = lang;
        final label = tr('Einstellungen', 'Settings');
        expect(label, isNotEmpty);
        if (lang != 'de') {
          expect(label, isNot('Einstellungen'));
        }
      }
      appLanguageNotifier.value = 'de';
    });
  });

  group('WorkSlashCommandCatalog', () {
    test('returns localized commands for general room across all 5 languages', () {
      final expectedVacation = {
        'de': '/urlaub',
        'en': '/vacation',
        'tr': '/izin',
        'sq': '/pushim',
        'ar': '/إجازة',
      };
      for (final entry in expectedVacation.entries) {
        final cmds = WorkSlashCommandCatalog.filter(
          rawQuery: '/',
          lang: entry.key,
          isGeneralRoom: true,
        );
        expect(cmds.map((c) => c.id), containsAll(['vacation', 'sick', 'doctor', 'leave_balance', 'ai', 'help']));
        expect(cmds.map((c) => c.id), isNot(contains('complete')));
        final vac = cmds.firstWhere((c) => c.id == 'vacation');
        expect(vac.triggerFor(entry.key), entry.value);
      }
    });

    test('matches cross-language aliases while typing', () {
      final matchesTr = WorkSlashCommandCatalog.filter(
        rawQuery: '/iz',
        lang: 'de',
        isGeneralRoom: true,
      );
      expect(matchesTr.any((c) => c.id == 'vacation'), isTrue);

      final matchesAr = WorkSlashCommandCatalog.filter(
        rawQuery: '/مرض',
        lang: 'ar',
        isGeneralRoom: true,
      );
      expect(matchesAr.any((c) => c.id == 'sick'), isTrue);
    });

    test('prioritizes project commands in project rooms', () {
      final cmds = WorkSlashCommandCatalog.filter(
        rawQuery: '/',
        lang: 'de',
        isGeneralRoom: false,
      );
      expect(cmds.map((c) => c.id), containsAll(['add', 'time', 'export', 'complete', 'vacation', 'sick']));
      expect(cmds.first.forProjectRoom, isTrue);
      expect(cmds.first.forGeneralRoom, isFalse);
    });
  });
}
