import 'dart:convert';
import 'package:flutter/foundation.dart';

class BotScanResult {
  final String id;
  final String name;
  final String url;
  final String? homeServer;
  final String? token;
  final String? webhookId;
  final String? encryptionKey;
  final bool groupOnly;

  BotScanResult({
    required this.id,
    required this.name,
    required this.url,
    this.homeServer,
    this.token,
    this.webhookId,
    this.encryptionKey,
    this.groupOnly = false,
  });
}

typedef HomeAssistantScanResult = BotScanResult;

BotScanResult? parseBotPayload(String scannedData) {
  var raw = scannedData.trim();
  if (raw.startsWith('"') && raw.endsWith('"') && raw.length > 2) {
    raw = raw.substring(1, raw.length - 1).trim();
  }
  if (raw.startsWith("'") && raw.endsWith("'") && raw.length > 2) {
    raw = raw.substring(1, raw.length - 1).trim();
  }
  if (raw.isEmpty) return null;

  // Exclude Adlos specific non-bot payloads
  if (raw.startsWith('ADLOS_PAIR_V2:') ||
      raw.startsWith('ADLOS_PAIR:') ||
      raw.startsWith('ADLOS_SYNC_V2:') ||
      raw.startsWith('ADLOS_SYNC:') ||
      raw.startsWith('ADLOS_DEVICE:') ||
      raw.startsWith('adloscal://')) {
    return null;
  }

  // 1. Check JSON payload
  try {
    final parsed = jsonDecode(raw);
    if (parsed is Map<String, dynamic>) {
      final action = parsed['action']?.toString().toLowerCase();
      if (action == 'adlos_contact' || action == 'chad_contact' ||
          action == 'adlos_invite' || action == 'chad_invite' ||
          action == 'adlos_group' || action == 'chad_group') {
        return null;
      }

      final type = parsed['type']?.toString().toLowerCase();
      final name = parsed['name']?.toString() ??
          (type == 'adlos_ha' || type == 'home_assistant' || action == 'adlos_ha' ? 'Home Assistant' : 'Bot');
      final rawId = parsed['id']?.toString() ?? parsed['bot_id']?.toString();
      final id = (rawId != null && rawId.isNotEmpty)
          ? rawId
          : ((type == 'adlos_ha' || type == 'home_assistant' || action == 'adlos_ha')
              ? 'homeassistant_bot'
              : 'bot_${name.toLowerCase().replaceAll(RegExp(r"[^a-z0-9_]"), "_")}');

      final url = parsed['url']?.toString() ??
          parsed['bot_url']?.toString() ??
          parsed['webhook_url']?.toString() ??
          parsed['service_url']?.toString() ??
          parsed['ha_url']?.toString() ??
          parsed['server_url']?.toString() ??
          parsed['host']?.toString() ??
          '';

      final homeServer = parsed['home_server']?.toString() ??
          parsed['homeServer']?.toString() ??
          parsed['server']?.toString();

      final token = parsed['token']?.toString() ??
          parsed['bot_token']?.toString() ??
          parsed['ha_token']?.toString() ??
          parsed['access_token']?.toString() ??
          parsed['jwt']?.toString();

      final webhookId = parsed['webhook_id']?.toString() ?? parsed['webhookId']?.toString();
      final encryptionKey = parsed['encryption_key']?.toString() ??
          parsed['encryptionKey']?.toString() ??
          parsed['key']?.toString() ??
          parsed['bot_key']?.toString() ??
          parsed['crypto_key']?.toString();
      final rawGroupOnly = parsed['group_only'] ?? parsed['groupOnly'];
      final groupOnly = rawGroupOnly == true ||
          rawGroupOnly?.toString().toLowerCase() == 'true' ||
          rawGroupOnly?.toString() == '1';

      // Standard Adlos Bot payload
      if (action == 'adlos_bot' || action == 'adlos_service' || type == 'bot' || type == 'service' || type == 'adlos_bot') {
        return BotScanResult(
          id: id,
          name: name,
          url: url,
          homeServer: (homeServer != null && homeServer.isNotEmpty) ? homeServer : null,
          token: (token != null && token.isNotEmpty) ? token : null,
          webhookId: (webhookId != null && webhookId.isNotEmpty) ? webhookId : null,
          encryptionKey: (encryptionKey != null && encryptionKey.trim().isNotEmpty) ? encryptionKey.trim() : null,
          groupOnly: groupOnly,
        );
      }

      // Legacy Home Assistant JSON fallback
      if (type == 'adlos_ha' || type == 'home_assistant' || type == 'homeassistant' || action == 'adlos_ha') {
        if (token != null && token.isNotEmpty) {
          return BotScanResult(
            id: id,
            name: name,
            url: url,
            homeServer: (homeServer != null && homeServer.isNotEmpty) ? homeServer : null,
            token: token,
            webhookId: webhookId,
            encryptionKey: (encryptionKey != null && encryptionKey.trim().isNotEmpty) ? encryptionKey.trim() : null,
          );
        }
      }
    }
  } catch (_) {}

  // 2. Try URI parsing: e.g. adlos://bot?... or adlos://service?...
  if (raw.startsWith('adlos://bot') || raw.startsWith('adlos://service')) {
    try {
      final uri = Uri.parse(raw);
      final name = uri.queryParameters['name'] ?? 'Bot';
      final rawId = uri.queryParameters['id'] ?? uri.queryParameters['bot_id'];
      final id = (rawId != null && rawId.isNotEmpty)
          ? rawId
          : 'bot_${name.toLowerCase().replaceAll(RegExp(r"[^a-z0-9_]"), "_")}';
      final url = uri.queryParameters['url'] ?? uri.queryParameters['webhook_url'] ?? '';
      final homeServer = uri.queryParameters['home_server'] ?? uri.queryParameters['homeServer'] ?? uri.queryParameters['server'];
      final token = uri.queryParameters['token'] ?? uri.queryParameters['bot_token'];
      final webhookId = uri.queryParameters['webhook_id'];
      final key = uri.queryParameters['key'] ?? uri.queryParameters['encryption_key'];
      final rawGroupOnly = uri.queryParameters['group_only'] ?? uri.queryParameters['groupOnly'];
      final groupOnly = rawGroupOnly?.toLowerCase() == 'true' || rawGroupOnly == '1';

      return BotScanResult(
        id: id,
        name: name,
        url: url,
        homeServer: (homeServer != null && homeServer.isNotEmpty) ? homeServer : null,
        token: token,
        webhookId: webhookId,
        encryptionKey: key,
        groupOnly: groupOnly,
      );
    } catch (_) {}
  }

  // 3. Legacy URL parsing fallback (Home Assistant webhooks / endpoints)
  if (raw.startsWith('http://') || raw.startsWith('https://') || raw.startsWith('ws://') || raw.startsWith('wss://') || raw.startsWith('adlos://')) {
    try {
      final uri = Uri.parse(raw);
      final tokenParam = uri.queryParameters['token'] ?? uri.queryParameters['access_token'] ?? uri.queryParameters['ha_token'] ?? uri.queryParameters['auth'];
      final webhookIdParam = uri.queryParameters['webhook_id'] ?? uri.queryParameters['webhookId'];
      final encryptionKeyParam = uri.queryParameters['encryption_key'] ??
          uri.queryParameters['encryptionKey'] ??
          uri.queryParameters['key'] ??
          uri.queryParameters['crypto_key'];
      
      String? urlParam = uri.queryParameters['url'] ?? uri.queryParameters['ha_url'] ?? uri.queryParameters['server_url'] ?? uri.queryParameters['host'];
      if (urlParam != null && urlParam.isNotEmpty) {
        urlParam = Uri.decodeComponent(urlParam);
      }

      String? extractedUrl;
      if (urlParam != null && urlParam.isNotEmpty) {
        String formattedUrl = urlParam;
        if (!formattedUrl.startsWith('http://') && !formattedUrl.startsWith('https://')) {
          formattedUrl = 'https://$formattedUrl';
        }
        extractedUrl = formattedUrl.endsWith('/') ? formattedUrl.substring(0, formattedUrl.length - 1) : formattedUrl;
      } else if (raw.startsWith('http://') || raw.startsWith('https://')) {
        final origin = '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
        extractedUrl = origin;
      }

      if (tokenParam != null && tokenParam.isNotEmpty) {
        return BotScanResult(
          id: 'homeassistant_bot',
          name: uri.queryParameters['name'] ?? 'Home Assistant',
          url: extractedUrl ?? '',
          token: tokenParam,
          webhookId: webhookIdParam,
          encryptionKey: (encryptionKeyParam != null && encryptionKeyParam.trim().isNotEmpty) ? encryptionKeyParam.trim() : null,
        );
      }
    } catch (e) {
      debugPrint("Error parsing HA URL payload: $e");
    }
  }

  // 4. Raw JWT Token string fallback (Home Assistant Long Lived Access Tokens)
  if (raw.startsWith('eyJ') && !raw.contains(' ') && !raw.contains('\n') && raw.length >= 16) {
    String? extractedUrl;
    if (raw.contains('.')) {
      final parts = raw.split('.');
      if (parts.length == 3) {
        try {
          String normalizedPayload = parts[1];
          while (normalizedPayload.length % 4 != 0) {
            normalizedPayload += '=';
          }
          final decodedBytes = base64Url.decode(normalizedPayload);
          final payloadMap = jsonDecode(utf8.decode(decodedBytes));
          if (payloadMap is Map<String, dynamic>) {
            final iss = payloadMap['iss']?.toString() ?? '';
            if (iss.isNotEmpty && (iss.contains('.') || iss.startsWith('http://') || iss.startsWith('https://'))) {
              String formattedIss = iss;
              if (!formattedIss.startsWith('http://') && !formattedIss.startsWith('https://')) {
                formattedIss = 'https://$formattedIss';
              }
              extractedUrl = formattedIss.endsWith('/') ? formattedIss.substring(0, formattedIss.length - 1) : formattedIss;
            }
          }
        } catch (e) {
          debugPrint("JWT parse error: $e");
        }
      }
    }

    return BotScanResult(
      id: 'homeassistant_bot',
      name: 'Home Assistant',
      url: extractedUrl ?? '',
      token: raw,
    );
  }

  return null;
}
