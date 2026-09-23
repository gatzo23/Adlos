import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import '../../../domain/models/contact.dart';
import '../../../data/repositories/contact_repository.dart';
import '../../../core/network/pocketbase_manager.dart';
import '../../../core/crypto/encryption_helper.dart';
import '../../../core/services/media_save_service.dart';
import '../../../core/utils/video_thumbnail_helper.dart';
import '../../../data/datasources/local/database_helper.dart';
import '../../widgets/encrypted_image.dart';
import '../../widgets/video_preview_widget.dart';

class FullScreenImageScreen extends StatelessWidget {
  final String? imageUrl;
  final File? imageFile;
  final Uint8List? imageBytes;
  const FullScreenImageScreen({super.key, this.imageUrl, this.imageFile, this.imageBytes});

  Future<void> _savePhoto(BuildContext context) async {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Foto wird in Galerie gespeichert...'), duration: Duration(seconds: 2)),
    );
    final res = await MediaSaveService.saveImage(
      imageBytes: imageBytes,
      filePath: imageFile?.path,
      remoteUrl: imageUrl,
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.message),
          backgroundColor: res.success ? const Color(0xFF10B981) : Colors.redAccent,
        ),
      );
    }
  }

  void _showPhotoOptions(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E293B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.save_alt_rounded, color: Color(0xFF00E5FF)),
              title: const Text('In Galerie speichern', style: TextStyle(fontWeight: FontWeight.bold)),
              subtitle: const Text('Auf diesem Gerät in Fotos oder Downloads sichern', style: TextStyle(color: Colors.white60, fontSize: 12)),
              onTap: () {
                Navigator.pop(ctx);
                _savePhoto(context);
              },
            ),
            ListTile(
              leading: const Icon(Icons.share_rounded, color: Colors.white),
              title: const Text('Foto weiterleiten / teilen'),
              onTap: () {
                Navigator.pop(ctx);
                _showSharePhotoModal(context, imageUrl: imageUrl, imageFile: imageFile, imageBytes: imageBytes);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        actions: [
          IconButton(
            icon: const Icon(Icons.download_rounded, color: Colors.white),
            tooltip: 'In Galerie speichern',
            onPressed: () => _savePhoto(context),
          ),
          IconButton(
            icon: const Icon(Icons.share, color: Colors.white),
            tooltip: 'Foto teilen',
            onPressed: () => _showSharePhotoModal(context, imageUrl: imageUrl, imageFile: imageFile, imageBytes: imageBytes),
          ),
        ],
      ),
      body: GestureDetector(
        onLongPress: () => _showPhotoOptions(context),
        child: Center(
          child: InteractiveViewer(
          panEnabled: true,
          boundaryMargin: const EdgeInsets.all(20),
          minScale: 0.5,
          maxScale: 4.0,
          child: imageBytes != null
              ? Image.memory(imageBytes!)
              : imageFile != null
                  ? Image.file(imageFile!)
                  : (imageUrl != null && (imageUrl!.startsWith('/') || imageUrl!.startsWith('file://')))
                      ? Image.file(File(imageUrl!.startsWith('file://') ? imageUrl!.replaceFirst('file://', '') : imageUrl!))
                      : (imageUrl != null && (imageUrl!.startsWith('data:image/') || imageUrl!.startsWith('data:')))
                          ? Image.memory(base64Decode(imageUrl!.substring(imageUrl!.indexOf(',') + 1)))
                          : Image.network(
                              imageUrl ?? '',
                              loadingBuilder: (context, child, loadingProgress) {
                                if (loadingProgress == null) return child;
                                return Center(
                                  child: CircularProgressIndicator(
                                    value: loadingProgress.expectedTotalBytes != null
                                        ? loadingProgress.cumulativeBytesLoaded / loadingProgress.expectedTotalBytes!
                                        : null,
                                  ),
                                );
                              },
                              errorBuilder: (context, error, stackTrace) => const Center(
                                child: Icon(Icons.broken_image, size: 64, color: Colors.white30),
                              ),
                            ),
          ),
        ),
      ),
    );
  }
}

// --- MEDIA GALLERY SCREEN ---
class MediaGalleryScreen extends StatefulWidget {
  final String roomId;
  final String roomName;
  final String serverUrl;
  final String? roomKey;

  const MediaGalleryScreen({
    super.key,
    required this.roomId,
    required this.roomName,
    required this.serverUrl,
    required this.roomKey,
  });

  @override
  State<MediaGalleryScreen> createState() => _MediaGalleryScreenState();
}

class _MediaGalleryScreenState extends State<MediaGalleryScreen> {
  List<RecordModel> _mediaMessages = [];
  bool _isLoading = true;
  String? _error;

  PocketBase get _pb => PocketBaseManager.getClient(widget.serverUrl);

  @override
  void initState() {
    super.initState();
    _loadMedia();
  }

  void _loadMedia() async {
    try {
      final localMedia = await ChatDatabaseHelper.instance.getMediaForRoom(widget.roomId);
      if (mounted) {
        setState(() {
          _mediaMessages = localMedia.map((m) => m.toRecordModel()).toList();
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint("Fehler beim Laden der Galerie aus SQLite: $e");
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _playEncryptedVideo(String url) async {
    try {
      String cleanPath = url.startsWith('file://') ? url.replaceFirst('file://', '') : url;
      if (cleanPath.startsWith('/') && File(cleanPath).existsSync()) {
        final result = await OpenFilex.open(cleanPath);
        if (result.type != ResultType.done) {
          try {
            await launchUrl(
              Uri.file(cleanPath),
              mode: LaunchMode.externalApplication,
            );
          } catch (_) {}
        }
        return;
      }

      if (widget.roomKey == null) {
        try {
          await launchUrl(
            Uri.file(url),
            mode: LaunchMode.externalApplication,
          );
        } catch (e) {
          debugPrint("Fehler beim Abspielen des Videos: $e");
        }
        return;
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Video wird geladen und entschlüsselt...'), duration: Duration(seconds: 2)),
        );
      }

      final urlBytes = utf8.encode(url);
      final urlHash = sha256.convert(urlBytes).toString();
      final tempDir = await getTemporaryDirectory();
      final localFile = File('${tempDir.path}/decrypted_video_$urlHash.mp4');

      if (!await localFile.exists()) {
        final response = await http.get(Uri.parse(url));
        if (response.statusCode == 200) {
          final decrypted = EncryptionHelper.decryptBytes(response.bodyBytes, widget.roomKey!);
          await localFile.writeAsBytes(decrypted);
          try {
            VideoThumbnailHelper.generateAndCacheThumbnail(localFile.path, customKey: url);
          } catch (_) {}
        } else {
          throw Exception('Download failed: ${response.statusCode}');
        }
      }

      final result = await OpenFilex.open(localFile.path);
      if (result.type != ResultType.done) {
        await launchUrl(
          Uri.file(localFile.path),
          mode: LaunchMode.externalApplication,
        );
      }
    } catch (e) {
      debugPrint("Fehler beim Entschlüsseln/Abspielen des Videos: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Fehler: $e')),
        );
      }
    }
  }

  void _showMediaItemOptions(BuildContext context, {required String fileUrl, required bool isVideo, String? localPath}) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E293B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.save_alt_rounded, color: Color(0xFF00E5FF)),
              title: const Text('In Galerie speichern', style: TextStyle(fontWeight: FontWeight.bold)),
              subtitle: const Text('Auf diesem Gerät in Fotos oder Downloads sichern', style: TextStyle(color: Colors.white60, fontSize: 12)),
              onTap: () async {
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(isVideo ? 'Video wird geladen & gespeichert...' : 'Foto wird gespeichert...'),
                    duration: const Duration(seconds: 2),
                  ),
                );
                final res = isVideo
                    ? await MediaSaveService.saveVideo(localFilePath: localPath, remoteUrl: fileUrl, roomKey: widget.roomKey)
                    : await MediaSaveService.saveImage(filePath: localPath, remoteUrl: fileUrl, roomKey: widget.roomKey);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(res.message),
                      backgroundColor: res.success ? const Color(0xFF10B981) : Colors.redAccent,
                    ),
                  );
                }
              },
            ),
            if (!isVideo)
              ListTile(
                leading: const Icon(Icons.share_rounded, color: Colors.white),
                title: const Text('Foto weiterleiten / teilen'),
                onTap: () {
                  Navigator.pop(ctx);
                  _showSharePhotoModal(context, imageUrl: fileUrl, roomKey: widget.roomKey);
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B131B),
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.roomName,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
            ),
            Text(
              'Geteilte Medien',
              style: TextStyle(fontSize: 12, color: const Color(0xFF00E5FF).withOpacity(0.8)),
            ),
          ],
        ),
        backgroundColor: const Color(0xFF12202C),
        elevation: 0,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Text(
                      'Fehler beim Laden: $_error',
                      style: const TextStyle(color: Colors.redAccent),
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : _mediaMessages.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.perm_media_outlined,
                            size: 64,
                            color: Colors.white24,
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'Keine geteilten Medien',
                            style: TextStyle(fontSize: 16, color: Colors.white54),
                          ),
                        ],
                      ),
                    )
                  : GridView.builder(
                      padding: const EdgeInsets.all(12),
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                        childAspectRatio: 1.0,
                      ),
                      itemCount: _mediaMessages.length,
                      itemBuilder: (context, index) {
                        final message = _mediaMessages[index];
                        final type = message.getStringValue('type');
                        final file = message.getStringValue('file');
                        
                        if (file.isEmpty) return const SizedBox.shrink();
                        
                        final fileUrl = _pb.files.getUrl(message, file).toString();
                        final localPath = message.getStringValue('file_local_path');

                        if (type == 'image') {
                          return ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              color: Colors.black26,
                              child: widget.roomKey != null
                                  ? EncryptedImage(
                                      fileUrl: fileUrl,
                                      roomKey: widget.roomKey!,
                                      fit: BoxFit.cover,
                                      onLongPress: () {
                                        _showMediaItemOptions(context, fileUrl: fileUrl, isVideo: false, localPath: localPath);
                                      },
                                    )
                                  : GestureDetector(
                                      onTap: () {
                                        Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (context) => FullScreenImageScreen(
                                              imageUrl: fileUrl,
                                            ),
                                          ),
                                        );
                                      },
                                      onLongPress: () {
                                        _showMediaItemOptions(context, fileUrl: fileUrl, isVideo: false, localPath: localPath);
                                      },
                                      child: Image.network(
                                        fileUrl,
                                        fit: BoxFit.cover,
                                        errorBuilder: (context, error, stackTrace) => const Center(
                                          child: Icon(Icons.broken_image, color: Colors.white30),
                                        ),
                                      ),
                                    ),
                            ),
                          );
                        } else if (type == 'video') {
                          return ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: VideoPreviewWidget(
                              fileUrl: fileUrl,
                              fileLocalPath: localPath,
                              roomKey: widget.roomKey,
                              onTap: () => _playEncryptedVideo(fileUrl),
                              onLongPress: () => _showMediaItemOptions(context, fileUrl: fileUrl, isVideo: true, localPath: localPath),
                            ),
                          );
                        }
                        
                        return const SizedBox.shrink();
                      },
                    ),
    );
  }
}

// --- PHOTO SHARING & FORWARDING HELPER ---
void _showSharePhotoModal(BuildContext context, {String? imageUrl, File? imageFile, Uint8List? imageBytes, String? roomKey}) async {
  final contacts = await getContacts();
  if (contacts.isEmpty) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Keine Kontakte zum Teilen vorhanden.')),
      );
    }
    return;
  }

  final prefs = await SharedPreferences.getInstance();
  final myContactId = prefs.getString('contact_id') ?? '';
  final myUsername = prefs.getString('username') ?? '';
  final myServerUrl = prefs.getString('server_url') ?? 'https://pb.adlos.de';

  final Set<String> selectedContactIds = {};

  if (!context.mounted) return;

  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF12202C),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (modalContext) {
      return StatefulBuilder(
        builder: (context, setModalState) {
          return Padding(
            padding: const EdgeInsets.all(20.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Foto teilen mit...',
                      style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white70),
                      onPressed: () => Navigator.pop(modalContext),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height * 0.4,
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: contacts.length,
                    itemBuilder: (context, index) {
                      final contact = contacts[index];
                      final isSelected = selectedContactIds.contains(contact.id);
                      return CheckboxListTile(
                        activeColor: const Color(0xFF00E5FF),
                        checkColor: Colors.black,
                        title: Text(contact.name, style: const TextStyle(color: Colors.white)),
                        value: isSelected,
                        onChanged: (val) {
                          setModalState(() {
                            if (val == true) {
                              selectedContactIds.add(contact.id);
                            } else {
                              selectedContactIds.remove(contact.id);
                            }
                          });
                        },
                      );
                    },
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.send),
                    label: Text(
                      selectedContactIds.isEmpty
                          ? 'Wähle einen Kontakt'
                          : 'Teilen (${selectedContactIds.length})',
                    ),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      backgroundColor: const Color(0xFF00B4D8),
                    ),
                    onPressed: selectedContactIds.isEmpty
                        ? null
                        : () async {
                            Navigator.pop(modalContext);
                            _processSharePhoto(
                              context,
                              selectedContactIds: selectedContactIds,
                              contacts: contacts,
                              myContactId: myContactId,
                              myUsername: myUsername,
                              myServerUrl: myServerUrl,
                              imageUrl: imageUrl,
                              imageFile: imageFile,
                              roomKey: roomKey,
                            );
                          },
                  ),
                ),
              ],
            ),
          );
        },
      );
    },
  );
}

Future<void> _processSharePhoto(
  BuildContext context, {
  required Set<String> selectedContactIds,
  required List<Contact> contacts,
  required String myContactId,
  required String myUsername,
  required String myServerUrl,
  String? imageUrl,
  File? imageFile,
  String? roomKey,
}) async {
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Foto wird geteilt...')),
    );
  }

  try {
    Uint8List? rawBytes;
    if (imageFile != null && await imageFile.exists()) {
      rawBytes = await imageFile.readAsBytes();
    } else if (imageUrl != null && imageUrl.isNotEmpty) {
      final resp = await http.get(Uri.parse(imageUrl));
      if (resp.statusCode == 200) {
        if (roomKey != null && roomKey.isNotEmpty) {
          rawBytes = EncryptionHelper.decryptBytes(resp.bodyBytes, roomKey);
        } else {
          rawBytes = resp.bodyBytes;
        }
      }
    }

    if (rawBytes == null || rawBytes.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Fehler beim Laden des Fotos.')),
        );
      }
      return;
    }

    int successCount = 0;
    final tempDir = await getTemporaryDirectory();

    for (final contactId in selectedContactIds) {
      final contact = contacts.firstWhere((c) => c.id == contactId, orElse: () => Contact(id: '', name: '', serverUrl: ''));
      if (contact.id.isEmpty) continue;

      final targetRoomId = (contact.id == 'homeassistant_bot' || contact.isGroup) ? contact.id : EncryptionHelper.deriveRoomId(myContactId, contact.id);
      final targetRoomKey = await EncryptionHelper.getRoomKey(targetRoomId);

      File? tempFile;
      http.MultipartFile multipartFile;

      if (targetRoomKey.isNotEmpty) {
        final encryptedBytes = EncryptionHelper.encryptBytes(rawBytes, targetRoomKey);
        tempFile = File('${tempDir.path}/share_enc_${DateTime.now().millisecondsSinceEpoch}.jpg');
        await tempFile.writeAsBytes(encryptedBytes);
        multipartFile = await http.MultipartFile.fromPath('file', tempFile.path);
      } else {
        tempFile = File('${tempDir.path}/share_raw_${DateTime.now().millisecondsSinceEpoch}.jpg');
        await tempFile.writeAsBytes(rawBytes);
        multipartFile = await http.MultipartFile.fromPath('file', tempFile.path);
      }

      try {
        final targetServer = contact.serverUrl.isNotEmpty ? contact.serverUrl : myServerUrl;
        final targetPb = PocketBaseManager.getClient(targetServer);
        final newRecord = await targetPb.collection('messages').create(
          body: {
            'room': targetRoomId,
            'type': 'image',
            'sender': myUsername,
          },
          files: [multipartFile],
        );
        try {
          await targetPb.collection('messages').update(newRecord.id, body: {'updated': DateTime.now().toIso8601String()});
        } catch (_) {}
        successCount++;
      } catch (err) {
        debugPrint("Fehler beim Teilen an ${contact.name}: $err");
      } finally {
        try { await tempFile.delete(); } catch (_) {}
      }
    }

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Foto erfolgreich an $successCount Kontakt(e) geteilt!')),
      );
    }
  } catch (e) {
    debugPrint("Fehler beim Teilen des Fotos: $e");
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Fehler beim Teilen: $e')),
      );
    }
  }
}

// --- ENCRYPTED IMAGE WIDGET ---

void showSharePhotoModal(BuildContext context, {String? imageUrl, File? imageFile, Uint8List? imageBytes, String? roomKey}) =>
    _showSharePhotoModal(context, imageUrl: imageUrl, imageFile: imageFile, imageBytes: imageBytes, roomKey: roomKey);
