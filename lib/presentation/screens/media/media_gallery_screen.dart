import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:image/image.dart' as img;
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import '../../../domain/models/contact.dart';
import '../../../data/repositories/contact_repository.dart';
import '../../../data/services/sync_service.dart';
import '../../../core/network/pocketbase_manager.dart';
import '../../../core/crypto/encryption_helper.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/events/app_events.dart';
import '../../../core/session/user_session.dart';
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
      SnackBar(
        content: Text(kIsWeb
            ? tr('Foto wird heruntergeladen...', 'Downloading photo...')
            : tr('Foto wird in Galerie gespeichert...', 'Saving photo to gallery...')),
        duration: const Duration(seconds: 2),
      ),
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
              title: Text(
                  kIsWeb ? tr('Herunterladen', 'Download') : tr('In Galerie speichern', 'Save to gallery'),
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text(
                tr('Auf diesem Gerät in Fotos oder Downloads sichern', 'Save to Photos or Downloads on this device'),
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
              onTap: () {
                Navigator.pop(ctx);
                _savePhoto(context);
              },
            ),
            ListTile(
              leading: const Icon(Icons.share_rounded, color: Colors.white),
              title: Text(tr('Foto weiterleiten / teilen', 'Forward / share photo')),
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
            tooltip: kIsWeb ? tr('Herunterladen', 'Download') : tr('In Galerie speichern', 'Save to gallery'),
            onPressed: () => _savePhoto(context),
          ),
          IconButton(
            icon: const Icon(Icons.share, color: Colors.white),
            tooltip: tr('Foto teilen', 'Share photo'),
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
          SnackBar(
            content: Text(tr('Video wird geladen und entschlüsselt...', 'Loading and decrypting video...')),
            duration: const Duration(seconds: 2),
          ),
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
              title: Text(
                  kIsWeb ? tr('Herunterladen', 'Download') : tr('In Galerie speichern', 'Save to gallery'),
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text(
                tr('Auf diesem Gerät in Fotos oder Downloads sichern', 'Save to Photos or Downloads on this device'),
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
              onTap: () async {
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(isVideo
                        ? tr('Video wird geladen & gespeichert...', 'Loading & saving video...')
                        : tr('Foto wird gespeichert...', 'Saving photo...')),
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
                title: Text(tr('Foto weiterleiten / teilen', 'Forward / share photo')),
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
              tr('Geteilte Medien', 'Shared media'),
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
                      '${tr('Fehler beim Laden:', 'Error loading:')} $_error',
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
                          Text(
                            tr('Keine geteilten Medien', 'No shared media'),
                            style: const TextStyle(fontSize: 16, color: Colors.white54),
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
void _showSharePhotoModal(
  BuildContext context, {
  String? imageUrl,
  File? imageFile,
  List<File>? sharedFiles,
  Uint8List? imageBytes,
  String? roomKey,
  String? initialText,
  bool isVideo = false,
}) async {
  final contacts = await getContacts();
  if (contacts.isEmpty) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Keine Kontakte zum Teilen vorhanden.', 'No contacts available for sharing.'))),
      );
    }
    return;
  }

  final prefs = await SharedPreferences.getInstance();
  final effectiveMyContactId = (prefs.getString('my_contact_id') ?? prefs.getString('contact_id') ?? myContactId).trim();
  final effectiveMyUsername = (prefs.getString('username') ?? myUsername).trim();
  final effectiveServerUrl = prefs.getString('server_url') ?? serverUrl;

  final List<File> filesToShare = <File>[
    if (sharedFiles != null) ...sharedFiles,
    if (sharedFiles == null && imageFile != null) imageFile,
  ];

  final Set<String> selectedContactIds = {};
  final TextEditingController captionController = TextEditingController(text: initialText ?? '');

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
          final bottomInset = MediaQuery.of(context).viewInsets.bottom;
          return Padding(
            padding: EdgeInsets.only(
              left: 20.0,
              right: 20.0,
              top: 20.0,
              bottom: 20.0 + bottomInset,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.share_rounded, color: Color(0xFF00E5FF), size: 22),
                        const SizedBox(width: 10),
                        Text(
                          filesToShare.length > 1
                              ? tr('${filesToShare.length} Medien teilen mit...', 'Share ${filesToShare.length} media items with...')
                              : (isVideo
                                  ? tr('Video teilen mit...', 'Share video with...')
                                  : tr('Foto teilen mit...', 'Share photo with...')),
                          style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white70),
                      onPressed: () => Navigator.pop(modalContext),
                    ),
                  ],
                ),
                if (filesToShare.isNotEmpty || imageBytes != null) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 92,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: filesToShare.isNotEmpty ? filesToShare.length : 1,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (context, idx) {
                        if (filesToShare.isNotEmpty) {
                          final f = filesToShare[idx];
                          final lower = f.path.toLowerCase();
                          final fileIsVideo = isVideo ||
                              lower.endsWith('.mp4') ||
                              lower.endsWith('.mov') ||
                              lower.endsWith('.mkv') ||
                              lower.endsWith('.webm');
                          return ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              width: 92,
                              height: 92,
                              color: const Color(0xFF0F1B24),
                              child: fileIsVideo
                                  ? const Center(
                                      child: Icon(Icons.videocam_rounded, color: Color(0xFF00E5FF), size: 36),
                                    )
                                  : Image.file(
                                      f,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, __, ___) => const Center(
                                        child: Icon(Icons.image_outlined, color: Colors.white54),
                                      ),
                                    ),
                            ),
                          );
                        }
                        return ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            width: 92,
                            height: 92,
                            color: const Color(0xFF0F1B24),
                            child: Image.memory(
                              imageBytes!,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const Center(
                                child: Icon(Icons.image_outlined, color: Colors.white54),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: captionController,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  decoration: InputDecoration(
                    hintText: tr('Nachricht hinzufügen (optional)...', 'Add a caption (optional)...'),
                    hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    prefixIcon: const Icon(Icons.chat_bubble_outline_rounded, size: 18, color: Color(0xFF00E5FF)),
                    filled: true,
                    fillColor: const Color(0xFF0F1B24),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: const Color(0xFF00B4D8).withValues(alpha: 0.2)),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height * 0.35,
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: contacts.length,
                    itemBuilder: (context, index) {
                      final contact = contacts[index];
                      final isSelected = selectedContactIds.contains(contact.id);
                      final avatarProvider = getAvatarProvider(contact);
                      return CheckboxListTile(
                        activeColor: const Color(0xFF00E5FF),
                        checkColor: Colors.black,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                        secondary: CircleAvatar(
                          radius: 18,
                          backgroundColor: contact.isGroup
                              ? const Color(0xFF10B981).withValues(alpha: 0.2)
                              : (contact.isSelf
                                  ? const Color(0xFF00E5FF).withValues(alpha: 0.2)
                                  : const Color(0xFF38BDF8).withValues(alpha: 0.15)),
                          backgroundImage: avatarProvider,
                          child: avatarProvider != null
                              ? null
                              : Icon(
                                  contact.isGroup
                                      ? Icons.group
                                      : (contact.isSelf ? Icons.bookmark_rounded : Icons.person),
                                  size: 18,
                                  color: contact.isGroup
                                      ? const Color(0xFF34D399)
                                      : (contact.isSelf ? const Color(0xFF00E5FF) : const Color(0xFF38BDF8)),
                                ),
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                contact.name,
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w500),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (contact.isGroup)
                              Container(
                                margin: const EdgeInsets.only(left: 6),
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF10B981).withValues(alpha: 0.2),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  tr('Gruppe', 'Group'),
                                  style: const TextStyle(fontSize: 10, color: Color(0xFF34D399), fontWeight: FontWeight.bold),
                                ),
                              ),
                          ],
                        ),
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
                    icon: const Icon(Icons.send_rounded),
                    label: Text(
                      selectedContactIds.isEmpty
                          ? tr('Wähle einen Chat aus', 'Select a chat')
                          : tr('Senden (${selectedContactIds.length})', 'Send (${selectedContactIds.length})'),
                    ),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      backgroundColor: const Color(0xFF00B4D8),
                    ),
                    onPressed: selectedContactIds.isEmpty
                        ? null
                        : () async {
                            final caption = captionController.text.trim();
                            Navigator.pop(modalContext);
                            await _processSharePhoto(
                              context,
                              selectedContactIds: selectedContactIds,
                              contacts: contacts,
                              myContactId: effectiveMyContactId,
                              myUsername: effectiveMyUsername.isNotEmpty ? effectiveMyUsername : 'Du',
                              myServerUrl: effectiveServerUrl,
                              imageUrl: imageUrl,
                              imageFile: imageFile,
                              sharedFiles: filesToShare.isNotEmpty ? filesToShare : null,
                              imageBytes: imageBytes,
                              roomKey: roomKey,
                              captionText: caption,
                              isVideo: isVideo,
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

class _PreparedShareItem {
  final Uint8List bytes;
  final bool isVideo;
  final String ext;

  const _PreparedShareItem({
    required this.bytes,
    required this.isVideo,
    required this.ext,
  });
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
  List<File>? sharedFiles,
  Uint8List? imageBytes,
  String? roomKey,
  String? captionText,
  bool isVideo = false,
}) async {
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('Wird in ausgewählte Chats gesendet...', 'Sending to selected chats...'))),
    );
  }

  try {
    const int maxUploadBytes = 90 * 1024 * 1024; // 90 MB (Cloudflare-sicher < 100 MB)
    final List<_PreparedShareItem> preparedItems = [];
    bool skippedOversized = false;

    Future<Uint8List> optimizeImageBytes(Uint8List input) async {
      if (input.length <= 4 * 1024 * 1024) return input;
      try {
        final decoded = img.decodeImage(input);
        if (decoded != null) {
          img.Image resized = decoded;
          if (decoded.width > 2048 || decoded.height > 2048) {
            resized = img.copyResize(
              decoded,
              width: decoded.width > decoded.height ? 2048 : null,
              height: decoded.height >= decoded.width ? 2048 : null,
            );
          }
          return Uint8List.fromList(img.encodeJpg(resized, quality: 80));
        }
      } catch (e) {
        debugPrint("Fehler beim Komprimieren des geteilten Fotos: $e");
      }
      return input;
    }

    if (sharedFiles != null && sharedFiles.isNotEmpty) {
      for (final file in sharedFiles) {
        if (await file.exists()) {
          final lower = file.path.toLowerCase();
          final itemIsVideo = isVideo ||
              lower.endsWith('.mp4') ||
              lower.endsWith('.mov') ||
              lower.endsWith('.mkv') ||
              lower.endsWith('.webm');
          final ext = lower.contains('.') ? lower.split('.').last : (itemIsVideo ? 'mp4' : 'jpg');
          Uint8List raw = await file.readAsBytes();
          if (!itemIsVideo) {
            raw = await optimizeImageBytes(raw);
          }
          if (raw.length > maxUploadBytes) {
            skippedOversized = true;
            continue;
          }
          if (raw.isNotEmpty) {
            preparedItems.add(_PreparedShareItem(bytes: raw, isVideo: itemIsVideo, ext: ext));
          }
        }
      }
    } else if (imageBytes != null && imageBytes.isNotEmpty) {
      final optimized = isVideo ? imageBytes : await optimizeImageBytes(imageBytes);
      if (optimized.length > maxUploadBytes) {
        skippedOversized = true;
      } else {
        preparedItems.add(_PreparedShareItem(bytes: optimized, isVideo: isVideo, ext: isVideo ? 'mp4' : 'jpg'));
      }
    } else if (imageFile != null && await imageFile.exists()) {
      final raw = await imageFile.readAsBytes();
      final optimized = isVideo ? raw : await optimizeImageBytes(raw);
      if (optimized.length > maxUploadBytes) {
        skippedOversized = true;
      } else {
        preparedItems.add(_PreparedShareItem(bytes: optimized, isVideo: isVideo, ext: isVideo ? 'mp4' : 'jpg'));
      }
    } else if (imageUrl != null && imageUrl.isNotEmpty) {
      final resp = await http.get(Uri.parse(imageUrl));
      if (resp.statusCode == 200) {
        Uint8List raw;
        if (roomKey != null && roomKey.isNotEmpty) {
          raw = EncryptionHelper.decryptBytes(resp.bodyBytes, roomKey);
        } else {
          raw = resp.bodyBytes;
        }
        final optimized = isVideo ? raw : await optimizeImageBytes(raw);
        if (optimized.length > maxUploadBytes) {
          skippedOversized = true;
        } else {
          preparedItems.add(_PreparedShareItem(bytes: optimized, isVideo: isVideo, ext: isVideo ? 'mp4' : 'jpg'));
        }
      }
    }

    final hasCaption = captionText != null && captionText.trim().isNotEmpty;
    if (preparedItems.isEmpty && !hasCaption) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              skippedOversized
                  ? tr('Datei ist zu groß (max. 90 MB).', 'File is too large (max. 90 MB).')
                  : tr('Fehler beim Laden der geteilten Datei.', 'Error loading shared file.'),
            ),
            backgroundColor: skippedOversized ? Colors.redAccent : null,
          ),
        );
      }
      return;
    }

    int successCount = 0;
    final prefs = await SharedPreferences.getInstance();
    final activeIds = prefs.getStringList('active_chats') ?? [];
    bool activeChatsChanged = false;
    final mediaDir = !kIsWeb ? await ChatDatabaseHelper.getLocalMediaDirectory() : '';

    for (final contactId in selectedContactIds) {
      final contact = contacts.firstWhere(
        (c) => c.id == contactId,
        orElse: () => Contact(id: '', name: '', serverUrl: ''),
      );
      if (contact.id.isEmpty) continue;

      final targetRoomId = (contact.id == 'homeassistant_bot' || contact.isGroup)
          ? contact.id
          : (contact.isSelf ? 'self_$myContactId' : EncryptionHelper.deriveRoomId(myContactId, contact.id));
      final targetRoomKey = await EncryptionHelper.getRoomKey(targetRoomId);
      final targetServer = contact.serverUrl.isNotEmpty ? contact.serverUrl : myServerUrl;
      final targetPb = PocketBaseManager.getClient(targetServer);

      bool sentToThisContact = false;

      for (final item in preparedItems) {
        final timestamp = DateTime.now().millisecondsSinceEpoch;
        final fileName = item.isVideo ? 'shared_video_$timestamp.${item.ext}' : 'shared_photo_$timestamp.jpg';
        final msgType = item.isVideo ? 'video' : 'image';

        if (contact.isSelf) {
          String savedLocalPath = '';
          if (!kIsWeb && mediaDir.isNotEmpty) {
            final localSavedFile = File('$mediaDir/self_${timestamp}_$fileName');
            await localSavedFile.writeAsBytes(item.bytes);
            savedLocalPath = localSavedFile.path;
            if (item.isVideo) {
              VideoThumbnailHelper.generateAndCacheThumbnail(localSavedFile.path, customKey: localSavedFile.path);
            }
          }
          final nowIso = DateTime.now().toUtc().toIso8601String();
          final localMsg = LocalChatMessage(
            id: 'self_$timestamp',
            roomId: targetRoomId,
            sender: myUsername,
            type: msgType,
            text: '',
            fileLocalPath: savedLocalPath,
            created: nowIso,
            updated: nowIso,
            isMe: 1,
            isRead: 1,
          );
          await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
          mirrorOutgoingMessageToSyncRoom(
            targetRoomId: targetRoomId,
            originalMessageId: localMsg.id,
            type: msgType,
            text: '',
            sender: myUsername,
            created: localMsg.created,
            mediaBytes: item.bytes,
            fileName: fileName,
          );
          sentToThisContact = true;
          continue;
        }

        final payloadBytes = targetRoomKey.isNotEmpty
            ? EncryptionHelper.encryptBytes(item.bytes, targetRoomKey)
            : item.bytes;

        final mediaType = item.isVideo
            ? MediaType('video', (item.ext == 'mov' || item.ext == 'quicktime') ? 'quicktime' : 'mp4')
            : MediaType('image', 'jpeg');

        final multipartFile = http.MultipartFile.fromBytes(
          'file',
          payloadBytes,
          filename: fileName,
          contentType: mediaType,
        );

        try {
          final newRecord = await targetPb.collection('messages').create(
            body: {
              'room': targetRoomId,
              'type': msgType,
              'sender': myUsername,
            },
            files: [multipartFile],
          );

          String savedLocalPath = '';
          if (!kIsWeb && mediaDir.isNotEmpty) {
            try {
              final localSavedFile = File('$mediaDir/${newRecord.id}_$fileName');
              await localSavedFile.writeAsBytes(item.bytes);
              savedLocalPath = localSavedFile.path;
              if (item.isVideo) {
                VideoThumbnailHelper.generateAndCacheThumbnail(localSavedFile.path, customKey: localSavedFile.path);
              }
            } catch (_) {}
          }

          final localMsg = LocalChatMessage(
            id: newRecord.id,
            roomId: targetRoomId,
            sender: myUsername,
            type: msgType,
            text: '',
            fileLocalPath: savedLocalPath,
            created: newRecord.created.isNotEmpty ? newRecord.created : DateTime.now().toUtc().toIso8601String(),
            updated: newRecord.updated.isNotEmpty ? newRecord.updated : DateTime.now().toUtc().toIso8601String(),
            isMe: 1,
            isRead: 1,
          );
          await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
          globalMessageStream.add(newRecord);
          mirrorOutgoingMessageToSyncRoom(
            targetRoomId: targetRoomId,
            originalMessageId: newRecord.id,
            type: msgType,
            text: '',
            sender: myUsername,
            created: localMsg.created,
            mediaBytes: item.bytes,
            fileName: fileName,
          );

          try {
            await targetPb.collection('messages').update(newRecord.id, body: {'updated': DateTime.now().toUtc().toIso8601String()});
          } catch (_) {}
          sentToThisContact = true;
        } catch (err) {
          debugPrint("Fehler beim Teilen an ${contact.name}: $err");
        }
      }

      if (hasCaption) {
        final cleanCaption = captionText!.trim();
        final isLink = cleanCaption.startsWith('http://') || cleanCaption.startsWith('https://');
        final textType = isLink ? 'link' : 'text';

        if (contact.isSelf) {
          final nowIso = DateTime.now().toUtc().toIso8601String();
          final localMsg = LocalChatMessage(
            id: 'self_txt_${DateTime.now().millisecondsSinceEpoch}',
            roomId: targetRoomId,
            sender: myUsername,
            type: textType,
            text: cleanCaption,
            created: nowIso,
            updated: nowIso,
            isMe: 1,
            isRead: 1,
          );
          await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
          mirrorOutgoingMessageToSyncRoom(
            targetRoomId: targetRoomId,
            originalMessageId: localMsg.id,
            type: textType,
            text: cleanCaption,
            sender: myUsername,
            created: localMsg.created,
          );
          sentToThisContact = true;
        } else {
          final encryptedCaption = targetRoomKey.isNotEmpty
              ? EncryptionHelper.encryptText(cleanCaption, targetRoomKey)
              : cleanCaption;
          try {
            final textRecord = await targetPb.collection('messages').create(
              body: {
                'room': targetRoomId,
                'type': textType,
                'text': encryptedCaption,
                'sender': myUsername,
              },
            );
            final localMsg = LocalChatMessage(
              id: textRecord.id,
              roomId: targetRoomId,
              sender: myUsername,
              type: textType,
              text: cleanCaption,
              created: textRecord.created.isNotEmpty ? textRecord.created : DateTime.now().toUtc().toIso8601String(),
              updated: textRecord.updated.isNotEmpty ? textRecord.updated : DateTime.now().toUtc().toIso8601String(),
              isMe: 1,
              isRead: 1,
            );
            await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
            globalMessageStream.add(textRecord);
            mirrorOutgoingMessageToSyncRoom(
              targetRoomId: targetRoomId,
              originalMessageId: textRecord.id,
              type: textType,
              text: cleanCaption,
              sender: myUsername,
              created: localMsg.created,
            );
            try {
              await targetPb.collection('messages').update(textRecord.id, body: {'updated': DateTime.now().toUtc().toIso8601String()});
            } catch (_) {}
            sentToThisContact = true;
          } catch (err) {
            debugPrint("Fehler beim Senden des Begleittexts an ${contact.name}: $err");
          }
        }
      }

      if (sentToThisContact) {
        successCount++;
        if (!activeIds.contains(contact.id)) {
          activeIds.add(contact.id);
          activeChatsChanged = true;
        }
      }
    }

    if (activeChatsChanged) {
      await prefs.setStringList('active_chats', activeIds);
    }

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Erfolgreich an $successCount Chat(s) gesendet!', 'Successfully sent to $successCount chat(s)!')),
          backgroundColor: const Color(0xFF10B981),
        ),
      );
    }
  } catch (e) {
    debugPrint("Fehler beim Teilen des Fotos: $e");
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${tr('Fehler beim Teilen:', 'Sharing error:')} $e')),
      );
    }
  }
}

// --- ENCRYPTED IMAGE WIDGET ---

void showSharePhotoModal(
  BuildContext context, {
  String? imageUrl,
  File? imageFile,
  List<File>? sharedFiles,
  Uint8List? imageBytes,
  String? roomKey,
  String? initialText,
  bool isVideo = false,
}) =>
    _showSharePhotoModal(
      context,
      imageUrl: imageUrl,
      imageFile: imageFile,
      sharedFiles: sharedFiles,
      imageBytes: imageBytes,
      roomKey: roomKey,
      initialText: initialText,
      isVideo: isVideo,
    );
