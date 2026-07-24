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

  static Future<String> _getSystemContext(String cleanUrl, String token) async {
    final template = """
[GESUNDHEIT & GARMIN]
- Body Battery: {{ states('sensor.garmin_connect_body_battery') }}
- Schlaf-Score: {{ states('sensor.garmin_connect_sleep_score') }}
- HRV Status: {{ states('sensor.garmin_connect_hrv_status') }}
- Letzte Aktivität: {{ states('sensor.garmin_connect_last_activity') }}
- Kalorien heute gegessen (NutriTracker): {{ states('sensor.nutritracker_kalorien_heute') }} kcal
- Aktivitätskalorien heute (Garmin): {{ states('sensor.garmin_connect_wellness_active_calories') }} kcal
- Kalorienbilanz heute: {% set eaten = states('sensor.nutritracker_kalorien_heute') | float(0) %}{% set burned = states('sensor.garmin_connect_wellness_active_calories') | float(0) + 1800 %}{% if eaten > burned %}Überschuss von {{ (eaten - burned) | round(0) }} kcal{% else %}Defizit von {{ (burned - eaten) | round(0) }} kcal{% endif %} (Gesamtverbrauch geschätzt auf {{ burned | round(0) }} kcal, gegessen {{ eaten | round(0) }} kcal).
- Kalorien gestern gegessen (NutriTracker): {{ states('input_text.nutritracker_kalorien_gestern') }} kcal
- Aktivitätskalorien gestern (Garmin): {{ states('input_text.garmin_kalorien_gestern') }} kcal
- Kalorienbilanz gestern: {% set eaten_g = states('input_text.nutritracker_kalorien_gestern') | float(0) %}{% set active_g = states('input_text.garmin_kalorien_gestern') | float(0) %}{% if eaten_g > 0 and active_g > 0 %}{% set burned_g = active_g + 1800 %}{% if eaten_g > burned_g %}Überschuss von {{ (eaten_g - burned_g) | round(0) }} kcal{% else %}Defizit von {{ (burned_g - eaten_g) | round(0) }} kcal{% endif %}{% else %}Keine Daten vorhanden{% endif %}.

[SICHERHEIT & HAUS]
- Alarmanlage: {{ states('input_boolean.alarmeinaus') }}
- Offene Türen/Fenster: {% set open_doors = states.binary_sensor | selectattr('attributes.device_class', 'defined') | selectattr('attributes.device_class', 'in', ['door', 'window']) | selectattr('state', 'eq', 'on') | map(attribute='name') | list %}{% if open_doors | length > 0 %}WARNUNG: Folgende Türen/Fenster sind OFFEN: {{ open_doors | join(', ') }}{% else %}Alle Türen und Fenster sind sicher verschlossen.{% endif %}
- Brennende Lichter: {{ states.light | selectattr('state', 'eq', 'on') | list | length }} Lichter sind an.
- Wetter: {{ states('weather.forecast_home') }}, {{ state_attr('weather.forecast_home', 'temperature') }}°C
- Anwesenheit Kai: {{ states('person.kai') }}
""";

    try {
      final uri = Uri.parse('$cleanUrl/api/template');
      final response = await http.post(
        uri,
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'template': template}),
      ).timeout(const Duration(seconds: 4));

      if (response.statusCode == 200) {
        return response.body;
      }
    } catch (e) {
      debugPrint("Error fetching general system context: $e");
    }
    return '';
  }

  static Future<String> _getCalendarContext(String cleanUrl, String token) async {
    final calendars = [
      'calendar.landkreis_gifhorn',
      'calendar.theodor_gatzlaff',
      'calendar.theodor_gatzlaff_hausaufgaben',
      'calendar.theodor_gatzlaff_prufungen',
      'calendar.feiertage_in_deutschland',
      'calendar.kai_gatzlaff_googlemail_com',
      'calendar.geburtstage',
      'calendar.familie',
    ];

    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final tomorrowEnd = DateTime(now.year, now.month, now.day + 2).subtract(const Duration(seconds: 1));

    final startStr = todayStart.toUtc().toIso8601String().split('.')[0] + 'Z';
    final endStr = tomorrowEnd.toUtc().toIso8601String().split('.')[0] + 'Z';

    final StringBuffer buffer = StringBuffer();
    buffer.writeln("[KALENDER-TERMINE FÜR HEUTE & MORGEN]");

    final List<Future<String>> futures = calendars.map((cal) async {
      try {
        final uri = Uri.parse('$cleanUrl/api/calendars/$cal?start=$startStr&end=$endStr');
        final response = await http.get(uri, headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        }).timeout(const Duration(seconds: 4));

        if (response.statusCode == 200) {
          final List<dynamic> events = jsonDecode(response.body);
          if (events.isEmpty) return '';

          final calName = cal.replaceFirst('calendar.', '');
          final StringBuffer calBuffer = StringBuffer();
          for (final ev in events) {
            final summary = ev['summary'] ?? 'Kein Titel';
            final startMap = ev['start'] ?? {};

            String dateStr = '';
            if (startMap.containsKey('date')) {
              dateStr = "${startMap['date']} (Ganztägig)";
            } else if (startMap.containsKey('dateTime')) {
              final dt = DateTime.tryParse(startMap['dateTime'])?.toLocal();
              if (dt != null) {
                dateStr = "${dt.day.toString().padLeft(2,'0')}.${dt.month.toString().padLeft(2,'0')}. um ${dt.hour.toString().padLeft(2,'0')}:${dt.minute.toString().padLeft(2,'0')}";
              }
            }
            calBuffer.writeln("- $summary ($calName): $dateStr");
          }
          return calBuffer.toString();
        }
      } catch (e) {
        debugPrint("Error fetching calendar $cal: $e");
      }
      return '';
    }).toList();

    final results = await Future.wait(futures);
    bool hasEvents = false;
    for (final res in results) {
      if (res.isNotEmpty) {
        buffer.write(res);
        hasEvents = true;
      }
    }

    if (!hasEvents) {
      buffer.writeln("Keine Termine für heute oder morgen.");
    }

    return buffer.toString();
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

    // Fetch system and calendar context in parallel to optimize speed
    String fullContext = "";
    try {
      final results = await Future.wait([
        _getSystemContext(cleanUrl, token),
        _getCalendarContext(cleanUrl, token),
      ]);
      fullContext = """
Versteckter Systemkontext für dich (Nutze diese Daten für deine Antwort, falls passend. Sei extrem hilfreich und kumpelhaft):

${results[0]}

${results[1]}
""";
    } catch (e) {
      debugPrint("Error fetching context: $e");
    }

    final endpoint = Uri.parse('$cleanUrl/api/conversation/process');

    try {
      final bodyMap = <String, dynamic>{
        'text': fullContext.isNotEmpty 
            ? "$fullContext\n\nHier ist die eigentliche Nachricht des Nutzers:\n\n$text"
            : text,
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
