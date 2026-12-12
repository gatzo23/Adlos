class Contact {
  final String id;
  final String name;
  final String serverUrl;
  final bool isGroup;
  final String? avatarBase64;
  final bool isSelf;
  final String creatorId;
  final bool isBot;
  final bool isGroupOnly;
  final String? botUrl;
  final String? botToken;
  final String? botKey;

  Contact({
    required this.id,
    required this.name,
    required this.serverUrl,
    this.isGroup = false,
    this.avatarBase64,
    this.isSelf = false,
    this.creatorId = '',
    this.isBot = false,
    this.isGroupOnly = false,
    this.botUrl,
    this.botToken,
    this.botKey,
  });

  Contact copyWith({
    String? id,
    String? name,
    String? serverUrl,
    bool? isGroup,
    String? avatarBase64,
    bool? isSelf,
    String? creatorId,
    bool? isBot,
    bool? isGroupOnly,
    String? botUrl,
    String? botToken,
    String? botKey,
  }) {
    return Contact(
      id: id ?? this.id,
      name: name ?? this.name,
      serverUrl: serverUrl ?? this.serverUrl,
      isGroup: isGroup ?? this.isGroup,
      avatarBase64: avatarBase64 ?? this.avatarBase64,
      isSelf: isSelf ?? this.isSelf,
      creatorId: creatorId ?? this.creatorId,
      isBot: isBot ?? this.isBot,
      isGroupOnly: isGroupOnly ?? this.isGroupOnly,
      botUrl: botUrl ?? this.botUrl,
      botToken: botToken ?? this.botToken,
      botKey: botKey ?? this.botKey,
    );
  }

  factory Contact.fromJson(Map<String, dynamic> json) {
    return Contact(
      id: json['id'] ?? '',
      name: json['name'] ?? '',
      serverUrl: json['server_url'] ?? '',
      isGroup: json['is_group'] ?? false,
      avatarBase64: json['avatar_base64'],
      isSelf: json['is_self'] ?? false,
      creatorId: json['creator_id'] ?? '',
      isBot: json['is_bot'] == true || json['is_service'] == true,
      isGroupOnly: json['group_only'] == true || json['is_group_only'] == true,
      botUrl: json['bot_url'] ?? json['webhook_url'] ?? json['service_url'],
      botToken: json['bot_token'] ?? json['token'],
      botKey: json['bot_key'] ?? json['encryption_key'],
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'server_url': serverUrl,
    'is_group': isGroup,
    if (avatarBase64 != null) 'avatar_base64': avatarBase64,
    'is_self': isSelf,
    if (creatorId.isNotEmpty) 'creator_id': creatorId,
    'is_bot': isBot,
    if (isGroupOnly) 'group_only': true,
    if (botUrl != null && botUrl!.isNotEmpty) 'bot_url': botUrl,
    if (botToken != null && botToken!.isNotEmpty) 'bot_token': botToken,
    if (botKey != null && botKey!.isNotEmpty) 'bot_key': botKey,
  };
}
