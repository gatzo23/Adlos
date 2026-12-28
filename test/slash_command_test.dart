import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:adlos/core/l10n/app_localizations.dart';
import 'package:adlos/core/services/bot_command_registry.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    BotCommandRegistry.instance.clearMemoryCache();
    appLanguageNotifier.value = 'de';
  });

  group('Multilingual App Parity (18 languages)', () {
    test('supports all 18 Adlos languages', () {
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

  group('Generic BotCommandRegistry (Thin-Client bot_commands protocol)', () {
    final sampleWorkPayload = <String, dynamic>{
      'version': 1,
      'title': 'Adlos Work',
      'commands': [
        {
          'id': 'vacation',
          'triggers': {
            'de': '/urlaub',
            'en': '/vacation',
            'tr': '/izin',
            'sq': '/pushim',
            'ar': '/إجازة',
          },
          'aliases': ['/leave', '/اجازة'],
          'params': {'de': '<von> [bis]', 'en': '<from> [to]'},
          'descriptions': {'de': 'Urlaub beantragen', 'en': 'Request vacation'},
          'icon': 'beach_access',
          'color': '#0EA5E9',
          'append_space': true,
        },
        {
          'id': 'sick',
          'triggers': {
            'de': '/krank',
            'en': '/sick',
            'tr': '/hastalik',
            'sq': '/semure',
            'ar': '/مرض',
          },
          'aliases': ['/rapor'],
          'descriptions': {'de': 'Krankmeldung senden', 'en': 'Report sick leave'},
          'icon': 'local_hospital',
          'color': '#EF4444',
          'append_space': true,
        },
      ],
    };

    test('persists, reloads, and resolves localized triggers & aliases', () async {
      final ok = await BotCommandRegistry.instance.handleIncomingPayload(
        'room_work_1',
        sampleWorkPayload,
      );
      expect(ok, isTrue);

      // Clear memory cache to prove SharedPreferences persistence works
      BotCommandRegistry.instance.clearMemoryCache();
      final loaded = await BotCommandRegistry.instance.loadForRoom('room_work_1');
      expect(loaded, isNotNull);
      expect(loaded!.title, 'Adlos Work');
      expect(loaded.commands.length, 2);

      final vac = loaded.commands.firstWhere((c) => c.id == 'vacation');
      expect(vac.triggerFor('de'), '/urlaub');
      expect(vac.triggerFor('en'), '/vacation');
      expect(vac.triggerFor('tr'), '/izin');
      expect(vac.triggerFor('sq'), '/pushim');
      expect(vac.triggerFor('ar'), '/إجازة');
      expect(vac.icon, Icons.beach_access_rounded);
      expect(vac.colorOr(Colors.grey), const Color(0xFF0EA5E9));

      // Cross-language alias matching
      final matchesTr = BotCommandRegistry.filter(
        commands: loaded.commands,
        rawQuery: '/iz',
        lang: 'de',
      );
      expect(matchesTr.any((c) => c.id == 'vacation'), isTrue);

      final matchesAr = BotCommandRegistry.filter(
        commands: loaded.commands,
        rawQuery: '/مرض',
        lang: 'ar',
      );
      expect(matchesAr.any((c) => c.id == 'sick'), isTrue);
    });

    test('supports simple single-language shorthand for lightweight bots', () async {
      final ok = await BotCommandRegistry.instance.handleIncomingPayload('room_ha', {
        'title': 'Home Assistant',
        'commands': [
          {'trigger': 'licht', 'params': '<raum> an|aus', 'description': 'Licht schalten'},
        ],
      });
      expect(ok, isTrue);

      final loaded = await BotCommandRegistry.instance.loadForRoom('room_ha');
      expect(loaded, isNotNull);
      expect(loaded!.commands.single.triggerFor('de'), '/licht');
      expect(loaded.commands.single.descriptionFor('de'), 'Licht schalten');
    });

    test('empty commands list clears registered commands for a room', () async {
      await BotCommandRegistry.instance.handleIncomingPayload('room_clear', sampleWorkPayload);
      expect(await BotCommandRegistry.instance.loadForRoom('room_clear'), isNotNull);

      await BotCommandRegistry.instance.handleIncomingPayload('room_clear', {'commands': []});
      expect(await BotCommandRegistry.instance.loadForRoom('room_clear'), isNull);
    });
  });
}
