import 'package:flutter/material.dart';

Color getDistinctPersonColor(String name) {
  if (name.isEmpty) return Colors.blueAccent;
  final palette = [
    const Color(0xFFE57373), // Soft Red
    const Color(0xFF81C784), // Soft Green
    const Color(0xFF64B5F6), // Soft Blue
    const Color(0xFFFFB74D), // Soft Orange
    const Color(0xFFBA68C8), // Soft Purple
    const Color(0xFF4DD0E1), // Soft Cyan
    const Color(0xFFFFD54F), // Soft Amber
    const Color(0xFFF06292), // Soft Pink
    const Color(0xFFAED581), // Light Green
    const Color(0xFF4DB6AC), // Teal
  ];
  int hash = 0;
  for (int i = 0; i < name.length; i++) {
    hash = name.codeUnitAt(i) + ((hash << 5) - hash);
  }
  return palette[hash.abs() % palette.length];
}
