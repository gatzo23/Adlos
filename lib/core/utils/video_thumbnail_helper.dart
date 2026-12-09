import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:crypto/crypto.dart';
import 'package:video_compress/video_compress.dart';

class VideoThumbnailHelper {
  static final Map<String, Uint8List> _memoryCache = {};

  /// Gibt den Cache-Dateipfad für ein Video (URL oder lokaler Pfad) zurück.
  static Future<File> getThumbnailCacheFile(String videoPathOrUrl) async {
    final hash = sha256.convert(utf8.encode(videoPathOrUrl)).toString();
    final tempDir = await getTemporaryDirectory();
    return File('${tempDir.path}/thumb_$hash.jpg');
  }

  /// Ruft das Thumbnail für ein Video ab oder erzeugt es aus dem 10./1. Frame.
  static Future<Uint8List?> getThumbnail(String videoPathOrUrl, {String? roomKey}) async {
    if (kIsWeb || videoPathOrUrl.isEmpty) return null;

    // 1. In-Memory Cache prüfen
    if (_memoryCache.containsKey(videoPathOrUrl)) {
      return _memoryCache[videoPathOrUrl];
    }

    try {
      // 2. Disk Cache prüfen
      final cacheFile = await getThumbnailCacheFile(videoPathOrUrl);
      if (await cacheFile.exists()) {
        final bytes = await cacheFile.readAsBytes();
        if (bytes.isNotEmpty) {
          _memoryCache[videoPathOrUrl] = bytes;
          return bytes;
        }
      }

      // 3. Lokale Videodatei ermitteln
      String? localVideoPath;
      final cleanPath = videoPathOrUrl.startsWith('file://')
          ? videoPathOrUrl.replaceFirst('file://', '')
          : videoPathOrUrl;

      if (cleanPath.startsWith('/') && !kIsWeb && File(cleanPath).existsSync()) {
        localVideoPath = cleanPath;
      } else {
        // Prüfen, ob bereits eine temporär entschlüsselte Datei existiert
        final urlBytes = utf8.encode(videoPathOrUrl);
        final urlHash = sha256.convert(urlBytes).toString();
        final tempDir = await getTemporaryDirectory();
        final cachedVideo = File('${tempDir.path}/decrypted_video_$urlHash.mp4');
        if (await cachedVideo.exists()) {
          localVideoPath = cachedVideo.path;
        }
      }

      if (localVideoPath == null || !File(localVideoPath).existsSync()) {
        return null;
      }

      // 4. Frame extrahieren (ca. 10. Frame = 300-500ms, Fallback auf 1. Frame)
      Uint8List? thumbBytes;
      try {
        thumbBytes = await VideoCompress.getByteThumbnail(
          localVideoPath,
          quality: 75,
          position: 500, // ca. 10. Frame (0,5 Sekunden im Video)
        );
      } catch (e) {
        debugPrint('VideoCompress getByteThumbnail (500ms) Fehler: $e');
      }

      // Fallback: 1. Frame (-1)
      if (thumbBytes == null || thumbBytes.isEmpty) {
        try {
          thumbBytes = await VideoCompress.getByteThumbnail(
            localVideoPath,
            quality: 75,
            position: -1, // 1. Frame
          );
        } catch (e) {
          debugPrint('VideoCompress getByteThumbnail (-1) Fehler: $e');
        }
      }

      if (thumbBytes != null && thumbBytes.isNotEmpty) {
        // Im Disk- und Memory-Cache ablegen
        try {
          await cacheFile.writeAsBytes(thumbBytes);
        } catch (_) {}
        _memoryCache[videoPathOrUrl] = thumbBytes;
        return thumbBytes;
      }
    } catch (e) {
      debugPrint('VideoThumbnailHelper.getThumbnail Fehler: $e');
    }

    return null;
  }

  /// Erzeugt sofort ein Thumbnail für eine lokale Videodatei (z. B. beim Versand) und speichert es im Cache.
  static Future<Uint8List?> generateAndCacheThumbnail(String localVideoPath, {String? customKey}) async {
    try {
      if (kIsWeb || !File(localVideoPath).existsSync()) return null;

      Uint8List? thumbBytes;
      try {
        thumbBytes = await VideoCompress.getByteThumbnail(
          localVideoPath,
          quality: 75,
          position: 500,
        );
      } catch (_) {}

      if (thumbBytes == null || thumbBytes.isEmpty) {
        thumbBytes = await VideoCompress.getByteThumbnail(
          localVideoPath,
          quality: 75,
          position: -1,
        );
      }

      if (thumbBytes != null && thumbBytes.isNotEmpty) {
        final cacheFile = await getThumbnailCacheFile(customKey ?? localVideoPath);
        await cacheFile.writeAsBytes(thumbBytes);
        _memoryCache[customKey ?? localVideoPath] = thumbBytes;
        if (customKey != null) {
          _memoryCache[localVideoPath] = thumbBytes;
        }
        return thumbBytes;
      }
    } catch (e) {
      debugPrint('VideoThumbnailHelper.generateAndCacheThumbnail Fehler: $e');
    }
    return null;
  }
}
