import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'translations_ar.dart';
import 'translations_bg.dart';
import 'translations_cs.dart';
import 'translations_es.dart';
import 'translations_fr.dart';
import 'translations_hr.dart';
import 'translations_hu.dart';
import 'translations_it.dart';
import 'translations_nl.dart';
import 'translations_pl.dart';
import 'translations_pt.dart';
import 'translations_ro.dart';
import 'translations_sk.dart';
import 'translations_sq.dart';
import 'translations_tr.dart';
import 'translations_uk.dart';

/// Unterstützte Sprachen in Adlos (18 Sprachen – 100 % deckungsgleich mit Adlos Work).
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
    AppLanguage(code: 'fr', label: 'Français', flag: '🇫🇷'),
    AppLanguage(code: 'es', label: 'Español', flag: '🇪🇸'),
    AppLanguage(code: 'it', label: 'Italiano', flag: '🇮🇹'),
    AppLanguage(code: 'pl', label: 'Polski', flag: '🇵🇱'),
    AppLanguage(code: 'cs', label: 'Čeština', flag: '🇨🇿'),
    AppLanguage(code: 'sk', label: 'Slovenčina', flag: '🇸🇰'),
    AppLanguage(code: 'nl', label: 'Nederlands', flag: '🇳🇱'),
    AppLanguage(code: 'pt', label: 'Português', flag: '🇵🇹'),
    AppLanguage(code: 'ro', label: 'Română', flag: '🇷🇴'),
    AppLanguage(code: 'hr', label: 'Hrvatski', flag: '🇭🇷'),
    AppLanguage(code: 'hu', label: 'Magyar', flag: '🇭🇺'),
    AppLanguage(code: 'bg', label: 'Български', flag: '🇧🇬'),
    AppLanguage(code: 'uk', label: 'Українська', flag: '🇺🇦'),
  ];
}

const Map<String, Map<String, String>> _staticTranslationMaps = {
  'tr': translationsTr,
  'sq': translationsSq,
  'ar': translationsAr,
  'fr': translationsFr,
  'es': translationsEs,
  'it': translationsIt,
  'pl': translationsPl,
  'cs': translationsCs,
  'sk': translationsSk,
  'nl': translationsNl,
  'pt': translationsPt,
  'ro': translationsRo,
  'hr': translationsHr,
  'hu': translationsHu,
  'bg': translationsBg,
  'uk': translationsUk,
};

final Map<String, String? Function(String)> _dynamicTranslators = {
  'tr': translateDynamicTr,
  'sq': translateDynamicSq,
  'ar': translateDynamicAr,
  'fr': translateDynamicFr,
  'es': translateDynamicEs,
  'it': translateDynamicIt,
  'pl': translateDynamicPl,
  'cs': translateDynamicCs,
  'sk': translateDynamicSk,
  'nl': translateDynamicNl,
  'pt': translateDynamicPt,
  'ro': translateDynamicRo,
  'hr': translateDynamicHr,
  'hu': translateDynamicHu,
  'bg': translateDynamicBg,
  'uk': translateDynamicUk,
};

/// Globaler Notifier für die aktuell gewählte App-Sprache.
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
  final staticMap = _staticTranslationMaps[code];
  if (staticMap != null) {
    final direct = staticMap[de];
    if (direct != null) return direct;
  }
  final dynFn = _dynamicTranslators[code];
  if (dynFn != null) {
    final dyn = dynFn(de);
    if (dyn != null) return dyn;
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
