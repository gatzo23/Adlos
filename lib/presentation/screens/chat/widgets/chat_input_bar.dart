import 'package:flutter/material.dart';
import '../../../../core/l10n/app_localizations.dart';

class ChatInputBar extends StatelessWidget {
  final TextEditingController controller;
  final bool isRecording;
  final bool isBotRoom;
  final bool isEditing;
  final VoidCallback? onCancelEdit;
  final bool isUploading;
  final double uploadProgress;
  final String uploadStatusText;
  final VoidCallback onAttach;
  final VoidCallback onToggleRecord;
  final VoidCallback onSend;
  final ValueChanged<String>? onChanged;

  const ChatInputBar({
    super.key,
    required this.controller,
    required this.isRecording,
    required this.isBotRoom,
    required this.isEditing,
    this.onCancelEdit,
    this.isUploading = false,
    this.uploadProgress = 0.0,
    this.uploadStatusText = '',
    required this.onAttach,
    required this.onToggleRecord,
    required this.onSend,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isEditing)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: const Color(0xFF00B4D8).withValues(alpha: 0.15),
            child: Row(
              children: [
                const Icon(Icons.edit, size: 16, color: Color(0xFF00E5FF)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr('Nachricht bearbeiten', 'Edit message'),
                    style: const TextStyle(color: Color(0xFF00E5FF), fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                ),
                if (onCancelEdit != null)
                  GestureDetector(
                    onTap: onCancelEdit,
                    child: const Icon(Icons.close, size: 20, color: Colors.grey),
                  ),
              ],
            ),
          ),
        if (isUploading)
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF162736),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF00B4D8).withValues(alpha: 0.4)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.3),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF00E5FF)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        uploadStatusText.isNotEmpty ? uploadStatusText : tr('Lade hoch...', 'Uploading...'),
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (uploadProgress > 0)
                      Text(
                        '${(uploadProgress * 100).toInt()}%',
                        style: const TextStyle(color: Color(0xFF00E5FF), fontSize: 12, fontWeight: FontWeight.bold),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: uploadProgress > 0 ? uploadProgress : null,
                    backgroundColor: Colors.white12,
                    valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF00E5FF)),
                    minHeight: 5,
                  ),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(16.0),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.attach_file, color: Color(0xFF00E5FF)),
                onPressed: onAttach,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: controller,
                  onChanged: onChanged,
                  onSubmitted: (_) => onSend(),
                  textInputAction: TextInputAction.send,
                  decoration: InputDecoration(
                    hintText: tr('Nachricht oder Link...', 'Message or link...'),
                    hintStyle: const TextStyle(color: Colors.white38),
                    filled: true,
                    fillColor: const Color(0xFF12202C),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide(color: const Color(0xFF00B4D8).withValues(alpha: 0.2)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide(color: const Color(0xFF00B4D8).withValues(alpha: 0.2)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: const BorderSide(color: Color(0xFF00E5FF), width: 1.5),
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              controller.text.trim().isEmpty && !isEditing
                  ? (isBotRoom
                      ? const SizedBox.shrink()
                      : IconButton.filled(
                          onPressed: onToggleRecord,
                          icon: Icon(isRecording ? Icons.stop : Icons.mic),
                          style: IconButton.styleFrom(
                            backgroundColor: isRecording ? Colors.red : const Color(0xFF00B4D8),
                            foregroundColor: Colors.white,
                          ),
                        ))
                  : IconButton.filled(
                      onPressed: onSend,
                      icon: Icon(isEditing ? Icons.check : Icons.send),
                      style: IconButton.styleFrom(
                        backgroundColor: const Color(0xFF00B4D8),
                        foregroundColor: Colors.white,
                      ),
                    ),
            ],
          ),
        ),
      ],
    );
  }
}
