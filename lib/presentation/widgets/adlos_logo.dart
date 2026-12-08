import 'package:flutter/material.dart';

// --- ADLOS 3D LOGO ---
class AdlosLogo extends StatelessWidget {
  final double fontSize;
  const AdlosLogo({super.key, this.fontSize = 28});

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      shaderCallback: (bounds) => const LinearGradient(
        colors: [
          Color(0xFF00E5FF),
          Color(0xFF38BDF8),
          Color(0xFF34D399),
          Color(0xFF10B981),
        ],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ).createShader(bounds),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildALetter(),
          _build3DLetter('D'),
          _build3DLetter('L'),
          _build3DLetter('O'),
          _build3DLetter('S'),
        ],
      ),
    );
  }

  Widget _build3DLetter(String char) {
    return Text(
      char,
      style: TextStyle(
        color: Colors.white,
        fontSize: fontSize,
        fontWeight: FontWeight.w900,
        letterSpacing: 2,
        shadows: [
          Shadow(offset: const Offset(1.5, 1.5), color: const Color(0xFF004D40), blurRadius: 2),
          Shadow(offset: const Offset(2.5, 2.5), color: Colors.black54, blurRadius: 4),
        ],
      ),
    );
  }

  Widget _buildALetter() {
    return Stack(
      alignment: Alignment.center,
      children: [
        _build3DLetter('A'),
        Positioned(
          top: fontSize * 0.42,
          child: Icon(Icons.star, size: fontSize * 0.35, color: const Color(0xFF0B131B)),
        ),
      ],
    );
  }
}
