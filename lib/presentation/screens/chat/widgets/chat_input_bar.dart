import 'package:flutter/material.dart';
import '../../../../core/l10n/app_localizations.dart';
import '../../../../core/theme/app_theme.dart';

class ChatInputBar extends StatelessWidget {
  final TextEditingController controller;
  final bool isRecording;
  final bool isBotRoom;
  final bool enableSlashCommands;
  final bool isEditing;
  final VoidCallback? onCancelEdit;
  final bool isUploading;
  final double uploadProgress;
  final String uploadStatusText;
  final VoidCallback onAttach;
  final VoidCallback onToggleRecord;
  final VoidCallback onSend;
  final VoidCallback? onToggleSlashMenu;
  final ValueChanged<String>? onChanged;

  const ChatInputBar({
    super.key,
    required this.controller,
    required this.isRecording,
    required this.isBotRoom,
    this.enableSlashCommands = false,
    required this.isEditing,
    this.onCancelEdit,
    this.isUploading = false,
    this.uploadProgress = 0.0,
    this.uploadStatusText = '',
    required this.onAttach,
    required this.onToggleRecord,
    required this.onSend,
    this.onToggleSlashMenu,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final ac = context.adlosColors;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isEditing)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: cs.primary.withValues(alpha: 0.15),
            child: Row(
              children: [
                Icon(Icons.edit, size: 16, color: ac.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr('Nachricht bearbeiten', 'Edit message'),
                    style: TextStyle(color: ac.accent, fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                ),
                if (onCancelEdit != null)
                  GestureDetector(
                    onTap: onCancelEdit,
                    child: Icon(Icons.close, size: 20, color: ac.textMuted),
                  ),
              ],
            ),
          ),
        if (isUploading)
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: theme.cardColor,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: cs.primary.withValues(alpha: 0.4)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.18),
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
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: ac.accent),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        uploadStatusText.isNotEmpty ? uploadStatusText : tr('Lade hoch...', 'Uploading...'),
                        style: TextStyle(color: cs.onSurface, fontSize: 12, fontWeight: FontWeight.bold),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (uploadProgress > 0)
                      Text(
                        '${(uploadProgress * 100).toInt()}%',
                        style: TextStyle(color: ac.accent, fontSize: 12, fontWeight: FontWeight.bold),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: uploadProgress > 0 ? uploadProgress : null,
                    backgroundColor: cs.onSurface.withValues(alpha: 0.12),
                    valueColor: AlwaysStoppedAnimation<Color>(ac.accent),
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
                icon: Icon(Icons.attach_file, color: ac.accent),
                onPressed: onAttach,
              ),
              if (enableSlashCommands && onToggleSlashMenu != null)
                Tooltip(
                  message: tr('Befehle anzeigen (/)', 'Show commands (/)'),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: onToggleSlashMenu,
                    child: Container(
                      width: 32,
                      height: 32,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: controller.text.startsWith('/')
                            ? cs.primary.withValues(alpha: 0.22)
                            : cs.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: controller.text.startsWith('/')
                              ? cs.primary
                              : cs.primary.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Text(
                        '/',
                        style: TextStyle(
                          color: ac.accent,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: controller,
                  onChanged: onChanged,
                  onSubmitted: (_) => onSend(),
                  textInputAction: TextInputAction.send,
                  decoration: InputDecoration(
                    hintText: enableSlashCommands
                        ? tr('Nachricht oder / für Befehle...', 'Message or / for commands...')
                        : tr('Nachricht oder Link...', 'Message or link...'),
                    hintStyle: TextStyle(color: ac.textFaint),
                    filled: true,
                    fillColor: cs.surface,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide(color: ac.borderSubtle),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide(color: ac.borderSubtle),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide(color: cs.primary, width: 1.5),
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              controller.text.trim().isEmpty && !isEditing
                  ? IconButton.filled(
                      onPressed: onToggleRecord,
                      icon: Icon(isRecording ? Icons.stop : Icons.mic),
                      style: IconButton.styleFrom(
                        backgroundColor: isRecording ? Colors.red : cs.primary,
                        foregroundColor: cs.onPrimary,
                      ),
                    )
                  : IconButton.filled(
                      onPressed: onSend,
                      icon: Icon(isEditing ? Icons.check : Icons.send),
                      style: IconButton.styleFrom(
                        backgroundColor: cs.primary,
                        foregroundColor: cs.onPrimary,
                      ),
                    ),
            ],
          ),
        ),
      ],
    );
  }
}
