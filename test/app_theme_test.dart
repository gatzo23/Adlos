import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:adlos/core/theme/app_theme.dart';

void main() {
  group('AppTheme', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      appThemeNotifier.value = AppThemeMode.ocean;
    });

    test('defaults to ocean when no preference is stored', () async {
      await initAppTheme();
      expect(appThemeNotifier.value, AppThemeMode.ocean);
    });

    test('persists and restores midnight and sunshine themes', () async {
      await setAppTheme(AppThemeMode.midnight);
      expect(appThemeNotifier.value, AppThemeMode.midnight);

      appThemeNotifier.value = AppThemeMode.ocean;
      await initAppTheme();
      expect(appThemeNotifier.value, AppThemeMode.midnight);

      await setAppTheme(AppThemeMode.sunshine);
      expect(appThemeNotifier.value, AppThemeMode.sunshine);

      appThemeNotifier.value = AppThemeMode.ocean;
      await initAppTheme();
      expect(appThemeNotifier.value, AppThemeMode.sunshine);
    });

    test('builds valid ThemeData with AdlosThemeColors extension for all modes', () {
      final oceanTheme = buildAppTheme(AppThemeMode.ocean);
      expect(oceanTheme.brightness, Brightness.dark);
      expect(oceanTheme.scaffoldBackgroundColor, const Color(0xFF0B131B));
      expect(oceanTheme.extension<AdlosThemeColors>(), isNotNull);

      final midnightTheme = buildAppTheme(AppThemeMode.midnight);
      expect(midnightTheme.brightness, Brightness.dark);
      expect(midnightTheme.scaffoldBackgroundColor, const Color(0xFF09090B));
      expect(midnightTheme.extension<AdlosThemeColors>(), isNotNull);

      final sunshineTheme = buildAppTheme(AppThemeMode.sunshine);
      expect(sunshineTheme.brightness, Brightness.light);
      expect(sunshineTheme.scaffoldBackgroundColor, const Color(0xFFFFFDF7));
      expect(sunshineTheme.extension<AdlosThemeColors>(), isNotNull);
    });
  });
}
