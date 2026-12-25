import 'package:adlos/core/l10n/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    appLanguageNotifier.value = 'de';
  });

  test('supportedLanguages includes de, en, tr, sq, ar', () {
    final codes = AppLanguage.supportedLanguages.map((l) => l.code).toList();
    expect(codes, containsAll(['de', 'en', 'tr', 'sq', 'ar']));
  });

  test('static translations work for tr and sq with clean fallback', () {
    appLanguageNotifier.value = 'tr';
    expect(tr('App Einstellungen', 'App Settings'), 'Uygulama Ayarları');
    expect(tr('Auftrag schließen', 'Close order'), 'İşi kapat');
    expect(tr('Unbekannter Beispieltext', 'Unknown sample text'), 'Unknown sample text');

    appLanguageNotifier.value = 'sq';
    expect(tr('App Einstellungen', 'App Settings'), 'Cilësimet e Aplikacionit');
    expect(tr('Auftrag schließen', 'Close order'), 'Mbyll porosinë');
    expect(tr('Unbekannter Beispieltext', 'Unknown sample text'), 'Unknown sample text');

    appLanguageNotifier.value = 'ar';
    expect(tr('App Einstellungen', 'App Settings'), 'إعدادات التطبيق');
    expect(tr('Auftrag schließen', 'Close order'), 'إغلاق الطلب');
    expect(tr('Unbekannter Beispieltext', 'Unknown sample text'), 'Unknown sample text');
  });

  test('dynamic translations work for tr and sq', () {
    appLanguageNotifier.value = 'tr';
    expect(
      tr('Sprachnachricht wird übertragen... 42%', 'Uploading voice message... 42%'),
      'Sesli mesaj gönderiliyor... %42',
    );
    expect(
      tr('Netto-Arbeitszeit: 7:30 h (Pause: 30 min)', 'Net work time: 7:30 h (Break: 30 min)'),
      'Net çalışma süresi: 7:30 sa (Mola: 30 dk)',
    );

    appLanguageNotifier.value = 'sq';
    expect(
      tr('Sprachnachricht wird übertragen... 42%', 'Uploading voice message... 42%'),
      'Mesazhi zanor po dërgohet... 42%',
    );
    expect(
      tr('Netto-Arbeitszeit: 7:30 h (Pause: 30 min)', 'Net work time: 7:30 h (Break: 30 min)'),
      'Koha neto e punës: 7:30 orë (Pushim: 30 min)',
    );

    appLanguageNotifier.value = 'ar';
    expect(
      tr('Sprachnachricht wird übertragen... 42%', 'Uploading voice message... 42%'),
      'جاري إرسال الرسالة الصوتية... 42%',
    );
    expect(
      tr('Netto-Arbeitszeit: 7:30 h (Pause: 30 min)', 'Net work time: 7:30 h (Break: 30 min)'),
      'صافي وقت العمل: 7:30 س (استراحة: 30 د)',
    );
  });
}
