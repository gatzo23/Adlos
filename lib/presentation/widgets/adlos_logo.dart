import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

// --- ADLOS 3D LOGO ---
class AdlosLogo extends StatelessWidget {
  final double fontSize;
  const AdlosLogo({super.key, this.fontSize = 28});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ac = context.adlosColors;
    final isLight = theme.brightness == Brightness.light;
    final gradientColors = isLight
        ? [
            const Color(0xFFFF6B6B),
            const Color(0xFFF97316),
            const Color(0xFFF59E0B),
            const Color(0xFF06B6D4),
          ]
        : [
            ac.accent,
            ac.accentSoft,
            ac.badgeGradientEnd,
            ac.success,
          ];

    return ShaderMask(
      shaderCallback: (bounds) => LinearGradient(
        colors: gradientColors,
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ).createShader(bounds),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildALetter(context),
          _build3DLetter('D', isLight),
          _build3DLetter('L', isLight),
          _build3DLetter('O', isLight),
          _build3DLetter('S', isLight),
        ],
      ),
    );
  }

  Widget _build3DLetter(String char, bool isLight) {
    return Text(
      char,
      style: TextStyle(
        color: Colors.white,
        fontSize: fontSize,
        fontWeight: FontWeight.w900,
        letterSpacing: 2,
        shadows: isLight
            ? [
                Shadow(offset: const Offset(1.5, 1.5), color: Colors.orange.shade900.withValues(alpha: 0.35), blurRadius: 2),
                Shadow(offset: const Offset(2.5, 2.5), color: Colors.black26, blurRadius: 4),
              ]
            : [
                const Shadow(offset: Offset(1.5, 1.5), color: Color(0xFF004D40), blurRadius: 2),
                const Shadow(offset: Offset(2.5, 2.5), color: Colors.black54, blurRadius: 4),
              ],
      ),
    );
  }

  Widget _buildALetter(BuildContext context) {
    final theme = Theme.of(context);
    final isLight = theme.brightness == Brightness.light;
    return Stack(
      alignment: Alignment.center,
      children: [
        _build3DLetter('A', isLight),
        Positioned(
          top: fontSize * 0.42,
          child: Icon(Icons.star, size: fontSize * 0.35, color: theme.scaffoldBackgroundColor),
        ),
      ],
    );
  }
}
