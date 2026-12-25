import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'translations_ar.dart';
import 'translations_sq.dart';
import 'translations_tr.dart';

/// Unterstützte Sprachen in Adlos.
/// Leicht erweiterbar für zukünftige weitere Sprachen.
class AppLanguage {
  final String code;
  final String label;
  final String flag;

  const AppLanguage({
    required this.code,
    required this.label,
    required this.flag,
  });

  static const List<AppLanguage> supportedLanguages = [
    AppLanguage(code: 'de', label: 'Deutsch', flag: '🇩🇪'),
    AppLanguage(code: 'en', label: 'English', flag: '🇬🇧'),
    AppLanguage(code: 'tr', label: 'Türkçe', flag: '🇹🇷'),
    AppLanguage(code: 'sq', label: 'Shqip', flag: '🇦🇱'),
    AppLanguage(code: 'ar', label: 'العربية', flag: '🇸🇦'),
  ];
}

/// Globaler Notifier für die aktuell gewählte App-Sprache ('de', 'en', 'tr', 'sq').
final ValueNotifier<String> appLanguageNotifier = ValueNotifier<String>('de');

/// Gibt zurück, ob aktuell Englisch ausgewählt ist.
bool get isEnglish => appLanguageNotifier.value == 'en';

/// Übersetzt einen Text abhängig von der aktuell eingestellten Sprache.
String tr(
  String de,
  String en, {
  Map<String, String>? other,
}) {
  final code = appLanguageNotifier.value;
  if (code == 'de') return de;
  if (code == 'en') return en;
  if (other != null && other.containsKey(code)) {
    return other[code]!;
  }
  if (code == 'tr') {
    return translationsTr[de] ?? translateDynamicTr(de) ?? en;
  }
  if (code == 'sq') {
    return translationsSq[de] ?? translateDynamicSq(de) ?? en;
  }
  if (code == 'ar') {
    return translationsAr[de] ?? translateDynamicAr(de) ?? en;
  }
  return en;
}

/// Lädt die gespeicherte Sprache beim App-Start aus den SharedPreferences.
Future<void> initAppLanguage([SharedPreferences? prefs]) async {
  final p = prefs ?? await SharedPreferences.getInstance();
  final saved = p.getString('app_language');
  if (saved != null && saved.isNotEmpty) {
    appLanguageNotifier.value = saved;
  }
}

/// Ändert die App-Sprache persistent und benachrichtigt alle Listener.
Future<void> setAppLanguage(String languageCode, [SharedPreferences? prefs]) async {
  final p = prefs ?? await SharedPreferences.getInstance();
  await p.setString('app_language', languageCode);
  if (appLanguageNotifier.value != languageCode) {
    appLanguageNotifier.value = languageCode;
  }
}
