import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/theme/app_theme.dart';

/// Parsed payload for E2EE `type: "translated_text"` messages produced by Adlos Work.
class TranslatedMessagePayload {
  final String origLang;
  final String orig;
  final String senderLabel;
  final bool forOtherLangsOnly;
  final Map<String, String> translations;

  const TranslatedMessagePayload({
    required this.origLang,
    required this.orig,
    required this.senderLabel,
    required this.forOtherLangsOnly,
    required this.translations,
  });

  static TranslatedMessagePayload? tryParse(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.startsWith('{') || !trimmed.endsWith('}')) return null;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map<String, dynamic>) return null;
      final orig = decoded['orig']?.toString() ?? '';
      final rawMap = decoded['translations'];
      if (orig.isEmpty && rawMap is! Map) return null;
      final map = <String, String>{};
      if (rawMap is Map) {
        for (final entry in rawMap.entries) {
          final k = entry.key.toString().toLowerCase().trim();
          final v = entry.value?.toString().trim() ?? '';
          if (k.isNotEmpty && v.isNotEmpty) {
            map[k] = v;
          }
        }
      }
      return TranslatedMessagePayload(
        origLang: (decoded['orig_lang']?.toString() ?? '').toLowerCase().trim(),
        orig: orig,
        senderLabel: decoded['sender_label']?.toString().trim() ?? '',
        forOtherLangsOnly: decoded['for_other_langs_only'] == true,
        translations: map,
      );
    } catch (_) {
      return null;
    }
  }

  /// Returns true when this translation bubble is a companion translation for other
  /// languages and the user already speaks [origLang] (so we avoid duplicate clutter).
  bool shouldHideFor(String appLang) {
    if (!forOtherLangsOnly) return false;
    final norm = appLang.toLowerCase().trim();
    return origLang.isNotEmpty && norm == origLang;
  }

  /// Resolves the best display text for [appLang].
  String textFor(String appLang) {
    final norm = appLang.toLowerCase().trim();
    return translations[norm] ?? translations['en'] ?? translations['de'] ?? orig;
  }

  bool isTranslatedFor(String appLang) {
    final norm = appLang.toLowerCase().trim();
    if (origLang.isEmpty || norm == origLang) return false;
    final localized = translations[norm];
    return localized != null && localized.isNotEmpty && localized != orig;
  }

  static bool shouldHideForLanguage(String raw, String appLang) {
    final parsed = tryParse(raw);
    if (parsed == null) return false;
    return parsed.shouldHideFor(appLang);
  }

  static String previewForLanguage(String raw, String appLang) {
    final parsed = tryParse(raw);
    if (parsed == null) return raw;
    final body = parsed.textFor(appLang);
    if (parsed.senderLabel.isNotEmpty) {
      return '${parsed.senderLabel}: $body';
    }
    return body;
  }
}

/// Renders an E2EE `translated_text` message in the user's active app language
/// with a subtle toggle to inspect the original message text.
class TranslatedMessageWidget extends StatefulWidget {
  final String textPayload;
  final bool isMe;

  const TranslatedMessageWidget({
    super.key,
    required this.textPayload,
    required this.isMe,
  });

  @override
  State<TranslatedMessageWidget> createState() => _TranslatedMessageWidgetState();
}

class _TranslatedMessageWidgetState extends State<TranslatedMessageWidget> {
  bool _showOriginal = false;

  @override
  Widget build(BuildContext context) {
    final ac = context.adlosColors;
    final textColor = widget.isMe ? ac.bubbleMeText : ac.bubbleOtherText;
    final subColor = widget.isMe ? ac.bubbleMeText.withValues(alpha: 0.72) : ac.textMuted;

    final parsed = TranslatedMessagePayload.tryParse(widget.textPayload);
    if (parsed == null) {
      return Text(
        widget.textPayload,
        style: TextStyle(color: textColor, fontSize: 15, height: 1.35),
      );
    }

    final myLang = appLanguageNotifier.value;
    final displayText = parsed.textFor(myLang);
    final isTranslated = parsed.isTranslatedFor(myLang);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (parsed.senderLabel.isNotEmpty || isTranslated) ...[
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.translate_rounded, size: 13, color: ac.accent),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  [
                    if (parsed.senderLabel.isNotEmpty) parsed.senderLabel,
                    if (isTranslated) '${parsed.origLang.toUpperCase()} → ${myLang.toUpperCase()}',
                  ].join(' · '),
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: ac.accent,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
        ],
        SelectableText(
          displayText,
          style: TextStyle(color: textColor, fontSize: 15, height: 1.35),
        ),
        if (isTranslated && parsed.orig.isNotEmpty) ...[
          const SizedBox(height: 6),
          GestureDetector(
            onTap: () => setState(() => _showOriginal = !_showOriginal),
            child: Text(
              _showOriginal
                  ? tr('Original ausblenden', 'Hide original')
                  : '${tr('Original anzeigen', 'Show original')} (${parsed.origLang.toUpperCase()})',
              style: TextStyle(
                fontSize: 11.5,
                color: subColor,
                decoration: TextDecoration.underline,
                decorationColor: subColor,
              ),
            ),
          ),
          if (_showOriginal) ...[
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
              ),
              child: SelectableText(
                parsed.orig,
                style: TextStyle(
                  color: subColor,
                  fontSize: 13,
                  fontStyle: FontStyle.italic,
                  height: 1.3,
                ),
              ),
            ),
          ],
        ],
      ],
    );
  }
}
