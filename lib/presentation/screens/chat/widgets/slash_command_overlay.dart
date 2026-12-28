import 'package:flutter/material.dart';
import '../../../../core/l10n/app_localizations.dart';
import '../../../../core/services/bot_command_registry.dart';
import '../../../../core/theme/app_theme.dart';

/// Generic interactive slash-command picker displayed directly above [ChatInputBar]
/// whenever a room has connector-registered commands (`type: "bot_commands"`).
class SlashCommandOverlay extends StatelessWidget {
  final String query;
  final List<BotSlashCommand> commands;
  final String? title;
  final ValueChanged<BotSlashCommand> onSelect;

  const SlashCommandOverlay({
    super.key,
    required this.query,
    required this.commands,
    this.title,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final lang = appLanguageNotifier.value;
    final matches = BotCommandRegistry.filter(
      commands: commands,
      rawQuery: query,
      lang: lang,
    );
    if (matches.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final ac = context.adlosColors;
    final headerTitle = (title != null && title!.trim().isNotEmpty)
        ? title!.trim()
        : tr('Befehle', 'Commands');

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      constraints: const BoxConstraints(maxHeight: 260),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.primary.withValues(alpha: 0.35)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: 12,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
            child: Row(
              children: [
                Icon(Icons.bolt_rounded, size: 15, color: ac.accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    headerTitle,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: ac.accent,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
                Text(
                  tr('Tippen zum Einfügen', 'Tap to insert'),
                  style: TextStyle(fontSize: 11, color: ac.textFaint),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: ac.borderSubtle),
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 4),
              itemCount: matches.length,
              separatorBuilder: (_, __) => Divider(
                height: 1,
                indent: 52,
                color: ac.borderSubtle.withValues(alpha: 0.5),
              ),
              itemBuilder: (context, index) {
                final cmd = matches[index];
                final trigger = cmd.triggerFor(lang);
                final params = cmd.paramsFor(lang);
                final desc = cmd.descriptionFor(lang);
                final badgeColor = cmd.colorOr(ac.accent);
                return InkWell(
                  onTap: () => onSelect(cmd),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    child: Row(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: badgeColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(cmd.icon, size: 18, color: badgeColor),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    trigger,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: cs.onSurface,
                                    ),
                                  ),
                                  if (params.isNotEmpty) ...[
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        params,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: ac.accent,
                                          fontWeight: FontWeight.w500,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              if (desc.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  desc,
                                  style: TextStyle(fontSize: 12, color: ac.textMuted),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
