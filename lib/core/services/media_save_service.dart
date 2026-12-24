import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:gal/gal.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:crypto/crypto.dart';
import '../crypto/encryption_helper.dart';
import '../l10n/app_localizations.dart';
import 'web_download_stub.dart' if (dart.library.js_interop) 'web_download_web.dart';

class MediaSaveResult {
  final bool success;
  final String message;
  final String? savedPath;

  const MediaSaveResult({
    required this.success,
    required this.message,
    this.savedPath,
  });
}

class MediaSaveService {
  /// Speichert ein Bild in der Galerie des Geräts (oder Downloads bei Desktop/Web).
  static Future<MediaSaveResult> saveImage({
    Uint8List? imageBytes,
    String? filePath,
    String? remoteUrl,
    String? roomKey,
  }) async {
    try {
      Uint8List? bytes = imageBytes;

      // 1. Wenn ein lokaler Dateipfad gegeben ist (nur Native/Desktop)
      if (!kIsWeb && bytes == null && filePath != null && filePath.isNotEmpty) {
        final cleanPath = filePath.startsWith('file://') ? filePath.replaceFirst('file://', '') : filePath;
        final file = File(cleanPath);
        if (await file.exists()) {
          bytes = await file.readAsBytes();
        }
      }

      // 2. Wenn eine URL oder Data-URI gegeben ist
      if (bytes == null && remoteUrl != null && remoteUrl.isNotEmpty) {
        if (remoteUrl.startsWith('data:image/') || remoteUrl.startsWith('data:')) {
          final commaIdx = remoteUrl.indexOf(',');
          final b64 = commaIdx != -1 ? remoteUrl.substring(commaIdx + 1) : remoteUrl;
          bytes = base64Decode(b64.replaceAll(RegExp(r'\s+'), ''));
        } else if (remoteUrl.startsWith('http://') || remoteUrl.startsWith('https://')) {
          final resp = await http.get(Uri.parse(remoteUrl));
          if (resp.statusCode == 200) {
            if (roomKey != null && roomKey.isNotEmpty) {
              bytes = EncryptionHelper.decryptBytes(resp.bodyBytes, roomKey);
            } else {
              bytes = resp.bodyBytes;
            }
          }
        }
      }

      if (bytes == null || bytes.isEmpty) {
        return MediaSaveResult(
          success: false,
          message: tr('Bilddaten konnten nicht geladen werden.', 'Image data could not be loaded.'),
        );
      }

      // 3. Speichern je nach Plattform
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final detected = _detectImageFormat(bytes);
      final fileName = 'adlos_photo_$timestamp.${detected.$1}';

      if (kIsWeb) {
        final triggered = triggerWebDownload(bytes, fileName, detected.$2);
        return MediaSaveResult(
          success: triggered,
          message: triggered
              ? tr('Foto heruntergeladen (Downloads-Ordner): $fileName 📸', 'Photo downloaded (Downloads folder): $fileName 📸')
              : tr('Browser-Download konnte nicht gestartet werden.', 'Browser download could not be started.'),
          savedPath: fileName,
        );
      }

      // Mobil (iOS / Android) sowie macOS: Gal nutzen
      if (Platform.isIOS || Platform.isAndroid || Platform.isMacOS) {
        try {
          final hasAccess = await Gal.hasAccess(toAlbum: false);
          if (!hasAccess) {
            final granted = await Gal.requestAccess(toAlbum: false);
            if (!granted) {
              return MediaSaveResult(
                success: false,
                message: tr('Keine Berechtigung zum Speichern in der Fotogalerie.', 'No permission to save to photo gallery.'),
              );
            }
          }

          await Gal.putImageBytes(bytes, name: fileName);
          return MediaSaveResult(
            success: true,
            message: tr('Foto erfolgreich in deiner Galerie gespeichert! 📸', 'Photo saved to your gallery successfully! 📸'),
          );
        } catch (e) {
          debugPrint('Gal.putImageBytes Fehler: $e. Verwende Fallback...');
        }
      }

      // Fallback für Desktop (Windows, Linux) oder falls Gal fehlschlägt
      final downloadsDir = await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
      final targetFile = File('${downloadsDir.path}/$fileName');
      await targetFile.writeAsBytes(bytes);

      return MediaSaveResult(
        success: true,
        message: tr('Foto gespeichert in Downloads: ${targetFile.path}', 'Photo saved in Downloads: ${targetFile.path}'),
        savedPath: targetFile.path,
      );
    } catch (e) {
      debugPrint('MediaSaveService.saveImage Fehler: $e');
      return MediaSaveResult(
        success: false,
        message: tr('Fehler beim Speichern: $e', 'Error saving: $e'),
      );
    }
  }

  /// Speichert ein Video in der Galerie des Geräts (oder Downloads bei Desktop/Web).
  static Future<MediaSaveResult> saveVideo({
    String? localFilePath,
    String? remoteUrl,
    String? roomKey,
  }) async {
    try {
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final fileName = 'adlos_video_$timestamp.mp4';

      // Auf Web: direkt laden, entschlüsseln und echten Browser-Download auslösen (ohne dart:io / TempDir)
      if (kIsWeb) {
        if (remoteUrl == null || remoteUrl.isEmpty) {
          return MediaSaveResult(
            success: false,
            message: tr('Videodatei konnte nicht geladen werden.', 'Video file could not be loaded.'),
          );
        }
        final resp = await http.get(Uri.parse(remoteUrl));
        if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) {
          return MediaSaveResult(
            success: false,
            message: tr('Videodatei konnte nicht geladen werden.', 'Video file could not be loaded.'),
          );
        }
        final decrypted = (roomKey != null && roomKey.isNotEmpty)
            ? EncryptionHelper.decryptBytes(resp.bodyBytes, roomKey)
            : resp.bodyBytes;
        final triggered = triggerWebDownload(decrypted, fileName, 'video/mp4');
        return MediaSaveResult(
          success: triggered,
          message: triggered
              ? tr('Video heruntergeladen (Downloads-Ordner): $fileName 🎥', 'Video downloaded (Downloads folder): $fileName 🎥')
              : tr('Browser-Download konnte nicht gestartet werden.', 'Browser download could not be started.'),
          savedPath: fileName,
        );
      }

      File? videoFile;

      // 1. Lokale Datei prüfen
      if (localFilePath != null && localFilePath.isNotEmpty) {
        final cleanPath = localFilePath.startsWith('file://') ? localFilePath.replaceFirst('file://', '') : localFilePath;
        final f = File(cleanPath);
        if (await f.exists()) {
          videoFile = f;
        }
      }

      // 2. Falls remote URL: Prüfen ob bereits entschlüsselt im Temp-Verzeichnis
      if (videoFile == null && remoteUrl != null && remoteUrl.isNotEmpty) {
        final urlBytes = utf8.encode(remoteUrl);
        final urlHash = sha256.convert(urlBytes).toString();
        final tempDir = await getTemporaryDirectory();
        final cachedDecryptedFile = File('${tempDir.path}/decrypted_video_$urlHash.mp4');

        if (await cachedDecryptedFile.exists()) {
          videoFile = cachedDecryptedFile;
        } else if (remoteUrl.startsWith('http://') || remoteUrl.startsWith('https://')) {
          // Video herunterladen und entschlüsseln
          final resp = await http.get(Uri.parse(remoteUrl));
          if (resp.statusCode == 200) {
            final decrypted = (roomKey != null && roomKey.isNotEmpty)
                ? EncryptionHelper.decryptBytes(resp.bodyBytes, roomKey)
                : resp.bodyBytes;
            await cachedDecryptedFile.writeAsBytes(decrypted);
            videoFile = cachedDecryptedFile;
          }
        }
      }

      if (videoFile == null || !await videoFile.exists()) {
        return MediaSaveResult(
          success: false,
          message: tr('Videodatei konnte nicht geladen werden.', 'Video file could not be loaded.'),
        );
      }

      // Mobil (iOS / Android) sowie macOS: Gal nutzen
      if (Platform.isIOS || Platform.isAndroid || Platform.isMacOS) {
        try {
          final hasAccess = await Gal.hasAccess(toAlbum: false);
          if (!hasAccess) {
            final granted = await Gal.requestAccess(toAlbum: false);
            if (!granted) {
              return MediaSaveResult(
                success: false,
                message: tr('Keine Berechtigung zum Speichern in der Fotogalerie.', 'No permission to save to photo gallery.'),
              );
            }
          }

          await Gal.putVideo(videoFile.path);
          return MediaSaveResult(
            success: true,
            message: tr('Video erfolgreich in deiner Galerie gespeichert! 🎥', 'Video saved to your gallery successfully! 🎥'),
          );
        } catch (e) {
          debugPrint('Gal.putVideo Fehler: $e. Verwende Fallback...');
        }
      }

      // Fallback für Desktop (Windows, Linux)
      final downloadsDir = await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
      final targetFile = File('${downloadsDir.path}/$fileName');
      await videoFile.copy(targetFile.path);

      return MediaSaveResult(
        success: true,
        message: tr('Video gespeichert in Downloads: ${targetFile.path}', 'Video saved in Downloads: ${targetFile.path}'),
        savedPath: targetFile.path,
      );
    } catch (e) {
      debugPrint('MediaSaveService.saveVideo Fehler: $e');
      return MediaSaveResult(
        success: false,
        message: tr('Fehler beim Speichern: $e', 'Error saving: $e'),
      );
    }
  }

  static (String, String) _detectImageFormat(Uint8List bytes) {
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return ('png', 'image/png');
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return ('webp', 'image/webp');
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46) {
      return ('gif', 'image/gif');
    }
    return ('jpg', 'image/jpeg');
  }
}
