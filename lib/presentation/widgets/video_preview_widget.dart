import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../core/utils/video_thumbnail_helper.dart';

class VideoPreviewWidget extends StatefulWidget {
  final String fileUrl;
  final String? fileLocalPath;
  final String? roomKey;
  final String? fallbackThumbnailDataUri;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double width;
  final double height;

  const VideoPreviewWidget({
    super.key,
    required this.fileUrl,
    this.fileLocalPath,
    this.roomKey,
    this.fallbackThumbnailDataUri,
    this.onTap,
    this.onLongPress,
    this.width = 200,
    this.height = 150,
  });

  @override
  State<VideoPreviewWidget> createState() => _VideoPreviewWidgetState();
}

class _VideoPreviewWidgetState extends State<VideoPreviewWidget> {
  Uint8List? _thumbnailBytes;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadThumbnail();
  }

  @override
  void didUpdateWidget(VideoPreviewWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fileUrl != widget.fileUrl ||
        oldWidget.fileLocalPath != widget.fileLocalPath) {
      _loadThumbnail();
    }
  }

  Future<void> _loadThumbnail() async {
    final candidatePath = (widget.fileLocalPath != null && widget.fileLocalPath!.isNotEmpty)
        ? widget.fileLocalPath!
        : widget.fileUrl;

    if (candidatePath.isEmpty) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    Uint8List? bytes = await VideoThumbnailHelper.getThumbnail(
      candidatePath,
      roomKey: widget.roomKey,
    );

    if ((bytes == null || bytes.isEmpty) &&
        widget.fallbackThumbnailDataUri != null &&
        widget.fallbackThumbnailDataUri!.isNotEmpty) {
      try {
        final raw = widget.fallbackThumbnailDataUri!;
        final commaIdx = raw.indexOf(',');
        final b64 = commaIdx != -1 ? raw.substring(commaIdx + 1) : raw;
        bytes = base64Decode(b64.replaceAll(RegExp(r'\s+'), ''));
      } catch (_) {}
    }

    if (mounted) {
      setState(() {
        _thumbnailBytes = bytes;
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      borderRadius: BorderRadius.circular(12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          width: widget.width,
          height: widget.height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 1. Hintergrund (Thumbnail oder Fallback-Kasten)
              if (_thumbnailBytes != null)
                Image.memory(
                  _thumbnailBytes!,
                  fit: BoxFit.cover,
                  width: widget.width,
                  height: widget.height,
                  errorBuilder: (context, error, stackTrace) => _buildFallbackBox(),
                )
              else
                _buildFallbackBox(),

              // 2. Schatten / Gradient Overlay für gute Sichtbarkeit
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.15),
                      Colors.black.withValues(alpha: 0.55),
                    ],
                  ),
                ),
              ),

              // 3. Play-Button im Zentrum
              Center(
                child: Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.65),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.85),
                      width: 1.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.4),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.play_arrow_rounded,
                    size: 32,
                    color: Colors.white,
                  ),
                ),
              ),

              // 4. Video-Badge unten links
              Positioned(
                bottom: 8,
                left: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.videocam_rounded, size: 13, color: Colors.white70),
                      SizedBox(width: 4),
                      Text(
                        'Video',
                        style: TextStyle(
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

  Widget _buildFallbackBox() {
    return Container(
      color: const Color(0xFF0F172A),
      child: Center(
        child: _isLoading
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white38,
                ),
              )
            : const Icon(
                Icons.videocam_rounded,
                size: 42,
                color: Colors.white24,
              ),
      ),
    );
  }
}
