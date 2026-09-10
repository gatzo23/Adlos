import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import '../../core/crypto/encryption_helper.dart';
import '../../core/session/user_session.dart';
import '../screens/media/media_gallery_screen.dart';

class EncryptedImage extends StatefulWidget {
  final String fileUrl;
  final String roomKey;
  final double? height;
  final BoxFit fit;
  final VoidCallback? onLongPress;

  const EncryptedImage({
    super.key,
    required this.fileUrl,
    required this.roomKey,
    this.height,
    this.fit = BoxFit.cover,
    this.onLongPress,
  });

  @override
  State<EncryptedImage> createState() => _EncryptedImageState();
}

class _EncryptedImageState extends State<EncryptedImage> {
  Uint8List? _decryptedBytes;
  File? _decryptedFile;
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadAndDecrypt();
  }

  @override
  void didUpdateWidget(EncryptedImage oldWidget) {
     super.didUpdateWidget(oldWidget);
     if (oldWidget.fileUrl != widget.fileUrl || oldWidget.roomKey != widget.roomKey) {
       _loadAndDecrypt();
     }
  }

  Future<void> _loadAndDecrypt() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      if (widget.fileUrl.isEmpty) {
        if (mounted) setState(() { _isLoading = false; });
        return;
      }

      // 1. Local file path check
      String cleanPath = widget.fileUrl.startsWith('file://') ? widget.fileUrl.replaceFirst('file://', '') : widget.fileUrl;
      if (cleanPath.startsWith('/') && !kIsWeb && File(cleanPath).existsSync()) {
        final localFile = File(cleanPath);
        final bytes = await localFile.readAsBytes();
        final isPlainImage = (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) || // JPEG
                             (bytes.length >= 4 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) || // PNG
                             (bytes.length >= 3 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) || // GIF
                             (bytes.length >= 4 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46); // WEBP
        Uint8List decryptedBytes;
        if (isPlainImage) {
          decryptedBytes = bytes;
        } else {
          final prefs = await SharedPreferences.getInstance();
          final savedMyId = (prefs.getString('my_contact_id') ?? myContactId).trim();
          decryptedBytes = EncryptionHelper.decryptBytes(
            bytes,
            widget.roomKey,
            roomId: 'homeassistant_bot',
            contactId: savedMyId,
          );
          final bool isDecoded = (decryptedBytes.length >= 3 && decryptedBytes[0] == 0xFF && decryptedBytes[1] == 0xD8 && decryptedBytes[2] == 0xFF) ||
                                 (decryptedBytes.length >= 4 && decryptedBytes[0] == 0x89 && decryptedBytes[1] == 0x50 && decryptedBytes[2] == 0x4E && decryptedBytes[3] == 0x47) ||
                                 (decryptedBytes.length >= 3 && decryptedBytes[0] == 0x47 && decryptedBytes[1] == 0x49 && decryptedBytes[2] == 0x46) ||
                                 (decryptedBytes.length >= 4 && decryptedBytes[0] == 0x52 && decryptedBytes[1] == 0x49 && decryptedBytes[2] == 0x46 && decryptedBytes[3] == 0x46);
          if (isDecoded) {
            try { await localFile.writeAsBytes(decryptedBytes); } catch (_) {}
          } else {
            // Fallback: try all room keys stored in SharedPreferences
            final allKeys = prefs.getKeys().where((k) => k.startsWith('room_key_'));
            for (final k in allKeys) {
              final candKey = prefs.getString(k)?.trim();
              if (candKey != null && candKey.isNotEmpty) {
                final tryBytes = EncryptionHelper.decryptBytes(bytes, candKey);
                final bool tryDecoded = (tryBytes.length >= 3 && tryBytes[0] == 0xFF && tryBytes[1] == 0xD8 && tryBytes[2] == 0xFF) ||
                                        (tryBytes.length >= 4 && tryBytes[0] == 0x89 && tryBytes[1] == 0x50 && tryBytes[2] == 0x4E && tryBytes[3] == 0x47) ||
                                        (tryBytes.length >= 3 && tryBytes[0] == 0x47 && tryBytes[1] == 0x49 && tryBytes[2] == 0x46) ||
                                        (tryBytes.length >= 4 && tryBytes[0] == 0x52 && tryBytes[1] == 0x49 && tryBytes[2] == 0x46 && tryBytes[3] == 0x46);
                if (tryDecoded) {
                  decryptedBytes = tryBytes;
                  try { await localFile.writeAsBytes(decryptedBytes); } catch (_) {}
                  break;
                }
              }
            }
          }
        }
        if (mounted) {
          setState(() {
            _decryptedFile = localFile;
            _decryptedBytes = decryptedBytes;
            _isLoading = false;
          });
        }
        return;
      }

      // If it's a foreign device file path that doesn't exist locally and isn't a HA endpoint
      if (cleanPath.startsWith('/') &&
          !cleanPath.startsWith('/api/') &&
          !cleanPath.startsWith('/local/') &&
          !cleanPath.startsWith('/media/') &&
          !cleanPath.startsWith('/auth/')) {
        if (mounted) {
          setState(() {
            _error = 'Datei auf diesem Gerät nicht lokal gefunden.';
            _isLoading = false;
          });
        }
        return;
      }

      // 2. Base64 data URI or raw base64 check
      if (widget.fileUrl.startsWith('data:image/') || widget.fileUrl.startsWith('data:')) {
        final commaIdx = widget.fileUrl.indexOf(',');
        final b64Str = commaIdx != -1 ? widget.fileUrl.substring(commaIdx + 1) : widget.fileUrl;
        final cleanB64 = b64Str.replaceAll(RegExp(r'\s+'), '');
        final decryptedBytes = base64Decode(cleanB64);
        if (mounted) {
          setState(() {
            _decryptedBytes = decryptedBytes;
            _isLoading = false;
          });
        }
        return;
      } else if (!widget.fileUrl.startsWith('http://') &&
                 !widget.fileUrl.startsWith('https://') &&
                 !widget.fileUrl.startsWith('/') &&
                 !widget.fileUrl.toLowerCase().startsWith('camera.') &&
                 widget.fileUrl.length > 50 &&
                 !widget.fileUrl.contains(' ')) {
        try {
          final cleanB64 = widget.fileUrl.replaceAll(RegExp(r'\s+'), '');
          final decryptedBytes = base64Decode(cleanB64);
          if (mounted) {
            setState(() {
              _decryptedBytes = decryptedBytes;
              _isLoading = false;
            });
          }
          return;
        } catch (_) {}
      }

      // 3. Resolve Home Assistant / relative URLs
      final prefs = await SharedPreferences.getInstance();
      final haUrl = (prefs.getString('ha_url') ?? '').trim();
      final haToken = (prefs.getString('ha_token') ?? '').trim();
      final cleanHaUrl = haUrl.endsWith('/') ? haUrl.substring(0, haUrl.length - 1) : haUrl;

      String effectiveUrl = widget.fileUrl;
      if (effectiveUrl.toLowerCase().startsWith('camera.')) {
        effectiveUrl = '$cleanHaUrl/api/camera_proxy/$effectiveUrl';
      } else if (effectiveUrl.startsWith('/')) {
        effectiveUrl = '$cleanHaUrl$effectiveUrl';
      } else if (!effectiveUrl.startsWith('http://') && !effectiveUrl.startsWith('https://')) {
        if (cleanHaUrl.isNotEmpty && (effectiveUrl.startsWith('api/') || effectiveUrl.startsWith('local/'))) {
          effectiveUrl = '$cleanHaUrl/$effectiveUrl';
        }
      }

      if (!kIsWeb) {
        final urlBytes = utf8.encode(effectiveUrl);
        final urlHash = sha256.convert(urlBytes).toString();
        final tempDir = await getTemporaryDirectory();
        final localFile = File('${tempDir.path}/decrypted_$urlHash.jpg');

        if (await localFile.exists()) {
          final bytes = await localFile.readAsBytes();
          if (mounted) {
            setState(() {
              _decryptedFile = localFile;
              _decryptedBytes = bytes;
              _isLoading = false;
            });
          }
          return;
        }
      }

      final headers = <String, String>{};
      if (haToken.isNotEmpty && (effectiveUrl.contains('/api/') || (cleanHaUrl.isNotEmpty && effectiveUrl.startsWith(cleanHaUrl)))) {
        headers['Authorization'] = 'Bearer $haToken';
      }

      var response = await http.get(Uri.parse(effectiveUrl), headers: headers);
      if (response.statusCode == 401 && haToken.isNotEmpty && !headers.containsKey('Authorization')) {
        headers['Authorization'] = 'Bearer $haToken';
        response = await http.get(Uri.parse(effectiveUrl), headers: headers);
      }

      if (response.statusCode != 200) {
        throw Exception('Download failed: ${response.statusCode}');
      }

      Uint8List decryptedBytes;
      final bytes = response.bodyBytes;
      final isPlainImage = (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) || // JPEG
                           (bytes.length >= 4 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) || // PNG
                           (bytes.length >= 3 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) || // GIF
                           (bytes.length >= 4 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46); // WEBP

      if (isPlainImage) {
        decryptedBytes = bytes;
      } else {
        final prefs = await SharedPreferences.getInstance();
        final savedMyId = (prefs.getString('my_contact_id') ?? myContactId).trim();
        decryptedBytes = EncryptionHelper.decryptBytes(
          bytes,
          widget.roomKey,
          roomId: 'homeassistant_bot',
          contactId: savedMyId,
        );
      }

      if (!kIsWeb) {
        try {
          final urlBytes = utf8.encode(effectiveUrl);
          final urlHash = sha256.convert(urlBytes).toString();
          final tempDir = await getTemporaryDirectory();
          final localFile = File('${tempDir.path}/decrypted_$urlHash.jpg');
          await localFile.writeAsBytes(decryptedBytes);
          _decryptedFile = localFile;
        } catch (_) {}
      }

      if (mounted) {
        setState(() {
          _decryptedBytes = decryptedBytes;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return SizedBox(
        height: widget.height ?? 200,
        width: 200,
        child: const Center(child: CircularProgressIndicator()),
      );
    }

    if (_error != null) {
      return Container(
        height: widget.height ?? 200,
        width: 200,
        color: Colors.black26,
        child: const Center(
          child: Icon(Icons.broken_image, color: Colors.white30, size: 40),
        ),
      );
    }

    if (_decryptedBytes != null || _decryptedFile != null) {
      return GestureDetector(
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => FullScreenImageScreen(
                imageFile: _decryptedFile,
                imageBytes: _decryptedBytes,
              ),
            ),
          );
        },
        onLongPress: widget.onLongPress ?? () {
          showSharePhotoModal(context, imageFile: _decryptedFile, imageBytes: _decryptedBytes, imageUrl: widget.fileUrl, roomKey: widget.roomKey);
        },
        child: _decryptedBytes != null
            ? Image.memory(
                _decryptedBytes!,
                height: widget.height,
                fit: widget.fit,
                errorBuilder: (context, error, stackTrace) => Container(
                  height: widget.height ?? 140,
                  width: double.infinity,
                  color: Colors.black26,
                  child: const Center(
                    child: Icon(Icons.broken_image, color: Colors.white30, size: 36),
                  ),
                ),
              )
            : Image.file(
                _decryptedFile!,
                height: widget.height,
                fit: widget.fit,
                errorBuilder: (context, error, stackTrace) => Container(
                  height: widget.height ?? 140,
                  width: double.infinity,
                  color: Colors.black26,
                  child: const Center(
                    child: Icon(Icons.broken_image, color: Colors.white30, size: 36),
                  ),
                ),
              ),
      );
    }

    return const SizedBox.shrink();
  }
}

