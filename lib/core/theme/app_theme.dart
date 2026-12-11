import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/app_localizations.dart';

/// Verfügbare Farbschemata in Adlos.
enum AppThemeMode {
  ocean,
  midnight,
  sunshine;

  String get key => name;

  static AppThemeMode fromKey(String? key) {
    switch (key) {
      case 'midnight':
        return AppThemeMode.midnight;
      case 'sunshine':
        return AppThemeMode.sunshine;
      case 'ocean':
      default:
        return AppThemeMode.ocean;
    }
  }

  String get label {
    switch (this) {
      case AppThemeMode.ocean:
        return tr('Ozean (Standard)', 'Ocean (Default)');
      case AppThemeMode.midnight:
        return tr('Mitternacht (Dark)', 'Midnight (Dark)');
      case AppThemeMode.sunshine:
        return tr('Sonnenschein', 'Sunshine');
    }
  }

  String get subtitle {
    switch (this) {
      case AppThemeMode.ocean:
        return tr('Tiefsee-Blau & Cyan', 'Deep Blue & Cyan');
      case AppThemeMode.midnight:
        return tr('OLED-Schwarz & Indigo', 'OLED Black & Indigo');
      case AppThemeMode.sunshine:
        return tr('Hell, warm & fröhlich', 'Bright, warm & cheerful');
    }
  }

  IconData get icon {
    switch (this) {
      case AppThemeMode.ocean:
        return Icons.water_drop_rounded;
      case AppThemeMode.midnight:
        return Icons.dark_mode_rounded;
      case AppThemeMode.sunshine:
        return Icons.wb_sunny_rounded;
    }
  }

  /// Drei Vorschau-Farben: [Hintergrund, Primär, Akzent].
  List<Color> get previewColors {
    switch (this) {
      case AppThemeMode.ocean:
        return const [Color(0xFF0B131B), Color(0xFF00B4D8), Color(0xFF00E5FF)];
      case AppThemeMode.midnight:
        return const [Color(0xFF09090B), Color(0xFF818CF8), Color(0xFF34D399)];
      case AppThemeMode.sunshine:
        return const [Color(0xFFFFFDF7), Color(0xFFFF6B6B), Color(0xFFFBBF24)];
    }
  }
}

/// Globaler Notifier für das aktuell gewählte Farbschema.
final ValueNotifier<AppThemeMode> appThemeNotifier = ValueNotifier<AppThemeMode>(AppThemeMode.ocean);

/// Lädt das gespeicherte Farbschema beim App-Start aus den SharedPreferences.
Future<void> initAppTheme([SharedPreferences? prefs]) async {
  final p = prefs ?? await SharedPreferences.getInstance();
  final saved = p.getString('app_theme');
  appThemeNotifier.value = AppThemeMode.fromKey(saved);
}

/// Ändert das Farbschema persistent und benachrichtigt alle Listener.
Future<void> setAppTheme(AppThemeMode mode, [SharedPreferences? prefs]) async {
  final p = prefs ?? await SharedPreferences.getInstance();
  await p.setString('app_theme', mode.key);
  if (appThemeNotifier.value != mode) {
    appThemeNotifier.value = mode;
  }
}

/// Semantische Erweiterungsfarben für Adlos-UI-Komponenten.
@immutable
class AdlosThemeColors extends ThemeExtension<AdlosThemeColors> {
  final Color accent;
  final Color accentSoft;
  final Color surfaceAlt;
  final Color detailBackground;
  final Color selectedTile;
  final Color bubbleMe;
  final Color bubbleMeText;
  final Color bubbleOther;
  final Color bubbleOtherText;
  final Color textSecondary;
  final Color textMuted;
  final Color textFaint;
  final Color borderSubtle;
  final Color dividerStrong;
  final Color badgeGradientStart;
  final Color badgeGradientEnd;
  final Color success;

  const AdlosThemeColors({
    required this.accent,
    required this.accentSoft,
    required this.surfaceAlt,
    required this.detailBackground,
    required this.selectedTile,
    required this.bubbleMe,
    required this.bubbleMeText,
    required this.bubbleOther,
    required this.bubbleOtherText,
    required this.textSecondary,
    required this.textMuted,
    required this.textFaint,
    required this.borderSubtle,
    required this.dividerStrong,
    required this.badgeGradientStart,
    required this.badgeGradientEnd,
    required this.success,
  });

  static const ocean = AdlosThemeColors(
    accent: Color(0xFF00E5FF),
    accentSoft: Color(0xFF38BDF8),
    surfaceAlt: Color(0xFF0F1B24),
    detailBackground: Color(0xFF0D1822),
    selectedTile: Color(0xFF162D42),
    bubbleMe: Color(0xFF00B4D8),
    bubbleMeText: Colors.white,
    bubbleOther: Color(0xFF162736),
    bubbleOtherText: Color(0xFFF1F5F9),
    textSecondary: Color(0xB3FFFFFF),
    textMuted: Color(0x8AFFFFFF),
    textFaint: Color(0x61FFFFFF),
    borderSubtle: Color(0x3300B4D8),
    dividerStrong: Color(0xFF1E293B),
    badgeGradientStart: Color(0xFF00B4D8),
    badgeGradientEnd: Color(0xFF10B981),
    success: Color(0xFF10B981),
  );

  static const midnight = AdlosThemeColors(
    accent: Color(0xFFA5B4FC),
    accentSoft: Color(0xFF818CF8),
    surfaceAlt: Color(0xFF121216),
    detailBackground: Color(0xFF0C0C0F),
    selectedTile: Color(0xFF1E1E2B),
    bubbleMe: Color(0xFF6366F1),
    bubbleMeText: Colors.white,
    bubbleOther: Color(0xFF1A1A20),
    bubbleOtherText: Color(0xFFF4F4F5),
    textSecondary: Color(0xB3F4F4F5),
    textMuted: Color(0x8AF4F4F5),
    textFaint: Color(0x61F4F4F5),
    borderSubtle: Color(0x38818CF8),
    dividerStrong: Color(0xFF27272A),
    badgeGradientStart: Color(0xFF6366F1),
    badgeGradientEnd: Color(0xFF34D399),
    success: Color(0xFF34D399),
  );

  static const sunshine = AdlosThemeColors(
    accent: Color(0xFFF97316),
    accentSoft: Color(0xFF06B6D4),
    surfaceAlt: Color(0xFFFFF7ED),
    detailBackground: Color(0xFFFFFBEB),
    selectedTile: Color(0xFFFFE4E6),
    bubbleMe: Color(0xFFFF6B6B),
    bubbleMeText: Colors.white,
    bubbleOther: Color(0xFFFFFFFF),
    bubbleOtherText: Color(0xFF1E293B),
    textSecondary: Color(0xFF475569),
    textMuted: Color(0xFF64748B),
    textFaint: Color(0xFF94A3B8),
    borderSubtle: Color(0x4DF59E0B),
    dividerStrong: Color(0xFFFDE68A),
    badgeGradientStart: Color(0xFFFF6B6B),
    badgeGradientEnd: Color(0xFFF59E0B),
    success: Color(0xFF10B981),
  );

  @override
  AdlosThemeColors copyWith({
    Color? accent,
    Color? accentSoft,
    Color? surfaceAlt,
    Color? detailBackground,
    Color? selectedTile,
    Color? bubbleMe,
    Color? bubbleMeText,
    Color? bubbleOther,
    Color? bubbleOtherText,
    Color? textSecondary,
    Color? textMuted,
    Color? textFaint,
    Color? borderSubtle,
    Color? dividerStrong,
    Color? badgeGradientStart,
    Color? badgeGradientEnd,
    Color? success,
  }) {
    return AdlosThemeColors(
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      surfaceAlt: surfaceAlt ?? this.surfaceAlt,
      detailBackground: detailBackground ?? this.detailBackground,
      selectedTile: selectedTile ?? this.selectedTile,
      bubbleMe: bubbleMe ?? this.bubbleMe,
      bubbleMeText: bubbleMeText ?? this.bubbleMeText,
      bubbleOther: bubbleOther ?? this.bubbleOther,
      bubbleOtherText: bubbleOtherText ?? this.bubbleOtherText,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      textFaint: textFaint ?? this.textFaint,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      dividerStrong: dividerStrong ?? this.dividerStrong,
      badgeGradientStart: badgeGradientStart ?? this.badgeGradientStart,
      badgeGradientEnd: badgeGradientEnd ?? this.badgeGradientEnd,
      success: success ?? this.success,
    );
  }

  @override
  AdlosThemeColors lerp(ThemeExtension<AdlosThemeColors>? other, double t) {
    if (other is! AdlosThemeColors) return this;
    return AdlosThemeColors(
      accent: Color.lerp(accent, other.accent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      surfaceAlt: Color.lerp(surfaceAlt, other.surfaceAlt, t)!,
      detailBackground: Color.lerp(detailBackground, other.detailBackground, t)!,
      selectedTile: Color.lerp(selectedTile, other.selectedTile, t)!,
      bubbleMe: Color.lerp(bubbleMe, other.bubbleMe, t)!,
      bubbleMeText: Color.lerp(bubbleMeText, other.bubbleMeText, t)!,
      bubbleOther: Color.lerp(bubbleOther, other.bubbleOther, t)!,
      bubbleOtherText: Color.lerp(bubbleOtherText, other.bubbleOtherText, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      textFaint: Color.lerp(textFaint, other.textFaint, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      dividerStrong: Color.lerp(dividerStrong, other.dividerStrong, t)!,
      badgeGradientStart: Color.lerp(badgeGradientStart, other.badgeGradientStart, t)!,
      badgeGradientEnd: Color.lerp(badgeGradientEnd, other.badgeGradientEnd, t)!,
      success: Color.lerp(success, other.success, t)!,
    );
  }
}

extension AdlosThemeContext on BuildContext {
  AdlosThemeColors get adlosColors =>
      Theme.of(this).extension<AdlosThemeColors>() ?? AdlosThemeColors.ocean;
}

/// Erzeugt das vollständige [ThemeData] für das gewählte [AppThemeMode].
ThemeData buildAppTheme(AppThemeMode mode) {
  switch (mode) {
    case AppThemeMode.ocean:
      return _buildOceanTheme();
    case AppThemeMode.midnight:
      return _buildMidnightTheme();
    case AppThemeMode.sunshine:
      return _buildSunshineTheme();
  }
}

ThemeData _buildOceanTheme() {
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFF00B4D8),
      brightness: Brightness.dark,
      primary: const Color(0xFF00B4D8),
      onPrimary: Colors.white,
      secondary: const Color(0xFF10B981),
      onSecondary: Colors.white,
      tertiary: const Color(0xFF38BDF8),
      surface: const Color(0xFF12202C),
      surfaceContainer: const Color(0xFF162736),
      surfaceContainerHigh: const Color(0xFF1A2F40),
      onSurface: const Color(0xFFF1F5F9),
    ),
    scaffoldBackgroundColor: const Color(0xFF0B131B),
    cardColor: const Color(0xFF162736),
    dialogTheme: const DialogThemeData(
      backgroundColor: Color(0xFF12202C),
    ),
    dividerColor: const Color(0xFF00B4D8).withValues(alpha: 0.12),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      foregroundColor: Color(0xFFF1F5F9),
    ),
    bottomNavigationBarTheme: const BottomNavigationBarThemeData(
      backgroundColor: Color(0xFF0A1219),
      selectedItemColor: Color(0xFF00E5FF),
      unselectedItemColor: Color(0xFF64748B),
      type: BottomNavigationBarType.fixed,
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFF00B4D8),
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: const Color(0xFF00B4D8),
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: const Color(0xFF00E5FF),
        side: const BorderSide(color: Color(0xFF00B4D8)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xFF0F1B24),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: const Color(0xFF00B4D8).withValues(alpha: 0.2)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: const Color(0xFF00B4D8).withValues(alpha: 0.2)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFF00E5FF), width: 1.5),
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: const Color(0xFF00E5FF),
      selectionColor: const Color(0xFF00B4D8).withValues(alpha: 0.35),
      selectionHandleColor: const Color(0xFF00E5FF),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: Color(0xFF00E5FF),
    ),
    extensions: const [AdlosThemeColors.ocean],
  );
}

ThemeData _buildMidnightTheme() {
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFF818CF8),
      brightness: Brightness.dark,
      primary: const Color(0xFF6366F1),
      onPrimary: Colors.white,
      secondary: const Color(0xFF34D399),
      onSecondary: const Color(0xFF09090B),
      tertiary: const Color(0xFFA5B4FC),
      surface: const Color(0xFF141417),
      surfaceContainer: const Color(0xFF1A1A20),
      surfaceContainerHigh: const Color(0xFF22222A),
      onSurface: const Color(0xFFF4F4F5),
    ),
    scaffoldBackgroundColor: const Color(0xFF09090B),
    cardColor: const Color(0xFF1A1A20),
    dialogTheme: const DialogThemeData(
      backgroundColor: Color(0xFF141417),
    ),
    dividerColor: const Color(0xFF818CF8).withValues(alpha: 0.14),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      foregroundColor: Color(0xFFF4F4F5),
    ),
    bottomNavigationBarTheme: const BottomNavigationBarThemeData(
      backgroundColor: Color(0xFF09090B),
      selectedItemColor: Color(0xFFA5B4FC),
      unselectedItemColor: Color(0xFF71717A),
      type: BottomNavigationBarType.fixed,
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFF6366F1),
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: const Color(0xFF6366F1),
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: const Color(0xFFA5B4FC),
        side: const BorderSide(color: Color(0xFF6366F1)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xFF121216),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: const Color(0xFF818CF8).withValues(alpha: 0.22)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: const Color(0xFF818CF8).withValues(alpha: 0.22)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFA5B4FC), width: 1.5),
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: const Color(0xFFA5B4FC),
      selectionColor: const Color(0xFF6366F1).withValues(alpha: 0.35),
      selectionHandleColor: const Color(0xFFA5B4FC),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: Color(0xFFA5B4FC),
    ),
    extensions: const [AdlosThemeColors.midnight],
  );
}

ThemeData _buildSunshineTheme() {
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFFFF6B6B),
      brightness: Brightness.light,
      primary: const Color(0xFFFF6B6B),
      onPrimary: Colors.white,
      secondary: const Color(0xFF06B6D4),
      onSecondary: Colors.white,
      tertiary: const Color(0xFFF59E0B),
      surface: const Color(0xFFFFFFFF),
      surfaceContainer: const Color(0xFFFFF7ED),
      surfaceContainerHigh: const Color(0xFFFFEDD5),
      onSurface: const Color(0xFF1E293B),
    ),
    scaffoldBackgroundColor: const Color(0xFFFFFDF7),
    cardColor: const Color(0xFFFFFFFF),
    dialogTheme: const DialogThemeData(
      backgroundColor: Color(0xFFFFFFFF),
    ),
    dividerColor: const Color(0xFFF59E0B).withValues(alpha: 0.22),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      foregroundColor: Color(0xFF1E293B),
    ),
    bottomNavigationBarTheme: const BottomNavigationBarThemeData(
      backgroundColor: Color(0xFFFFFFFF),
      selectedItemColor: Color(0xFFFF6B6B),
      unselectedItemColor: Color(0xFF64748B),
      type: BottomNavigationBarType.fixed,
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFFFF6B6B),
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: const Color(0xFFFF6B6B),
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: const Color(0xFFEA580C),
        side: const BorderSide(color: Color(0xFFFF6B6B)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xFFFFF7ED),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: const Color(0xFFF59E0B).withValues(alpha: 0.35)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: const Color(0xFFF59E0B).withValues(alpha: 0.35)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFFF6B6B), width: 1.5),
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: const Color(0xFFFF6B6B),
      selectionColor: const Color(0xFFFF6B6B).withValues(alpha: 0.25),
      selectionHandleColor: const Color(0xFFFF6B6B),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: Color(0xFFFF6B6B),
    ),
    extensions: const [AdlosThemeColors.sunshine],
  );
}
