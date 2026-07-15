import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';

class HAService {
  static Future<Map<String, String?>> getCredentials() async {
    final prefs = await SharedPreferences.getInstance();
    return {
      'url': prefs.getString('ha_url'),
      'token': prefs.getString('ha_token'),
    };
  }

  static Future<bool> saveCredentials(String url, String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('ha_url', url);
    await prefs.setString('ha_token', token);
    return true;
  }

  static Future<bool> callService(String service, {String? entityId}) async {
    final creds = await getCredentials();
    final urlStr = creds['url'];
    final token = creds['token'];

    if (urlStr == null || urlStr.isEmpty || token == null || token.isEmpty) {
      debugPrint("Home Assistant Credentials missing.");
      return false;
    }

    // Standardize URL
    String cleanUrl = urlStr.trim();
    if (cleanUrl.endsWith('/')) {
      cleanUrl = cleanUrl.substring(0, cleanUrl.length - 1);
    }

    // Extract domain and service name (e.g. "light.turn_on" -> domain: "light", service: "turn_on")
    final parts = service.split('.');
    if (parts.length != 2) {
      debugPrint("Invalid HA service format. Expected 'domain.service' (e.g., 'light.toggle').");
      return false;
    }
    final domain = parts[0];
    final serviceName = parts[1];

    final endpoint = Uri.parse('$cleanUrl/api/services/$domain/$serviceName');
    
    try {
      final bodyMap = <String, dynamic>{};
      if (entityId != null && entityId.isNotEmpty) {
        bodyMap['entity_id'] = entityId;
      }

      final response = await http.post(
        endpoint,
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(bodyMap),
      );

      debugPrint("Home Assistant API call response code: ${response.statusCode}");
      return response.statusCode == 200 || response.statusCode == 201;
    } catch (e) {
      debugPrint("Error calling Home Assistant API: $e");
      return false;
    }
  }

  static Future<String> processConversationText(String text) async {
    final creds = await getCredentials();
    final urlStr = creds['url'];
    final token = creds['token'];

    if (urlStr == null || urlStr.isEmpty || token == null || token.isEmpty) {
      return "Fehler: Home Assistant Zugangsdaten fehlen.";
    }

    final prefs = await SharedPreferences.getInstance();
    final agentId = prefs.getString('ha_agent_id') ?? 'conversation.google_ai_conversation';
    final conversationId = prefs.getString('ha_conversation_id');

    String cleanUrl = urlStr.trim();
    if (cleanUrl.endsWith('/')) {
      cleanUrl = cleanUrl.substring(0, cleanUrl.length - 1);
    }

    final endpoint = Uri.parse('$cleanUrl/api/conversation/process');

    try {
      final bodyMap = <String, dynamic>{
        'text': text,
      };
      if (agentId.isNotEmpty) {
        bodyMap['agent_id'] = agentId;
      }
      if (conversationId != null && conversationId.isNotEmpty) {
        bodyMap['conversation_id'] = conversationId;
      }

      final response = await http.post(
        endpoint,
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(bodyMap),
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        final plainSpeech = data['response']?['speech']?['plain']?['speech'];

        final returnedConvId = data['conversation_id'];
        if (returnedConvId != null && returnedConvId.toString().isNotEmpty) {
          await prefs.setString('ha_conversation_id', returnedConvId.toString());
        }

        return plainSpeech ?? "Aktion ausgeführt.";
      } else {
        return "Fehler von Home Assistant (Status-Code: ${response.statusCode})";
      }
    } catch (e) {
      return "Fehler bei der Kommunikation mit Home Assistant: $e";
    }
  }

  static Future<File> _getLocalFile() async {
    final directory = await getApplicationDocumentsDirectory();
    return File('${directory.path}/ha_local_messages.json');
  }

  static Future<List<Map<String, dynamic>>> getLocalMessages() async {
    try {
      final file = await _getLocalFile();
      if (!await file.exists()) return [];
      final content = await file.readAsString();
      final List<dynamic> decoded = jsonDecode(content);
      return decoded.map((m) => Map<String, dynamic>.from(m)).toList();
    } catch (e) {
      debugPrint("Error reading local HA messages: $e");
      return [];
    }
  }

  static Future<void> saveLocalMessages(List<Map<String, dynamic>> messages) async {
    try {
      final file = await _getLocalFile();
      await file.writeAsString(jsonEncode(messages));
    } catch (e) {
      debugPrint("Error saving local HA messages: $e");
    }
  }
}
