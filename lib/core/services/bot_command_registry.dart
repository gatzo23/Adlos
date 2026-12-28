import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Generic slash command descriptor pushed dynamically by any Adlos connector
/// via an E2EE `type: "bot_commands"` message.
class BotSlashCommand {
  final String id;
  final Map<String, String> triggers;
  final List<String> aliases;
  final Map<String, String> params;
  final Map<String, String> descriptions;
  final String iconName;
  final String colorHex;
  final bool appendSpace;

  const BotSlashCommand({
    required this.id,
    required this.triggers,
    this.aliases = const [],
    this.params = const {},
    this.descriptions = const {},
    this.iconName = 'bolt',
    this.colorHex = '',
    this.appendSpace = true,
  });

  String triggerFor(String lang) {
    final norm = lang.toLowerCase().trim();
    if (triggers.containsKey(norm) && triggers[norm]!.isNotEmpty) {
      return triggers[norm]!;
    }
    if (triggers.containsKey('en') && triggers['en']!.isNotEmpty) {
      return triggers['en']!;
    }
    if (triggers.containsKey('de') && triggers['de']!.isNotEmpty) {
      return triggers['de']!;
    }
    return triggers.values.firstWhere((v) => v.isNotEmpty, orElse: () => '/$id');
  }

  String paramsFor(String lang) {
    final norm = lang.toLowerCase().trim();
    return params[norm] ?? params['en'] ?? params['de'] ?? (params.values.isNotEmpty ? params.values.first : '');
  }

  String descriptionFor(String lang) {
    final norm = lang.toLowerCase().trim();
    return descriptions[norm] ??
        descriptions['en'] ??
        descriptions['de'] ??
        (descriptions.values.isNotEmpty ? descriptions.values.first : '');
  }

  IconData get icon => _iconMap[iconName.toLowerCase().trim()] ?? Icons.bolt_rounded;

  Color colorOr(Color fallback) {
    final clean = colorHex.trim().replaceFirst('#', '');
    if (clean.length == 6) {
      final parsed = int.tryParse('FF$clean', radix: 16);
      if (parsed != null) return Color(parsed);
    } else if (clean.length == 8) {
      final parsed = int.tryParse(clean, radix: 16);
      if (parsed != null) return Color(parsed);
    }
    return fallback;
  }

  bool matchesQuery(String rawQuery, String lang) {
    final q = rawQuery.trim().toLowerCase();
    if (q.isEmpty || q == '/') return true;
    final clean = q.startsWith('/') ? q : '/$q';
    final needle = clean.substring(1);
    for (final t in triggers.values) {
      final tl = t.toLowerCase();
      if (tl.startsWith(clean) || (needle.isNotEmpty && tl.contains(needle))) {
        return true;
      }
    }
    for (final a in aliases) {
      final al = a.toLowerCase();
      if (al.startsWith(clean) || (needle.isNotEmpty && al.contains(needle))) {
        return true;
      }
    }
    if (needle.isNotEmpty && descriptionFor(lang).toLowerCase().contains(needle)) {
      return true;
    }
    return false;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'triggers': triggers,
        if (aliases.isNotEmpty) 'aliases': aliases,
        if (params.isNotEmpty) 'params': params,
        if (descriptions.isNotEmpty) 'descriptions': descriptions,
        if (iconName.isNotEmpty) 'icon': iconName,
        if (colorHex.isNotEmpty) 'color': colorHex,
        'append_space': appendSpace,
      };

  static Map<String, String> _parseStringMap(dynamic raw) {
    final out = <String, String>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        final k = entry.key.toString().toLowerCase().trim();
        final v = entry.value?.toString().trim() ?? '';
        if (k.isNotEmpty && v.isNotEmpty) {
          out[k] = v;
        }
      }
    } else if (raw is String && raw.trim().isNotEmpty) {
      out['en'] = raw.trim();
    }
    return out;
  }

  static BotSlashCommand? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);

    final triggers = _parseStringMap(map['triggers']);
    final singleTrigger = map['trigger']?.toString().trim() ?? '';
    if (triggers.isEmpty && singleTrigger.isNotEmpty) {
      triggers['en'] = singleTrigger.startsWith('/') ? singleTrigger : '/$singleTrigger';
    }
    if (triggers.isEmpty) return null;

    // Ensure all triggers start with '/'
    final normalizedTriggers = <String, String>{};
    for (final e in triggers.entries) {
      normalizedTriggers[e.key] = e.value.startsWith('/') ? e.value : '/${e.value}';
    }

    final rawId = map['id']?.toString().trim() ?? '';
    final id = rawId.isNotEmpty
        ? rawId
        : normalizedTriggers.values.first.replaceFirst('/', '');

    final aliases = <String>[];
    final rawAliases = map['aliases'] ?? map['extra_aliases'];
    if (rawAliases is List) {
      for (final a in rawAliases) {
        final s = a.toString().trim();
        if (s.isNotEmpty) {
          aliases.add(s.startsWith('/') ? s : '/$s');
        }
      }
    }

    final params = _parseStringMap(map['params']);
    final descriptions = _parseStringMap(map['descriptions'] ?? map['description']);

    return BotSlashCommand(
      id: id,
      triggers: normalizedTriggers,
      aliases: aliases,
      params: params,
      descriptions: descriptions,
      iconName: (map['icon']?.toString().trim() ?? '').isNotEmpty
          ? map['icon'].toString().trim()
          : 'bolt',
      colorHex: map['color']?.toString().trim() ?? '',
      appendSpace: map['append_space'] != false,
    );
  }

  static const Map<String, IconData> _iconMap = {
    'bolt': Icons.bolt_rounded,
    'beach_access': Icons.beach_access_rounded,
    'local_hospital': Icons.local_hospital_rounded,
    'medical_services': Icons.medical_services_rounded,
    'child_care': Icons.child_care_rounded,
    'star': Icons.star_rounded,
    'calendar_month': Icons.calendar_month_rounded,
    'calendar': Icons.calendar_month_rounded,
    'auto_awesome': Icons.auto_awesome_rounded,
    'add_circle': Icons.add_circle_outline_rounded,
    'timer': Icons.timer_rounded,
    'download': Icons.download_rounded,
    'check_circle': Icons.check_circle_outline_rounded,
    'help': Icons.help_outline_rounded,
    'build': Icons.build_rounded,
    'terminal': Icons.terminal_rounded,
    'home': Icons.home_rounded,
    'info': Icons.info_outline_rounded,
    'search': Icons.search_rounded,
    'settings': Icons.settings_rounded,
    'send': Icons.send_rounded,
    'folder': Icons.folder_outlined,
  };
}

/// Complete command menu registered by a connector for a specific room.
class BotCommandSet {
  final String title;
  final List<BotSlashCommand> commands;

  const BotCommandSet({
    this.title = '',
    required this.commands,
  });

  Map<String, dynamic> toJson() => {
        'version': 1,
        if (title.isNotEmpty) 'title': title,
        'commands': commands.map((c) => c.toJson()).toList(),
      };

  static BotCommandSet? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final rawCmds = map['commands'];
    if (rawCmds is! List) return null;
    final parsed = <BotSlashCommand>[];
    for (final item in rawCmds) {
      final cmd = BotSlashCommand.fromJson(item);
      if (cmd != null) parsed.add(cmd);
    }
    return BotCommandSet(
      title: map['title']?.toString().trim() ?? '',
      commands: parsed,
    );
  }
}

/// Per-room persistent registry for connector-provided slash commands (`type: "bot_commands"`).
class BotCommandRegistry {
  static final BotCommandRegistry instance = BotCommandRegistry._();
  BotCommandRegistry._();

  static const String _prefPrefix = 'bot_commands_v1_';

  final Map<String, BotCommandSet> _cache = {};
  final ValueNotifier<int> versionNotifier = ValueNotifier<int>(0);

  BotCommandSet? getCachedForRoom(String roomId) => _cache[roomId.trim()];

  Future<BotCommandSet?> loadForRoom(String roomId) async {
    final cleanId = roomId.trim();
    if (cleanId.isEmpty) return null;
    if (_cache.containsKey(cleanId)) return _cache[cleanId];
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('$_prefPrefix$cleanId');
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      final parsed = BotCommandSet.fromJson(decoded);
      if (parsed != null && parsed.commands.isNotEmpty) {
        _cache[cleanId] = parsed;
        return parsed;
      }
    } catch (_) {}
    return null;
  }

  /// Parses and persists an incoming `bot_commands` payload for [roomId].
  /// An empty `commands` list clears any previously registered commands.
  Future<bool> handleIncomingPayload(String roomId, Map<String, dynamic> payload) async {
    final cleanId = roomId.trim();
    if (cleanId.isEmpty) return false;
    final parsed = BotCommandSet.fromJson(payload);
    if (parsed == null) return false;

    if (parsed.commands.isEmpty) {
      await clearForRoom(cleanId);
      return true;
    }

    _cache[cleanId] = parsed;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('$_prefPrefix$cleanId', jsonEncode(parsed.toJson()));
    versionNotifier.value++;
    return true;
  }

  Future<void> clearForRoom(String roomId) async {
    final cleanId = roomId.trim();
    if (cleanId.isEmpty) return;
    _cache.remove(cleanId);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('$_prefPrefix$cleanId');
    versionNotifier.value++;
  }

  /// Clears in-memory cache (for tests or session reset).
  void clearMemoryCache() {
    _cache.clear();
  }

  static List<BotSlashCommand> filter({
    required List<BotSlashCommand> commands,
    required String rawQuery,
    required String lang,
  }) {
    return commands.where((cmd) => cmd.matchesQuery(rawQuery, lang)).toList();
  }
}
