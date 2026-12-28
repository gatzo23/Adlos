import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:adlos/presentation/widgets/cards/translated_message_widget.dart';

void main() {
  group('TranslatedMessagePayload', () {
    final officePayload = jsonEncode({
      'v': 1,
      'orig_lang': 'tr',
      'orig': "Yarın saat 08:00'de anahtarı almayı unutmayın.",
      'sender_label': '🏢 Büro',
      'for_other_langs_only': false,
      'translations': {
        'de': 'Vergesst morgen um 08:00 Uhr nicht den Schlüssel.',
        'en': "Don't forget the key tomorrow at 08:00.",
        'tr': "Yarın saat 08:00'de anahtarı almayı unutmayın.",
        'sq': 'Mos harroni çelësin nesër në 08:00.',
        'ar': 'لا تنسوا المفتاح غداً الساعة 08:00.',
      },
    });

    final teamPayload = jsonEncode({
      'v': 1,
      'orig_lang': 'tr',
      'orig': 'İki boru daha lazım.',
      'sender_label': 'Ali',
      'for_other_langs_only': true,
      'translations': {
        'de': 'Wir brauchen noch zwei Rohre.',
        'en': 'We need two more pipes.',
        'tr': 'İki boru daha lazım.',
      },
    });

    test('displays German translation for German technician from Turkish office message', () {
      final p = TranslatedMessagePayload.tryParse(officePayload)!;
      expect(p.textFor('de'), 'Vergesst morgen um 08:00 Uhr nicht den Schlüssel.');
      expect(p.isTranslatedFor('de'), isTrue);
      expect(p.isTranslatedFor('tr'), isFalse);
      expect(p.shouldHideFor('tr'), isFalse); // Office message is primary, never hidden
    });

    test('hides companion team translation for same-language peers to avoid duplicates', () {
      expect(TranslatedMessagePayload.shouldHideForLanguage(teamPayload, 'tr'), isTrue);
      expect(TranslatedMessagePayload.shouldHideForLanguage(teamPayload, 'de'), isFalse);
      expect(
        TranslatedMessagePayload.previewForLanguage(teamPayload, 'de'),
        'Ali: Wir brauchen noch zwei Rohre.',
      );
    });
  });
}
