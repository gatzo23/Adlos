import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/l10n/app_localizations.dart';
import '../../../../core/utils/media_thumbnail_helper.dart';
import '../../../../data/services/home_assistant_service.dart';
import '../../../widgets/audio_bubble.dart';
import '../../../widgets/encrypted_image.dart';
import '../../../widgets/video_preview_widget.dart';
import '../../../widgets/cards/task_card_widget.dart';
import '../../../widgets/cards/group_invite_card_widget.dart';
import '../chat_room_screen.dart';

class ChatMessageBubble extends StatelessWidget {
  final RecordModel message;
  final String text;
  final String type;
  final String sender;
  final bool isMe;
  final String timeText;
  final String? roomKey;
  final String roomId;
  final String serverUrl;
  final bool isHomeAssistantRoom;
  final PocketBase pb;
  final VoidCallback? onLongPress;
  final Function(bool isVideo)? onStartCall;
  final Function(String fileUrl)? onPlayVideo;
  final VoidCallback? onRequestMedia;
  final bool isDownloadingMedia;

  const ChatMessageBubble({
    super.key,
    required this.message,
    required this.text,
    required this.type,
    required this.sender,
    required this.isMe,
    required this.timeText,
    required this.roomKey,
    required this.roomId,
    required this.serverUrl,
    required this.isHomeAssistantRoom,
    required this.pb,
    this.onLongPress,
    this.onStartCall,
    this.onPlayVideo,
    this.onRequestMedia,
    this.isDownloadingMedia = false,
  });

  @override
  Widget build(BuildContext context) {
    if (type == 'missed_call' || type == 'call_event') {
      final isMissed = type == 'missed_call';
      final isVideo = text.contains('Video') || message.getStringValue('extra_json').contains('"isVideo":true');
      return Center(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 20),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
          decoration: BoxDecoration(
            color: isMissed 
                ? Colors.redAccent.withValues(alpha: 0.12)
                : const Color(0xFF10B981).withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isMissed 
                  ? Colors.redAccent.withValues(alpha: 0.35)
                  : const Color(0xFF10B981).withValues(alpha: 0.35),
              width: 1.2,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isMissed 
                    ? (isVideo ? Icons.videocam_off_rounded : Icons.phone_missed_rounded)
                    : (isVideo ? Icons.videocam_rounded : Icons.phone_callback_rounded),
                size: 22,
                color: isMissed ? Colors.redAccent : const Color(0xFF10B981),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      text,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: isMissed ? Colors.redAccent : Colors.white,
                      ),
                    ),
                    if (timeText.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          timeText.replaceFirst(' • ', ''),
                          style: const TextStyle(fontSize: 11, color: Colors.white38),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (onStartCall != null)
                IconButton(
                  icon: Icon(
                    isVideo ? Icons.videocam_rounded : Icons.phone_rounded,
                    size: 20,
                    color: const Color(0xFF00E5FF),
                  ),
                  tooltip: tr('Zurückrufen', 'Call back'),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => onStartCall!(isVideo),
                ),
            ],
          ),
        ),
      );
    }

    String fileUrl = '';
    final fileLocalPath = message.getStringValue('file_local_path');
    final fileField = message.getStringValue('file');
    if (fileLocalPath.isNotEmpty) {
      if (fileLocalPath.startsWith('data:') || fileLocalPath.startsWith('http://') || fileLocalPath.startsWith('https://')) {
        fileUrl = fileLocalPath;
      } else if (!kIsWeb && File(fileLocalPath).existsSync()) {
        fileUrl = fileLocalPath;
      }
    }
    if (fileUrl.isEmpty && fileField.isNotEmpty) {
      if (fileField.startsWith('data:') || fileField.startsWith('http://') || fileField.startsWith('https://')) {
        fileUrl = fileField;
      } else if (!kIsWeb && File(fileField).existsSync()) {
        fileUrl = fileField;
      } else if (!fileField.startsWith('/')) {
        fileUrl = pb.files.getUrl(message, fileField).toString();
      }
    }
    if (fileUrl.isEmpty) {
      final rawData = message.data;
      final attach = rawData['file_local_path'] ??
          rawData['file'] ??
          rawData['attachment'] ??
          rawData['image'] ??
          rawData['file_url'] ??
          rawData['url'] ??
          extractMediaFromHaJson(rawData);
      if (attach is String && attach.isNotEmpty) {
        if (attach.startsWith('http://') || attach.startsWith('https://') || attach.startsWith('data:') || (!kIsWeb && File(attach).existsSync())) {
          fileUrl = attach;
        }
      } else if (attach is Map) {
        final u = attach['url']?.toString() ?? attach['image']?.toString() ?? '';
        if (u.startsWith('http://') || u.startsWith('https://') || u.startsWith('data:') || (!kIsWeb && File(u).existsSync())) {
          fileUrl = u;
        }
      }
    }

    Widget messageWidget;

    final extraMeta = MediaThumbnailHelper.parseExtraJson(message.getStringValue('extra_json'));
    final thumbnailDataUri = extraMeta['thumbnail']?.toString() ?? '';
    final fileSizeBytes = (extraMeta['file_size'] is num) ? (extraMeta['file_size'] as num).toInt() : 0;

    final hasImage = (type == 'image' || (fileUrl.isNotEmpty && type != 'video' && type != 'audio' && type != 'task'));

    final isRedundantMediaText = text.trim() == fileUrl.trim() ||
        text.trim() == fileLocalPath.trim() ||
        text.trim() == fileField.trim() ||
        isMediaOrCrypticString(text);

    if (hasImage && fileUrl.isNotEmpty) {
      final imageWidget = ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: EncryptedImage(
          fileUrl: fileUrl,
          roomKey: roomKey ?? '',
          height: 200,
          onLongPress: onLongPress,
        ),
      );

      if (text.trim().isNotEmpty && !isRedundantMediaText) {
        messageWidget = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            imageWidget,
            const SizedBox(height: 8),
            _buildLinkifiedText(text),
          ],
        );
      } else {
        messageWidget = imageWidget;
      }
    } else if (type == 'image' && fileUrl.isEmpty) {
      final thumbWidget = _buildLazyMediaThumbnail(
        thumbnailDataUri: thumbnailDataUri,
        isVideo: false,
        fileSizeBytes: fileSizeBytes,
      );
      if (text.trim().isNotEmpty && !isRedundantMediaText) {
        messageWidget = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            thumbWidget,
            const SizedBox(height: 8),
            _buildLinkifiedText(text),
          ],
        );
      } else {
        messageWidget = thumbWidget;
      }
    } else if (isMediaOrCrypticString(text) && (text.startsWith('data:image/') || text.startsWith('/api/camera_proxy/') || text.startsWith('/local/'))) {
      messageWidget = ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: EncryptedImage(
          fileUrl: text.trim(),
          roomKey: roomKey ?? '',
          height: 200,
          onLongPress: onLongPress,
        ),
      );
    } else if (type == 'video') {
      if (fileUrl.isEmpty) {
        messageWidget = _buildLazyMediaThumbnail(
          thumbnailDataUri: thumbnailDataUri,
          isVideo: true,
          fileSizeBytes: fileSizeBytes,
        );
      } else {
        messageWidget = VideoPreviewWidget(
          fileUrl: fileUrl,
          fileLocalPath: fileLocalPath,
          roomKey: roomKey,
          fallbackThumbnailDataUri: thumbnailDataUri.isNotEmpty ? thumbnailDataUri : null,
          onTap: () {
            if (fileUrl.isNotEmpty && onPlayVideo != null) {
              onPlayVideo!(fileUrl);
            }
          },
          onLongPress: onLongPress,
        );
      }
    } else if (type == 'location' || (text.contains('openstreetmap.org') && text.contains('mlat='))) {
      messageWidget = InkWell(
        onTap: () async {
          try {
            await launchUrl(Uri.parse(text.trim()), mode: LaunchMode.externalApplication);
          } catch (e) {
            debugPrint("Fehler beim Öffnen von OpenStreetMap: $e");
          }
        },
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFFF7043), Color(0xFFE64A19)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFFFF7043).withValues(alpha: 0.3),
                      blurRadius: 6,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: const Icon(Icons.location_on_rounded, color: Colors.white, size: 24),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      tr('Geteilter Standort', 'Shared location'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tr('In OpenStreetMap öffnen', 'Open in OpenStreetMap'),
                      style: const TextStyle(
                        color: Color(0xFF00E5FF),
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.open_in_new_rounded, size: 16, color: Colors.white54),
            ],
          ),
        ),
      );
    } else if (type == 'link') {
      messageWidget = InkWell(
        onTap: () => launchUrl(Uri.parse(text)),
        child: Text(text, style: const TextStyle(color: Colors.lightBlue, decoration: TextDecoration.underline, fontSize: 16)),
      );
    } else if (type == 'audio') {
      messageWidget = AudioBubble(key: ValueKey(message.id), fileUrl: fileUrl, roomKey: roomKey);
    } else if (type == 'task') {
      messageWidget = TaskCardWidget(
        textPayload: text,
        extraJson: message.getStringValue('extra_json'),
        fileUrl: fileUrl,
        roomKey: roomKey,
        roomId: roomId,
      );
    } else if (type == 'group_invite') {
      messageWidget = GroupInviteCardWidget(
        textPayload: text,
        roomKey: roomKey,
        roomId: roomId,
        onOpenGroup: (id, name, server) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => ChatRoomScreen(
                roomId: id,
                roomName: name,
                serverUrl: server.isNotEmpty ? server : serverUrl,
                isGroup: true,
              ),
            ),
          );
        },
      );
    } else if (type == 'avatar_update') {
      messageWidget = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.account_circle, size: 18, color: Colors.blueAccent),
          const SizedBox(width: 6),
          Text(isMe ? tr('Du hast dein Profilbild geändert', 'You changed your profile picture') : tr('$sender hat das Profilbild geändert', '$sender changed their profile picture'), style: const TextStyle(fontSize: 13, fontStyle: FontStyle.italic, color: Colors.white70)),
        ],
      );
    } else if (type == 'group_avatar_update') {
      messageWidget = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.group, size: 18, color: Colors.blueAccent),
          const SizedBox(width: 6),
          Text(tr('$sender hat das Gruppenbild geändert', '$sender changed the group picture'), style: const TextStyle(fontSize: 13, fontStyle: FontStyle.italic, color: Colors.white70)),
        ],
      );
    } else {
      messageWidget = _buildLinkifiedText(text);
    }

    return Align(
      key: ValueKey(message.id),
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(left: isMe ? 0 : 8, right: isMe ? 8 : 0, bottom: 2),
            child: Text(
              "${sender.isEmpty ? tr('Unbekannt', 'Unknown') : sender}$timeText",
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ),
          GestureDetector(
            onLongPress: onLongPress,
            child: Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                gradient: isMe 
                    ? const LinearGradient(
                        colors: [Color(0xFF0284C7), Color(0xFF0D9488)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      )
                    : null,
                color: isMe 
                    ? null 
                    : (isHomeAssistantRoom 
                        ? const Color(0xFF0C2738) 
                        : const Color(0xFF162736)),
                border: (isHomeAssistantRoom && !isMe)
                    ? Border.all(color: const Color(0xFF00E5FF).withValues(alpha: 0.4), width: 1)
                    : (!isMe ? Border.all(color: const Color(0xFF00B4D8).withValues(alpha: 0.15), width: 1) : null),
                boxShadow: [
                  BoxShadow(
                    color: isMe ? const Color(0xFF00B4D8).withValues(alpha: 0.25) : Colors.black.withValues(alpha: 0.2),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  ),
                ],
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(16),
                  topRight: const Radius.circular(16),
                  bottomLeft: Radius.circular(isMe ? 16 : 0),
                  bottomRight: Radius.circular(isMe ? 0 : 16),
                ),
              ),
              child: messageWidget,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLinkifiedText(String text) {
    final RegExp urlRegex = RegExp(
      r'(https?:\/\/[^\s]+)',
      caseSensitive: false,
    );

    final matches = urlRegex.allMatches(text);
    if (matches.isEmpty) {
      return Text(text, style: const TextStyle(fontSize: 16));
    }

    final List<InlineSpan> spans = [];
    int lastEnd = 0;

    for (final match in matches) {
      if (match.start > lastEnd) {
        spans.add(TextSpan(
          text: text.substring(lastEnd, match.start),
        ));
      }

      final url = match.group(0)!;
      spans.add(TextSpan(
        text: url,
        style: const TextStyle(
          color: Colors.lightBlue,
          decoration: TextDecoration.underline,
        ),
        recognizer: TapGestureRecognizer()
          ..onTap = () async {
            try {
              await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
            } catch (e) {
              debugPrint("Fehler beim Öffnen des Links: $e");
            }
          },
      ));

      lastEnd = match.end;
    }

    if (lastEnd < text.length) {
      spans.add(TextSpan(
        text: text.substring(lastEnd),
      ));
    }

    return Text.rich(
      TextSpan(children: spans),
      style: const TextStyle(fontSize: 16),
    );
  }

  Widget _buildLazyMediaThumbnail({
    required String thumbnailDataUri,
    required bool isVideo,
    required int fileSizeBytes,
  }) {
    Uint8List? thumbBytes;
    if (thumbnailDataUri.isNotEmpty) {
      try {
        final commaIdx = thumbnailDataUri.indexOf(',');
        final b64 = commaIdx != -1 ? thumbnailDataUri.substring(commaIdx + 1) : thumbnailDataUri;
        thumbBytes = base64Decode(b64.replaceAll(RegExp(r'\s+'), ''));
      } catch (_) {}
    }

    final sizeLabel = MediaThumbnailHelper.formatFileSize(fileSizeBytes);
    final badgeText = isVideo
        ? (sizeLabel.isNotEmpty ? 'Video • $sizeLabel' : 'Video')
        : (sizeLabel.isNotEmpty ? '${tr('Foto', 'Photo')} • $sizeLabel' : tr('Foto', 'Photo'));

    return InkWell(
      onTap: isDownloadingMedia ? null : onRequestMedia,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          width: 220,
          height: 170,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (thumbBytes != null && thumbBytes.isNotEmpty)
                Image.memory(
                  thumbBytes,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) => _buildLazyFallbackBg(isVideo),
                )
              else
                _buildLazyFallbackBg(isVideo),

              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.25),
                      Colors.black.withValues(alpha: 0.62),
                    ],
                  ),
                ),
              ),

              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.68),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: const Color(0xFF00E5FF).withValues(alpha: 0.85),
                          width: 1.5,
                        ),
                      ),
                      child: Center(
                        child: isDownloadingMedia
                            ? const SizedBox(
                                width: 24,
                                height: 24,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  color: Color(0xFF00E5FF),
                                ),
                              )
                            : const Icon(
                                Icons.download_rounded,
                                size: 28,
                                color: Colors.white,
                              ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        isDownloadingMedia
                            ? tr('Wird vom Telefon geladen...', 'Loading from phone...')
                            : tr('Tippen zum Laden', 'Tap to download'),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              Positioned(
                bottom: 8,
                left: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isVideo ? Icons.videocam_rounded : Icons.photo_rounded,
                        size: 13,
                        color: const Color(0xFF00E5FF),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        badgeText,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLazyFallbackBg(bool isVideo) {
    return Container(
      color: const Color(0xFF0F172A),
      child: Center(
        child: Icon(
          isVideo ? Icons.videocam_rounded : Icons.photo_outlined,
          size: 46,
          color: Colors.white12,
        ),
      ),
    );
  }
}
