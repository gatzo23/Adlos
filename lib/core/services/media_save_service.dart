import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:gal/gal.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:crypto/crypto.dart';
import '../crypto/encryption_helper.dart';
import '../l10n/app_localizations.dart';
import '../utils/web_file_saver/web_file_saver.dart';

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

      // 1. Wenn ein lokaler Dateipfad oder eine Data-URI gegeben ist
      if (bytes == null && filePath != null && filePath.isNotEmpty) {
        if (filePath.startsWith('data:')) {
          final commaIdx = filePath.indexOf(',');
          final b64 = commaIdx != -1 ? filePath.substring(commaIdx + 1) : filePath;
          bytes = base64Decode(b64.replaceAll(RegExp(r'\s+'), ''));
        } else if (!kIsWeb) {
          final cleanPath = filePath.startsWith('file://') ? filePath.replaceFirst('file://', '') : filePath;
          final file = File(cleanPath);
          if (await file.exists()) {
            bytes = await file.readAsBytes();
          }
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
      final isPng = bytes.length >= 4 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47;
      final isGif = bytes.length >= 3 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46;
      final isWebp = bytes.length >= 4 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46;
      final ext = isPng ? 'png' : (isGif ? 'gif' : (isWebp ? 'webp' : 'jpg'));
      final mimeType = isPng ? 'image/png' : (isGif ? 'image/gif' : (isWebp ? 'image/webp' : 'image/jpeg'));
      final fileName = 'adlos_photo_$timestamp.$ext';

      if (kIsWeb) {
        final outcome = await saveBytesInBrowser(
          bytes: bytes,
          suggestedName: fileName,
          mimeType: mimeType,
          description: tr('Bilddatei', 'Image file'),
          extensions: ['.$ext'],
        );
        switch (outcome) {
          case WebSaveOutcome.savedWithPicker:
            return MediaSaveResult(
              success: true,
              message: tr('Foto am gewählten Speicherort gespeichert! 📸', 'Photo saved to selected location! 📸'),
            );
          case WebSaveOutcome.downloadedFallback:
            return MediaSaveResult(
              success: true,
              message: tr('Foto wird im Browser heruntergeladen.', 'Photo is downloading in your browser.'),
            );
          case WebSaveOutcome.cancelled:
            return MediaSaveResult(
              success: false,
              message: tr('Speichern abgebrochen.', 'Save cancelled.'),
            );
          case WebSaveOutcome.unsupported:
            return MediaSaveResult(
              success: false,
              message: tr('Speichern wird von diesem Browser nicht unterstützt.', 'Saving is not supported by this browser.'),
            );
        }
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

      if (kIsWeb) {
        Uint8List? videoBytes;
        final candidate = (localFilePath != null && localFilePath.isNotEmpty)
            ? localFilePath
            : (remoteUrl ?? '');
        if (candidate.startsWith('data:')) {
          final commaIdx = candidate.indexOf(',');
          final b64 = commaIdx != -1 ? candidate.substring(commaIdx + 1) : candidate;
          videoBytes = base64Decode(b64.replaceAll(RegExp(r'\s+'), ''));
        } else if (candidate.startsWith('http://') || candidate.startsWith('https://')) {
          final resp = await http.get(Uri.parse(candidate));
          if (resp.statusCode == 200) {
            videoBytes = (roomKey != null && roomKey.isNotEmpty)
                ? EncryptionHelper.decryptBytes(resp.bodyBytes, roomKey)
                : resp.bodyBytes;
          }
        }
        if (videoBytes == null || videoBytes.isEmpty) {
          return MediaSaveResult(
            success: false,
            message: tr('Videodatei konnte nicht geladen werden.', 'Video file could not be loaded.'),
          );
        }
        final outcome = await saveBytesInBrowser(
          bytes: videoBytes,
          suggestedName: fileName,
          mimeType: 'video/mp4',
          description: tr('Videodatei', 'Video file'),
          extensions: ['.mp4', '.mov'],
        );
        switch (outcome) {
          case WebSaveOutcome.savedWithPicker:
            return MediaSaveResult(
              success: true,
              message: tr('Video am gewählten Speicherort gespeichert! 🎥', 'Video saved to selected location! 🎥'),
            );
          case WebSaveOutcome.downloadedFallback:
            return MediaSaveResult(
              success: true,
              message: tr('Video wird im Browser heruntergeladen.', 'Video is downloading in your browser.'),
            );
          case WebSaveOutcome.cancelled:
            return MediaSaveResult(
              success: false,
              message: tr('Speichern abgebrochen.', 'Save cancelled.'),
            );
          case WebSaveOutcome.unsupported:
            return MediaSaveResult(
              success: false,
              message: tr('Speichern wird von diesem Browser nicht unterstützt.', 'Saving is not supported by this browser.'),
            );
        }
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
}
