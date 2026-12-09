import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'video_thumbnail_helper.dart';

class MediaThumbnailHelper {
  /// Erzeugt ein kleines, komprimiertes JPEG-Thumbnail als `data:image/jpeg;base64,...`-URI.
  static String? createImageThumbnailDataUri(
    Uint8List imageBytes, {
    int maxWidth = 240,
    int quality = 60,
  }) {
    if (imageBytes.isEmpty) return null;
    try {
      final decoded = img.decodeImage(imageBytes);
      if (decoded == null) return null;

      final resized = decoded.width > maxWidth
          ? img.copyResize(decoded, width: maxWidth)
          : decoded;

      final jpgBytes = img.encodeJpg(resized, quality: quality);
      if (jpgBytes.isEmpty) return null;
      return 'data:image/jpeg;base64,${base64Encode(jpgBytes)}';
    } catch (e) {
      debugPrint('MediaThumbnailHelper.createImageThumbnailDataUri Fehler: $e');
      return null;
    }
  }

  /// Erzeugt ein Thumbnail für lokale Bilder oder Videos (als Base64-Data-URI).
  static Future<String?> createThumbnailDataUriForLocalMedia({
    required String type,
    String localPath = '',
    Uint8List? bytes,
    int maxWidth = 240,
    int quality = 60,
  }) async {
    try {
      if (type == 'image') {
        Uint8List? rawBytes = bytes;
        if (rawBytes == null && localPath.startsWith('data:')) {
          final commaIdx = localPath.indexOf(',');
          if (commaIdx != -1) {
            rawBytes = base64Decode(localPath.substring(commaIdx + 1).replaceAll(RegExp(r'\s+'), ''));
          }
        } else if (rawBytes == null && !kIsWeb && localPath.isNotEmpty) {
          final f = File(localPath);
          if (f.existsSync()) {
            rawBytes = await f.readAsBytes();
          }
        }
        if (rawBytes != null && rawBytes.isNotEmpty) {
          return createImageThumbnailDataUri(rawBytes, maxWidth: maxWidth, quality: quality);
        }
      } else if (type == 'video' && !kIsWeb && localPath.isNotEmpty) {
        final f = File(localPath);
        if (f.existsSync()) {
          final videoThumb = await VideoThumbnailHelper.getThumbnail(localPath) ??
              await VideoThumbnailHelper.generateAndCacheThumbnail(localPath);
          if (videoThumb != null && videoThumb.isNotEmpty) {
            return createImageThumbnailDataUri(videoThumb, maxWidth: maxWidth, quality: quality);
          }
        }
      }
    } catch (e) {
      debugPrint('MediaThumbnailHelper.createThumbnailDataUriForLocalMedia Fehler: $e');
    }
    return null;
  }

  static Map<String, dynamic> parseExtraJson(String extraJson) {
    if (extraJson.trim().isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(extraJson);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    return <String, dynamic>{};
  }

  static String mergeExtraJson(String existingExtraJson, Map<String, dynamic> updates) {
    final map = parseExtraJson(existingExtraJson);
    map.addAll(updates);
    return jsonEncode(map);
  }

  static String formatFileSize(int bytes) {
    if (bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
