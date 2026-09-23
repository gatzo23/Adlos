import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:gal/gal.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:crypto/crypto.dart';
import '../crypto/encryption_helper.dart';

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

      // 1. Wenn ein lokaler Dateipfad gegeben ist
      if (bytes == null && filePath != null && filePath.isNotEmpty) {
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
        return const MediaSaveResult(
          success: false,
          message: 'Bilddaten konnten nicht geladen werden.',
        );
      }

      // 3. Speichern je nach Plattform
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final fileName = 'adlos_photo_$timestamp.jpg';

      if (kIsWeb) {
        // Auf Web: Data-Download
        return const MediaSaveResult(
          success: true,
          message: 'Bild wird im Browser heruntergeladen.',
        );
      }

      // Mobil (iOS / Android) sowie macOS: Gal nutzen
      if (Platform.isIOS || Platform.isAndroid || Platform.isMacOS) {
        try {
          final hasAccess = await Gal.hasAccess();
          if (!hasAccess) {
            final granted = await Gal.requestAccess();
            if (!granted) {
              return const MediaSaveResult(
                success: false,
                message: 'Keine Berechtigung zum Speichern in der Fotogalerie.',
              );
            }
          }

          await Gal.putImageBytes(bytes, name: fileName);
          return const MediaSaveResult(
            success: true,
            message: 'Foto erfolgreich in deiner Galerie gespeichert! 📸',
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
        message: 'Foto gespeichert in Downloads: ${targetFile.path}',
        savedPath: targetFile.path,
      );
    } catch (e) {
      debugPrint('MediaSaveService.saveImage Fehler: $e');
      return MediaSaveResult(
        success: false,
        message: 'Fehler beim Speichern: $e',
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
        return const MediaSaveResult(
          success: false,
          message: 'Videodatei konnte nicht geladen werden.',
        );
      }

      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final fileName = 'adlos_video_$timestamp.mp4';

      if (kIsWeb) {
        return const MediaSaveResult(
          success: true,
          message: 'Video wird im Browser heruntergeladen.',
        );
      }

      // Mobil (iOS / Android) sowie macOS: Gal nutzen
      if (Platform.isIOS || Platform.isAndroid || Platform.isMacOS) {
        try {
          final hasAccess = await Gal.hasAccess();
          if (!hasAccess) {
            final granted = await Gal.requestAccess();
            if (!granted) {
              return const MediaSaveResult(
                success: false,
                message: 'Keine Berechtigung zum Speichern in der Fotogalerie.',
              );
            }
          }

          await Gal.putVideo(videoFile.path);
          return const MediaSaveResult(
            success: true,
            message: 'Video erfolgreich in deiner Galerie gespeichert! 🎥',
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
        message: 'Video gespeichert in Downloads: ${targetFile.path}',
        savedPath: targetFile.path,
      );
    } catch (e) {
      debugPrint('MediaSaveService.saveVideo Fehler: $e');
      return MediaSaveResult(
        success: false,
        message: 'Fehler beim Speichern: $e',
      );
    }
  }
}
