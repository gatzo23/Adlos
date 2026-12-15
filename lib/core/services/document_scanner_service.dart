import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Result returned by the native on-device document scanner.
class ScannedDocumentResult {
  final String path;
  final int pageCount;

  const ScannedDocumentResult({
    required this.path,
    required this.pageCount,
  });
}

/// Bridges Flutter to the native Google ML Kit Document Scanner on Android
/// (on-device edge detection, perspective correction, filters, and multi-page PDF export).
class DocumentScannerService {
  static const MethodChannel _channel = MethodChannel('com.kaitech.adlos/interlocking');

  /// Whether the native on-device PDF document scanner is supported on this platform.
  static bool get isSupported => !kIsWeb && Platform.isAndroid;

  /// Launches the native multi-page document scanner and returns the local PDF file path,
  /// or `null` if the user cancelled.
  static Future<ScannedDocumentResult?> scanToPdf({
    int pageLimit = 20,
    bool allowGallery = true,
  }) async {
    if (!isSupported) return null;
    final dynamic raw = await _channel.invokeMethod('scanDocumentPdf', {
      'pageLimit': pageLimit,
      'allowGallery': allowGallery,
    });
    if (raw == null || raw is! Map) return null;
    final path = (raw['path'] ?? '').toString().trim();
    if (path.isEmpty) return null;
    final pages = (raw['pageCount'] is num) ? (raw['pageCount'] as num).toInt() : 1;
    return ScannedDocumentResult(path: path, pageCount: pages);
  }
}
