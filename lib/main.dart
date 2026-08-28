import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pocketbase/pocketbase.dart';
import 'encryption_helper.dart';
import 'database_helper.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:path_provider/path_provider.dart';
import 'package:crypto/crypto.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:app_links/app_links.dart';
import 'package:local_auth/local_auth.dart';
import 'webrtc_call_manager.dart';
import 'call_screen.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:io';
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:zxing_lib/zxing.dart';
import 'package:zxing_lib/common.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:record/record.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:open_filex/open_filex.dart';
import 'package:video_compress/video_compress.dart';
import 'http_factory/http_factory.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'dart:ui';
import 'dart:convert';
import 'dart:async';
import 'package:http_parser/http_parser.dart';
import 'package:flutter/gestures.dart';
import 'dart:math';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
final StreamController<RecordModel> globalMessageStream = StreamController<RecordModel>.broadcast();
final StreamController<RecordModel> globalRoomStream = StreamController<RecordModel>.broadcast();

void _handleNotificationTap(String payload) async {
  try {
    final data = jsonDecode(payload);
    final roomId = data['roomId'];
    final roomName = data['roomName'];
    if (roomId != null && roomName != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final bgMyId = prefs.getString('my_contact_id') ?? myContactId;
      if (bgMyId.isNotEmpty) {
        myContactId = bgMyId;
      }
      final list = await getContacts();
      final contact = list.firstWhere(
        (c) => (c.id == 'homeassistant_bot' || c.isGroup) ? c.id == roomId : EncryptionHelper.deriveRoomId(bgMyId, c.id) == roomId,
        orElse: () => Contact(id: '', name: '', serverUrl: ''),
      );
      final roomServerUrl = contact.serverUrl.isEmpty ? serverUrl : contact.serverUrl;

      // Füge den Kontakt/Raum zu active_chats hinzu, damit er beim Zurückgehen im Chat-Tab erscheint
      if (contact.id.isNotEmpty) {
        final activeIds = prefs.getStringList('active_chats') ?? [];
        if (!activeIds.contains(contact.id)) {
          activeIds.add(contact.id);
          await prefs.setStringList('active_chats', activeIds);
        }
      }

      navigatorKey.currentState?.push(
        MaterialPageRoute(
            builder: (context) =>
                ChatRoomScreen(roomId: roomId, roomName: roomName, serverUrl: roomServerUrl)),
      );
    }
  } catch (e) {
    debugPrint("Notification Tap Error: $e");
  }
}

const int CALL_NOTIFICATION_ID = 99999;

void _handleCallAcceptFromNotification(String? payload) async {
  flutterLocalNotificationsPlugin.cancel(CALL_NOTIFICATION_ID);
  if (payload == null || payload.isEmpty) return;
  try {
    final data = jsonDecode(payload);
    final isVideo = data['isVideo'] == true;
    final callerName = data['callerName']?.toString() ?? 'Anrufer';
    final sdp = data['sdp']?.toString() ?? '';
    navigatorKey.currentState?.push(
      MaterialPageRoute(
        builder: (context) => CallScreen(
          isCaller: false,
          isVideo: isVideo,
          peerName: callerName,
          sdpOffer: sdp,
        ),
      ),
    );
  } catch (e) {
    debugPrint("Error handling call accept from notification: $e");
  }
}

void _handleCallRejectFromNotification(String? payload) async {
  flutterLocalNotificationsPlugin.cancel(CALL_NOTIFICATION_ID);
  WebRTCCallManager().rejectCall();
}

String serverUrl = 'https://pocket.nextbee.org';

PocketBase pb = PocketBase(
  serverUrl,
  httpClientFactory: getHttpClientFactory(),
);

class PocketBaseManager {
  static final Map<String, PocketBase> _clients = {};

  static PocketBase getClient(String url) {
    if (url.isEmpty) return pb;
    if (!_clients.containsKey(url)) {
      _clients[url] = PocketBase(
        url,
        httpClientFactory: getHttpClientFactory(),
      );
    }
    return _clients[url]!;
  }
}
final FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin =
    FlutterLocalNotificationsPlugin();

String myUsername = "";
List<String> myUsernameHistory = [];
String myContactId = "";

String getSavedUsername(SharedPreferences prefs) {
  final u = prefs.getString('username');
  if (u != null && u.trim().isNotEmpty) return u.trim();
  final myU = prefs.getString('my_username');
  if (myU != null && myU.trim().isNotEmpty) return myU.trim();
  return myUsername.trim();
}

bool isMeSender(String sender, [SharedPreferences? prefs]) {
  if (sender.isEmpty) return false;
  final s = sender.trim().toLowerCase();
  if (s == 'du') return true;
  if (myUsername.isNotEmpty && s == myUsername.trim().toLowerCase()) return true;
  if (myContactId.isNotEmpty && s == myContactId.trim().toLowerCase()) return true;
  if (myUsernameHistory.any((h) => h.trim().toLowerCase() == s)) return true;
  if (prefs != null) {
    final curU = getSavedUsername(prefs).toLowerCase();
    if (curU.isNotEmpty && s == curU) return true;
    final curId = (prefs.getString('my_contact_id') ?? '').trim().toLowerCase();
    if (curId.isNotEmpty && s == curId) return true;
  }
  return false;
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  
  if (!kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS)) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }

  final prefs = await SharedPreferences.getInstance();
  serverUrl = prefs.getString('server_url') ?? 'https://pocket.nextbee.org';
  pb = PocketBase(
    serverUrl,
    httpClientFactory: getHttpClientFactory(),
  );

  final isAndroid = !kIsWeb && Platform.isAndroid;
  String? initialRoutePayload;

  if (isAndroid) {
    try {
      var status = await Permission.notification.status;
      if (!status.isGranted) {
        await Permission.notification.request();
      }
      var batteryStatus = await Permission.ignoreBatteryOptimizations.status;
      if (!batteryStatus.isGranted) {
        await Permission.ignoreBatteryOptimizations.request();
      }
    } catch (e) {
      debugPrint("Rechte-Abfrage Fehler: $e");
    }

    try {
      const AndroidInitializationSettings initializationSettingsAndroid =
          AndroidInitializationSettings('@mipmap/launcher_icon');
      const InitializationSettings initializationSettings = InitializationSettings(
        android: initializationSettingsAndroid,
      );
      await flutterLocalNotificationsPlugin.initialize(
        initializationSettings,
        onDidReceiveNotificationResponse: (NotificationResponse response) {
          final payload = response.payload;
          final actionId = response.actionId;
          if (actionId == 'action_call_accept') {
            _handleCallAcceptFromNotification(payload);
          } else if (actionId == 'action_call_reject') {
            _handleCallRejectFromNotification(payload);
          } else if (payload != null && payload.isNotEmpty) {
            _handleNotificationTap(payload);
          }
        },
      );

      final NotificationAppLaunchDetails? notificationAppLaunchDetails =
          await flutterLocalNotificationsPlugin.getNotificationAppLaunchDetails();
          
      if (notificationAppLaunchDetails?.didNotificationLaunchApp ?? false) {
        initialRoutePayload = notificationAppLaunchDetails?.notificationResponse?.payload;
      }

      final AndroidNotificationChannel chatChannel = AndroidNotificationChannel(
        'adlos_chat_notifications_v4',
        'Adlos Benachrichtigungen',
        description: 'Benachrichtigungen mit Ton & Vibration für neue Chat-Nachrichten und Termine',
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
        vibrationPattern: Int64List.fromList([0, 250, 200, 250]),
        audioAttributesUsage: AudioAttributesUsage.notification,
      );

      final AndroidNotificationChannel callChannel = AndroidNotificationChannel(
        'adlos_calls_channel_v2',
        'Adlos Anrufe',
        description: 'Eingehende Sprach- und Videoanrufe mit Klingelton & Vibration',
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
        vibrationPattern: Int64List.fromList([0, 1000, 1000, 1000, 1000, 1000]),
        audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
      );

      const AndroidNotificationChannel foregroundChannel = AndroidNotificationChannel(
        'adlos_foreground_service',
        'Adlos Hintergrunddienst',
        description: 'Hintergrund-Synchronisation für neue Nachrichten',
        importance: Importance.low,
        playSound: false,
        enableVibration: false,
      );

      final AndroidFlutterLocalNotificationsPlugin? androidImplementation =
          flutterLocalNotificationsPlugin.resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      
      if (androidImplementation != null) {
        try {
          await androidImplementation.deleteNotificationChannel('adlos_chat_notifications');
          await androidImplementation.deleteNotificationChannel('adlos_chat_notifications_v3');
        } catch (_) {}
        await androidImplementation.createNotificationChannel(chatChannel);
        await androidImplementation.createNotificationChannel(callChannel);
        await androidImplementation.createNotificationChannel(foregroundChannel);
        await androidImplementation.requestNotificationsPermission();
      }
    } catch (e) {
      debugPrint("Benachrichtigungen Fehler: $e");
    }
  }

  if (kIsWeb) {
    // Web session policy: Closing/restarting browser clears session and requires fresh QR pairing
    await prefs.remove('username');
    await prefs.remove('my_contact_id');
    myUsername = "";
    myContactId = "";
  } else {
    myUsername = prefs.getString('username') ?? "";
    myUsernameHistory = prefs.getStringList('username_history') ?? [];
    myContactId = prefs.getString('my_contact_id') ?? "";

    if (myUsername.isNotEmpty && myContactId.isEmpty) {
      final random = Random.secure();
      const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
      myContactId = List.generate(15, (index) => chars[random.nextInt(chars.length)]).join();
      await prefs.setString('my_contact_id', myContactId);
    }
  }

  if (isAndroid) {
    try {
      await initializeBackgroundService();
    } catch (e) {
      debugPrint("Service Start Fehler: $e");
    }
  }

  runApp(FamilyChatApp(initialRoutePayload: initialRoutePayload));
}

// --- KONTAKT MODELL & UTILS ---
class HomeAssistantScanResult {
  final String? url;
  final String token;
  final String? webhookId;

  HomeAssistantScanResult({this.url, required this.token, this.webhookId});
}

HomeAssistantScanResult? _parseHomeAssistantPayload(String scannedData) {
  var raw = scannedData.trim();
  if (raw.startsWith('"') && raw.endsWith('"') && raw.length > 2) {
    raw = raw.substring(1, raw.length - 1).trim();
  }
  if (raw.startsWith("'") && raw.endsWith("'") && raw.length > 2) {
    raw = raw.substring(1, raw.length - 1).trim();
  }
  if (raw.isEmpty) return null;

  // Exclude Adlos specific non-HA payloads
  if (raw.startsWith('ADLOS_PAIR:') ||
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
      final url = parsed['url']?.toString() ?? parsed['ha_url']?.toString() ?? parsed['server_url']?.toString() ?? parsed['host']?.toString();
      final token = parsed['token']?.toString() ?? parsed['ha_token']?.toString() ?? parsed['access_token']?.toString() ?? parsed['jwt']?.toString();
      final webhookId = parsed['webhook_id']?.toString() ?? parsed['webhookId']?.toString();

      if (type == 'adlos_ha' || type == 'home_assistant' || type == 'homeassistant' || action == 'adlos_ha') {
        if (token != null && token.isNotEmpty) {
          return HomeAssistantScanResult(url: url, token: token, webhookId: webhookId);
        }
      }
    }
  } catch (_) {}

  // 2. Try URL parsing: e.g. http://..., https://..., adlos://connect?url=...&webhook_id=...&token=...
  if (raw.startsWith('http://') || raw.startsWith('https://') || raw.startsWith('ws://') || raw.startsWith('wss://') || raw.startsWith('adlos://')) {
    try {
      final uri = Uri.parse(raw);
      final tokenParam = uri.queryParameters['token'] ?? uri.queryParameters['access_token'] ?? uri.queryParameters['ha_token'] ?? uri.queryParameters['auth'];
      final webhookIdParam = uri.queryParameters['webhook_id'] ?? uri.queryParameters['webhookId'];
      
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
        return HomeAssistantScanResult(url: extractedUrl, token: tokenParam, webhookId: webhookIdParam);
      }
    } catch (e) {
      debugPrint("Error parsing HA URL payload: $e");
    }
  }

  // 3. Raw JWT Token string fallback (Home Assistant Long Lived Access Tokens are 3-part JWTs starting with eyJ)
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

    return HomeAssistantScanResult(url: extractedUrl, token: raw);
  }

  return null;
}

Future<void> registerUserWithHomeAssistant({
  required String haUrl,
  required String haToken,
  String? webhookId,
}) async {
  final cleanUrl = haUrl.endsWith('/') ? haUrl.substring(0, haUrl.length - 1) : haUrl;
  if (cleanUrl.isEmpty || haToken.isEmpty) return;

  final prefs = await SharedPreferences.getInstance();
  final contactId = (prefs.getString('my_contact_id') ?? myContactId).trim();
  final name = getSavedUsername(prefs);
  if (contactId.isEmpty) return;

  final regMap = {
    'contact_id': contactId,
    'name': name.isNotEmpty ? name : 'Adlos User',
  };
  final payload = jsonEncode(regMap);

  // a) HTTP POST an /api/services/adlos/register_user mit Header Authorization: Bearer $finalToken
  try {
    final endpoint = Uri.parse('$cleanUrl/api/services/adlos/register_user');
    final resp = await http.post(
      endpoint,
      headers: {
        'Authorization': 'Bearer $haToken',
        'Content-Type': 'application/json',
      },
      body: payload,
    ).timeout(const Duration(seconds: 6));
    debugPrint("HA Registration (/api/services/adlos/register_user): Status ${resp.statusCode}");
  } catch (e) {
    debugPrint("HA Registration service call warning: $e");
  }

  // b) Falls im gescannten QR-Code eine webhookId vorhanden ist: POST an /api/webhook/$webhookId
  final effectiveWebhookId = (webhookId != null && webhookId.isNotEmpty)
      ? webhookId
      : (prefs.getString('ha_webhook_id') ?? '');

  if (effectiveWebhookId.isNotEmpty) {
    try {
      final webhookEndpoint = Uri.parse('$cleanUrl/api/webhook/$effectiveWebhookId');
      final resp = await http.post(
        webhookEndpoint,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'type': 'register_user',
          'contact_id': contactId,
          'name': name.isNotEmpty ? name : 'Adlos User',
        }),
      ).timeout(const Duration(seconds: 6));
      debugPrint("HA Registration (/api/webhook/$effectiveWebhookId): Status ${resp.statusCode}");
    } catch (e) {
      debugPrint("HA Registration webhook call warning: $e");
    }
  }
}

bool _isGenericHaPingResponse(String str) {
  final s = str.trim();
  if (s.isEmpty) return true;
  if (s.contains("Befehl ''") || s.contains("Befehl \"\"")) return true;
  if (s.startsWith("Befehl ") && s.contains("ausgeführt")) return true;
  return false;
}

String _extractTextFromHaJson(dynamic item) {
  if (item == null) return '';
  if (item is String) {
    final str = item.trim();
    if (!_isGenericHaPingResponse(str)) {
      return str;
    }
    return '';
  }
  if (item is Map<String, dynamic>) {
    if (item.containsKey('notification') && item['notification'] != null) {
      final res = _extractTextFromHaJson(item['notification']);
      if (res.isNotEmpty) return res;
    }
    if (item.containsKey('data') && item['data'] != null) {
      final res = _extractTextFromHaJson(item['data']);
      if (res.isNotEmpty) return res;
    }
    if (item.containsKey('payload') && item['payload'] != null) {
      final res = _extractTextFromHaJson(item['payload']);
      if (res.isNotEmpty) return res;
    }

    final candidates = [
      item['text'],
      item['message'],
      item['content'],
      item['response'],
      item['payload'],
      item['title'],
      item['speech'],
    ];

    for (final cand in candidates) {
      if (cand != null && cand.toString().trim().isNotEmpty) {
        final str = cand.toString().trim();
        if (!_isGenericHaPingResponse(str)) {
          return str;
        }
      }
    }
  }
  return '';
}

String _extractMediaFromHaJson(dynamic item) {
  if (item == null) return '';
  if (item is String) {
    final s = item.trim();
    final lower = s.toLowerCase();
    if (lower.startsWith('data:image/') ||
        lower.startsWith('data:video/') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.contains('/api/camera_proxy/') ||
        lower.startsWith('camera.')) {
      return s;
    }
    return '';
  }
  if (item is Map) {
    // 1. Direct keys
    final directKeys = [
      'image',
      'photo',
      'picture',
      'media_url',
      'file_url',
      'file',
      'url',
      'video',
      'camera',
      'entity_id',
    ];
    for (final k in directKeys) {
      if (item.containsKey(k) && item[k] != null) {
        final val = item[k];
        if (val is String && val.trim().isNotEmpty) {
          final trimmed = val.trim();
          if (k == 'entity_id' || k == 'camera') {
            if (trimmed.toLowerCase().startsWith('camera.')) {
              return trimmed;
            }
          } else {
            return trimmed;
          }
        } else if (val is Map) {
          final extracted = _extractMediaFromHaJson(val);
          if (extracted.isNotEmpty) return extracted;
        }
      }
    }

    // 2. String fields that could contain a camera entity or URL
    final stringCandidates = ['text', 'message', 'title', 'body', 'description'];
    for (final k in stringCandidates) {
      if (item.containsKey(k) && item[k] != null) {
        final val = item[k];
        if (val is String && val.trim().isNotEmpty) {
          final trimmed = val.trim();
          final lower = trimmed.toLowerCase();
          if (lower.startsWith('camera.') ||
              lower.contains('/api/camera_proxy/') ||
              lower.startsWith('data:image/') ||
              lower.endsWith('.jpg') ||
              lower.endsWith('.jpeg') ||
              lower.endsWith('.png') ||
              lower.endsWith('.webp') ||
              lower.endsWith('.gif') ||
              lower.endsWith('.mp4')) {
            return trimmed;
          }
        }
      }
    }

    // 3. Nested containers: data, notification, attachment, payload, event, params
    final containerKeys = ['data', 'attachment', 'notification', 'payload', 'params', 'event'];
    for (final c in containerKeys) {
      if (item.containsKey(c) && item[c] != null) {
        final extracted = _extractMediaFromHaJson(item[c]);
        if (extracted.isNotEmpty) return extracted;
      }
    }
  }
  return '';
}

Future<String> _downloadAndSaveMediaFile(
  String rawMedia, {
  String? roomId,
  String? recordId,
  String? roomKey,
}) async {
  final trimmed = rawMedia.trim();
  if (trimmed.isEmpty) return '';

  // 1. Local file path check (non-web only)
  if (!kIsWeb) {
    final cleanPath = trimmed.startsWith('file://') ? trimmed.replaceFirst('file://', '') : trimmed;
    if (cleanPath.startsWith('/') && File(cleanPath).existsSync()) {
      return cleanPath;
    }
  }

  // 2. Base64 data URI check
  if (trimmed.startsWith('data:image/') || trimmed.startsWith('data:video/') || trimmed.startsWith('data:')) {
    if (kIsWeb) return trimmed;
    try {
      final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
      final fileId = recordId ?? 'media_${DateTime.now().millisecondsSinceEpoch}';
      final commaIdx = trimmed.indexOf(',');
      final b64Str = commaIdx != -1 ? trimmed.substring(commaIdx + 1) : trimmed;
      final bytes = base64Decode(b64Str);
      final isVideo = trimmed.contains('video');
      final ext = isVideo ? 'mp4' : 'jpg';
      final targetFile = File('$mediaDir/${fileId}_snapshot.$ext');
      await targetFile.writeAsBytes(bytes);
      return targetFile.path;
    } catch (e) {
      debugPrint("Error decoding base64 data URI: $e");
    }
  }

  // 3. Resolve Home Assistant / relative URLs
  final prefs = await SharedPreferences.getInstance();
  final haUrl = (prefs.getString('ha_url') ?? '').trim();
  final haToken = (prefs.getString('ha_token') ?? '').trim();
  final cleanHaUrl = haUrl.endsWith('/') ? haUrl.substring(0, haUrl.length - 1) : haUrl;

  String targetUrl = trimmed;
  if (targetUrl.toLowerCase().startsWith('camera.')) {
    targetUrl = '$cleanHaUrl/api/camera_proxy/$targetUrl';
  } else if (targetUrl.startsWith('/')) {
    targetUrl = '$cleanHaUrl$targetUrl';
  } else if (!targetUrl.startsWith('http://') && !targetUrl.startsWith('https://')) {
    if (cleanHaUrl.isNotEmpty && (targetUrl.startsWith('api/') || targetUrl.startsWith('local/'))) {
      targetUrl = '$cleanHaUrl/$targetUrl';
    }
  }

  if (!targetUrl.startsWith('http://') && !targetUrl.startsWith('https://')) {
    return '';
  }

  if (kIsWeb) {
    return targetUrl;
  }

  try {
    final headers = <String, String>{};
    if (haToken.isNotEmpty && (targetUrl.contains('/api/') || (cleanHaUrl.isNotEmpty && targetUrl.startsWith(cleanHaUrl)))) {
      headers['Authorization'] = 'Bearer $haToken';
    }

    var resp = await http.get(Uri.parse(targetUrl), headers: headers);
    if (resp.statusCode == 401 && haToken.isNotEmpty && !headers.containsKey('Authorization')) {
      headers['Authorization'] = 'Bearer $haToken';
      resp = await http.get(Uri.parse(targetUrl), headers: headers);
    }

    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      Uint8List bytes = resp.bodyBytes;
      final isPlainImage = (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) || // JPEG
                           (bytes.length >= 4 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) || // PNG
                           (bytes.length >= 3 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) || // GIF
                           (bytes.length >= 4 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46); // WEBP

      if (!isPlainImage) {
        String effectiveKey = roomKey ?? '';
        if (effectiveKey.isEmpty && roomId != null && roomId.isNotEmpty) {
          effectiveKey = await EncryptionHelper.getRoomKey(roomId);
        }
        if (effectiveKey.isNotEmpty) {
          try {
            bytes = EncryptionHelper.decryptBytes(bytes, effectiveKey);
          } catch (_) {}
        }
      }

      final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
      final fileId = recordId ?? 'media_${DateTime.now().millisecondsSinceEpoch}';
      final isVideo = targetUrl.toLowerCase().endsWith('.mp4') || targetUrl.toLowerCase().endsWith('.mov');
      final ext = isVideo ? 'mp4' : 'jpg';
      final targetFile = File('$mediaDir/${fileId}_snapshot.$ext');
      await targetFile.writeAsBytes(bytes);
      return targetFile.path;
    } else {
      debugPrint("HTTP media download failed with status ${resp.statusCode} for $targetUrl");
    }
  } catch (e) {
    debugPrint("Error downloading media from $targetUrl: $e");
  }

  return '';
}

Future<void> _showHomeAssistantSetupModal(
  BuildContext context,
  HomeAssistantScanResult scanResult, {
  Function(String url)? onComplete,
}) async {
  final TextEditingController urlController = TextEditingController(
    text: scanResult.url ?? '',
  );
  final TextEditingController tokenController = TextEditingController(
    text: scanResult.token,
  );

  bool isTesting = false;

  await showDialog(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.home_outlined, color: Color(0xFF03A9F4), size: 28),
            SizedBox(width: 10),
            Expanded(child: Text('Home Assistant verknüpfen', style: TextStyle(fontSize: 18))),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Home Assistant Access Token erkannt! Gib bitte die Server-Adresse deines Home Assistant ein:',
                style: TextStyle(fontSize: 14, color: Colors.white70),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: urlController,
                decoration: const InputDecoration(
                  labelText: 'Home Assistant Host-URL',
                  hintText: 'https://...',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.link),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: tokenController,
                obscureText: true,
                maxLines: 1,
                decoration: const InputDecoration(
                  labelText: 'Access Token (LLAT)',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.key),
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                icon: isTesting
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.wifi_find),
                label: Text(isTesting ? 'Prüfe Verbindung...' : 'Verbindung testen'),
                onPressed: isTesting
                    ? null
                    : () async {
                        setDialogState(() { isTesting = true; });
                        final testUrl = urlController.text.trim();
                        final testToken = tokenController.text.trim();
                        final cleanUrl = testUrl.endsWith('/') ? testUrl.substring(0, testUrl.length - 1) : testUrl;
                        final webhookId = scanResult.webhookId;

                        try {
                          bool success = false;
                          String successMsg = '✅ Verbindung zu Home Assistant erfolgreich!';

                          if (webhookId != null && webhookId.isNotEmpty) {
                            try {
                              final webhookEndpoint = Uri.parse('$cleanUrl/api/webhook/$webhookId');
                              final res = await http.post(
                                webhookEndpoint,
                                headers: {'Content-Type': 'application/json'},
                                body: jsonEncode({'type': 'ping', 'token': testToken}),
                              ).timeout(const Duration(seconds: 5));

                              if (res.statusCode >= 200 && res.statusCode < 300) {
                                success = true;
                                successMsg = '✅ Verbindung zum Home Assistant Webhook erfolgreich!';
                              }
                            } catch (_) {}
                          }

                          if (!success) {
                            final endpoint = Uri.parse('$cleanUrl/api/');
                            final res = await http.get(
                              endpoint,
                              headers: {'Authorization': 'Bearer $testToken'},
                            ).timeout(const Duration(seconds: 5));

                            if (res.statusCode == 200) {
                              success = true;
                            } else if (res.statusCode == 401) {
                              // Try webhook with testToken as webhook ID if 401 returned
                              try {
                                final webhookEndpoint = Uri.parse('$cleanUrl/api/webhook/$testToken');
                                final resWebhook = await http.post(
                                  webhookEndpoint,
                                  headers: {'Content-Type': 'application/json'},
                                  body: jsonEncode({'type': 'ping', 'token': testToken}),
                                ).timeout(const Duration(seconds: 5));

                                if (resWebhook.statusCode >= 200 && resWebhook.statusCode < 300) {
                                  success = true;
                                  successMsg = '✅ Verbindung zum Home Assistant Webhook erfolgreich!';
                                }
                              } catch (_) {}
                            }
                          }

                          if (context.mounted) {
                            if (success) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  backgroundColor: Colors.green,
                                  content: Text(successMsg),
                                ),
                              );
                            } else {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  backgroundColor: Colors.orangeAccent,
                                  content: Text('⚠️ Antworte mit Status 401. Token/URL prüfen.'),
                                ),
                              );
                            }
                          }
                        } catch (e) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                backgroundColor: Colors.redAccent,
                                content: Text('❌ Keine Verbindung: $e'),
                              ),
                            );
                          }
                        } finally {
                          setDialogState(() { isTesting = false; });
                        }
                      },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Abbrechen', style: TextStyle(color: Colors.grey)),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.check),
            label: const Text('Verbinden & Chat öffnen'),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF03A9F4)),
            onPressed: () async {
              final finalUrl = urlController.text.trim();
              final finalToken = tokenController.text.trim();
              final cleanUrl = finalUrl.endsWith('/') ? finalUrl.substring(0, finalUrl.length - 1) : finalUrl;

              if (cleanUrl.isEmpty || finalToken.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Bitte URL und Token ausfüllen!')),
                );
                return;
              }

              final prefs = await SharedPreferences.getInstance();
              await prefs.setBool('ha_bot_deleted', false);
              await prefs.setString('ha_url', cleanUrl);
              await prefs.setString('ha_token', finalToken);
              if (scanResult.webhookId != null && scanResult.webhookId!.isNotEmpty) {
                await prefs.setString('ha_webhook_id', scanResult.webhookId!);
              } else {
                await prefs.remove('ha_webhook_id');
              }
              await prefs.setBool('ha_chat_enabled', true);

              await addContact('homeassistant_bot', 'Home Assistant', cleanUrl, isGroup: false);
              final activeIds = prefs.getStringList('active_chats') ?? [];
              if (!activeIds.contains('homeassistant_bot')) {
                activeIds.add('homeassistant_bot');
                await prefs.setStringList('active_chats', activeIds);
              }

              // Automatische Registrierung bei Home Assistant
              registerUserWithHomeAssistant(
                haUrl: cleanUrl,
                haToken: finalToken,
                webhookId: scanResult.webhookId,
              );

              Navigator.pop(dialogContext);
              if (onComplete != null) {
                onComplete(cleanUrl);
              }
            },
          ),
        ],
      ),
    ),
  );
}

class Contact {
  final String id;
  final String name;
  final String serverUrl;
  final bool isGroup;
  final String? avatarBase64;
  final bool isSelf;
  final String creatorId;

  Contact({
    required this.id,
    required this.name,
    required this.serverUrl,
    this.isGroup = false,
    this.avatarBase64,
    this.isSelf = false,
    this.creatorId = '',
  });

  factory Contact.fromJson(Map<String, dynamic> json) {
    return Contact(
      id: json['id'] ?? '',
      name: json['name'] ?? '',
      serverUrl: json['server_url'] ?? '',
      isGroup: json['is_group'] ?? false,
      avatarBase64: json['avatar_base64'],
      isSelf: json['is_self'] ?? false,
      creatorId: json['creator_id'] ?? '',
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
  };
}

Future<void> syncCloudVault() async {
  // Pure local storage - no cloud vault on server to ensure 100% ephemeral zero-storage
  return;
}

Future<List<Contact>> getContacts() async {
  final prefs = await SharedPreferences.getInstance();
  final String? jsonStr = prefs.getString('contacts_list');
  List<Contact> list = [];
  if (jsonStr != null && jsonStr.isNotEmpty) {
    try {
      final List decoded = jsonDecode(jsonStr);
      list = decoded.map((e) => Contact.fromJson(e)).toList();
    } catch (_) {}
  }

  final savedMyId = prefs.getString('my_contact_id') ?? myContactId;
  final savedMyName = prefs.getString('username') ?? myUsername;
  final currentServer = prefs.getString('server_url') ?? serverUrl;

  if (savedMyId.isNotEmpty) {
    final selfName = savedMyName.isNotEmpty ? '$savedMyName (Du)' : 'Notizen (Du)';
    final selfIndex = list.indexWhere((c) => c.id == savedMyId || c.isSelf);
    final myAvatar = prefs.getString('my_avatar_base64');
    final selfContact = Contact(
      id: savedMyId,
      name: selfName,
      serverUrl: currentServer,
      isGroup: false,
      avatarBase64: myAvatar ?? (selfIndex >= 0 ? list[selfIndex].avatarBase64 : null),
      isSelf: true,
    );

    if (selfIndex >= 0) {
      list[selfIndex] = selfContact;
    } else {
      list.insert(0, selfContact);
    }
  }

  final isHaDeleted = prefs.getBool('ha_bot_deleted') ?? false;
  final haToken = (prefs.getString('ha_token') ?? '').trim();
  final haUrl = (prefs.getString('ha_url') ?? '').trim();
  final isHaConfigured = haToken.isNotEmpty && !isHaDeleted;

  if (isHaConfigured) {
    final haIndex = list.indexWhere((c) => c.id == 'homeassistant_bot');
    if (haIndex >= 0) {
      list[haIndex] = Contact(
        id: 'homeassistant_bot',
        name: 'Home Assistant',
        serverUrl: haUrl.isNotEmpty ? haUrl : currentServer,
        isGroup: false,
        avatarBase64: list[haIndex].avatarBase64,
        isSelf: false,
      );
    }
  } else {
    list.removeWhere((c) => c.id == 'homeassistant_bot');
  }

  return list;
}

Future<void> saveContacts(List<Contact> contacts) async {
  final prefs = await SharedPreferences.getInstance();
  final jsonStr = jsonEncode(contacts.where((c) => !c.isSelf).map((e) => e.toJson()).toList());
  await prefs.setString('contacts_list', jsonStr);
  syncCloudVault();
}

Future<void> removeContact(String id) async {
  final contacts = await getContacts();
  contacts.removeWhere((c) => c.id == id);
  await saveContacts(contacts);
}

Future<Contact?> getContactById(String id) async {
  final contacts = await getContacts();
  for (final c in contacts) {
    if (c.id == id) return c;
  }
  return null;
}

ImageProvider? getAvatarProvider(Contact contact) {
  if (contact.avatarBase64 != null && contact.avatarBase64!.isNotEmpty) {
    try {
      return MemoryImage(base64Decode(contact.avatarBase64!));
    } catch (e) {
      debugPrint("Error decoding base64 avatar: $e");
    }
  }
  return null;
}

Future<String?> _pickAvatarAsBase64({ImageSource source = ImageSource.gallery}) async {
  try {
    if (!kIsWeb && Platform.isAndroid && source == ImageSource.camera) {
      final status = await Permission.camera.request();
      if (status.isDenied || status.isPermanentlyDenied) return null;
    }
    final picker = ImagePicker();
    final XFile? image = await picker.pickImage(
      source: source,
      maxWidth: 256,
      maxHeight: 256,
      imageQuality: 70,
    );
    if (image == null) return null;
    final bytes = await image.readAsBytes();
    return base64Encode(bytes);
  } catch (e) {
    debugPrint("Fehler beim Auswählen des Profilfotos: $e");
    return null;
  }
}

Future<void> updateMyAvatar(String base64Image) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString('my_avatar_base64', base64Image);

  final contacts = await getContacts();
  final nonGroupContacts = contacts.where((c) => !c.isGroup && !c.isSelf && c.id != 'homeassistant_bot' && c.id != myContactId).toList();
  final groupContacts = contacts.where((c) => c.isGroup).toList();

  final mySenderName = getSavedUsername(prefs);
  final effectiveSender = mySenderName.isNotEmpty ? mySenderName : (myUsername.isNotEmpty ? myUsername : 'Du');
  final currentServer = prefs.getString('server_url') ?? serverUrl;

  Uint8List rawAvatarBytes;
  try {
    rawAvatarBytes = base64Decode(base64Image);
  } catch (_) {
    rawAvatarBytes = Uint8List(0);
  }

  for (final contact in nonGroupContacts) {
    final directRoomId = EncryptionHelper.deriveRoomId(myContactId, contact.id);
    final directKey = (await EncryptionHelper.getRoomKey(directRoomId)) ??
                      EncryptionHelper.deriveDeterministicRoomKey(directRoomId);

    final payload = {
      'action': 'avatar_update',
      'contact_id': myContactId,
      'name': effectiveSender,
    };
    final jsonPayload = jsonEncode(payload);
    final encrypted = directKey.isNotEmpty
        ? EncryptionHelper.encryptText(jsonPayload, directKey)
        : jsonPayload;

    final targetPb = (contact.serverUrl.isNotEmpty && contact.serverUrl != currentServer)
        ? PocketBase(contact.serverUrl)
        : PocketBase(currentServer);

    try {
      final List<http.MultipartFile> files = [];
      if (rawAvatarBytes.isNotEmpty) {
        final encryptedBytes = directKey.isNotEmpty
            ? EncryptionHelper.encryptBytes(rawAvatarBytes, directKey)
            : rawAvatarBytes;
        files.add(http.MultipartFile.fromBytes(
          'file',
          encryptedBytes,
          filename: 'avatar.jpg',
          contentType: MediaType('image', 'jpeg'),
        ));
      }

      await targetPb.collection('messages').create(
        body: {
          'room': directRoomId,
          'type': 'avatar_update',
          'text': encrypted,
          'sender': effectiveSender,
        },
        files: files,
      );
      debugPrint("avatar_update erfolgreich an ${contact.name} gesendet!");
    } catch (e) {
      debugPrint("Fehler beim Senden von avatar_update an ${contact.name}: $e");
    }
  }

  for (final group in groupContacts) {
    final groupKey = (await EncryptionHelper.getRoomKey(group.id)) ?? '';
    final payload = {
      'action': 'avatar_update',
      'contact_id': myContactId,
      'name': effectiveSender,
    };
    final jsonPayload = jsonEncode(payload);
    final encrypted = groupKey.isNotEmpty
        ? EncryptionHelper.encryptText(jsonPayload, groupKey)
        : jsonPayload;

    final targetPb = (group.serverUrl.isNotEmpty && group.serverUrl != currentServer)
        ? PocketBase(group.serverUrl)
        : PocketBase(currentServer);

    try {
      final List<http.MultipartFile> files = [];
      if (rawAvatarBytes.isNotEmpty && groupKey.isNotEmpty) {
        final encryptedBytes = EncryptionHelper.encryptBytes(rawAvatarBytes, groupKey);
        files.add(http.MultipartFile.fromBytes(
          'file',
          encryptedBytes,
          filename: 'avatar.jpg',
          contentType: MediaType('image', 'jpeg'),
        ));
      }

      await targetPb.collection('messages').create(
        body: {
          'room': group.id,
          'type': 'avatar_update',
          'text': encrypted,
          'sender': effectiveSender,
        },
        files: files,
      );
      debugPrint("avatar_update erfolgreich an Gruppe ${group.name} gesendet!");
    } catch (e) {
      debugPrint("Fehler beim Senden von avatar_update an Gruppe ${group.name}: $e");
    }
  }

  try {
    final syncRoom = 'sync_$myContactId';
    final syncPb = PocketBase(currentServer);
    final List<http.MultipartFile> syncFiles = [];
    if (rawAvatarBytes.isNotEmpty) {
      syncFiles.add(http.MultipartFile.fromBytes(
        'file',
        rawAvatarBytes,
        filename: 'avatar.jpg',
        contentType: MediaType('image', 'jpeg'),
      ));
    }
    await syncPb.collection('messages').create(
      body: {
        'room': syncRoom,
        'type': 'avatar_update',
        'text': jsonEncode({
          'action': 'avatar_update',
          'contact_id': myContactId,
          'name': effectiveSender,
        }),
        'sender': effectiveSender,
      },
      files: syncFiles,
    );
    debugPrint("avatar_update an eigene Sync-Geräte gesendet!");
  } catch (e) {
    debugPrint("Fehler beim Senden von avatar_update an Sync-Geräte: $e");
  }

  syncCloudVault();
}

Future<void> updateGroupAvatar(String groupId, String base64Image, PocketBase pb, String serverUrl) async {
  final contacts = await getContacts();
  final index = contacts.indexWhere((c) => c.id == groupId);
  if (index >= 0) {
    contacts[index] = Contact(
      id: groupId,
      name: contacts[index].name,
      serverUrl: contacts[index].serverUrl,
      isGroup: true,
      avatarBase64: base64Image,
      creatorId: contacts[index].creatorId,
    );
    await saveContacts(contacts);
  }

  final groupKey = (await EncryptionHelper.getRoomKey(groupId)) ?? '';
  final payload = {
    'action': 'group_avatar_update',
    'group_id': groupId,
  };
  final jsonPayload = jsonEncode(payload);
  final encrypted = groupKey.isNotEmpty
      ? EncryptionHelper.encryptText(jsonPayload, groupKey)
      : jsonPayload;

  Uint8List rawAvatarBytes;
  try {
    rawAvatarBytes = base64Decode(base64Image);
  } catch (_) {
    rawAvatarBytes = Uint8List(0);
  }

  try {
    final List<http.MultipartFile> files = [];
    if (rawAvatarBytes.isNotEmpty && groupKey.isNotEmpty) {
      final encryptedBytes = EncryptionHelper.encryptBytes(rawAvatarBytes, groupKey);
      files.add(http.MultipartFile.fromBytes(
        'file',
        encryptedBytes,
        filename: 'group_avatar.jpg',
        contentType: MediaType('image', 'jpeg'),
      ));
    }

    await pb.collection('messages').create(
      body: {
        'room': groupId,
        'type': 'group_avatar_update',
        'text': encrypted,
        'sender': myUsername.isNotEmpty ? myUsername : 'Gruppenmitglied',
      },
      files: files,
    );
    debugPrint("group_avatar_update erfolgreich gesendet!");
  } catch (e) {
    debugPrint("Fehler beim Senden von group_avatar_update: $e");
  }

  syncCloudVault();
}

Future<bool> addContact(String id, String name, String sUrl, {bool isGroup = false, String? avatarBase64, String creatorId = ''}) async {
  if (id == 'homeassistant_bot') {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('ha_bot_deleted', false);
    await prefs.setBool('ha_chat_enabled', true);
  }
  final contacts = await getContacts();
  final index = contacts.indexWhere((c) => c.id == id);
  if (index >= 0) {
    final existing = contacts[index];
    if (existing.name != name || existing.serverUrl != sUrl || existing.isGroup != isGroup || (avatarBase64 != null && existing.avatarBase64 != avatarBase64) || existing.creatorId != creatorId) {
      contacts[index] = Contact(
        id: id,
        name: name,
        serverUrl: sUrl,
        isGroup: isGroup,
        avatarBase64: avatarBase64 ?? existing.avatarBase64,
        creatorId: creatorId.isNotEmpty ? creatorId : existing.creatorId,
      );
      await saveContacts(contacts);
      if (!kIsWeb && Platform.isAndroid) {
        FlutterBackgroundService().invoke('reloadListeners');
      }
    }
    return false;
  }
  contacts.add(Contact(
    id: id,
    name: name,
    serverUrl: sUrl,
    isGroup: isGroup,
    avatarBase64: avatarBase64,
    creatorId: creatorId,
  ));
  await saveContacts(contacts);
  if (!kIsWeb && Platform.isAndroid) {
    FlutterBackgroundService().invoke('reloadListeners');
  }
  return true;
}


Future<bool> isHandshakeProcessed(String messageId) async {
  final prefs = await SharedPreferences.getInstance();
  final list = prefs.getStringList('processed_handshakes') ?? [];
  return list.contains(messageId);
}

Future<void> markHandshakeProcessed(String messageId) async {
  final prefs = await SharedPreferences.getInstance();
  final list = prefs.getStringList('processed_handshakes') ?? [];
  if (!list.contains(messageId)) {
    list.add(messageId);
    await prefs.setStringList('processed_handshakes', list);
  }
}

const MethodChannel interlockingChannel = MethodChannel('com.example.adlos/interlocking');

Future<bool> insertTaskToAdlosCalProvider(Map<String, dynamic> taskMap) async {
  if (kIsWeb || !Platform.isAndroid) return false;
  try {
    final result = await interlockingChannel.invokeMethod<bool>('insertTaskToCalendar', taskMap);
    debugPrint("DEBUG_INTERLOCKING: Task ${taskMap['id']} to AdlosCal Provider result: $result");
    return result ?? false;
  } catch (e) {
    debugPrint("DEBUG_INTERLOCKING: Error inserting task into AdlosCal Provider: $e");
    return false;
  }
}

Future<void> saveIncomingTaskForCalendar(Map<String, dynamic> taskMap, String recordId, String senderName, {String? fileUrl, String? roomKey, String? roomId, String? photoBase64}) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final String existingTasksJson = prefs.getString('scheduled_tasks') ?? '[]';
    List<dynamic> scheduledTasks = [];
    try {
      scheduledTasks = jsonDecode(existingTasksJson);
    } catch (_) {}

    final title = taskMap['title']?.toString() ?? taskMap['name']?.toString() ?? 'Aufgabe / Termin';
    final dateStr = taskMap['date']?.toString() ?? taskMap['due']?.toString() ?? '';
    final timeStr = taskMap['time']?.toString() ?? '12:00';
    final due = (dateStr.isNotEmpty) ? (dateStr.contains(' ') ? dateStr : '$dateStr $timeStr:00') : DateTime.now().toIso8601String();

    String? effectivePhotoBase64 = photoBase64 ?? taskMap['photoBase64'];
    final effectiveFileUrl = fileUrl ?? taskMap['fileUrl'];
    final effectiveRoomKey = roomKey ?? taskMap['roomKey'];
    final effectiveRoomId = roomId ?? taskMap['roomId'];

    if (effectivePhotoBase64 == null && effectiveFileUrl != null && effectiveFileUrl.isNotEmpty) {
      try {
        final cleanPath = effectiveFileUrl.startsWith('file://') ? effectiveFileUrl.replaceFirst('file://', '') : effectiveFileUrl;
        if (cleanPath.startsWith('/') && File(cleanPath).existsSync()) {
          final raw = await File(cleanPath).readAsBytes();
          final key = (effectiveRoomKey != null && effectiveRoomKey.isNotEmpty)
              ? effectiveRoomKey
              : (effectiveRoomId != null ? EncryptionHelper.deriveDeterministicRoomKey(effectiveRoomId) : '');
          final decrypted = (key.isNotEmpty) ? EncryptionHelper.decryptBytes(raw, key) : raw;
          effectivePhotoBase64 = base64Encode(decrypted);
        }
      } catch (err) {
        debugPrint("Error extracting photoBase64 from fileUrl in saveIncomingTaskForCalendar: $err");
      }
    }

    final durationMode = taskMap['durationMode']?.toString() ?? (taskMap['isAllDay'] == true ? 'allDay' : '1h');
    final durationMinutes = taskMap['durationMinutes'] is int
        ? taskMap['durationMinutes']
        : (int.tryParse(taskMap['durationMinutes']?.toString() ?? '') ?? (durationMode == '30min' ? 30 : (durationMode == 'allDay' ? 1440 : 60)));
    final endTimeStr = taskMap['endTime']?.toString() ?? '';
    final isAllDay = taskMap['isAllDay'] == true || durationMode == 'allDay';
    final recurrence = taskMap['recurrence']?.toString() ?? 'none';
    final recurrenceEndDate = taskMap['recurrenceEndDate']?.toString();

    final newTaskMap = {
      'id': 'task_$recordId',
      'title': title,
      'date': dateStr,
      'time': timeStr,
      'description': taskMap['description']?.toString() ?? 'Aus Adlos Chat von $senderName',
      'due': due,
      'creator': senderName,
      'assignedTo': taskMap['assignedTo'] ?? [senderName],
      'durationMode': durationMode,
      'durationMinutes': durationMinutes,
      if (endTimeStr.isNotEmpty) 'endTime': endTimeStr,
      'isAllDay': isAllDay,
      'recurrence': recurrence,
      if (recurrenceEndDate != null && recurrenceEndDate.isNotEmpty) 'recurrenceEndDate': recurrenceEndDate,
      if (effectivePhotoBase64 != null && effectivePhotoBase64.isNotEmpty) 'photoBase64': effectivePhotoBase64,
      if (effectiveFileUrl != null && effectiveFileUrl.isNotEmpty) 'fileUrl': effectiveFileUrl,
      if (effectiveRoomKey != null && effectiveRoomKey.isNotEmpty) 'roomKey': effectiveRoomKey,
      if (effectiveRoomId != null && effectiveRoomId.isNotEmpty) 'roomId': effectiveRoomId,
    };

    bool exists = scheduledTasks.any((t) => t is Map && (t['id'] == newTaskMap['id'] || (t['title'] == title && t['due'] == due)));
    if (!exists) {
      scheduledTasks.add(newTaskMap);
      await prefs.setString('scheduled_tasks', jsonEncode(scheduledTasks));
    }

    // Direct insertion into AdlosCal ContentProvider
    await insertTaskToAdlosCalProvider(newTaskMap);
  } catch (e) {
    debugPrint("Fehler beim Speichern der Aufgabe in scheduled_tasks: $e");
  }
}

Future<bool> sendContactHandshake(String targetContactId, String targetHomeServer) async {
  final roomId = EncryptionHelper.deriveRoomId(myContactId, targetContactId);
  
  // Generate random key for E2EE
  final generatedKey = EncryptionHelper.generateRandomKey();
  await EncryptionHelper.saveRoomKey(roomId, generatedKey);
  
  final handshakePayload = jsonEncode({
    'type': 'handshake',
    'sender_id': myContactId,
    'sender_name': myUsername,
    'room_key': generatedKey,
    'server_url': serverUrl,
  });
  
  try {
    final targetPb = PocketBaseManager.getClient(targetHomeServer);
    await targetPb.collection('messages').create(body: {
      'room': roomId,
      'text': handshakePayload,
      'type': 'handshake',
      'sender': myUsername,
    });
    return true;
  } catch (e) {
    debugPrint("Handshake-Fehler auf Server $targetHomeServer: $e");
    return false;
  }
}

final ValueNotifier<bool> appLockStateNotifier = ValueNotifier<bool>(false);

class BiometricLockHelper {
  static final LocalAuthentication _auth = LocalAuthentication();

  static Future<bool> isBiometricAvailable() async {
    if (kIsWeb) return false;
    try {
      final bool canAuthenticateWithBiometrics = await _auth.canCheckBiometrics;
      final bool canAuthenticate = canAuthenticateWithBiometrics || await _auth.isDeviceSupported();
      return canAuthenticate;
    } catch (e) {
      debugPrint("isBiometricAvailable error: $e");
      return false;
    }
  }

  static Future<bool> authenticate({String reason = 'Bitte bestätige deine Identität, um Adlos zu öffnen.'}) async {
    if (kIsWeb) return true;
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(
          stickyAuth: true,
          biometricOnly: false,
          useErrorDialogs: true,
        ),
      );
    } catch (e) {
      debugPrint("Biometric auth error: $e");
      return false;
    }
  }
}

class AppLockScreen extends StatelessWidget {
  final VoidCallback onUnlock;
  const AppLockScreen({super.key, required this.onUnlock});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B131B),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 100,
                  height: 100,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFF162736),
                    border: Border.all(color: const Color(0xFF00E5FF).withValues(alpha: 0.4), width: 2),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF00E5FF).withValues(alpha: 0.2),
                        blurRadius: 24,
                        spreadRadius: 4,
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.lock_rounded,
                    size: 48,
                    color: Color(0xFF00E5FF),
                  ),
                ),
                const SizedBox(height: 32),
                const Text(
                  'Adlos ist gesperrt',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Bitte bestätige deine Identität, um fortzufahren.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    color: Colors.white70,
                  ),
                ),
                const SizedBox(height: 40),
                ElevatedButton.icon(
                  onPressed: onUnlock,
                  icon: const Icon(Icons.fingerprint, size: 28, color: Colors.white),
                  label: const Text(
                    'Jetzt entsperren',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF00B4D8),
                    padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    elevation: 4,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class FamilyChatApp extends StatefulWidget {
  final String? initialRoutePayload;
  const FamilyChatApp({super.key, this.initialRoutePayload});

  @override
  State<FamilyChatApp> createState() => _FamilyChatAppState();
}

class _FamilyChatAppState extends State<FamilyChatApp> with WidgetsBindingObserver {
  late final AppLinks _appLinks;
  StreamSubscription<Uri>? _linkSubscription;
  bool _isAppLockEnabled = false;
  bool _isAppLocked = false;
  bool _isAuthenticating = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appLinks = AppLinks();
    _initDeepLinks();
    _initAppLock();
    appLockStateNotifier.addListener(_onAppLockPreferenceChanged);
    if (widget.initialRoutePayload != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (myUsername.isNotEmpty) {
          _handleNotificationTap(widget.initialRoutePayload!);
        }
      });
    }
  }

  void _onAppLockPreferenceChanged() {
    setState(() {
      _isAppLockEnabled = appLockStateNotifier.value;
      if (!_isAppLockEnabled) {
        _isAppLocked = false;
      }
    });
  }

  void _initAppLock() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool('app_lock_biometric_enabled') ?? false;
    appLockStateNotifier.value = enabled;
    if (enabled && myUsername.isNotEmpty) {
      setState(() {
        _isAppLockEnabled = true;
        _isAppLocked = true;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _authenticateBiometric();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      if (_isAppLockEnabled && myUsername.isNotEmpty) {
        setState(() {
          _isAppLocked = true;
        });
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_isAppLockEnabled && _isAppLocked && myUsername.isNotEmpty && !_isAuthenticating) {
        _authenticateBiometric();
      }
    }
  }

  Future<void> _authenticateBiometric() async {
    if (_isAuthenticating || !_isAppLocked) return;
    _isAuthenticating = true;
    try {
      final success = await BiometricLockHelper.authenticate();
      if (success && mounted) {
        setState(() {
          _isAppLocked = false;
        });
      }
    } finally {
      _isAuthenticating = false;
    }
  }

  void _initDeepLinks() async {
    try {
      final initialUri = await _appLinks.getInitialLink();
      if (initialUri != null) {
        _processIncomingDeepLink(initialUri);
      }
    } catch (e) {
      debugPrint("Initial DeepLink Error: $e");
    }

    _linkSubscription = _appLinks.uriLinkStream.listen(
      (Uri uri) {
        _processIncomingDeepLink(uri);
      },
      onError: (err) {
        debugPrint("DeepLink Stream Error: $err");
      },
    );
  }

  void _processIncomingDeepLink(Uri uri) {
    debugPrint("DeepLink empfangen: $uri");
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    final path = uri.path.toLowerCase();

    if (scheme == 'adlos' && (host == 'add_task' || path.contains('add_task'))) {
      try {
        HapticFeedback.heavyImpact();
      } catch (_) {}
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _showIncomingTaskDialog(uri);
      });
    }
  }

  bool _isTaskDialogShowing = false;

  void _showIncomingTaskDialog(Uri uri) {
    if (_isTaskDialogShowing) return;
    final navContext = navigatorKey.currentContext;
    if (navContext != null) {
      _isTaskDialogShowing = true;
      showDialog(
        context: navContext,
        barrierDismissible: false,
        builder: (ctx) => IncomingTaskDialog(data: IncomingTaskData.fromUri(uri)),
      ).whenComplete(() {
        _isTaskDialogShowing = false;
      });
    } else {
      Future.delayed(const Duration(milliseconds: 500), () {
        if (_isTaskDialogShowing) return;
        final retryContext = navigatorKey.currentContext;
        if (retryContext != null) {
          _isTaskDialogShowing = true;
          showDialog(
            context: retryContext,
            barrierDismissible: false,
            builder: (ctx) => IncomingTaskDialog(data: IncomingTaskData.fromUri(uri)),
          ).whenComplete(() {
            _isTaskDialogShowing = false;
          });
        }
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    appLockStateNotifier.removeListener(_onAppLockPreferenceChanged);
    _linkSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      title: 'Adlos',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF00B4D8),
          brightness: Brightness.dark,
          primary: const Color(0xFF00B4D8),
          onPrimary: Colors.white,
          secondary: const Color(0xFF10B981),
          onSecondary: Colors.white,
          tertiary: const Color(0xFF38BDF8),
          surface: const Color(0xFF12202C),
          surfaceContainer: const Color(0xFF162736),
          surfaceContainerHigh: const Color(0xFF1A2F40),
          onSurface: const Color(0xFFF1F5F9),
        ),
        scaffoldBackgroundColor: const Color(0xFF0B131B),
        cardColor: const Color(0xFF162736),
        dialogBackgroundColor: const Color(0xFF12202C),
        dividerColor: const Color(0xFF00B4D8).withValues(alpha: 0.12),
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.transparent,
          elevation: 0,
          foregroundColor: Color(0xFFF1F5F9),
        ),
        bottomNavigationBarTheme: const BottomNavigationBarThemeData(
          backgroundColor: Color(0xFF0A1219),
          selectedItemColor: Color(0xFF00E5FF),
          unselectedItemColor: Color(0xFF64748B),
          type: BottomNavigationBarType.fixed,
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF00B4D8),
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF00B4D8),
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFF00E5FF),
            side: const BorderSide(color: Color(0xFF00B4D8)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFF0F1B24),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: const Color(0xFF00B4D8).withValues(alpha: 0.2)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: const Color(0xFF00B4D8).withValues(alpha: 0.2)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Color(0xFF00E5FF), width: 1.5),
          ),
        ),
        textSelectionTheme: TextSelectionThemeData(
          cursorColor: const Color(0xFF00E5FF),
          selectionColor: const Color(0xFF00B4D8).withValues(alpha: 0.35),
          selectionHandleColor: const Color(0xFF00E5FF),
        ),
        progressIndicatorTheme: const ProgressIndicatorThemeData(
          color: Color(0xFF00E5FF),
        ),
      ),
      builder: (context, child) {
        if (_isAppLockEnabled && _isAppLocked && myUsername.isNotEmpty) {
          return AppLockScreen(
            onUnlock: _authenticateBiometric,
          );
        }
        return child ?? const SizedBox();
      },
      onUnknownRoute: (settings) {
        return MaterialPageRoute(
          builder: (context) => myUsername.isEmpty ? const UsernameScreen() : const HomeScreen(),
        );
      },
      home: myUsername.isEmpty ? const UsernameScreen() : const HomeScreen(),
    );
  }
}

class MultipartRequestWithProgress extends http.MultipartRequest {
  final void Function(int bytes, int totalBytes) onProgress;

  MultipartRequestWithProgress(
    super.method,
    super.url, {
    required this.onProgress,
  });

  @override
  http.ByteStream finalize() {
    final byteStream = super.finalize();
    final total = contentLength;
    int bytes = 0;

    final transformer = StreamTransformer<List<int>, List<int>>.fromHandlers(
      handleData: (data, sink) {
        bytes += data.length;
        onProgress(bytes, total);
        sink.add(data);
      },
    );

    return http.ByteStream(byteStream.transform(transformer));
  }
}

Future<RecordModel> uploadMessageRecord({
  required String serverUrl,
  required Map<String, String> fields,
  required http.MultipartFile file,
  required void Function(double progress, int sentBytes, int totalBytes) onProgress,
}) async {
  final uri = Uri.parse('${serverUrl.trim()}/api/collections/messages/records');
  final request = MultipartRequestWithProgress('POST', uri, onProgress: (sent, total) {
    if (total > 0) {
      final p = sent / total;
      onProgress(p.clamp(0.0, 1.0), sent, total);
    }
  });

  request.fields.addAll(fields);
  request.files.add(file);

  final streamedResponse = await request.send();
  final response = await http.Response.fromStream(streamedResponse);

  if (response.statusCode >= 200 && response.statusCode < 300) {
    final Map<String, dynamic> data = jsonDecode(utf8.decode(response.bodyBytes));
    return RecordModel.fromJson(data);
  } else {
    throw Exception('Upload fehlgeschlagen (HTTP ${response.statusCode}): ${response.body}');
  }
}

// --- NAMENSABFRAGE ---
class UsernameScreen extends StatefulWidget {
  const UsernameScreen({super.key});

  @override
  State<UsernameScreen> createState() => _UsernameScreenState();
}

class _UsernameScreenState extends State<UsernameScreen> {
  final _nameController = TextEditingController();
  bool _showManualCreate = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
  String _pairingSessionId = '';
  UnsubscribeFunc? _pairingUnsubscribe;
  Timer? _pairingPollingTimer;
  bool _receivedPairingData = false;
  String? _encryptedPairingPayload;

  @override
  void initState() {
    super.initState();
    _checkSiblingProfile();
    if (!_showManualCreate) {
      _initWebPairingSession();
    }
  }

  void _initWebPairingSession() {
    final random = Random.secure();
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    _pairingSessionId = 'pair_' + List.generate(12, (index) => chars[random.nextInt(chars.length)]).join();

    // 1. SSE Realtime Listener
    try {
      pb.collection('messages').subscribe('*', (e) {
        if (e.action == 'create' && e.record != null) {
          _handleIncomingPairingRecord(e.record);
        }
      }).then((unsub) {
        _pairingUnsubscribe = unsub;
      }).catchError((err) {
        debugPrint("Fehler bei Pairing-Subscription: $err");
      });
    } catch (e) {
      debugPrint("Fehler bei Pairing-Subscription: $e");
    }

    // 2. Polling Fallback (alle 2 Sekunden) für den Fall, dass Nginx/Cloudflare SSE-Streaming verzögert
    _pairingPollingTimer = Timer.periodic(const Duration(seconds: 2), (timer) async {
      if (_receivedPairingData || !mounted) {
        timer.cancel();
        return;
      }
      try {
        final result = await pb.collection('messages').getList(
          filter: '(room = "$_pairingSessionId") && (type = "pairing_data")',
          sort: '-created',
          perPage: 1,
        );
        if (result.items.isNotEmpty && mounted) {
          _handleIncomingPairingRecord(result.items.first);
        }
      } catch (e) {
        debugPrint("Fehler beim Pairing-Polling: $e");
      }
    });
  }

  void _handleIncomingPairingRecord(RecordModel? record) async {
    if (record == null) return;
    final recordRoom = record.getStringValue('room');
    final recordType = record.getStringValue('type');
    if (recordRoom == _pairingSessionId && recordType == 'pairing_data') {
      var payload = record.getStringValue('text');
      final fileField = record.getStringValue('file');
      if (fileField.isNotEmpty && (payload == 'FILE_PAYLOAD' || payload.isEmpty)) {
        try {
          final fileUrl = pb.files.getUrl(record, fileField).toString();
          final resp = await http.get(Uri.parse(fileUrl));
          if (resp.statusCode == 200) {
            payload = utf8.decode(resp.bodyBytes);
          }
        } catch (e) {
          debugPrint("Fehler beim Lesen des Pairing-Datei-Payloads: $e");
        }
      }
      if (payload.isNotEmpty && mounted) {
        final isFirstTime = !_receivedPairingData;
        setState(() {
          _receivedPairingData = true;
          _encryptedPairingPayload = payload;
        });
        _pairingPollingTimer?.cancel();
        if (isFirstTime) {
          _promptPasswordForReceivedPairing(payload);
        }
      }
    }
  }

  @override
  void dispose() {
    _pairingPollingTimer?.cancel();
    if (_pairingUnsubscribe != null) {
      _pairingUnsubscribe!();
    }
    super.dispose();
  }

  void _promptPasswordForReceivedPairing(String payload) {
    final TextEditingController passwordController = TextEditingController();
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF12202C),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: const Color(0xFF00B4D8).withValues(alpha: 0.2)),
        ),
        title: const Text('Konto-Daten empfangen', style: TextStyle(color: Colors.white)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Dein Smartphone hat die Kontodaten übertragen. Gib bitte dein Synchronisations-Passwort ein:',
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: passwordController,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Passwort',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Abbrechen', style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF00B4D8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () {
              final password = passwordController.text.trim();
              if (password.isEmpty) return;
              Navigator.pop(ctx);
              _processImportPayload(payload, password, context);
            },
            child: const Text('Entschlüsseln & Einloggen', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  void _checkSiblingProfile() async {
    try {
      const channel = MethodChannel('com.example.adlos/interlocking');
      final result = await channel.invokeMethod('getSiblingProfile');
      if (result is Map) {
        final siblingName = result['username']?.toString().trim() ?? '';
        final siblingId = result['my_contact_id']?.toString().trim() ?? '';
        if (siblingName.isNotEmpty && mounted) {
          showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              backgroundColor: const Color(0xFF12202C),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(color: const Color(0xFF00B4D8).withValues(alpha: 0.2)),
              ),
              title: const Row(
                children: [
                  Icon(Icons.link, color: Color(0xFF00E5FF)),
                  SizedBox(width: 10),
                  Text('AdlosCal-Profil gefunden', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Im Adlos Kalender wurde der Name "$siblingName" gefunden.',
                    style: const TextStyle(color: Colors.white70, fontSize: 14),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Möchtest du diesen Namen für die Adlos App übernehmen?',
                    style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Nein, anderer Name', style: TextStyle(color: Colors.white54)),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF00B4D8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () async {
                    _nameController.text = siblingName;
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setString('username', siblingName);
                    await prefs.setString('my_username', siblingName);
                    myUsername = siblingName;
                    if (siblingId.isNotEmpty) {
                      await prefs.setString('my_contact_id', siblingId);
                      myContactId = siblingId;
                    }
                    if (ctx.mounted) Navigator.pop(ctx);
                    _saveName();
                  },
                  child: const Text('Namen übernehmen', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          );
        }
      }
    } catch (_) {}
  }

  void _saveName() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('username', name);
    await prefs.setString('my_username', name);
    myUsername = name;
    
    final random = Random.secure();
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final contactId = List.generate(15, (index) => chars[random.nextInt(chars.length)]).join();
    await prefs.setString('my_contact_id', contactId);
    myContactId = contactId;

    if (mounted) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (context) => const HomeScreen()),
      );
    }
  }

  Future<bool> _processImportPayload(String payload, String password, BuildContext targetContext) async {
    if (!payload.startsWith('ADLOS_SYNC:') && !payload.startsWith('CHAD_SYNC:')) {
      ScaffoldMessenger.of(targetContext).showSnackBar(
        const SnackBar(content: Text('Ungültiger Code-Typ!')),
      );
      return false;
    }
    
    final isChadSync = payload.startsWith('CHAD_SYNC:');
    final prefixLength = isChadSync ? 'CHAD_SYNC:'.length : 'ADLOS_SYNC:'.length;
    final encryptedData = payload.substring(prefixLength);
    final decryptedJson = EncryptionHelper.decryptWithPassword(encryptedData, password);
    
    if (decryptedJson == null) {
      ScaffoldMessenger.of(targetContext).showSnackBar(
        const SnackBar(content: Text('Falsches Passwort oder beschädigter Code!')),
      );
      return false;
    }
    
    try {
      final Map<String, dynamic> data = jsonDecode(decryptedJson);
      final String username = data['username'] ?? '';
      final String contactIdVal = data['my_contact_id'] ?? '';
      final String serverUrlVal = data['server_url'] ?? '';
      final List<dynamic> roomIds = data['room_ids'] ?? [];
      final List<dynamic> contactsJson = data['contacts_list'] ?? [];
      final List<dynamic> activeChats = data['active_chats'] ?? [];
      final Map<String, dynamic> roomKeys = data['room_keys'] ?? {};
      
      final String haUrl = data['ha_url'] ?? '';
      final String haToken = data['ha_token'] ?? '';
      final String haAgentId = data['ha_agent_id'] ?? '';
      final String haSttEngineId = data['ha_stt_engine_id'] ?? '';
      final bool haChatEnabled = data['ha_chat_enabled'] ?? false;
      
      if (username.isEmpty) throw Exception("Username leer.");
      
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('username', username);
      
      if (contactIdVal.isNotEmpty) {
        await prefs.setString('my_contact_id', contactIdVal);
        myContactId = contactIdVal;
      }
      
      if (serverUrlVal.isNotEmpty) {
        await prefs.setString('server_url', serverUrlVal);
        serverUrl = serverUrlVal;
        
        pb = PocketBase(
          serverUrl,
          httpClientFactory: getHttpClientFactory(),
        );
      }
      
      if (contactsJson.isNotEmpty) {
        final List<Contact> importedContacts = contactsJson.map((e) {
          final map = Map<String, dynamic>.from(e);
          return Contact.fromJson(map);
        }).toList();
        final jsonStr = jsonEncode(importedContacts.map((e) => e.toJson()).toList());
        await prefs.setString('contacts_list', jsonStr);
      }
      
      if (activeChats.isNotEmpty) {
        await prefs.setStringList('active_chats', activeChats.map((e) => e.toString()).toList());
      }
      
      if (roomIds.isNotEmpty) {
        final List<String> castedRoomIds = roomIds.map((e) => e.toString()).toList();
        await prefs.setStringList('my_rooms', castedRoomIds);
      }
      
      for (final entry in roomKeys.entries) {
        await prefs.setString('room_key_${entry.key}', entry.value.toString());
      }

      final myAvatar = data['my_avatar_base64']?.toString() ?? '';
      if (myAvatar.isNotEmpty) {
        await prefs.setString('my_avatar_base64', myAvatar);
      }

      if (data.containsKey('chat_history') && data['chat_history'] is Map) {
        final historyMap = data['chat_history'] as Map<String, dynamic>;
        for (final entry in historyMap.entries) {
          if (entry.value is List) {
            for (final msgMap in entry.value) {
              if (msgMap is Map<String, dynamic>) {
                final localMsg = LocalChatMessage.fromMap(Map<String, dynamic>.from(msgMap));
                await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
              }
            }
          }
        }
      }
      
      await prefs.setString('ha_url', haUrl);
      await prefs.setString('ha_token', haToken);
      await prefs.setString('ha_agent_id', haAgentId);
      await prefs.setString('ha_stt_engine_id', haSttEngineId);
      await prefs.setBool('ha_chat_enabled', haChatEnabled);
      
      myUsername = username;
      
      if (!kIsWeb && Platform.isAndroid) {
        FlutterBackgroundService().invoke('reloadListeners');
      }
      
      if (targetContext.mounted) {
        ScaffoldMessenger.of(targetContext).showSnackBar(
          const SnackBar(content: Text('Konto erfolgreich verknüpft & importiert!')),
        );
        Navigator.pushReplacement(
          targetContext,
          MaterialPageRoute(builder: (context) => const HomeScreen()),
        );
      }
      return true;
    } catch (e) {
      if (targetContext.mounted) {
        ScaffoldMessenger.of(targetContext).showSnackBar(
          SnackBar(content: Text('Fehler beim Importieren: $e')),
        );
      }
      return false;
    }
  }

  void _importAccount(BuildContext context) async {
    final TextEditingController codeController = TextEditingController();
    final TextEditingController passwordController = TextEditingController();

    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Konto importieren'),
        content: SizedBox(
          width: 350,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Füge den verschlüsselten Synchronisations-Code ein oder wähle einen abfotografierten QR-Code:'),
                const SizedBox(height: 16),
                TextField(
                  controller: codeController,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Synchronisations-Code',
                    hintText: 'ADLOS_SYNC:iv_base64:ciphertext_base64',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  icon: const Icon(Icons.qr_code_scanner),
                  label: const Text('QR-Code abfotografieren / importieren'),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (scanContext) => QRScannerScreen(
                          onScanSuccess: (scannedPayload) {
                            codeController.text = scannedPayload;
                          },
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 24),
                const Divider(),
                const SizedBox(height: 12),
                const Text('Gib das Passwort ein, mit dem der Code verschlüsselt wurde:'),
                const SizedBox(height: 8),
                TextField(
                  controller: passwordController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Passwort',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () async {
              final payload = codeController.text.trim();
              final password = passwordController.text.trim();
              
              if (payload.isEmpty || password.isEmpty) return;
              Navigator.pop(dialogContext);
              await _processImportPayload(payload, password, context);
            },
            child: const Text('Importieren'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24.0),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const AdlosLogo(fontSize: 42),
                  const SizedBox(height: 28),
                  if (!_showManualCreate) ...[
                    const Text(
                      'Willkommen bei Adlos',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 22, color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Öffne Adlos auf deinem Smartphone → Einstellungen ⚙️ → Web-Gerät verknüpfen (QR scannen)',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: Colors.white70),
                    ),
                    const SizedBox(height: 24),
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF00B4D8).withValues(alpha: 0.35),
                            blurRadius: 24,
                            spreadRadius: 4,
                          ),
                        ],
                      ),
                      padding: const EdgeInsets.all(16),
                      child: QrImageView(
                        data: 'ADLOS_PAIR:$_pairingSessionId:$serverUrl',
                        version: QrVersions.auto,
                        size: 220.0,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        color: _receivedPairingData
                            ? const Color(0xFF10B981).withValues(alpha: 0.2)
                            : const Color(0xFF00B4D8).withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _receivedPairingData ? const Color(0xFF10B981) : const Color(0xFF00B4D8).withValues(alpha: 0.3),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_receivedPairingData)
                            const Icon(Icons.check_circle, color: Color(0xFF10B981), size: 18)
                          else
                            const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF00E5FF)),
                            ),
                          const SizedBox(width: 10),
                          Text(
                            _receivedPairingData
                                ? 'Daten empfangen! Passwort eingeben...'
                                : 'Warte auf Scan vom Smartphone...',
                            style: TextStyle(
                              color: _receivedPairingData ? const Color(0xFF34D399) : Colors.white70,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Session-ID: $_pairingSessionId',
                      style: const TextStyle(fontSize: 11, color: Colors.white38),
                    ),
                    if (_receivedPairingData) ...[
                      const SizedBox(height: 16),
                      ElevatedButton.icon(
                        icon: const Icon(Icons.lock_open, color: Colors.white),
                        label: const Text('Passwort eingeben & Einloggen', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF00B4D8),
                          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: () {
                          if (_encryptedPairingPayload != null) {
                            _promptPasswordForReceivedPairing(_encryptedPairingPayload!);
                          }
                        },
                      ),
                    ],
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _showManualCreate = true;
                        });
                      },
                      child: const Text(
                        'Neues Konto auf diesem Gerät erstellen',
                        style: TextStyle(color: Color(0xFF38BDF8), fontSize: 12),
                      ),
                    ),
                  ] else ...[
                    const Text('Wie möchtest du im Chat heißen?', style: TextStyle(fontSize: 18, color: Colors.white70)),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _nameController,
                      autofocus: true,
                      style: const TextStyle(fontSize: 18),
                      decoration: const InputDecoration(
                        labelText: 'Dein Name',
                        border: OutlineInputBorder(),
                        filled: true,
                        fillColor: Color(0xFF12202C),
                      ),
                    ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _saveName,
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF00B4D8),
                          padding: const EdgeInsets.symmetric(vertical: 16),
                        ),
                        child: const Text('Neues Konto erstellen (Los geht\'s!)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Divider(),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.qr_code_scanner, color: Color(0xFF00E5FF)),
                        label: const Text('Bestehendes Konto synchronisieren / QR scannen', style: TextStyle(color: Color(0xFF00E5FF), fontWeight: FontWeight.w600)),
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: Color(0xFF00B4D8)),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (scanCtx) => QRScannerScreen(
                                onScanSuccess: (scannedData) {
                                  _promptPasswordForReceivedPairing(scannedData);
                                },
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextButton.icon(
                      icon: const Icon(Icons.qr_code_2_rounded, color: Color(0xFF38BDF8)),
                      label: const Text('Zurück zum QR-Code Pairing', style: TextStyle(color: Color(0xFF38BDF8))),
                      onPressed: () {
                        setState(() {
                          _showManualCreate = false;
                        });
                        if (_pairingSessionId.isEmpty) {
                          _initWebPairingSession();
                        }
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// --- ADLOS 3D LOGO ---
class AdlosLogo extends StatelessWidget {
  final double fontSize;
  const AdlosLogo({super.key, this.fontSize = 28});

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      shaderCallback: (bounds) => const LinearGradient(
        colors: [
          Color(0xFF00E5FF),
          Color(0xFF38BDF8),
          Color(0xFF34D399),
          Color(0xFF10B981),
        ],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ).createShader(bounds),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildALetter(),
          _build3DLetter('D'),
          _build3DLetter('L'),
          _build3DLetter('O'),
          _build3DLetter('S'),
        ],
      ),
    );
  }

  Widget _build3DLetter(String char) {
    return Text(
      char,
      style: TextStyle(
        color: Colors.white,
        fontSize: fontSize,
        fontWeight: FontWeight.w900,
        letterSpacing: 2,
        shadows: [
          Shadow(offset: const Offset(1.5, 1.5), color: const Color(0xFF004D40), blurRadius: 2),
          Shadow(offset: const Offset(2.5, 2.5), color: Colors.black54, blurRadius: 4),
        ],
      ),
    );
  }

  Widget _buildALetter() {
    return Stack(
      alignment: Alignment.center,
      children: [
        _build3DLetter('A'),
        Positioned(
          top: fontSize * 0.42,
          child: Icon(Icons.star, size: fontSize * 0.35, color: const Color(0xFF0B131B)),
        ),
      ],
    );
  }
}

void showAppNotification(String roomId, String title, String body) async {
  debugPrint("DEBUG_NOTIF: showAppNotification aufgerufen für Raum $roomId, Titel: $title");
  try {
    try {
      HapticFeedback.vibrate();
    } catch (_) {}

    final AndroidNotificationDetails androidPlatformChannelSpecifics =
        AndroidNotificationDetails(
      'adlos_chat_notifications_v4',
      'Adlos Benachrichtigungen',
      channelDescription: 'Pop-up Benachrichtigungen für neue Chat-Nachrichten und Termine mit Ton und Vibration',
      importance: Importance.max,
      priority: Priority.high,
      icon: '@mipmap/launcher_icon',
      showWhen: true,
      playSound: true,
      enableVibration: true,
      vibrationPattern: Int64List.fromList([0, 250, 200, 250]),
      category: AndroidNotificationCategory.message,
      audioAttributesUsage: AudioAttributesUsage.notification,
      onlyAlertOnce: false,
    );
    final NotificationDetails platformChannelSpecifics =
        NotificationDetails(android: androidPlatformChannelSpecifics);

    final displayBody = body.startsWith('[{') ? 'Neue Nachricht erhalten' : body;
    final notifId = roomId.hashCode & 0x7FFFFFFF;

    debugPrint("DEBUG_NOTIF: Rufe flutterLocalNotificationsPlugin.show auf (notifId=$notifId)...");
    await flutterLocalNotificationsPlugin.show(
      notifId,
      title,
      displayBody,
      platformChannelSpecifics,
      payload: jsonEncode({'roomId': roomId, 'roomName': title}),
    );
    debugPrint("DEBUG_NOTIF: flutterLocalNotificationsPlugin.show erfolgreich ausgeführt.");
  } catch (e, stack) {
    debugPrint("DEBUG_NOTIF ERROR: Fehler beim Anzeigen der Benachrichtigung: $e");
    debugPrint("DEBUG_NOTIF STACK: $stack");
  }
}

// --- HOMESCREEN ---
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  List<RecordModel> rooms = [];
  Map<String, int> unreadCounts = {};

  int _currentIndex = 0;
  List<Contact> _contacts = [];
  List<String> _activeChatContactIds = [];
  final Map<String, Future<void> Function()> _activeSubscriptions = {};
  final Set<String> _notifiedMessageIds = {};
  StreamSubscription? _roomStreamSubscription;
  Timer? _handshakePollTimer;

  Future<void> _loadContactsAndChats() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final savedMyId = prefs.getString('my_contact_id');
    if (savedMyId != null && savedMyId.trim().isNotEmpty) {
      myContactId = savedMyId.trim();
    }
    final savedMyName = prefs.getString('username');
    if (savedMyName != null && savedMyName.trim().isNotEmpty) {
      myUsername = savedMyName.trim();
    }

    final list = await getContacts();
    final activeIds = prefs.getStringList('active_chats') ?? [];
    if (myContactId.isNotEmpty && !activeIds.contains(myContactId)) {
      activeIds.insert(0, myContactId);
      await prefs.setStringList('active_chats', activeIds);
    }
    
    setState(() {
      _contacts = list..sort((a, b) {
        if (a.isSelf) return -1;
        if (b.isSelf) return 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      _activeChatContactIds = activeIds;
    });
    _loadUnreadCounts();
  }

  void _startChatWithContact(Contact contact) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final savedMyId = prefs.getString('my_contact_id');
    if (savedMyId != null && savedMyId.trim().isNotEmpty) {
      myContactId = savedMyId.trim();
    }
    final activeIds = prefs.getStringList('active_chats') ?? [];
    if (!activeIds.contains(contact.id)) {
      activeIds.add(contact.id);
      await prefs.setStringList('active_chats', activeIds);
    }
    
    final derivedRoomId = (contact.id == 'homeassistant_bot' || contact.isGroup) 
        ? contact.id 
        : (contact.isSelf ? 'self_$myContactId' : EncryptionHelper.deriveRoomId(myContactId, contact.id));
    
    if (mounted) {
      _loadContactsAndChats();
      _openRoom(derivedRoomId, contact.name, contact.serverUrl, isGroup: contact.isGroup, isSelf: contact.isSelf);
    }
  }

  void _loadUnreadCounts() async {
    final Map<String, int> newCounts = {};
    for (final contact in _contacts) {
      final isHa = contact.id == 'homeassistant_bot';
      final roomId = (isHa || contact.isGroup) 
          ? contact.id 
          : (contact.isSelf ? 'self_$myContactId' : EncryptionHelper.deriveRoomId(myContactId, contact.id));
      final count = await ChatDatabaseHelper.instance.getUnreadCount(roomId);
      newCounts[contact.id] = count;
      newCounts[roomId] = count;
    }
    if (mounted) {
      setState(() {
        unreadCounts = newCounts;
      });
    }
  }

  Timer? _globalHaPollingTimer;
  Timer? _unreadPollTimer;
  Timer? _pendingMessagesPollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initPocketBaseConnection();
    _loadUnreadCounts();
    _pendingMessagesPollTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      _fetchAndBurnPendingMessages();
    });
    _unreadPollTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      _loadUnreadCounts();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pendingMessagesPollTimer?.cancel();
    _handshakePollTimer?.cancel();
    _unreadPollTimer?.cancel();
    _globalHaPollingTimer?.cancel();
    _roomStreamSubscription?.cancel();
    _closePocketBaseConnection();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      debugPrint("App wieder im Vordergrund. Aktualisiere Verbindung & Relay...");
      _initPocketBaseConnection();
      _fetchAndBurnPendingMessages();
    }
  }

  void _startGlobalHomeAssistantListener() {
    _globalHaPollingTimer?.cancel();
  }

  void _initPocketBaseConnection() async {
    await _loadContactsAndChats();
    await _fetchAndBurnPendingMessages();
    await _closePocketBaseConnection();
    _startGlobalHomeAssistantListener();

    try {
      await _startGlobalMessageListener();
      
      await _roomStreamSubscription?.cancel();
      _roomStreamSubscription = globalRoomStream.stream.listen((_) {
        _loadContactsAndChats();
        _loadUnreadCounts();
      });
    } catch (e) {
      debugPrint("PocketBase Abo-Fehler: $e");
    }
  }

  bool _isCheckingPendingMessages = false;

  Future<void> _fetchAndBurnPendingMessages() async {
    if (myContactId.isEmpty || _isCheckingPendingMessages) return;
    _isCheckingPendingMessages = true;
    try {
      final Set<String> uniqueServers = { serverUrl };
      for (final contact in _contacts) {
        if (contact.serverUrl.isNotEmpty) {
          uniqueServers.add(contact.serverUrl);
        }
      }

      for (final sUrl in uniqueServers) {
        try {
          final client = PocketBaseManager.getClient(sUrl);
          final result = await client.collection('messages').getList(
            page: 1,
            perPage: 50,
            sort: 'created',
          );
          for (final record in result.items) {
            await processAndBurnIncomingRecord(client, record);
          }
        } catch (e) {
          debugPrint("Fehler beim Abrufen ausstehender Nachrichten von $sUrl: $e");
        }
      }
      _loadUnreadCounts();
    } finally {
      _isCheckingPendingMessages = false;
    }
  }

  BuildContext? _activeIncomingCallDialogContext;

  Future<void> processAndBurnIncomingRecord(PocketBase client, RecordModel record) async {
    final recordId = record.id;
    final prefs = await SharedPreferences.getInstance();
    final curContactId = (prefs.getString('my_contact_id') ?? myContactId).trim();
    final incomingRoomId = record.getStringValue('room');
    final sender = record.getStringValue('sender');
    final msgType = record.getStringValue('type');

    final isMe = isMeSender(sender, prefs);

    // 1. Handshake
    if (msgType == 'handshake') {
      if (await isHandshakeProcessed(recordId)) {
        if (!isMe) {
          try { await client.collection('messages').delete(recordId); } catch (_) {}
        }
        return;
      }
      try {
        final payloadText = record.getStringValue('text');
        final payload = jsonDecode(payloadText);
        if (payload['type'] == 'handshake') {
          final senderId = payload['sender_id']?.toString() ?? '';
          final senderName = payload['sender_name']?.toString() ?? '';
          final proposedServer = payload['server_url']?.toString() ?? serverUrl;
          final roomKey = payload['room_key']?.toString() ?? '';
          if (senderId.isNotEmpty && senderName.isNotEmpty && roomKey.isNotEmpty) {
            if (senderId != curContactId) {
              final expectedRoomId = EncryptionHelper.deriveRoomId(curContactId, senderId);
              if (incomingRoomId == expectedRoomId) {
                await addContact(senderId, senderName, proposedServer);
                await EncryptionHelper.saveRoomKey(incomingRoomId, roomKey);
                
                final activeIds = prefs.getStringList('active_chats') ?? [];
                if (!activeIds.contains(senderId)) {
                  activeIds.add(senderId);
                  await prefs.setStringList('active_chats', activeIds);
                }

                await markHandshakeProcessed(recordId);
                try {
                  await client.collection('messages').delete(recordId);
                } catch (_) {}

                _loadContactsAndChats();
                globalRoomStream.add(record);
              }
            } else {
              await markHandshakeProcessed(recordId);
            }
          }
        }
      } catch (err) {
        debugPrint("Error parsing handshake message: $err");
      }
      return;
    }

    // 2. Avatar Updates
    if (msgType == 'avatar_update' || msgType == 'group_avatar_update') {
      final key = await EncryptionHelper.getRoomKey(incomingRoomId);
      String? avatarBase64;
      final fileField = record.getStringValue('file');
      if (fileField.isNotEmpty) {
        try {
          final fileUrl = client.files.getUrl(record, fileField).toString();
          final resp = await http.get(Uri.parse(fileUrl));
          if (resp.statusCode == 200) {
            final decryptedBytes = (key.isNotEmpty) ? EncryptionHelper.decryptBytes(resp.bodyBytes, key) : resp.bodyBytes;
            avatarBase64 = base64Encode(decryptedBytes);
          }
        } catch (err) {
          debugPrint("Error downloading avatar: $err");
        }
      }

      final encryptedText = record.getStringValue('text');
      try {
        final decrypted = (key.isNotEmpty) ? EncryptionHelper.decryptText(encryptedText, key, roomId: incomingRoomId) : encryptedText;
        final parsed = jsonDecode(decrypted);
        if (parsed is Map<String, dynamic>) {
          final contacts = await getContacts();
          if (msgType == 'avatar_update') {
            final contactId = parsed['contact_id']?.toString() ?? '';
            avatarBase64 ??= parsed['avatar_base64']?.toString();
            if (contactId.isNotEmpty && avatarBase64 != null && avatarBase64.isNotEmpty) {
              final cIdx = contacts.indexWhere((c) => c.id == contactId);
              if (cIdx >= 0) {
                contacts[cIdx] = Contact(
                  id: contacts[cIdx].id,
                  name: contacts[cIdx].name,
                  serverUrl: contacts[cIdx].serverUrl,
                  isGroup: contacts[cIdx].isGroup,
                  avatarBase64: avatarBase64,
                  creatorId: contacts[cIdx].creatorId,
                );
                await saveContacts(contacts);
                _loadContactsAndChats();
                globalRoomStream.add(record);
              }
            }
          } else {
            final groupId = parsed['group_id']?.toString() ?? incomingRoomId;
            avatarBase64 ??= parsed['group_photo']?.toString();
            if (groupId.isNotEmpty && avatarBase64 != null && avatarBase64.isNotEmpty) {
              final cIdx = contacts.indexWhere((c) => c.id == groupId);
              if (cIdx >= 0) {
                contacts[cIdx] = Contact(
                  id: contacts[cIdx].id,
                  name: contacts[cIdx].name,
                  serverUrl: contacts[cIdx].serverUrl,
                  isGroup: true,
                  avatarBase64: avatarBase64,
                  creatorId: contacts[cIdx].creatorId,
                );
                await saveContacts(contacts);
                _loadContactsAndChats();
                globalRoomStream.add(record);
              }
            }
          }
        }
      } catch (_) {}

      if (!isMe) {
        try {
          await client.collection('messages').delete(recordId);
        } catch (_) {}
      }
      return;
    }

    // 3. Vault Sync
    if (msgType == 'vault_sync') {
      if (!isMe) {
        try { await client.collection('messages').delete(recordId); } catch (_) {}
      }
      return;
    }

    // 4. Contact Removed / Chat Cleared / Group Dissolved
    if (msgType == 'contact_removed') {
      final contacts = await getContacts();
      contacts.removeWhere((c) => (c.isGroup ? c.id == incomingRoomId : EncryptionHelper.deriveRoomId(curContactId, c.id) == incomingRoomId));
      await saveContacts(contacts);

      final activeIds = prefs.getStringList('active_chats') ?? [];
      activeIds.removeWhere((id) => (EncryptionHelper.deriveRoomId(curContactId, id) == incomingRoomId || id == incomingRoomId));
      await prefs.setStringList('active_chats', activeIds);
      await ChatDatabaseHelper.instance.clearAllMessagesForRoom(incomingRoomId);
      _loadContactsAndChats();
      globalRoomStream.add(record);
      if (!isMe) {
        try { await client.collection('messages').delete(recordId); } catch (_) {}
      }
      return;
    }

    if (msgType == 'chat_cleared') {
      final activeIds = prefs.getStringList('active_chats') ?? [];
      activeIds.remove(incomingRoomId);
      await prefs.setStringList('active_chats', activeIds);
      await ChatDatabaseHelper.instance.clearAllMessagesForRoom(incomingRoomId);
      _loadContactsAndChats();
      globalRoomStream.add(record);
      if (!isMe) {
        try { await client.collection('messages').delete(recordId); } catch (_) {}
      }
      return;
    }

    if (msgType == 'group_dissolved') {
      final contacts = await getContacts();
      contacts.removeWhere((c) => c.id == incomingRoomId);
      await saveContacts(contacts);
      final activeIds = prefs.getStringList('active_chats') ?? [];
      activeIds.remove(incomingRoomId);
      await prefs.setStringList('active_chats', activeIds);
      await ChatDatabaseHelper.instance.clearAllMessagesForRoom(incomingRoomId);
      _loadContactsAndChats();
      globalRoomStream.add(record);
      if (!isMe) {
        try { await client.collection('messages').delete(recordId); } catch (_) {}
      }
      return;
    }

    // WebRTC Signaling Handlers (call_offer, call_answer, call_candidate, call_hangup, call_reject)
    if (msgType == 'call_offer' ||
        msgType == 'call_answer' ||
        msgType == 'call_candidate' ||
        msgType == 'call_hangup' ||
        msgType == 'call_reject') {
      if (!isMe) {
        try {
          final key = await EncryptionHelper.getRoomKey(incomingRoomId);
          final encryptedText = record.getStringValue('text');
          final decrypted = EncryptionHelper.decryptText(encryptedText, key, roomId: incomingRoomId);
          final payload = jsonDecode(decrypted) as Map<String, dynamic>;
          debugPrint("WebRTC [SIGNAL] Received $msgType in $incomingRoomId from $sender: $payload");

          if (msgType == 'call_offer') {
            final callId = payload['callId']?.toString() ?? '';
            final callerName = payload['callerName']?.toString() ?? sender;
            final isVideo = payload['isVideo'] == true;
            final rawSdp = payload['sdp']?.toString() ?? '';
            final isZipped = payload['sdp_z'] == true;
            final sdp = isZipped ? decompressSdp(rawSdp) : rawSdp;
            final sdpType = payload['type']?.toString() ?? 'offer';

            if (callId.isNotEmpty && sdp.isNotEmpty) {
              await WebRTCCallManager().handleIncomingOffer(
                roomId: incomingRoomId,
                targetServerUrl: client.baseUrl,
                callId: callId,
                callerName: callerName,
                isVideo: isVideo,
                sdp: sdp,
                sdpType: sdpType,
              );

              // Show Ringing & Vibration Notification with Action Buttons
              final callPayload = jsonEncode({
                'callId': callId,
                'callerName': callerName,
                'isVideo': isVideo,
                'sdp': sdp,
              });

              final androidDetails = AndroidNotificationDetails(
                'adlos_calls_channel_v2',
                'Adlos Anrufe',
                channelDescription: 'Eingehende Sprach- und Videoanrufe',
                importance: Importance.max,
                priority: Priority.max,
                fullScreenIntent: true,
                category: AndroidNotificationCategory.call,
                visibility: NotificationVisibility.public,
                ongoing: true,
                autoCancel: true,
                playSound: true,
                enableVibration: true,
                vibrationPattern: Int64List.fromList([0, 1000, 1000, 1000, 1000, 1000]),
                audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
                actions: <AndroidNotificationAction>[
                  const AndroidNotificationAction(
                    'action_call_reject',
                    'Ablehnen',
                    showsUserInterface: true,
                    cancelNotification: true,
                  ),
                  const AndroidNotificationAction(
                    'action_call_accept',
                    'Annehmen',
                    showsUserInterface: true,
                    cancelNotification: true,
                  ),
                ],
              );

              try {
                await flutterLocalNotificationsPlugin.show(
                  CALL_NOTIFICATION_ID,
                  isVideo ? '📹 Eingehender Videoanruf' : '📞 Eingehender Anruf',
                  '$callerName ruft an...',
                  NotificationDetails(android: androidDetails),
                  payload: callPayload,
                );
              } catch (e) {
                debugPrint("Error showing call notification: $e");
              }

              void showIncomingDialog([int attempts = 0]) {
                final navCtx = navigatorKey.currentContext;
                if (navCtx == null) {
                  if (attempts < 10) {
                    debugPrint("WebRTC: navigatorKey.currentContext is null, retry $attempts in 200ms...");
                    Future.delayed(const Duration(milliseconds: 200), () => showIncomingDialog(attempts + 1));
                  }
                  return;
                }
                debugPrint("WebRTC: Showing IncomingCallDialog for $callerName");
                showDialog(
                  context: navCtx,
                  barrierDismissible: false,
                  builder: (dialogCtx) {
                    _activeIncomingCallDialogContext = dialogCtx;
                    return IncomingCallDialog(
                      callerName: callerName,
                      isVideo: isVideo,
                      onAccept: () {
                        flutterLocalNotificationsPlugin.cancel(CALL_NOTIFICATION_ID);
                        _activeIncomingCallDialogContext = null;
                        Navigator.of(dialogCtx).pop();
                        navigatorKey.currentState?.push(
                          MaterialPageRoute(
                            builder: (context) => CallScreen(
                              isCaller: false,
                              isVideo: isVideo,
                              peerName: callerName,
                              sdpOffer: sdp,
                            ),
                          ),
                        );
                      },
                      onReject: () {
                        flutterLocalNotificationsPlugin.cancel(CALL_NOTIFICATION_ID);
                        _activeIncomingCallDialogContext = null;
                        Navigator.of(dialogCtx).pop();
                        WebRTCCallManager().rejectCall();
                      },
                    );
                  },
                ).whenComplete(() {
                  _activeIncomingCallDialogContext = null;
                });
              }

              showIncomingDialog();
            }
          } else if (msgType == 'call_answer') {
            final callId = payload['callId']?.toString() ?? '';
            final rawSdp = payload['sdp']?.toString() ?? '';
            final isZipped = payload['sdp_z'] == true;
            final sdp = isZipped ? decompressSdp(rawSdp) : rawSdp;
            final sdpType = payload['type']?.toString() ?? 'answer';
            if (callId.isNotEmpty && sdp.isNotEmpty) {
              await WebRTCCallManager().handleAnswer(
                callId: callId,
                sdp: sdp,
                sdpType: sdpType,
              );
            }
          } else if (msgType == 'call_candidate') {
            final callId = payload['callId']?.toString() ?? '';
            final candidate = payload['candidate']?.toString() ?? '';
            final sdpMid = payload['sdpMid']?.toString() ?? '';
            final sdpMLineIndex = payload['sdpMLineIndex'] is int
                ? payload['sdpMLineIndex'] as int
                : int.tryParse(payload['sdpMLineIndex']?.toString() ?? '0') ?? 0;
            if (callId.isNotEmpty && candidate.isNotEmpty) {
              await WebRTCCallManager().handleIceCandidate(
                callId: callId,
                candidate: candidate,
                sdpMid: sdpMid,
                sdpMLineIndex: sdpMLineIndex,
              );
            }
          } else if (msgType == 'call_hangup') {
            flutterLocalNotificationsPlugin.cancel(CALL_NOTIFICATION_ID);
            final callId = payload['callId']?.toString() ?? '';
            if (_activeIncomingCallDialogContext != null) {
              try {
                Navigator.of(_activeIncomingCallDialogContext!).pop();
              } catch (_) {}
              _activeIncomingCallDialogContext = null;
            }
            await WebRTCCallManager().handleRemoteHangup(callId: callId);
          } else if (msgType == 'call_reject') {
            flutterLocalNotificationsPlugin.cancel(CALL_NOTIFICATION_ID);
            final callId = payload['callId']?.toString() ?? '';
            if (_activeIncomingCallDialogContext != null) {
              try {
                Navigator.of(_activeIncomingCallDialogContext!).pop();
              } catch (_) {}
              _activeIncomingCallDialogContext = null;
            }
            await WebRTCCallManager().handleRemoteReject(callId: callId);
          }
        } catch (err) {
          debugPrint("Error handling WebRTC signaling message: $err");
        }
        // Instantly delete / burn signaling records from PocketBase once processed by recipient
        try {
          await client.collection('messages').delete(recordId);
          debugPrint("EPHEMERAL_RELAY: [BURN] WebRTC signal $msgType ($recordId) deleted by recipient.");
        } catch (_) {}
      }
      return;
    }

    // Catch-up Sync Handler for paired multi-devices
    final syncRoom = 'sync_$curContactId';
    if (incomingRoomId == syncRoom) {
      if (msgType == 'sync_request') {
        if (!isMe) {
          try {
            final contacts = await getContacts();
            final Map<String, List<Map<String, dynamic>>> recentHistory = {};
            for (final c in contacts) {
              final rId = (c.id == 'homeassistant_bot' || c.isGroup) ? c.id : EncryptionHelper.deriveRoomId(curContactId, c.id);
              final msgs = await ChatDatabaseHelper.instance.getMessagesForRoom(rId, limit: 100);
              if (msgs.isNotEmpty) {
                final List<Map<String, dynamic>> exportedMsgs = [];
                for (final m in msgs) {
                  final map = m.toMap();
                  if (m.type == 'image' && m.fileLocalPath.isNotEmpty && !kIsWeb) {
                    try {
                      final file = File(m.fileLocalPath);
                      if (file.existsSync()) {
                        final bytes = await file.readAsBytes();
                        if (bytes.length <= 1500000) {
                          map['file_local_path'] = 'data:image/jpeg;base64,${base64Encode(bytes)}';
                        }
                      }
                    } catch (_) {}
                  }
                  exportedMsgs.add(map);
                }
                recentHistory[rId] = exportedMsgs;
              }
            }
            if (recentHistory.isNotEmpty) {
              final historyJson = jsonEncode(recentHistory);
              if (historyJson.length > 4000) {
                final multipartFile = http.MultipartFile.fromBytes(
                  'file',
                  utf8.encode(historyJson),
                  filename: 'sync_data.json',
                  contentType: MediaType('application', 'json'),
                );
                await uploadMessageRecord(
                  serverUrl: serverUrl,
                  fields: {
                    'room': syncRoom,
                    'type': 'sync_data',
                    'sender': myUsername.isNotEmpty ? myUsername : 'Du',
                    'text': 'FILE_PAYLOAD',
                  },
                  file: multipartFile,
                  onProgress: (p, s, t) {},
                );
              } else {
                await client.collection('messages').create(body: {
                  'room': syncRoom,
                  'type': 'sync_data',
                  'sender': myUsername.isNotEmpty ? myUsername : 'Du',
                  'text': historyJson,
                });
              }
            }
            await client.collection('messages').delete(recordId);
          } catch (e) {
            debugPrint("Error responding to sync_request: $e");
          }
        }
        return;
      } else if (msgType == 'avatar_update') {
        if (!isMe) {
          try {
            String? newAvatarBase64;
            final fileField = record.getStringValue('file');
            if (fileField.isNotEmpty) {
              final fileUrl = client.files.getUrl(record, fileField).toString();
              final resp = await http.get(Uri.parse(fileUrl));
              if (resp.statusCode == 200) {
                newAvatarBase64 = base64Encode(resp.bodyBytes);
              }
            }
            if (newAvatarBase64 != null && newAvatarBase64.isNotEmpty) {
              await prefs.setString('my_avatar_base64', newAvatarBase64);
              _loadContactsAndChats();
            }
            await client.collection('messages').delete(recordId);
          } catch (e) {
            debugPrint("Error processing sync avatar_update: $e");
          }
        }
        return;
      } else if (msgType == 'sync_data') {
        try {
          var payloadText = record.getStringValue('text');
          final fileField = record.getStringValue('file');
          if (fileField.isNotEmpty && (payloadText == 'FILE_PAYLOAD' || payloadText.isEmpty)) {
            try {
              final fileUrl = client.files.getUrl(record, fileField).toString();
              final resp = await http.get(Uri.parse(fileUrl));
              if (resp.statusCode == 200) {
                payloadText = utf8.decode(resp.bodyBytes);
              }
            } catch (e) {
              debugPrint("Error reading sync file payload: $e");
            }
          }
          if (payloadText.isNotEmpty) {
            final Map<String, dynamic> history = jsonDecode(payloadText);
            for (final entry in history.entries) {
              if (entry.value is List) {
                for (final item in entry.value) {
                  if (item is Map<String, dynamic>) {
                    final localMsg = LocalChatMessage.fromMap(Map<String, dynamic>.from(item));
                    await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
                  }
                }
              }
            }
            _loadContactsAndChats();
            _loadUnreadCounts();
            globalRoomStream.add(record);
          }
          if (!isMe) {
            await client.collection('messages').delete(recordId);
          }
        } catch (e) {
          debugPrint("Error processing sync_data: $e");
        }
        return;
      }
    }

    // 5. Regular Message (Text, Link, Media, Video, Audio, Task, Group Invite)
    final existing = await ChatDatabaseHelper.instance.getMessageById(recordId);
    if (existing != null) {
      if (!isMe) {
        try { await client.collection('messages').delete(recordId); } catch (_) {}
      }
      return;
    }

    // Notes to self / self rooms should NEVER be processed from server
    final selfRoomId = EncryptionHelper.deriveRoomId(curContactId, curContactId);
    if (incomingRoomId == selfRoomId || incomingRoomId == curContactId || incomingRoomId.startsWith('self_') || incomingRoomId.contains('self') || msgType == 'self_note') {
      try { await client.collection('messages').delete(recordId); } catch (_) {}
      return;
    }

    final contactsList = await getContacts();
    final isHaDeleted = prefs.getBool('ha_bot_deleted') ?? false;
    final haToken = (prefs.getString('ha_token') ?? '').trim();
    final isHaConfigured = haToken.isNotEmpty && !isHaDeleted && contactsList.any((c) => c.id == 'homeassistant_bot');

    final expectedHaRoomId = EncryptionHelper.deriveRoomId(curContactId, 'homeassistant_bot');
    final isHaBot = isHaConfigured && (
      incomingRoomId == 'homeassistant_bot' || 
      incomingRoomId == 'home_assistant_local' ||
      incomingRoomId == expectedHaRoomId
    );

    Contact? matchedContact;
    if (isHaBot) {
      matchedContact = contactsList.firstWhere(
        (c) => c.id == 'homeassistant_bot',
        orElse: () => Contact(id: 'homeassistant_bot', name: 'Home Assistant', serverUrl: serverUrl),
      );
    } else {
      for (final c in contactsList) {
        if (c.isSelf || c.id == 'homeassistant_bot') continue; // Never match self or unconfigured HA from generic room
        final expectedRoomId = c.isGroup ? c.id : EncryptionHelper.deriveRoomId(curContactId, c.id);
        if (expectedRoomId == incomingRoomId || c.id == incomingRoomId) {
          matchedContact = c;
          break;
        }
      }
    }

    if (matchedContact == null || matchedContact.isSelf) {
      debugPrint("EPHEMERAL_RELAY: Ignoring message for unknown room $incomingRoomId");
      if (!isMe) {
        try { await client.collection('messages').delete(recordId); } catch (_) {}
      }
      return;
    }

    final canonicalRoomId = isHaBot ? 'homeassistant_bot' : incomingRoomId;
    final activeIds = prefs.getStringList('active_chats') ?? [];
    if (!activeIds.contains(canonicalRoomId)) {
      activeIds.add(canonicalRoomId);
      await prefs.setStringList('active_chats', activeIds);
    }

    final key = await EncryptionHelper.getRoomKey(incomingRoomId);
    String decryptedText = '';
    String localFilePath = '';

    // Download media if present
    final fileField = record.getStringValue('file');
    final rawMedia = fileField.isNotEmpty ? fileField : _extractMediaFromHaJson(record.data);
    if (rawMedia.isNotEmpty) {
      try {
        if (fileField.isNotEmpty &&
            !fileField.startsWith('http') &&
            !fileField.startsWith('/') &&
            !fileField.startsWith('data:') &&
            !fileField.startsWith('camera.')) {
          // Standard PocketBase attachment
          final fileUrl = client.files.getUrl(record, fileField).toString();
          final resp = await http.get(Uri.parse(fileUrl));
          if (resp.statusCode == 200) {
            Uint8List bytes = resp.bodyBytes;
            if (key.isNotEmpty) {
              try {
                bytes = EncryptionHelper.decryptBytes(bytes, key);
              } catch (_) {}
            }
            if (kIsWeb) {
              final isVideo = fileField.toLowerCase().endsWith('.mp4') || fileField.toLowerCase().endsWith('.mov');
              final isPng = fileField.toLowerCase().endsWith('.png');
              final mime = isVideo ? 'video/mp4' : (isPng ? 'image/png' : 'image/jpeg');
              localFilePath = 'data:$mime;base64,${base64Encode(bytes)}';
            } else {
              final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
              final targetFile = File('$mediaDir/${recordId}_$fileField');
              await targetFile.writeAsBytes(bytes);
              localFilePath = targetFile.path;
            }
          }
        } else {
          // External URL, HA camera proxy, relative HA path, or Base64 data URI
          localFilePath = await _downloadAndSaveMediaFile(
            rawMedia,
            roomId: incomingRoomId,
            recordId: recordId,
            roomKey: key,
          );
        }
      } catch (e) {
        debugPrint("Error downloading media in processAndBurnIncomingRecord: $e");
      }
    }

    // Decrypt text
    final encryptedText = record.getStringValue('text');
    if (encryptedText.isNotEmpty) {
      try {
        decryptedText = EncryptionHelper.decryptText(
          encryptedText,
          key.isNotEmpty ? key : null,
          roomId: incomingRoomId,
        );
      } catch (_) {
        decryptedText = encryptedText;
      }
    }

    // If text was empty or caption-only, check if rawMedia wasn't already assigned
    if (localFilePath.isEmpty && decryptedText.isNotEmpty && isHaBot) {
      final possibleMedia = _extractMediaFromHaJson(decryptedText);
      if (possibleMedia.isNotEmpty) {
        try {
          localFilePath = await _downloadAndSaveMediaFile(
            possibleMedia,
            roomId: incomingRoomId,
            recordId: recordId,
            roomKey: key,
          );
        } catch (_) {}
      }
    }

    if (msgType == 'task') {
      try {
        final taskMap = jsonDecode(decryptedText);
        await saveIncomingTaskForCalendar(taskMap, recordId, sender, fileUrl: localFilePath, roomKey: key, roomId: incomingRoomId);
      } catch (_) {}
    } else if (msgType == 'group_invite') {
      try {
        final parsed = jsonDecode(decryptedText);
        if (parsed is Map<String, dynamic>) {
          final groupId = parsed['id']?.toString() ?? '';
          final groupName = parsed['name']?.toString() ?? 'Gruppe';
          final groupKey = parsed['group_key']?.toString() ?? '';
          final homeServer = parsed['home_server']?.toString() ?? serverUrl;
          final groupPhoto = parsed['group_photo']?.toString();
          if (groupId.isNotEmpty && groupKey.isNotEmpty) {
            await addContact(groupId, groupName, homeServer, isGroup: true, avatarBase64: groupPhoto);
            await EncryptionHelper.saveRoomKey(groupId, groupKey);
            final activeList = prefs.getStringList('active_chats') ?? [];
            if (!activeList.contains(groupId)) {
              activeList.add(groupId);
              await prefs.setStringList('active_chats', activeList);
            }
            _loadContactsAndChats();
          }
        }
      } catch (_) {}
    }

    var effectiveType = msgType;
    if (effectiveType.isEmpty || effectiveType == 'text') {
      if (localFilePath.isNotEmpty || rawMedia.isNotEmpty) {
        final lower = (localFilePath.isNotEmpty ? localFilePath : rawMedia).toLowerCase();
        if (lower.endsWith('.mp4') || lower.endsWith('.mov')) {
          effectiveType = 'video';
        } else {
          effectiveType = 'image';
        }
      } else {
        effectiveType = 'text';
      }
    }

    // Save to SQLite
    final localMsg = LocalChatMessage(
      id: recordId,
      roomId: canonicalRoomId,
      sender: sender,
      type: effectiveType,
      text: decryptedText,
      fileLocalPath: localFilePath.isNotEmpty ? localFilePath : rawMedia,
      created: record.created.isNotEmpty ? record.created : DateTime.now().toUtc().toIso8601String(),
      updated: record.updated.isNotEmpty ? record.updated : DateTime.now().toUtc().toIso8601String(),
      isMe: isMe ? 1 : 0,
      isRead: isMe ? 1 : 0,
    );
    await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);

    // BURN IT IMMEDIATELY FROM SERVER!
    if (!isMe) {
      try {
        await client.collection('messages').delete(recordId);
        debugPrint("EPHEMERAL_RELAY: [BURN] Record $recordId deleted from PocketBase & MinIO.");
      } catch (err) {
        debugPrint("EPHEMERAL_RELAY: Delete error for $recordId: $err");
      }
    }

    globalMessageStream.add(localMsg.toRecordModel());

    // Notifications
    if (!isMe && !kIsWeb && Platform.isAndroid) {
      final displayTitle = matchedContact != null
          ? (matchedContact.isGroup ? '${matchedContact.name} ($sender)' : matchedContact.name)
          : (sender.isNotEmpty ? sender : 'Neue Nachricht');

      String notifContent = decryptedText.isNotEmpty ? decryptedText : 'Neue Nachricht';
      if (msgType == 'image') notifContent = '📷 Foto';
      if (msgType == 'video') notifContent = '🎥 Video';
      if (msgType == 'audio') notifContent = '🎤 Sprachnachricht';
      if (msgType == 'task') {
        String taskTitle = 'Aufgabe / Termin';
        try {
          final taskMap = jsonDecode(decryptedText);
          if (taskMap is Map && taskMap['title'] != null && taskMap['title'].toString().trim().isNotEmpty) {
            taskTitle = taskMap['title'].toString().trim();
          }
        } catch (_) {}
        notifContent = '📌 Termin: $taskTitle';
      }
      if (msgType == 'group_invite') notifContent = '👥 Gruppeneinladung';

      showAppNotification(canonicalRoomId, displayTitle, notifContent);
    }
  }

  Future<void> _closePocketBaseConnection() async {
    final unsubs = List<Future<void> Function()>.from(_activeSubscriptions.values);
    _activeSubscriptions.clear();
    for (final unsub in unsubs) {
      try {
        await unsub();
      } catch (e) {
        debugPrint("Error unsubscribing: $e");
      }
    }
  }

  void _loadRooms() async {
    _loadContactsAndChats();
  }

  Future<void> _startGlobalMessageListener() async {
    // Unsubscribe from any active ones first
    await _closePocketBaseConnection();

    // Collect all unique server URLs
    final Set<String> uniqueServers = { serverUrl }; // our home server
    for (final contact in _contacts) {
      if (contact.serverUrl.isNotEmpty) {
        uniqueServers.add(contact.serverUrl);
      }
    }

    for (final url in uniqueServers) {
      try {
        debugPrint("Abonniere messages auf Server: $url");
        final client = PocketBaseManager.getClient(url);
        final unsub = await client.collection('messages').subscribe('*', (e) async {
          debugPrint("SSE Event empfangen von $url: ${e.action} - Room: ${e.record?.getStringValue('room')} - Type: ${e.record?.getStringValue('type')}");
          if ((e.action == 'create' || e.action == 'update') && e.record != null) {
            await processAndBurnIncomingRecord(client, e.record!);
            _loadUnreadCounts();
          }
        });
        _activeSubscriptions[url] = unsub;
        debugPrint("DEBUG_NOTIF: Abonniert auf $url. ClientId: ${client.realtime.clientId}");
      } catch (e) {
        debugPrint("Global listener setup error on server $url: $e");
      }
    }

    Future.delayed(const Duration(milliseconds: 600), () {
      _requestCatchUpSync();
    });
  }

  void _requestCatchUpSync() async {
    if (myContactId.isEmpty || serverUrl.isEmpty) return;
    try {
      final pbClient = PocketBaseManager.getClient(serverUrl);
      final syncRoom = 'sync_$myContactId';
      await pbClient.collection('messages').create(body: {
        'room': syncRoom,
        'type': 'sync_request',
        'sender': myUsername,
        'text': DateTime.now().toUtc().toIso8601String(),
      });
    } catch (_) {}
  }

  void _openRoom(String roomId, String roomName, String chatServerUrl, {bool isGroup = false, bool isSelf = false}) async {
    if (mounted) {
      setState(() {
        unreadCounts[roomId] = 0;
      });
    }

    if (mounted) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => ChatRoomScreen(
            roomId: roomId,
            roomName: roomName,
            serverUrl: chatServerUrl,
            isGroup: isGroup,
            isSelf: isSelf,
          ),
        ),
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('last_read_$roomId', DateTime.now().toUtc().toIso8601String().replaceFirst('T', ' '));
      _loadUnreadCounts();
      _loadRooms();
    }
  }

  void _showSettingsDialog() async {
    final TextEditingController urlController = TextEditingController(text: serverUrl);

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('App Einstellungen'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: FutureBuilder<List<Contact>>(
                  future: getContacts(),
                  builder: (context, snapshot) {
                    final selfContact = snapshot.data?.firstWhere((c) => c.isSelf, orElse: () => Contact(id: myContactId, name: myUsername, serverUrl: serverUrl, isSelf: true));
                    final avatarProvider = selfContact != null ? getAvatarProvider(selfContact) : null;

                    return Column(
                      children: [
                        Stack(
                          alignment: Alignment.bottomRight,
                          children: [
                            CircleAvatar(
                              radius: 40,
                              backgroundColor: const Color(0xFF00B4D8).withValues(alpha: 0.2),
                              backgroundImage: avatarProvider,
                              child: avatarProvider == null
                                  ? const Icon(Icons.person, size: 44, color: Color(0xFF00E5FF))
                                  : null,
                            ),
                            CircleAvatar(
                              radius: 14,
                              backgroundColor: const Color(0xFF00B4D8),
                              child: IconButton(
                                padding: EdgeInsets.zero,
                                icon: const Icon(Icons.camera_alt, size: 14, color: Colors.white),
                                onPressed: () async {
                                  final base64 = await _pickAvatarAsBase64();
                                  if (base64 != null) {
                                    await updateMyAvatar(base64);
                                    if (context.mounted) {
                                      Navigator.pop(context);
                                      _loadContactsAndChats();
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(content: Text('Profilbild aktualisiert und an Kontakte synchronisiert!')),
                                      );
                                    }
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextButton.icon(
                          icon: const Icon(Icons.photo_library, size: 16),
                          label: const Text('Profilbild ändern', style: TextStyle(fontSize: 13, color: Color(0xFF38BDF8))),
                          onPressed: () async {
                            final base64 = await _pickAvatarAsBase64();
                            if (base64 != null) {
                              await updateMyAvatar(base64);
                              if (context.mounted) {
                                Navigator.pop(context);
                                _loadContactsAndChats();
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Profilbild aktualisiert und an Kontakte synchronisiert!')),
                                );
                              }
                            }
                          },
                        ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),
              const Text('PocketBase Server', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),
              TextField(
                controller: urlController,
                decoration: const InputDecoration(labelText: 'Server URL (z.B. https://pocket.nextbee.org)', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 16),
              const Text('Mein Name (Benutzername)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),
              TextField(
                controller: TextEditingController(text: myUsername),
                enabled: false,
                readOnly: true,
                decoration: const InputDecoration(labelText: 'Dein Name (nicht veränderbar)', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 16),
              const Divider(),
              const SizedBox(height: 16),
              const Text('Sicherheit', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),
              StatefulBuilder(
                builder: (dialogCtx, setDialogState) {
                  return FutureBuilder<bool>(
                    future: SharedPreferences.getInstance().then((p) => p.getBool('app_lock_biometric_enabled') ?? false),
                    builder: (ctx, snap) {
                      final isLockOn = snap.data ?? appLockStateNotifier.value;
                      return Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F1B24),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFF00B4D8).withValues(alpha: 0.2)),
                        ),
                        child: SwitchListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                          secondary: const Icon(Icons.fingerprint, color: Color(0xFF00E5FF), size: 28),
                          title: const Text('App-Sperre (Biometrie)', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                          subtitle: const Text(
                            'Sichert Adlos beim Start und im Hintergrund mit Fingerabdruck / Gesichtserkennung ab.',
                            style: TextStyle(fontSize: 11, color: Colors.white70),
                          ),
                          value: isLockOn,
                          activeColor: const Color(0xFF00E5FF),
                          onChanged: (bool enable) async {
                            if (enable) {
                              final canAuth = await BiometricLockHelper.isBiometricAvailable();
                              if (!canAuth) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Keine Biometrie oder Gerätesperre auf diesem Gerät eingerichtet.')),
                                  );
                                }
                                return;
                              }
                              final ok = await BiometricLockHelper.authenticate(
                                reason: 'Bestätige deinen Fingerabdruck, um die App-Sperre zu aktivieren.',
                              );
                              if (!ok) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Authentifizierung abgebrochen oder fehlgeschlagen.')),
                                  );
                                }
                                return;
                              }
                            }
                            final prefs = await SharedPreferences.getInstance();
                            await prefs.setBool('app_lock_biometric_enabled', enable);
                            appLockStateNotifier.value = enable;
                            setDialogState(() {});
                          },
                        ),
                      );
                    },
                  );
                },
              ),
              const SizedBox(height: 16),
              const Divider(),
              const SizedBox(height: 16),
              const Text('Datensynchronisation', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.qr_code_scanner, color: Colors.white),
                  label: const Text('Web-Gerät verknüpfen (QR scannen)', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF00B4D8),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () {
                    Navigator.pop(context);
                    _scanAndPairWebDevice();
                  },
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.sync_alt, color: Color(0xFF00E5FF)),
                  label: const Text('Konto exportieren (Sync QR)', style: TextStyle(color: Color(0xFF00E5FF))),
                  onPressed: () {
                    Navigator.pop(context);
                    _exportAccount(this.context);
                  },
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.logout, color: Colors.redAccent),
                  label: const Text('Konto abmelden / Gerät entkoppeln', style: TextStyle(color: Colors.redAccent)),
                  onPressed: () async {
                    final choice = await showDialog<String>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Konto abmelden / löschen'),
                        content: const Text(
                          'Möchtest du dich nur auf diesem Gerät abmelden oder das Konto auf ALLEN synchronisierten Geräten abmelden / löschen?',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, 'cancel'),
                            child: const Text('Abbrechen'),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, 'local'),
                            child: const Text('Nur dieses Gerät'),
                          ),
                          FilledButton(
                            style: FilledButton.styleFrom(backgroundColor: Colors.red),
                            onPressed: () => Navigator.pop(ctx, 'all'),
                            child: const Text('Auf allen Geräten'),
                          ),
                        ],
                      ),
                    );

                    if (choice == 'all') {
                      try {
                        final client = PocketBaseManager.getClient(serverUrl);
                        await client.collection('messages').create(body: {
                          'room': 'vault_$myContactId',
                          'type': 'vault_revoke',
                          'sender': myUsername,
                          'text': 'Konto wurde abgemeldet.',
                        });
                      } catch (_) {}
                    }

                    if (choice == 'local' || choice == 'all') {
                      final p = await SharedPreferences.getInstance();
                      await p.clear();
                      myUsername = "";
                      myContactId = "";
                      if (mounted) {
                        Navigator.pop(context);
                        Navigator.pushReplacement(
                          this.context,
                          MaterialPageRoute(builder: (context) => const UsernameScreen()),
                        );
                      }
                    }
                  },
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
          FilledButton(
            onPressed: () async {
              final newUrl = urlController.text.trim();

              final prefs = await SharedPreferences.getInstance();

              if (newUrl.isNotEmpty && newUrl != serverUrl) {
                await prefs.setString('server_url', newUrl);
                serverUrl = newUrl;
                
                _closePocketBaseConnection();
                pb = PocketBase(
                  serverUrl,
                  httpClientFactory: getHttpClientFactory(),
                );
                _initPocketBaseConnection();
              }
              
              final isAndroid = !kIsWeb && Platform.isAndroid;
              if (isAndroid) {
                final service = FlutterBackgroundService();
                if (await service.isRunning()) {
                  service.invoke('stopService');
                  Future.delayed(const Duration(seconds: 1), () {
                    service.startService();
                  });
                }
              }
              
              if (mounted) Navigator.pop(context);
            },
            child: const Text('Speichern'),
          ),
        ],
      ),
    );
  }

  void _exportAccount(BuildContext targetContext) {
    showDialog(
      context: targetContext,
      builder: (ctx) => const ExportAccountDialog(),
    );
  }

  void _scanAndPairWebDevice() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (scanContext) => QRScannerScreen(
          onScanSuccess: (scannedPayload) {
            if (scannedPayload.startsWith('ADLOS_PAIR:')) {
              Future.delayed(const Duration(milliseconds: 300), () {
                if (mounted) {
                  _performWebPairing(scannedPayload);
                }
              });
            } else {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Kein gültiger Adlos Web-Pairing QR-Code!')),
                );
              }
            }
          },
        ),
      ),
    );
  }

  void _performWebPairing(String payload) async {
    if (!mounted) return;
    final parts = payload.split(':');
    if (parts.length < 2) return;
    final sessionId = parts[1];
    final targetServer = parts.length >= 3 && parts[2].isNotEmpty ? parts.sublist(2).join(':') : serverUrl;

    final TextEditingController passwordController = TextEditingController();

    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Web-Gerät verknüpfen'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Möchtest du deine Kontodaten sicher mit dem Web-Browser verknüpfen?'),
            const SizedBox(height: 14),
            const Text('Gib dein Synchronisations-Passwort ein:'),
            const SizedBox(height: 8),
            TextField(
              controller: passwordController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Synchronisations-Passwort',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () async {
              final password = passwordController.text.trim();
              if (password.isEmpty) return;
              Navigator.pop(dialogCtx);

              try {
                final prefs = await SharedPreferences.getInstance();
                final username = prefs.getString('username') ?? '';
                final contactIdVal = prefs.getString('my_contact_id') ?? '';
                final serverUrlVal = prefs.getString('server_url') ?? '';

                final List<Contact> contacts = await getContacts();
                final List<Map<String, dynamic>> contactsJson = contacts.map((c) => c.toJson()).toList();
                final myAvatarBase64 = prefs.getString('my_avatar_base64') ?? '';
                final List<String> activeChats = prefs.getStringList('active_chats') ?? [];

                final Map<String, String> roomKeys = {};
                final Map<String, List<Map<String, dynamic>>> chatHistory = {};
                for (final c in contacts) {
                  final roomId = (c.id == 'homeassistant_bot' || c.isGroup) ? c.id : EncryptionHelper.deriveRoomId(myContactId, c.id);
                  final key = prefs.getString('room_key_$roomId');
                  if (key != null && key.isNotEmpty) {
                    roomKeys[roomId] = key;
                  }
                  try {
                    final msgs = await ChatDatabaseHelper.instance.getMessagesForRoom(roomId, limit: 300);
                    if (msgs.isNotEmpty) {
                      final List<Map<String, dynamic>> exportedMsgs = [];
                      for (final m in msgs) {
                        final map = m.toMap();
                        if (m.type == 'image' && m.fileLocalPath.isNotEmpty && !kIsWeb) {
                          try {
                            final file = File(m.fileLocalPath);
                            if (file.existsSync()) {
                              final bytes = await file.readAsBytes();
                              if (bytes.length <= 1500000) {
                                map['file_local_path'] = 'data:image/jpeg;base64,${base64Encode(bytes)}';
                              }
                            }
                          } catch (_) {}
                        }
                        exportedMsgs.add(map);
                      }
                      chatHistory[roomId] = exportedMsgs;
                    }
                  } catch (_) {}
                }

                final haUrl = prefs.getString('ha_url') ?? '';
                final haToken = prefs.getString('ha_token') ?? '';
                final haAgentId = prefs.getString('ha_agent_id') ?? '';
                final haSttEngineId = prefs.getString('ha_stt_engine_id') ?? '';
                final haChatEnabled = prefs.getBool('ha_chat_enabled') ?? false;

                final accountData = {
                  'username': username,
                  'my_contact_id': contactIdVal,
                  'server_url': serverUrlVal,
                  'contacts_list': contactsJson,
                  'my_avatar_base64': myAvatarBase64,
                  'active_chats': activeChats,
                  'room_keys': roomKeys,
                  'chat_history': chatHistory,
                  'ha_url': haUrl,
                  'ha_token': haToken,
                  'ha_agent_id': haAgentId,
                  'ha_stt_engine_id': haSttEngineId,
                  'ha_chat_enabled': haChatEnabled,
                };

                final jsonStr = jsonEncode(accountData);
                final encryptedData = EncryptionHelper.encryptWithPassword(jsonStr, password);
                final syncPayload = 'ADLOS_SYNC:$encryptedData';

                final serverToUse = targetServer.isNotEmpty ? targetServer : serverUrl;
                if (syncPayload.length > 4000) {
                  final multipartFile = http.MultipartFile.fromBytes(
                    'file',
                    utf8.encode(syncPayload),
                    filename: 'pairing_data.json',
                    contentType: MediaType('application', 'json'),
                  );
                  await uploadMessageRecord(
                    serverUrl: serverToUse,
                    fields: {
                      'room': sessionId,
                      'type': 'pairing_data',
                      'sender': username,
                      'text': 'FILE_PAYLOAD',
                    },
                    file: multipartFile,
                    onProgress: (p, s, t) {},
                  );
                } else {
                  final pairingPb = PocketBase(serverToUse);
                  await pairingPb.collection('messages').create(body: {
                    'room': sessionId,
                    'type': 'pairing_data',
                    'sender': username,
                    'text': syncPayload,
                  });
                }

                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Web-Gerät erfolgreich gekoppelt!')),
                  );
                }
              } catch (e) {
                debugPrint("Fehler beim Web-Pairing: $e");
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Web-Pairing fehlgeschlagen: $e')),
                  );
                }
              }
            },
            child: const Text('Koppeln'),
          ),
        ],
      ),
    );
  }

  Future<Map<String, String>?> _redeemInvite(String inviteId, String homeServer) async {
    try {
      final client = PocketBaseManager.getClient(homeServer);
      final record = await client.collection('invites').getOne(inviteId);
      final creatorId = record.getStringValue('creator_id');
      final creatorName = record.getStringValue('creator_name');
      final sUrl = record.getStringValue('server_url');

      if (creatorId.isNotEmpty && creatorName.isNotEmpty && sUrl.isNotEmpty) {
        try {
          await client.collection('invites').delete(inviteId);
        } catch (e) {
          debugPrint('Fehler beim Löschen der Einladung: $e');
        }
        return {
          'id': creatorId,
          'name': creatorName,
          'home_server': sUrl,
        };
      }
    } catch (e) {
      debugPrint('Fehler beim Einlösen des Tickets: $e');
    }
    return null;
  }

  Future<void> _handleContactScanSuccess(String targetId, String targetName, String targetHomeServer) async {
    final added = await addContact(targetId, targetName, targetHomeServer);
    final handshakeSuccess = await sendContactHandshake(targetId, targetHomeServer);
    
    final prefs = await SharedPreferences.getInstance();
    final activeIds = prefs.getStringList('active_chats') ?? [];
    if (!activeIds.contains(targetId)) {
      activeIds.add(targetId);
      await prefs.setStringList('active_chats', activeIds);
    }
    
    _initPocketBaseConnection();
    if (mounted) {
      if (handshakeSuccess) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(added 
              ? '$targetName zum Telefonbuch hinzugefügt!' 
              : 'Verbindung mit $targetName aktualisiert!'),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.redAccent,
            content: Text('Fehler beim Senden des Handshakes an $targetName! Bitte Internetverbindung prüfen.'),
          ),
        );
      }
    }
  }

  void _showMyQRDialog() {
    showDialog(
      context: context,
      builder: (context) => MyQRDialog(
        myContactId: myContactId,
        myUsername: myUsername,
        serverUrl: serverUrl,
      ),
    );
  }

  void _showAddContactDialog() {
    final TextEditingController idController = TextEditingController();
    final TextEditingController nameController = TextEditingController();
    final TextEditingController serverController = TextEditingController(text: serverUrl);

    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Kontakt hinzufügen'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton.icon(
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('QR-Code scannen'),
                onPressed: () {
                  Navigator.pop(dialogContext);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => QRScannerScreen(
                        onScanSuccess: (scannedData) async {
                          if (scannedData.startsWith('ADLOS_PAIR:')) {
                            Future.delayed(const Duration(milliseconds: 300), () {
                              if (mounted) {
                                _performWebPairing(scannedData);
                              }
                            });
                            return;
                          }

                          final haResult = _parseHomeAssistantPayload(scannedData);
                          if (haResult != null) {
                            await _showHomeAssistantSetupModal(
                              context,
                              haResult,
                              onComplete: (haUrl) {
                                _loadContactsAndChats();
                                if (context.mounted) {
                                  _openRoom('homeassistant_bot', 'Home Assistant', haUrl);
                                }
                              },
                            );
                            return;
                          }

                          try {
                            final parsed = jsonDecode(scannedData);
                            if (parsed['action'] == 'adlos_invite' || parsed['action'] == 'chad_invite') {
                              final inviteId = parsed['invite_id']?.toString() ?? '';
                              final inviteHomeServer = parsed['home_server']?.toString() ?? serverUrl;
                              if (inviteId.isNotEmpty) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Löse Einladungstoken ein...'), duration: Duration(seconds: 1)),
                                  );
                                }
                                final resolved = await _redeemInvite(inviteId, inviteHomeServer);
                                if (resolved != null) {
                                  await _handleContactScanSuccess(resolved['id']!, resolved['name']!, resolved['home_server']!);
                                } else {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        backgroundColor: Colors.redAccent,
                                        content: Text('Einladungstoken ist ungültig oder abgelaufen!'),
                                      ),
                                    );
                                  }
                                }
                              }
                            } else if (parsed['action'] == 'adlos_contact' || parsed['action'] == 'chad_contact') {
                              final targetId = parsed['id']?.toString() ?? '';
                              final targetName = parsed['name']?.toString() ?? '';
                              final targetHomeServer = parsed['home_server']?.toString() ?? serverUrl;
                              if (targetId.isNotEmpty && targetName.isNotEmpty) {
                                await _handleContactScanSuccess(targetId, targetName, targetHomeServer);
                              }
                            }
                          } catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Ungültiger Kontakt-QR-Code!')),
                              );
                            }
                          }
                        },
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 16),
              const Row(
                children: [
                  Expanded(child: Divider()),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: Text('ODER MANUELL', style: TextStyle(color: Colors.white30, fontSize: 11, fontWeight: FontWeight.bold)),
                  ),
                  Expanded(child: Divider()),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: idController,
                decoration: const InputDecoration(labelText: 'Kontakt-Code (15-stellig)', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: nameController,
                decoration: const InputDecoration(labelText: 'Anzeigename', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: serverController,
                decoration: const InputDecoration(labelText: 'Heim-Server des Kontakts', border: OutlineInputBorder()),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () async {
              final targetId = idController.text.trim();
              final targetName = nameController.text.trim();
              final targetHomeServer = serverController.text.trim().isEmpty ? serverUrl : serverController.text.trim();
              if (targetId.isEmpty || targetName.isEmpty) return;
              
              if (targetId.length != 15) {
                ScaffoldMessenger.of(dialogContext).showSnackBar(
                  const SnackBar(content: Text('Der Kontakt-Code muss genau 15 Zeichen lang sein!')),
                );
                return;
              }

              final added = await addContact(targetId, targetName, targetHomeServer);
              final handshakeSuccess = await sendContactHandshake(targetId, targetHomeServer);
              
              // Add to active chats list so it shows up in Chats tab!
              final prefs = await SharedPreferences.getInstance();
              final activeIds = prefs.getStringList('active_chats') ?? [];
              if (!activeIds.contains(targetId)) {
                activeIds.add(targetId);
                await prefs.setStringList('active_chats', activeIds);
              }
              
              _initPocketBaseConnection();
              Navigator.pop(dialogContext);
              if (context.mounted) {
                if (handshakeSuccess) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(added 
                        ? '$targetName zum Telefonbuch hinzugefügt!' 
                        : 'Verbindung mit $targetName aktualisiert!'),
                    ),
                  );
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      backgroundColor: Colors.redAccent,
                      content: Text('Fehler beim Senden des Handshakes an $targetName! Bitte Internetverbindung prüfen.'),
                    ),
                  );
                }
              }
            },
            child: const Text('Hinzufügen'),
          ),
        ],
      ),
    );
  }

  void _openScanner() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => QRScannerScreen(
          onManualAdd: _showAddContactDialog,
          onScanSuccess: (scannedData) async {
            if (scannedData.startsWith('ADLOS_PAIR:')) {
              Future.delayed(const Duration(milliseconds: 300), () {
                if (mounted) {
                  _performWebPairing(scannedData);
                }
              });
              return;
            }

            final haResult = _parseHomeAssistantPayload(scannedData);
            if (haResult != null) {
              await _showHomeAssistantSetupModal(
                context,
                haResult,
                onComplete: (haUrl) {
                  _loadContactsAndChats();
                  if (context.mounted) {
                    _openRoom('homeassistant_bot', 'Home Assistant', haUrl);
                  }
                },
              );
              return;
            }

            try {
              final parsed = jsonDecode(scannedData);
              if (parsed['action'] == 'adlos_invite' || parsed['action'] == 'chad_invite') {
                final inviteId = parsed['invite_id']?.toString() ?? '';
                final inviteHomeServer = parsed['home_server']?.toString() ?? serverUrl;
                if (inviteId.isNotEmpty) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Löse Einladungstoken ein...'), duration: Duration(seconds: 1)),
                    );
                  }
                  final resolved = await _redeemInvite(inviteId, inviteHomeServer);
                  if (resolved != null) {
                    await _handleContactScanSuccess(resolved['id']!, resolved['name']!, resolved['home_server']!);
                  } else {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          backgroundColor: Colors.redAccent,
                          content: Text('Einladungstoken ist ungültig oder abgelaufen!'),
                        ),
                      );
                    }
                  }
                }
              } else if (parsed['action'] == 'adlos_contact' || parsed['action'] == 'chad_contact') {
                final targetId = parsed['id']?.toString() ?? '';
                final targetName = parsed['name']?.toString() ?? '';
                final targetHomeServer = parsed['home_server']?.toString() ?? serverUrl;
                if (targetId.isNotEmpty && targetName.isNotEmpty) {
                  await _handleContactScanSuccess(targetId, targetName, targetHomeServer);
                }
              } else if (parsed['action'] == 'adlos_group' || parsed['action'] == 'chad_group') {
                final groupId = parsed['id']?.toString() ?? '';
                final groupName = parsed['name']?.toString() ?? '';
                final groupKey = parsed['group_key']?.toString() ?? '';
                final homeServer = parsed['home_server']?.toString() ?? serverUrl;
                final groupPhoto = parsed['group_photo']?.toString();
                
                if (groupId.isNotEmpty && groupName.isNotEmpty && groupKey.isNotEmpty) {
                  await addContact(groupId, groupName, homeServer, isGroup: true, avatarBase64: groupPhoto);
                  await EncryptionHelper.saveRoomKey(groupId, groupKey);
                  
                  final prefs = await SharedPreferences.getInstance();
                  final activeIds = prefs.getStringList('active_chats') ?? [];
                  if (!activeIds.contains(groupId)) {
                    activeIds.add(groupId);
                    await prefs.setStringList('active_chats', activeIds);
                  }
                  
                  _initPocketBaseConnection();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Gruppe "$groupName" erfolgreich beigetreten!')),
                    );
                    _openRoom(groupId, groupName, homeServer);
                  }
                }
              }
            } catch (e) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Ungültiger QR-Code!')),
                );
              }
            }
          },
        ),
      ),
    );
  }

  void _showCreateGroupDialog() async {
    final TextEditingController nameController = TextEditingController();
    final candidateContacts = _contacts.where((c) => !c.isGroup && !c.isSelf && c.id != 'homeassistant_bot' && c.id != myContactId).toList();
    final Set<String> selectedContactIds = {};

    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final allSelected = candidateContacts.isNotEmpty && selectedContactIds.length == candidateContacts.length;

          return AlertDialog(
            backgroundColor: const Color(0xFF1E1E2E),
            title: const Row(
              children: [
                Icon(Icons.group_add, color: Colors.blueAccent),
                SizedBox(width: 8),
                Text('Gruppe erstellen', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              ],
            ),
            content: SizedBox(
              width: MediaQuery.of(context).size.width * 0.88,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(
                        labelText: 'Gruppenname *',
                        border: OutlineInputBorder(),
                      ),
                      autofocus: true,
                      maxLength: 30,
                    ),
                    if (candidateContacts.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Mitglieder hinzufügen (${selectedContactIds.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.grey)),
                          TextButton(
                            onPressed: () {
                              setDialogState(() {
                                if (allSelected) {
                                  selectedContactIds.clear();
                                } else {
                                  selectedContactIds.addAll(candidateContacts.map((c) => c.id));
                                }
                              });
                            },
                            child: Text(allSelected ? 'Keine' : 'Alle auswählen', style: const TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                      const Divider(height: 1),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 200),
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: candidateContacts.map((contact) {
                              final isSelected = selectedContactIds.contains(contact.id);
                              final color = getDistinctPersonColor(contact.name);
                              return CheckboxListTile(
                                contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
                                value: isSelected,
                                activeColor: Colors.blueAccent,
                                secondary: CircleAvatar(
                                  radius: 14,
                                  backgroundColor: color.withValues(alpha: 0.2),
                                  child: Text(
                                    contact.name.isNotEmpty ? contact.name[0].toUpperCase() : '?',
                                    style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 12),
                                  ),
                                ),
                                title: Text(contact.name, style: const TextStyle(fontSize: 14)),
                                onChanged: (bool? value) {
                                  setDialogState(() {
                                    if (value == true) {
                                      selectedContactIds.add(contact.id);
                                    } else {
                                      selectedContactIds.remove(contact.id);
                                    }
                                  });
                                },
                              );
                            }).toList(),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Abbrechen'),
              ),
              FilledButton(
                onPressed: () async {
                  final groupName = nameController.text.trim();
                  if (groupName.isEmpty) return;

                  final random = Random.secure();
                  const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
                  final groupId = 'g_' + List.generate(13, (index) => chars[random.nextInt(chars.length)]).join();

                  final groupKey = EncryptionHelper.generateRandomKey();
                  await EncryptionHelper.saveRoomKey(groupId, groupKey);
                  await addContact(groupId, groupName, serverUrl, isGroup: true, creatorId: myContactId);

                  final prefs = await SharedPreferences.getInstance();
                  final activeIds = prefs.getStringList('active_chats') ?? [];
                  if (!activeIds.contains(groupId)) {
                    activeIds.add(groupId);
                    await prefs.setStringList('active_chats', activeIds);
                  }
                  syncCloudVault();

                  // Invite selected contacts
                  final selectedContacts = candidateContacts.where((c) => selectedContactIds.contains(c.id)).toList();
                  final mySenderName = getSavedUsername(prefs);
                  final effectiveSender = mySenderName.isNotEmpty ? mySenderName : (myUsername.isNotEmpty ? myUsername : 'Gruppen-Ersteller');

                  for (final contact in selectedContacts) {
                    final directRoomId = EncryptionHelper.deriveRoomId(myContactId, contact.id);
                    final directKey = (await EncryptionHelper.getRoomKey(directRoomId)) ?? 
                                      EncryptionHelper.deriveDeterministicRoomKey(directRoomId);

                    final invitePayload = {
                      'action': 'adlos_group',
                      'id': groupId,
                      'name': groupName,
                      'group_key': groupKey,
                      'home_server': serverUrl,
                      'invited_by': effectiveSender,
                    };

                    final jsonPayload = jsonEncode(invitePayload);
                    final encryptedInvite = directKey.isNotEmpty
                        ? EncryptionHelper.encryptText(jsonPayload, directKey)
                        : jsonPayload;

                    final targetPb = (contact.serverUrl.isNotEmpty && contact.serverUrl != serverUrl)
                        ? PocketBase(contact.serverUrl)
                        : pb;

                    try {
                      await targetPb.collection('messages').create(body: {
                        'room': directRoomId,
                        'type': 'group_invite',
                        'text': encryptedInvite,
                        'sender': effectiveSender,
                      });
                    } catch (e) {
                      debugPrint("Fehler beim Senden der Gruppeneinladung an ${contact.name}: $e");
                    }
                  }

                  Navigator.pop(dialogContext);

                  _loadContactsAndChats();
                  _openRoom(groupId, groupName, serverUrl);
                },
                child: const Text('Erstellen'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildChatsTab() {
    final activeContacts = _contacts.where((c) => _activeChatContactIds.contains(c.id)).toList();
    final itemCount = activeContacts.length;

    if (itemCount == 0) {
      return const Center(
        child: Text(
          'Keine aktiven Chats.\nGehe zum Telefonbuch, um einen Chat zu starten!',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white30, fontSize: 16),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: itemCount,
      itemBuilder: (context, index) {
        final contact = activeContacts[index];
        final derivedRoomId = (contact.id == 'homeassistant_bot' || contact.isGroup)
            ? contact.id
            : (contact.isSelf ? 'self_$myContactId' : EncryptionHelper.deriveRoomId(myContactId, contact.id));

        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: const Color(0xFF00B4D8).withValues(alpha: 0.12)),
          ),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            leading: CircleAvatar(
              backgroundColor: contact.id == 'homeassistant_bot'
                  ? const Color(0xFF00B4D8).withValues(alpha: 0.2)
                  : (contact.isSelf 
                      ? const Color(0xFF00E5FF).withValues(alpha: 0.2)
                      : (contact.isGroup 
                          ? const Color(0xFF10B981).withValues(alpha: 0.2) 
                          : const Color(0xFF38BDF8).withValues(alpha: 0.15))),
              backgroundImage: getAvatarProvider(contact),
              child: getAvatarProvider(contact) != null 
                  ? null 
                  : Icon(
                      contact.id == 'homeassistant_bot'
                          ? Icons.home_outlined
                          : (contact.isSelf 
                              ? Icons.bookmark_rounded 
                              : (contact.isGroup ? Icons.group : Icons.person)), 
                      color: contact.id == 'homeassistant_bot'
                          ? const Color(0xFF00E5FF)
                          : (contact.isSelf 
                              ? const Color(0xFF00E5FF) 
                              : (contact.isGroup ? const Color(0xFF34D399) : const Color(0xFF38BDF8))),
                    ),
            ),
            title: Text(contact.name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            subtitle: contact.isSelf 
                ? const Text('Notizen & Nachrichten an dich selbst', style: TextStyle(color: Colors.white54, fontSize: 12))
                : null,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if ((unreadCounts[derivedRoomId] ?? 0) > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF00B4D8), Color(0xFF10B981)],
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${unreadCounts[derivedRoomId]}',
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ),
                const Icon(Icons.arrow_forward_ios, size: 16, color: Color(0xFF64748B)),
              ],
            ),
            onTap: () => _openRoom(derivedRoomId, contact.name, contact.serverUrl, isGroup: contact.isGroup, isSelf: contact.isSelf),
            onLongPress: () => _confirmDeleteChat(contact),
          ),
        );
      },
    );
  }

  void _confirmDeleteChat(Contact contact) {
    if (contact.isSelf) return;
    final derivedRoomId = (contact.id == 'homeassistant_bot' || contact.isGroup)
        ? contact.id
        : EncryptionHelper.deriveRoomId(myContactId, contact.id);

    final isCreator = contact.isGroup && contact.creatorId == myContactId;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(contact.isGroup
            ? (isCreator ? 'Gruppe für alle auflösen?' : 'Gruppe verlassen?')
            : 'Chat löschen?'),
        content: Text(contact.isGroup
            ? (isCreator
                ? 'Möchtest du die Gruppe "${contact.name}" für alle Teilnehmer auflösen und alle Nachrichten löschen?'
                : 'Möchtest du die Gruppe "${contact.name}" verlassen?')
            : 'Möchtest du den Chat mit "${contact.name}" und den Verlauf für beide Teilnehmer löschen?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              Navigator.pop(ctx);
              final targetServers = { serverUrl, contact.serverUrl }.where((s) => s.isNotEmpty).toSet();

              if (contact.isGroup && isCreator) {
                for (final s in targetServers) {
                  try {
                    final client = PocketBaseManager.getClient(s);
                    final msgs = await client.collection('messages').getList(filter: 'room = "$derivedRoomId"');
                    for (final m in msgs.items) {
                      try { await client.collection('messages').delete(m.id); } catch (_) {}
                    }
                    await client.collection('messages').create(body: {
                      'room': derivedRoomId,
                      'type': 'group_dissolved',
                      'sender': myUsername,
                      'text': 'Gruppe wurde vom Ersteller aufgelöst.',
                    });
                  } catch (_) {}
                }
              } else if (!contact.isGroup && contact.id != 'homeassistant_bot') {
                for (final s in targetServers) {
                  try {
                    final client = PocketBaseManager.getClient(s);
                    final msgs = await client.collection('messages').getList(filter: 'room = "$derivedRoomId"');
                    for (final m in msgs.items) {
                      try { await client.collection('messages').delete(m.id); } catch (_) {}
                    }
                    await client.collection('messages').create(body: {
                      'room': derivedRoomId,
                      'type': 'chat_cleared',
                      'sender': myUsername,
                      'text': 'Chat wurde gelöscht.',
                    });
                  } catch (_) {}
                }
              }

              final contacts = await getContacts();
              contacts.removeWhere((c) => c.id == contact.id);
              await saveContacts(contacts);

              final prefs = await SharedPreferences.getInstance();
              final activeIds = prefs.getStringList('active_chats') ?? [];
              activeIds.remove(contact.id);
              activeIds.remove(derivedRoomId);
              await prefs.setStringList('active_chats', activeIds);

              syncCloudVault();

              await ChatDatabaseHelper.instance.deleteMessagesForRoom(derivedRoomId);
              _loadContactsAndChats();
            },
            child: Text(contact.isGroup ? (isCreator ? 'Auflösen' : 'Verlassen') : 'Löschen'),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteContact(Contact contact) {
    if (contact.isSelf) return;
    final derivedRoomId = (contact.id == 'homeassistant_bot' || contact.isGroup)
        ? contact.id
        : EncryptionHelper.deriveRoomId(myContactId, contact.id);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Kontakt löschen?'),
        content: Text('Möchtest du "${contact.name}" wirklich aus dem Telefonbuch entfernen und für beide Seiten löschen?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Abbrechen'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              final prefs = await SharedPreferences.getInstance();
              if (contact.id == 'homeassistant_bot') {
                await prefs.setBool('ha_bot_deleted', true);
                await prefs.remove('ha_url');
                await prefs.remove('ha_token');
                await prefs.remove('ha_webhook_id');
                await prefs.remove('ha_chat_enabled');
                await prefs.remove('ha_chat_messages_homeassistant_bot');
                await ChatDatabaseHelper.instance.deleteMessagesForRoom('homeassistant_bot');
                await removeContact('homeassistant_bot');
                final activeIds = prefs.getStringList('active_chats') ?? [];
                activeIds.remove('homeassistant_bot');
                await prefs.setStringList('active_chats', activeIds);
              } else {
                final targetServers = { serverUrl, contact.serverUrl }.where((s) => s.isNotEmpty).toSet();
                for (final s in targetServers) {
                  try {
                    final client = PocketBaseManager.getClient(s);
                    final msgs = await client.collection('messages').getList(filter: 'room = "$derivedRoomId"');
                    for (final m in msgs.items) {
                      try { await client.collection('messages').delete(m.id); } catch (_) {}
                    }
                    await client.collection('messages').create(body: {
                      'room': derivedRoomId,
                      'type': 'contact_removed',
                      'sender': myUsername,
                      'text': 'Kontakt wurde entfernt.',
                    });
                  } catch (_) {}
                }
              }
              
              final contacts = await getContacts();
              contacts.removeWhere((c) => c.id == contact.id);
              await saveContacts(contacts);

              final activeIds = prefs.getStringList('active_chats') ?? [];
              activeIds.remove(contact.id);
              activeIds.remove(derivedRoomId);
              await prefs.setStringList('active_chats', activeIds);

              syncCloudVault();
              _loadContactsAndChats();
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('"${contact.name}" wurde gelöscht.')),
                );
              }
            },
            style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
            child: const Text('Löschen'),
          ),
        ],
      ),
    );
  }

  Widget _buildContactsTab() {
    return Column(
      children: [
        Expanded(
          child: _contacts.isEmpty
              ? const Center(
                  child: Text(
                    'Noch keine Kontakte im Telefonbuch.\nKlicke unten auf "Hinzufügen", um jemanden zu verbinden!',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white30, fontSize: 16),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _contacts.length,
                  itemBuilder: (context, index) {
                    final contact = _contacts[index];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(color: const Color(0xFF00B4D8).withValues(alpha: 0.12)),
                      ),
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                        leading: CircleAvatar(
                          backgroundColor: contact.id == 'homeassistant_bot'
                              ? const Color(0xFF00B4D8).withValues(alpha: 0.2)
                              : (contact.isSelf
                                  ? const Color(0xFF00E5FF).withValues(alpha: 0.2)
                                  : (contact.isGroup 
                                      ? const Color(0xFF10B981).withValues(alpha: 0.2) 
                                      : const Color(0xFF38BDF8).withValues(alpha: 0.15))),
                          backgroundImage: getAvatarProvider(contact),
                          child: getAvatarProvider(contact) != null 
                              ? null 
                              : Icon(
                                  contact.id == 'homeassistant_bot'
                                      ? Icons.home_outlined
                                      : (contact.isSelf
                                          ? Icons.bookmark_rounded
                                          : (contact.isGroup ? Icons.group : Icons.person)), 
                                  color: contact.id == 'homeassistant_bot'
                                      ? const Color(0xFF00E5FF)
                                      : (contact.isSelf
                                          ? const Color(0xFF00E5FF)
                                          : (contact.isGroup ? const Color(0xFF34D399) : const Color(0xFF38BDF8)))
                                ),
                        ),
                        title: Text(contact.name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                        subtitle: Text(
                          contact.isSelf 
                              ? 'Notizen & Nachrichten an dich selbst'
                              : (contact.isGroup ? 'Gruppen-Chat' : 'ID: ${contact.id}'), 
                          style: TextStyle(color: contact.isSelf ? Colors.white54 : Colors.white30, fontSize: 11)
                        ),
                        trailing: contact.isSelf
                            ? const Icon(Icons.chat, color: Color(0xFF00E5FF))
                            : IconButton(
                                icon: const Icon(Icons.delete_outline, color: Colors.white30),
                                onPressed: () => _confirmDeleteContact(contact),
                              ),
                        onTap: () => _startChatWithContact(contact),
                        onLongPress: () => _confirmDeleteContact(contact),
                      ),
                    );
                  },
                ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _openScanner,
                        icon: const Icon(Icons.qr_code_scanner),
                        label: const Text('Scannen'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _showMyQRDialog,
                        icon: const Icon(Icons.qr_code),
                        label: const Text('Mein Code'),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF00B4D8),
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _showCreateGroupDialog,
                    icon: const Icon(Icons.group_add),
                    label: const Text('Gruppe erstellen'),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const AdlosLogo(fontSize: 32),
        centerTitle: true,
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.settings, color: Colors.white70),
            onPressed: _showSettingsDialog,
          ),
        ],
      ),
      body: _currentIndex == 0 ? _buildChatsTab() : _buildContactsTab(),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentIndex,
        onTap: (index) {
          setState(() {
            _currentIndex = index;
          });
        },
        backgroundColor: const Color(0xFF0A1219),
        selectedItemColor: const Color(0xFF00E5FF),
        unselectedItemColor: const Color(0xFF64748B),
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.chat),
            label: 'Chats',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.contacts),
            label: 'Telefonbuch',
          ),
        ],
      ),
    );
  }
}

class ExportAccountDialog extends StatefulWidget {
  const ExportAccountDialog({super.key});

  @override
  State<ExportAccountDialog> createState() => _ExportAccountDialogState();
}

class _ExportAccountDialogState extends State<ExportAccountDialog> {
  final _passwordController = TextEditingController();
  bool _isLoading = false;
  String? _generatedPayload;
  String? _errorMessage;

  Future<void> _generateQR() async {
    final password = _passwordController.text.trim();
    if (password.isEmpty) {
      setState(() {
        _errorMessage = 'Bitte gib ein Passwort ein.';
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final prefs = await SharedPreferences.getInstance();
      final username = prefs.getString('username') ?? '';
      final contactIdVal = prefs.getString('my_contact_id') ?? '';
      final serverUrlVal = prefs.getString('server_url') ?? '';

      final List<Contact> contacts = await getContacts();
      final List<Map<String, dynamic>> contactsJson = contacts.map((c) => c.toJson()).toList();
      final myAvatarBase64 = prefs.getString('my_avatar_base64') ?? '';
      final List<String> activeChats = prefs.getStringList('active_chats') ?? [];

      final Map<String, String> roomKeys = {};
      final Map<String, List<Map<String, dynamic>>> chatHistory = {};
      for (final c in contacts) {
        final roomId = (c.id == 'homeassistant_bot' || c.isGroup) ? c.id : EncryptionHelper.deriveRoomId(myContactId, c.id);
        final key = prefs.getString('room_key_$roomId');
        if (key != null && key.isNotEmpty) {
          roomKeys[roomId] = key;
        }
        try {
          final msgs = await ChatDatabaseHelper.instance.getMessagesForRoom(roomId, limit: 300);
          if (msgs.isNotEmpty) {
            final List<Map<String, dynamic>> exportedMsgs = [];
            for (final m in msgs) {
              final map = m.toMap();
              if (m.type == 'image' && m.fileLocalPath.isNotEmpty && !kIsWeb) {
                try {
                  final file = File(m.fileLocalPath);
                  if (file.existsSync()) {
                    final bytes = await file.readAsBytes();
                    if (bytes.length <= 1500000) {
                      map['file_local_path'] = 'data:image/jpeg;base64,${base64Encode(bytes)}';
                    }
                  }
                } catch (_) {}
              }
              exportedMsgs.add(map);
            }
            chatHistory[roomId] = exportedMsgs;
          }
        } catch (_) {}
      }

      final haUrl = prefs.getString('ha_url') ?? '';
      final haToken = prefs.getString('ha_token') ?? '';
      final haAgentId = prefs.getString('ha_agent_id') ?? '';
      final haSttEngineId = prefs.getString('ha_stt_engine_id') ?? '';
      final haChatEnabled = prefs.getBool('ha_chat_enabled') ?? false;

      final accountData = {
        'username': username,
        'my_contact_id': contactIdVal,
        'server_url': serverUrlVal,
        'contacts_list': contactsJson,
        'my_avatar_base64': myAvatarBase64,
        'active_chats': activeChats,
        'room_keys': roomKeys,
        'chat_history': chatHistory,
        'ha_url': haUrl,
        'ha_token': haToken,
        'ha_agent_id': haAgentId,
        'ha_stt_engine_id': haSttEngineId,
        'ha_chat_enabled': haChatEnabled,
      };

      final jsonStr = jsonEncode(accountData);
      final encryptedData = EncryptionHelper.encryptWithPassword(jsonStr, password);
      final syncPayload = 'ADLOS_SYNC:$encryptedData';

      if (mounted) {
        setState(() {
          _generatedPayload = syncPayload;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint("Fehler beim Exportieren des Kontos: $e");
      if (mounted) {
        setState(() {
          _errorMessage = 'Export fehlgeschlagen: $e';
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_generatedPayload == null ? 'Konto exportieren' : 'Synchronisations-QR-Code'),
      content: SizedBox(
        width: 320,
        child: SingleChildScrollView(
          child: _generatedPayload == null
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Gib ein Passwort ein, um deine Kontodaten sicher zu verschlüsseln:',
                      style: TextStyle(fontSize: 14, color: Colors.white70),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _passwordController,
                      obscureText: true,
                      autofocus: true,
                      decoration: InputDecoration(
                        labelText: 'Synchronisations-Passwort',
                        errorText: _errorMessage,
                        border: const OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _generateQR(),
                    ),
                    if (_isLoading) ...[
                      const SizedBox(height: 20),
                      const Center(
                        child: CircularProgressIndicator(),
                      ),
                    ],
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Scanne diesen QR-Code mit der Adlos-App auf deinem anderen Gerät (oder füge den verschlüsselten Code unten ein):',
                      style: TextStyle(fontSize: 14, color: Colors.white70),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      color: Colors.white,
                      padding: const EdgeInsets.all(12),
                      child: QrImageView(
                        data: _generatedPayload!,
                        version: QrVersions.auto,
                        size: 200.0,
                        errorStateBuilder: (ctx, err) {
                          return const Padding(
                            padding: EdgeInsets.all(12.0),
                            child: Text(
                              'QR-Code ist zu groß für das Display.\nNutze bitte "In Zwischenablage kopieren".',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.black87, fontSize: 12),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Code für die Zwischenablage:',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    const SizedBox(height: 8),
                    SelectableText(
                      _generatedPayload!,
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 10),
                      maxLines: 4,
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.copy),
                      label: const Text('In Zwischenablage kopieren'),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _generatedPayload!));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Code in Zwischenablage kopiert!')),
                        );
                      },
                    ),
                  ],
                ),
        ),
      ),
      actions: [
        if (_generatedPayload == null) ...[
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: _isLoading ? null : _generateQR,
            child: const Text('QR-Code generieren'),
          ),
        ] else ...[
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Schließen'),
          ),
        ],
      ],
    );
  }
}

class ChatRoomScreen extends StatefulWidget {
  final String roomId;
  final String roomName;
  final String serverUrl;
  final bool isGroup;
  final bool isSelf;

  const ChatRoomScreen({
    super.key,
    required this.roomId,
    required this.roomName,
    required this.serverUrl,
    this.isGroup = false,
    this.isSelf = false,
  });

  @override
  State<ChatRoomScreen> createState() => _ChatRoomScreenState();
}

class _ChatRoomScreenState extends State<ChatRoomScreen> {
  PocketBase get _pb => PocketBaseManager.getClient(widget.serverUrl);

  List<RecordModel> messages = [];
  final _messageController = TextEditingController();
  RecordModel? _roomRecord;
  StreamSubscription<RecordModel>? _messageSubscription;
  StreamSubscription<RecordModel>? _roomSubscription;
  Timer? _pollingTimer;
  String? _roomKey;
  RecordModel? _editingMessage;
  bool _isUnlocked = true;
  final _pinInputController = TextEditingController();

  bool _isUploading = false;
  double _uploadProgress = 0.0;
  String _uploadStatusText = '';

  Future<RecordModel> _uploadMessageRecord({
    required String serverUrl,
    required Map<String, String> fields,
    required http.MultipartFile file,
    required void Function(double progress, int sentBytes, int totalBytes) onProgress,
  }) {
    return uploadMessageRecord(
      serverUrl: serverUrl,
      fields: fields,
      file: file,
      onProgress: onProgress,
    );
  }

  Contact? _localContact;
  StreamSubscription? _haStreamSubscription;
  http.Client? _haHttpClient;

  void _addHomeAssistantIncomingMessage(Map<String, dynamic> msgMap) async {
    final text = _extractTextFromHaJson(msgMap);
    final rawMedia = _extractMediaFromHaJson(msgMap);

    // Ignore empty/generic ping responses
    if (text.isEmpty && rawMedia.isEmpty) return;

    final msgId = msgMap['id']?.toString() ?? 'ha_in_${DateTime.now().millisecondsSinceEpoch}_${msgMap.hashCode}';

    var type = msgMap['type']?.toString();
    if (type == null || type.isEmpty || type == 'text' || type == 'media') {
      if (rawMedia.isNotEmpty) {
        final lower = rawMedia.toLowerCase();
        if (lower.endsWith('.mp4') || lower.endsWith('.mov') || lower.endsWith('.mkv') || lower.endsWith('.webm')) {
          type = 'video';
        } else {
          type = 'image';
        }
      } else {
        type = 'text';
      }
    }

    String localFilePath = '';
    if (rawMedia.isNotEmpty) {
      try {
        localFilePath = await _downloadAndSaveMediaFile(rawMedia, roomId: 'homeassistant_bot', recordId: msgId);
      } catch (e) {
        debugPrint("HA_SSE: Error downloading media '$rawMedia': $e");
      }
    }

    final nowStr = msgMap['created']?.toString() ?? DateTime.now().toUtc().toIso8601String();
    final localMsg = LocalChatMessage(
      id: msgId,
      roomId: 'homeassistant_bot',
      sender: msgMap['sender']?.toString() ?? 'Home Assistant',
      type: type,
      text: text,
      fileLocalPath: localFilePath.isNotEmpty ? localFilePath : rawMedia,
      created: nowStr,
      updated: nowStr,
      isMe: 0,
      isRead: 1,
    );

    // Persist to local database
    await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);

    // Notify listeners so UI updates immediately
    globalMessageStream.add(localMsg.toRecordModel());

    if (mounted) {
      setState(() {
        final existingIdx = messages.indexWhere((m) => m.id == msgId);
        if (existingIdx >= 0) {
          messages[existingIdx] = localMsg.toRecordModel();
        } else {
          messages.insert(0, localMsg.toRecordModel());
        }
      });
      _saveHomeAssistantMessages();
      _playInAppFeedback(text.isNotEmpty ? text : (type == 'image' ? '📷 Foto' : 'Neue Nachricht'));
    }
  }

  void _playInAppFeedback(String text) async {
    // Only in-app audio/haptic feedback if needed, no system notification while already in the chat room
  }

  void _connectHomeAssistantSseStream() async {
    if (!_isHomeAssistantRoom) return;

    final prefs = await SharedPreferences.getInstance();
    final haUrl = prefs.getString('ha_url') ?? widget.serverUrl;
    final haToken = prefs.getString('ha_token') ?? '';
    final haWebhookId = prefs.getString('ha_webhook_id') ?? haToken;

    if (haUrl.isEmpty || haWebhookId.isEmpty) {
      debugPrint("HA_SSE: Missing ha_url or ha_webhook_id! haUrl='$haUrl', haWebhookId='$haWebhookId'");
      return;
    }

    final cleanHaUrl = haUrl.endsWith('/') ? haUrl.substring(0, haUrl.length - 1) : haUrl;
    final streamUrl = Uri.parse('$cleanHaUrl/api/webhook/$haWebhookId?mode=stream&token=$haToken');
    debugPrint("HA_SSE: Connecting to $streamUrl");

    registerUserWithHomeAssistant(haUrl: cleanHaUrl, haToken: haToken, webhookId: haWebhookId);

    try {
      _haHttpClient?.close();
      _haHttpClient = http.Client();
      var request = http.Request('GET', streamUrl);
      var response = await _haHttpClient!.send(request);
      debugPrint("HA_SSE: Stream response status code: ${response.statusCode}");

      if (response.statusCode == 405) {
        debugPrint("HA_SSE: GET returned 405, retrying with POST");
        final postUrl = Uri.parse('$cleanHaUrl/api/webhook/$haWebhookId');
        final postReq = http.Request('POST', postUrl);
        postReq.headers['Content-Type'] = 'application/json';
        postReq.body = jsonEncode({'type': 'stream', 'token': haToken});
        response = await _haHttpClient!.send(postReq);
        debugPrint("HA_SSE: POST Stream response status code: ${response.statusCode}");
      }

      if (response.statusCode == 200) {
        _haStreamSubscription = response.stream
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
          final trimmed = line.trim();
          debugPrint("HA_SSE: Incoming line: $trimmed");
          String? dataJsonStr;
          if (trimmed.startsWith('data:')) {
            dataJsonStr = trimmed.substring(5).trim();
          } else if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
            dataJsonStr = trimmed;
          }

          if (dataJsonStr != null && dataJsonStr.isNotEmpty) {
            try {
              final parsed = jsonDecode(dataJsonStr);
              if (parsed is Map<String, dynamic>) {
                _addHomeAssistantIncomingMessage(parsed);
              } else if (parsed is List) {
                for (final item in parsed) {
                  if (item is Map<String, dynamic>) {
                    _addHomeAssistantIncomingMessage(item);
                  }
                }
              }
            } catch (e) {
              debugPrint("SSE line parse error: $e");
            }
          }
        }, onError: (err) {
          debugPrint("SSE Stream error: $err");
          Future.delayed(const Duration(seconds: 5), () {
            if (mounted && _isHomeAssistantRoom) {
              _connectHomeAssistantSseStream();
            }
          });
        }, onDone: () {
          debugPrint("SSE Stream closed");
          Future.delayed(const Duration(seconds: 5), () {
            if (mounted && _isHomeAssistantRoom) {
              _connectHomeAssistantSseStream();
            }
          });
        });
      }
    } catch (e) {
      debugPrint("Failed to connect HA SSE stream: $e");
    }
  }

  void _loadLocalContact() async {
    final contacts = await getContacts();
    Contact? matched;
    for (final c in contacts) {
      if (c.id == widget.roomId || EncryptionHelper.deriveRoomId(myContactId, c.id) == widget.roomId) {
        matched = c;
        break;
      }
    }
    if (matched == null && contacts.isNotEmpty) {
      try {
        matched = contacts.firstWhere((c) => c.name.toLowerCase() == widget.roomName.toLowerCase());
      } catch (_) {}
    }
    if (mounted) {
      setState(() {
        _localContact = matched;
      });
    }
  }

  void _checkPinProtection() async {
    final prefs = await SharedPreferences.getInstance();
    final savedPin = prefs.getString('room_pin_${widget.roomId}') ?? '';
    if (savedPin.isNotEmpty) {
      setState(() {
        _isUnlocked = false;
      });
    }
  }

  void _loadRoomKey() async {
    final key = await EncryptionHelper.getRoomKey(widget.roomId);
    if (mounted) {
      setState(() {
        _roomKey = key;
      });
    }
  }

  void _loadRoomDetails() async {
    if (widget.isGroup || _isSelfRoom || widget.roomId == 'homeassistant_bot') return; // Client-side group, self room, and homeassistant_bot have no server room record
    try {
      final record = await _pb.collection('rooms').getOne(widget.roomId);
      if (mounted) setState(() { _roomRecord = record; });
    } catch (e) {
      debugPrint("Fehler beim Laden des Raums: $e");
    }
  }

  @override
  void initState() {
    super.initState();
    _loadLocalContact();
    _checkPinProtection();
    _loadRoomKey();
    _loadMessages();
    _loadRoomDetails();
    if (_isHomeAssistantRoom) {
      _connectHomeAssistantSseStream();
    }
    
    _pollingTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      _loadMessages();
    });

    _messageController.addListener(() {
      if (mounted) setState(() {});
    });

    _messageSubscription = globalMessageStream.stream.listen((record) async {
      final r = record.getStringValue('room');
      final matchesRoom = (r == widget.roomId);
      if (matchesRoom) {
        final type = record.getStringValue('type');
        if (type == 'avatar_update' || type == 'group_avatar_update') {
          await _processAvatarMessage(record);
          _loadLocalContact();
          return;
        }
        _loadMessages();
      }
    });

    _roomSubscription = globalRoomStream.stream.listen((record) {
      if (record.id == widget.roomId) {
        _loadRoomDetails();
      }
    });
  }

  @override
  void dispose() {
    _messageController.dispose();
    _pinInputController.dispose();
    _messageSubscription?.cancel();
    _roomSubscription?.cancel();
    _pollingTimer?.cancel();
    _haStreamSubscription?.cancel();
    _haHttpClient?.close();
    super.dispose();
  }

  bool _canEditMessage(RecordModel message) {
    final type = message.getStringValue('type');
    if (type != 'text' && type != 'link') return false;
    if (!isMeSender(message.getStringValue('sender'))) return false;

    final index = messages.indexOf(message);
    if (index == -1) return false;

    // messages is sorted newest first.
    // If any message in index 0 to index - 1 is sent by a different sender, someone has replied.
    for (int i = 0; i < index; i++) {
      if (!isMeSender(messages[i].getStringValue('sender'))) {
        return false;
      }
    }
    return true;
  }

  void _showEditDeleteBottomSheet(RecordModel message, String decryptedText) {
    final canEdit = _canEditMessage(message);
    showModalBottomSheet(
      context: context,
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            if (canEdit)
              ListTile(
                leading: const Icon(Icons.edit),
                title: const Text('Bearbeiten'),
                onTap: () {
                  Navigator.pop(context);
                  setState(() {
                    _editingMessage = message;
                    _messageController.text = decryptedText;
                  });
                },
              ),
            ListTile(
              leading: const Icon(Icons.copy),
              title: const Text('Kopieren'),
              onTap: () {
                Navigator.pop(context);
                Clipboard.setData(ClipboardData(text: decryptedText));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('In Zwischenablage kopiert')),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  bool get _isSelfRoom => 
      widget.isSelf ||
      (_localContact?.isSelf ?? false) ||
      widget.roomId.startsWith('self_') ||
      widget.roomId == EncryptionHelper.deriveRoomId(myContactId, myContactId) ||
      widget.roomName.contains('(Du)') ||
      widget.roomName.toLowerCase().contains('notizen');

  bool get _isHomeAssistantRoom => 
      widget.roomId == 'homeassistant_bot' || 
      widget.roomId == 'home_assistant_local';

  void _saveHomeAssistantMessages() async {
    final prefs = await SharedPreferences.getInstance();
    final listJson = messages.map((m) {
      final map = Map<String, dynamic>.from(m.data);
      map['id'] = m.id;
      map['created'] = m.created;
      map['updated'] = m.updated;
      return map;
    }).toList();
    await prefs.setString('ha_chat_messages_homeassistant_bot', jsonEncode(listJson));
  }

  DateTime _parseCreatedDate(String dateStr) {
    try {
      final clean = dateStr.trim().replaceFirst(' ', 'T');
      return DateTime.parse(clean).toUtc();
    } catch (_) {
      return DateTime.fromMillisecondsSinceEpoch(0);
    }
  }

  List<RecordModel> _deduplicateMessages(List<RecordModel> input) {
    final List<RecordModel> result = [];
    for (final msg in input) {
      final isDup = result.any((existing) {
        if (existing.id == msg.id) return true;
        final text1 = existing.getStringValue('text').trim().toLowerCase();
        final text2 = msg.getStringValue('text').trim().toLowerCase();
        final file1 = existing.getStringValue('file').trim();
        final file2 = msg.getStringValue('file').trim();
        final sender1 = existing.getStringValue('sender').trim();
        final sender2 = msg.getStringValue('sender').trim();

        // Exact match
        if (text1 == text2 && sender1 == sender2 && file1 == file2 && (text1.isNotEmpty || file1.isNotEmpty)) {
          return true;
        }

        // Substring / duplicate caption match within 120s
        final sameText = (text1 == text2) ||
            (text1.isNotEmpty && text2.isNotEmpty && (text1.contains(text2) || text2.contains(text1)));
        if (sameText) {
          final t1 = _parseCreatedDate(existing.created);
          final t2 = _parseCreatedDate(msg.created);
          if (t1.difference(t2).inSeconds.abs() < 120) {
            if (file1.isNotEmpty && file2.isEmpty) return true; // Drop redundant text-only msg
            if (file1.isEmpty && file2.isEmpty) return true; // Duplicate text
          }
        }
        return false;
      });
      if (!isDup) {
        result.add(msg);
      }
    }
    result.sort((a, b) => _parseCreatedDate(b.created).compareTo(_parseCreatedDate(a.created)));
    return result;
  }

  Future<void> _processAvatarMessage(RecordModel record) async {
    final type = record.getStringValue('type');
    final key = _roomKey ?? (await EncryptionHelper.getRoomKey(widget.roomId));
    String? avatarBase64;
    final fileField = record.getStringValue('file');
    if (fileField.isNotEmpty) {
      try {
        final fileUrl = _pb.files.getUrl(record, fileField).toString();
        final resp = await http.get(Uri.parse(fileUrl));
        if (resp.statusCode == 200) {
          final decryptedBytes = EncryptionHelper.decryptBytes(resp.bodyBytes, key);
          avatarBase64 = base64Encode(decryptedBytes);
        }
      } catch (err) {
        debugPrint("Error downloading/decrypting avatar in ChatRoomScreen: $err");
      }
    }

    if (type == 'avatar_update') {
      final encryptedText = record.getStringValue('text');
      try {
        final decrypted = EncryptionHelper.decryptText(encryptedText, key, roomId: widget.roomId);
        final parsed = jsonDecode(decrypted);
        if (parsed is Map<String, dynamic>) {
          final contactId = parsed['contact_id']?.toString() ?? '';
          avatarBase64 ??= parsed['avatar_base64']?.toString();

          if (contactId.isNotEmpty && avatarBase64 != null && avatarBase64.isNotEmpty) {
            final contacts = await getContacts();
            final cIdx = contacts.indexWhere((c) => c.id == contactId || EncryptionHelper.deriveRoomId(myContactId, c.id) == widget.roomId);
            if (cIdx >= 0 && contacts[cIdx].avatarBase64 != avatarBase64) {
              contacts[cIdx] = Contact(
                id: contacts[cIdx].id,
                name: contacts[cIdx].name,
                serverUrl: contacts[cIdx].serverUrl,
                isGroup: contacts[cIdx].isGroup,
                avatarBase64: avatarBase64,
                creatorId: contacts[cIdx].creatorId,
              );
              await saveContacts(contacts);
              _loadLocalContact();
            }
          }
        }
      } catch (_) {}
    } else if (type == 'group_avatar_update') {
      final encryptedText = record.getStringValue('text');
      try {
        final decrypted = EncryptionHelper.decryptText(encryptedText, key, roomId: widget.roomId);
        final parsed = jsonDecode(decrypted);
        if (parsed is Map<String, dynamic>) {
          final groupId = parsed['group_id']?.toString() ?? widget.roomId;
          avatarBase64 ??= parsed['group_photo']?.toString();

          if (groupId.isNotEmpty && avatarBase64 != null && avatarBase64.isNotEmpty) {
            final contacts = await getContacts();
            final cIdx = contacts.indexWhere((c) => c.id == groupId);
            if (cIdx >= 0 && contacts[cIdx].avatarBase64 != avatarBase64) {
              contacts[cIdx] = Contact(
                id: contacts[cIdx].id,
                name: contacts[cIdx].name,
                serverUrl: contacts[cIdx].serverUrl,
                isGroup: true,
                avatarBase64: avatarBase64,
                creatorId: contacts[cIdx].creatorId,
              );
              await saveContacts(contacts);
              _loadLocalContact();
            }
          }
        }
      } catch (_) {}
    }
  }

  void _loadMessages() async {
    final key = await EncryptionHelper.getRoomKey(widget.roomId);
    if (key.isNotEmpty) {
      _roomKey = key;
    }

    try {
      final localMsgs = await ChatDatabaseHelper.instance.getMessagesForRoom(widget.roomId);
      if (mounted) {
        setState(() {
          messages = localMsgs.map((m) => m.toRecordModel()).toList();
        });
      }
      await ChatDatabaseHelper.instance.markRoomAsRead(widget.roomId);
    } catch (e) {
      debugPrint("Fehler beim Laden der Nachrichten aus SQLite: $e");
    }
  }

  Future<void> _playEncryptedVideo(String url) async {
    try {
      String cleanPath = url.startsWith('file://') ? url.replaceFirst('file://', '') : url;
      if (cleanPath.startsWith('/') && File(cleanPath).existsSync()) {
        final result = await OpenFilex.open(cleanPath);
        if (result.type != ResultType.done) {
          try {
            await launchUrl(
              Uri.file(cleanPath),
              mode: LaunchMode.externalApplication,
            );
          } catch (_) {}
        }
        return;
      }

      if (_roomKey == null) return;

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Video wird geladen und entschlüsselt...'), duration: Duration(seconds: 2)),
        );
      }

      final urlBytes = utf8.encode(url);
      final urlHash = sha256.convert(urlBytes).toString();
      final tempDir = await getTemporaryDirectory();
      final localFile = File('${tempDir.path}/decrypted_video_$urlHash.mp4');

      if (!await localFile.exists()) {
        final response = await http.get(Uri.parse(url));
        if (response.statusCode == 200) {
          final key = _roomKey ?? (await EncryptionHelper.getRoomKey(widget.roomId));
          final decrypted = (key.isNotEmpty)
              ? EncryptionHelper.decryptBytes(response.bodyBytes, key)
              : response.bodyBytes;
          await localFile.writeAsBytes(decrypted);
        } else {
          throw Exception('Download fehlgeschlagen (Status: ${response.statusCode})');
        }
      }

      final result = await OpenFilex.open(localFile.path);
      if (result.type != ResultType.done) {
        debugPrint("OpenFilex result: ${result.message}");
        try {
          await launchUrl(
            Uri.file(localFile.path),
            mode: LaunchMode.externalApplication,
          );
        } catch (_) {}
      }
    } catch (e) {
      debugPrint("Fehler beim Abspielen des Videos: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Video konnte nicht geladen werden: $e')),
        );
      }
    }
  }

  void _sendTextMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty) return;

    final isLink = text.startsWith('http://') || text.startsWith('https://');
    _messageController.clear();

    String textToSend = text;
    if (_roomKey != null) {
      textToSend = EncryptionHelper.encryptText(text, _roomKey!);
    }

    final prefs = await SharedPreferences.getInstance();
    final curUsername = getSavedUsername(prefs);
    final effectiveSender = curUsername.isNotEmpty ? curUsername : myUsername;

    if (_isSelfRoom) {
      final nowStr = DateTime.now().toUtc().toIso8601String();
      if (_editingMessage != null) {
        final msgToUpdate = _editingMessage!;
        setState(() {
          _editingMessage = null;
        });
        await ChatDatabaseHelper.instance.updateMessageText(msgToUpdate.id, text);
        _loadMessages();
      } else {
        final localMsg = LocalChatMessage(
          id: 'self_${DateTime.now().millisecondsSinceEpoch}',
          roomId: widget.roomId,
          sender: effectiveSender,
          type: isLink ? 'link' : 'text',
          text: text,
          created: nowStr,
          updated: nowStr,
          isMe: 1,
          isRead: 1,
        );
        await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
        _loadMessages();
      }
      return;
    }

    if (_editingMessage != null) {
      final msgToUpdate = _editingMessage!;
      setState(() {
        _editingMessage = null;
      });
      await ChatDatabaseHelper.instance.updateMessageText(msgToUpdate.id, text);
      _loadMessages();
      try {
        final updatedRecord = await _pb.collection('messages').update(msgToUpdate.id, body: {
          'text': textToSend,
          'type': isLink ? 'link' : 'text',
        });
        globalMessageStream.add(updatedRecord);
      } catch (e) {
        debugPrint("Fehler beim Bearbeiten der Nachricht: $e");
      }
    } else {
      try {
        final newRecord = await _pb.collection('messages').create(body: {
          'room': widget.roomId,
          'text': textToSend,
          'type': isLink ? 'link' : 'text',
          'sender': effectiveSender,
        });

        final localMsg = LocalChatMessage(
          id: newRecord.id,
          roomId: widget.roomId,
          sender: effectiveSender,
          type: isLink ? 'link' : 'text',
          text: text,
          created: newRecord.created.isNotEmpty ? newRecord.created : DateTime.now().toUtc().toIso8601String(),
          updated: newRecord.updated.isNotEmpty ? newRecord.updated : DateTime.now().toUtc().toIso8601String(),
          isMe: 1,
          isRead: 1,
        );
        await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
        _loadMessages();

        globalMessageStream.add(newRecord);
        try {
          await _pb.collection('messages').update(newRecord.id, body: {'updated': DateTime.now().toIso8601String()});
        } catch (_) {}
      } catch (e) {
        debugPrint("Fehler beim Senden der Nachricht an PB: $e");
      }
    }
  }

  bool _isRecording = false;
  final _audioRecorder = AudioRecorder();

  void _toggleRecording() async {
    if (_isRecording) {
      final path = await _audioRecorder.stop();
      setState(() => _isRecording = false);

      if (path == null) return;

      if (_isSelfRoom) {
        String savedAudioPath = '';
        if (!kIsWeb) {
          final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
          final localSavedFile = File('$mediaDir/self_audio_${DateTime.now().millisecondsSinceEpoch}.wav');
          await File(path).copy(localSavedFile.path);
          savedAudioPath = localSavedFile.path;
        } else {
          savedAudioPath = path;
        }

        final localMsg = LocalChatMessage(
          id: 'self_${DateTime.now().millisecondsSinceEpoch}',
          roomId: widget.roomId,
          sender: myUsername.isNotEmpty ? myUsername : 'Du',
          type: 'audio',
          text: '',
          fileLocalPath: savedAudioPath,
          created: DateTime.now().toUtc().toIso8601String(),
          updated: DateTime.now().toUtc().toIso8601String(),
          isMe: 1,
          isRead: 1,
        );
        await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
        _loadMessages();
        if (mounted) {
          setState(() {
            _isUploading = false;
          });
        }
        return;
      }

      http.MultipartFile multipartFile;
      File? tempFile;
      
      if (mounted) {
        setState(() {
          _isUploading = true;
          _uploadProgress = 0.2;
          _uploadStatusText = 'Sprachnachricht wird verschlüsselt...';
        });
      }

      if (_roomKey != null) {
        try {
          final bytes = await File(path).readAsBytes();
          final encryptedBytes = EncryptionHelper.encryptBytes(bytes, _roomKey!);
          final tempDir = await getTemporaryDirectory();
          tempFile = File('${tempDir.path}/encrypted_audio_${DateTime.now().millisecondsSinceEpoch}.wav');
          await tempFile.writeAsBytes(encryptedBytes);
          multipartFile = await http.MultipartFile.fromPath(
            'file',
            tempFile.path,
            contentType: MediaType('audio', 'wav'),
          );
        } catch (e) {
          debugPrint("Fehler bei Audio-Verschlüsselung: $e");
          multipartFile = await http.MultipartFile.fromPath(
            'file',
            path,
            contentType: MediaType('audio', 'wav'),
          );
        }
      } else {
        multipartFile = await http.MultipartFile.fromPath(
          'file', 
          path,
          contentType: MediaType('audio', 'wav'),
        );
      }
      
      try {
        final newRecord = await _uploadMessageRecord(
          serverUrl: widget.serverUrl,
          fields: {
            'room': widget.roomId,
            'type': 'audio',
            'sender': myUsername,
          },
          file: multipartFile,
          onProgress: (prog, sent, total) {
            if (mounted) {
              setState(() {
                _uploadProgress = 0.2 + (prog * 0.75);
                final percent = (prog * 100).toInt();
                _uploadStatusText = 'Sprachnachricht wird übertragen... $percent%';
              });
            }
          },
        );

        String savedAudioPath = '';
        if (!kIsWeb) {
          final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
          final localSavedFile = File('$mediaDir/${newRecord.id}_voice.wav');
          await File(path).copy(localSavedFile.path);
          savedAudioPath = localSavedFile.path;
        } else {
          savedAudioPath = path;
        }

        final localMsg = LocalChatMessage(
          id: newRecord.id,
          roomId: widget.roomId,
          sender: myUsername,
          type: 'audio',
          text: '',
          fileLocalPath: savedAudioPath,
          created: newRecord.created.isNotEmpty ? newRecord.created : DateTime.now().toUtc().toIso8601String(),
          updated: newRecord.updated.isNotEmpty ? newRecord.updated : DateTime.now().toUtc().toIso8601String(),
          isMe: 1,
          isRead: 1,
        );
        await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
        _loadMessages();

        if (mounted) {
          setState(() {
            _uploadProgress = 1.0;
            _uploadStatusText = 'Sprachnachricht gesendet!';
          });
        }

        globalMessageStream.add(newRecord);
        try {
          await _pb.collection('messages').update(newRecord.id, body: {'updated': DateTime.now().toIso8601String()});
        } catch (_) {}

        await Future.delayed(const Duration(milliseconds: 600));
        if (mounted) {
          setState(() { _isUploading = false; });
        }
      } catch (e) {
        debugPrint("Fehler beim Senden der Sprachnachricht: $e");
        if (mounted) {
          setState(() { _isUploading = false; });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Fehler beim Senden der Sprachnachricht: $e')),
          );
        }
      } finally {
        if (tempFile != null) {
          try {
            await tempFile.delete();
          } catch (_) {}
        }
      }
    } else {
      if (await _audioRecorder.hasPermission()) {
        final Directory tempDir = Directory.systemTemp;
        final String tempPath = "${tempDir.path}/audio_${DateTime.now().millisecondsSinceEpoch}.wav";
        
        await _audioRecorder.start(const RecordConfig(encoder: AudioEncoder.wav, sampleRate: 16000, numChannels: 1), path: tempPath);
        if (mounted) setState(() => _isRecording = true);
      }
    }
  }

  void _pickAndSendMedia(ImageSource source, bool isVideo) async {
    try {
      debugPrint("DEBUG_MEDIA: _pickAndSendMedia gestartet (source=$source, isVideo=$isVideo)");
      if (!kIsWeb && Platform.isAndroid) {
        if (source == ImageSource.camera) {
          try {
            var camStatus = await Permission.camera.request();
            if (camStatus.isDenied || camStatus.isPermanentlyDenied) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Kamerarecht wurde abgelehnt. Bitte in den Einstellungen erlauben.')),
                );
              }
              return;
            }
            if (isVideo) {
              var micStatus = await Permission.microphone.request();
              if (micStatus.isDenied || micStatus.isPermanentlyDenied) {
                debugPrint("DEBUG_MEDIA: Microphone permission not granted");
              }
            }
          } catch (e) {
            debugPrint("DEBUG_MEDIA: Permission camera check warning: $e");
          }
        }
      }

      final ImagePicker picker = ImagePicker();
      final XFile? file = isVideo
          ? await picker.pickVideo(source: source, maxDuration: const Duration(minutes: 5))
          : await picker.pickImage(source: source, imageQuality: 70, maxWidth: 1920, maxHeight: 1920);

      if (file == null) {
        debugPrint("DEBUG_MEDIA: Keine Datei ausgewählt (abgebrochen)");
        return;
      }

      if (mounted) {
        setState(() {
          _isUploading = true;
          _uploadProgress = 0.05;
          _uploadStatusText = isVideo ? 'Video wird vorbereitet...' : 'Bild wird vorbereitet...';
        });
      }

      debugPrint("DEBUG_MEDIA: Datei ausgewählt: path=${file.path}, name=${file.name}");
      Uint8List bytes = await file.readAsBytes();
      debugPrint("DEBUG_MEDIA: Gelesen ${bytes.length} Bytes");
      
      if (isVideo) {
        if (mounted) {
          setState(() {
            _uploadProgress = 0.15;
            _uploadStatusText = 'Video wird komprimiert...';
          });
        }
        try {
          final MediaInfo? info = await VideoCompress.compressVideo(
            file.path,
            quality: VideoQuality.MediumQuality,
            deleteOrigin: false,
            includeAudio: true,
          );
          if (info != null && info.file != null) {
            bytes = await info.file!.readAsBytes();
            debugPrint("DEBUG_MEDIA: Video komprimiert auf ${bytes.length} Bytes");
          }
        } catch (e) {
          debugPrint("DEBUG_MEDIA: Video compression warning: $e");
        }

        if (bytes.length > 5 * 1024 * 1024) {
          try {
            final MediaInfo? lowInfo = await VideoCompress.compressVideo(
              file.path,
              quality: VideoQuality.LowQuality,
              deleteOrigin: false,
              includeAudio: true,
            );
            if (lowInfo != null && lowInfo.file != null) {
              bytes = await lowInfo.file!.readAsBytes();
              debugPrint("DEBUG_MEDIA: Video (LowQuality) komprimiert auf ${bytes.length} Bytes");
            }
          } catch (_) {}
        }

        if (bytes.length > 5 * 1024 * 1024) {
          if (mounted) {
            setState(() { _isUploading = false; });
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Video ist zu groß (> 5 MB). Bitte ein kürzeres Video wählen.'),
                backgroundColor: Colors.redAccent,
              ),
            );
          }
          return;
        }
      } else if (bytes.length > 4 * 1024 * 1024) {
        if (mounted) {
          setState(() {
            _uploadProgress = 0.15;
            _uploadStatusText = 'Bild wird optimiert...';
          });
        }
        try {
          final decoded = img.decodeImage(bytes);
          if (decoded != null) {
            img.Image resized = decoded;
            if (decoded.width > 2048 || decoded.height > 2048) {
              resized = img.copyResize(decoded, width: decoded.width > decoded.height ? 2048 : null, height: decoded.height >= decoded.width ? 2048 : null);
            }
            bytes = Uint8List.fromList(img.encodeJpg(resized, quality: 80));
            debugPrint("DEBUG_MEDIA: Komprimiert auf ${bytes.length} Bytes");
          }
        } catch (e) {
          debugPrint("DEBUG_MEDIA: Fehler beim Komprimieren des Bildes: $e");
        }
      }

      if (mounted) {
        setState(() {
          _uploadProgress = 0.3;
          _uploadStatusText = 'Wird verschlüsselt...';
        });
      }

      String originalName = file.name.trim();
      String ext = '';
      if (originalName.contains('.')) {
        ext = originalName.split('.').last.toLowerCase();
      }
      if (ext.isEmpty) {
        ext = isVideo ? 'mp4' : 'jpg';
      }
      final fileName = (originalName.isNotEmpty && originalName.contains('.'))
          ? originalName
          : (isVideo ? 'video_${DateTime.now().millisecondsSinceEpoch}.$ext' : 'media_${DateTime.now().millisecondsSinceEpoch}.$ext');

      final prefs = await SharedPreferences.getInstance();
      final senderName = getSavedUsername(prefs);
      final effectiveSender = senderName.isNotEmpty ? senderName : (myUsername.isNotEmpty ? myUsername : 'Du');

      if (_isSelfRoom) {
        String savedLocalPath = '';
        if (kIsWeb) {
          final mime = isVideo ? 'video/mp4' : 'image/jpeg';
          savedLocalPath = 'data:$mime;base64,${base64Encode(bytes)}';
        } else {
          final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
          final localSavedFile = File('$mediaDir/self_media_${DateTime.now().millisecondsSinceEpoch}_$fileName');
          await localSavedFile.writeAsBytes(bytes);
          savedLocalPath = localSavedFile.path;
        }

        final localMsg = LocalChatMessage(
          id: 'self_${DateTime.now().millisecondsSinceEpoch}',
          roomId: widget.roomId,
          sender: effectiveSender,
          type: isVideo ? 'video' : 'image',
          text: '',
          fileLocalPath: savedLocalPath,
          created: DateTime.now().toUtc().toIso8601String(),
          updated: DateTime.now().toUtc().toIso8601String(),
          isMe: 1,
          isRead: 1,
        );
        await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
        _loadMessages();
        if (mounted) {
          setState(() {
            _isUploading = false;
          });
        }
        return;
      }

      final mediaType = isVideo
          ? MediaType('video', (ext == 'mov' || ext == 'quicktime') ? 'quicktime' : 'mp4')
          : MediaType('image', (ext == 'png' || ext == 'webp' || ext == 'gif') ? ext : 'jpeg');

      http.MultipartFile multipartFile;

      final keyToUse = _roomKey ?? (await EncryptionHelper.getRoomKey(widget.roomId));
      if (keyToUse.isNotEmpty) {
        try {
          final encryptedBytes = EncryptionHelper.encryptBytes(bytes, keyToUse);
          debugPrint("DEBUG_MEDIA: Bytes verschlüsselt (${encryptedBytes.length} Bytes)");
          multipartFile = http.MultipartFile.fromBytes(
            'file',
            encryptedBytes,
            filename: fileName,
            contentType: mediaType,
          );
        } catch (e) {
          debugPrint("DEBUG_MEDIA: Fehler bei Medien-Verschlüsselung: $e");
          multipartFile = http.MultipartFile.fromBytes(
            'file',
            bytes,
            filename: fileName,
            contentType: mediaType,
          );
        }
      } else {
        multipartFile = http.MultipartFile.fromBytes(
          'file',
          bytes,
          filename: fileName,
          contentType: mediaType,
        );
      }

      if (mounted) {
        setState(() {
          _uploadProgress = 0.35;
          _uploadStatusText = 'Wird hochgeladen... 0%';
        });
      }

      debugPrint("DEBUG_MEDIA: Sende an PocketBase: room=${widget.roomId}, sender=$effectiveSender, type=${isVideo ? 'video' : 'image'}");
      try {
        final newRecord = await _uploadMessageRecord(
          serverUrl: widget.serverUrl,
          fields: {
            'room': widget.roomId,
            'type': isVideo ? 'video' : 'image',
            'sender': effectiveSender,
          },
          file: multipartFile,
          onProgress: (prog, sent, total) {
            if (mounted) {
              setState(() {
                _uploadProgress = 0.35 + (prog * 0.60);
                final percent = (prog * 100).toInt();
                final sentStr = (sent / (1024 * 1024)).toStringAsFixed(1);
                final totalStr = (total / (1024 * 1024)).toStringAsFixed(1);
                _uploadStatusText = 'Wird hochgeladen... $percent% ($sentStr / $totalStr MB)';
              });
            }
          },
        );

        String savedLocalPath = '';
        if (kIsWeb) {
          final mime = isVideo ? 'video/mp4' : 'image/jpeg';
          savedLocalPath = 'data:$mime;base64,${base64Encode(bytes)}';
        } else {
          final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
          final localSavedFile = File('$mediaDir/${newRecord.id}_$fileName');
          await localSavedFile.writeAsBytes(bytes);
          savedLocalPath = localSavedFile.path;
        }

        final localMsg = LocalChatMessage(
          id: newRecord.id,
          roomId: widget.roomId,
          sender: effectiveSender,
          type: isVideo ? 'video' : 'image',
          text: '',
          fileLocalPath: savedLocalPath,
          created: newRecord.created.isNotEmpty ? newRecord.created : DateTime.now().toUtc().toIso8601String(),
          updated: newRecord.updated.isNotEmpty ? newRecord.updated : DateTime.now().toUtc().toIso8601String(),
          isMe: 1,
          isRead: 1,
        );
        await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
        _loadMessages();

        if (mounted) {
          setState(() {
            _uploadProgress = 1.0;
            _uploadStatusText = 'Erfolgreich hochgeladen!';
          });
        }

        debugPrint("DEBUG_MEDIA: Medium erfolgreich erstellt: id=${newRecord.id}");
        globalMessageStream.add(newRecord);
        try {
          await _pb.collection('messages').update(newRecord.id, body: {'updated': DateTime.now().toIso8601String()});
          debugPrint("DEBUG_MEDIA: Broadcast touch erfolgreich gesendet.");
        } catch (e) {
          debugPrint("DEBUG_MEDIA: Broadcast touch warning: $e");
        }

        await Future.delayed(const Duration(milliseconds: 700));
        if (mounted) {
          setState(() { _isUploading = false; });
        }
      } catch (e) {
        debugPrint("DEBUG_MEDIA: Fehler beim Senden von Medium an PocketBase: $e");
        if (mounted) {
          setState(() { _isUploading = false; });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Fehler beim Senden: $e')),
          );
        }
      }
    } catch (e, stack) {
      debugPrint("DEBUG_MEDIA: Allgemeiner Fehler beim Auswählen/Senden von Medium: $e\n$stack");
      if (mounted) {
        setState(() { _isUploading = false; });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Fehler bei Medienauswahl: $e')),
        );
      }
    }
  }

  void _showMediaOptions() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => Container(
        decoration: const BoxDecoration(
          color: Color(0xFF12202C),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 20),
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const Row(
                children: [
                  Icon(Icons.attach_file_rounded, color: Color(0xFF00E5FF), size: 22),
                  SizedBox(width: 10),
                  Text(
                    'Anhang hinzufügen',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _buildAttachmentOptionTile(
                icon: Icons.event_available_rounded,
                gradient: const [Color(0xFF00B4D8), Color(0xFF10B981)],
                title: 'Termin / Aufgabe zuweisen',
                subtitle: 'Neuen Kalendereintrag oder Aufgabe erstellen',
                onTap: () {
                  Navigator.pop(context);
                  showDialog(
                    context: context,
                    builder: (context) => TaskAssignmentDialog(
                      roomId: widget.roomId,
                      roomName: widget.roomName,
                      serverUrl: widget.serverUrl,
                      roomKey: _roomKey,
                      pb: _pb,
                      currentContact: _localContact,
                    ),
                  );
                },
              ),
              _buildAttachmentOptionTile(
                icon: Icons.photo_library_rounded,
                gradient: const [Color(0xFF0EA5E9), Color(0xFF06B6D4)],
                title: 'Foto aus Galerie',
                subtitle: 'Bild aus deinen Medien auswählen',
                onTap: () {
                  Navigator.pop(context);
                  _pickAndSendMedia(ImageSource.gallery, false);
                },
              ),
              _buildAttachmentOptionTile(
                icon: Icons.video_library_rounded,
                gradient: const [Color(0xFF10B981), Color(0xFF059669)],
                title: 'Video aus Galerie',
                subtitle: 'Video aus deinen Medien auswählen',
                onTap: () {
                  Navigator.pop(context);
                  _pickAndSendMedia(ImageSource.gallery, true);
                },
              ),
              _buildAttachmentOptionTile(
                icon: Icons.camera_alt_rounded,
                gradient: const [Color(0xFF38BDF8), Color(0xFF0284C7)],
                title: 'Foto aufnehmen',
                subtitle: 'Neues Foto direkt mit Kamera knipsen',
                onTap: () {
                  Navigator.pop(context);
                  _pickAndSendMedia(ImageSource.camera, false);
                },
              ),
              _buildAttachmentOptionTile(
                icon: Icons.videocam_rounded,
                gradient: const [Color(0xFF34D399), Color(0xFF0D9488)],
                title: 'Video aufnehmen',
                subtitle: 'Neues Video direkt mit Kamera drehen',
                onTap: () {
                  Navigator.pop(context);
                  _pickAndSendMedia(ImageSource.camera, true);
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAttachmentOptionTile({
    required IconData icon,
    required List<Color> gradient,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12.0),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: gradient,
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [
                      BoxShadow(
                        color: gradient.first.withValues(alpha: 0.3),
                        blurRadius: 8,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Icon(icon, color: Colors.white, size: 24),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.arrow_forward_ios_rounded, color: Colors.white30, size: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }



  void _showPinConfigDialog() async {
    final prefs = await SharedPreferences.getInstance();
    final currentPin = prefs.getString('room_pin_${widget.roomId}') ?? '';
    final currentDeletePin = prefs.getString('room_delete_pin_${widget.roomId}') ?? '';

    final TextEditingController pinController = TextEditingController(text: currentPin);
    final TextEditingController deletePinController = TextEditingController(text: currentDeletePin);

    bool hasPin = currentPin.isNotEmpty;

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setStateDialog) => AlertDialog(
          title: const Text('PIN-Schutz einrichten'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Sichere diesen Raum mit einer vierstelligen PIN auf diesem Gerät.',
                  style: TextStyle(fontSize: 13, color: Colors.grey),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: pinController,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  decoration: const InputDecoration(
                    labelText: 'Chat-PIN (4 Ziffern)',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (val) {
                    setStateDialog(() {
                      hasPin = val.trim().length == 4;
                    });
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: deletePinController,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  enabled: hasPin,
                  decoration: const InputDecoration(
                    labelText: 'Lösch-PIN (4 Ziffern, optional)',
                    helperText: 'Eingabe löscht den Raum heimlich vom Gerät.',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                final prefs = await SharedPreferences.getInstance();
                await prefs.remove('room_pin_${widget.roomId}');
                await prefs.remove('room_delete_pin_${widget.roomId}');
                if (mounted) {
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('PINs erfolgreich entfernt')),
                  );
                }
              },
              child: const Text('PINs entfernen', style: TextStyle(color: Colors.red)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              onPressed: () async {
                final pin = pinController.text.trim();
                final deletePin = deletePinController.text.trim();

                if (pin.length != 4 || !RegExp(r'^\d{4}$').hasMatch(pin)) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Der Chat-PIN muss genau 4 Ziffern enthalten!')),
                  );
                  return;
                }

                if (deletePin.isNotEmpty) {
                  if (deletePin.length != 4 || !RegExp(r'^\d{4}$').hasMatch(deletePin)) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Der Lösch-PIN muss genau 4 Ziffern enthalten!')),
                    );
                    return;
                  }
                  if (pin == deletePin) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Chat-PIN und Lösch-PIN dürfen nicht identisch sein!')),
                    );
                    return;
                  }
                }

                final prefs = await SharedPreferences.getInstance();
                await prefs.setString('room_pin_${widget.roomId}', pin);
                if (deletePin.isNotEmpty) {
                  await prefs.setString('room_delete_pin_${widget.roomId}', deletePin);
                } else {
                  await prefs.remove('room_delete_pin_${widget.roomId}');
                }

                if (mounted) {
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('PIN-Schutz erfolgreich gespeichert')),
                  );
                }
              },
              child: const Text('Speichern'),
            ),
          ],
        ),
      ),
    );
  }

  void _showAddContactsToGroupDialog(String groupKey) async {
    final allContacts = await getContacts();
    final candidateContacts = allContacts.where((c) => !c.isGroup && !c.isSelf && c.id != 'homeassistant_bot' && c.id != myContactId).toList();

    if (!mounted) return;

    if (candidateContacts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Keine Kontakte zum Hinzufügen vorhanden.')),
      );
      return;
    }

    final Set<String> selectedContactIds = {};
    bool isAdding = false;

    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final allSelected = selectedContactIds.length == candidateContacts.length;

          return AlertDialog(
            backgroundColor: const Color(0xFF1E1E2E),
            title: const Row(
              children: [
                Icon(Icons.group_add, color: Colors.blueAccent),
                SizedBox(width: 8),
                Text('Kontakte hinzufügen', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              ],
            ),
            content: SizedBox(
              width: MediaQuery.of(context).size.width * 0.88,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Kontakte (${selectedContactIds.length}/${candidateContacts.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.grey)),
                      TextButton(
                        onPressed: isAdding ? null : () {
                          setDialogState(() {
                            if (allSelected) {
                              selectedContactIds.clear();
                            } else {
                              selectedContactIds.addAll(candidateContacts.map((c) => c.id));
                            }
                          });
                        },
                        child: Text(allSelected ? 'Keine' : 'Alle auswählen', style: const TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                  const Divider(height: 1),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: candidateContacts.map((contact) {
                          final isSelected = selectedContactIds.contains(contact.id);
                          final color = getDistinctPersonColor(contact.name);
                          return CheckboxListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
                            value: isSelected,
                            activeColor: Colors.blueAccent,
                            secondary: CircleAvatar(
                              radius: 16,
                              backgroundColor: color.withValues(alpha: 0.2),
                              child: Text(
                                contact.name.isNotEmpty ? contact.name[0].toUpperCase() : '?',
                                style: TextStyle(color: color, fontWeight: FontWeight.bold),
                              ),
                            ),
                            title: Text(contact.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                            subtitle: Text('ID: ${contact.id.length > 8 ? "${contact.id.substring(0, 8)}..." : contact.id}', style: const TextStyle(fontSize: 11, color: Colors.grey)),
                            onChanged: isAdding ? null : (bool? value) {
                              setDialogState(() {
                                if (value == true) {
                                  selectedContactIds.add(contact.id);
                                } else {
                                  selectedContactIds.remove(contact.id);
                                }
                              });
                            },
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isAdding ? null : () => Navigator.pop(dialogContext),
                child: const Text('Abbrechen'),
              ),
              FilledButton.icon(
                icon: isAdding
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.add, size: 18),
                label: Text('Hinzufügen (${selectedContactIds.length})'),
                onPressed: (selectedContactIds.isEmpty || isAdding)
                    ? null
                    : () async {
                        setDialogState(() => isAdding = true);
                        try {
                          final selectedContacts = candidateContacts.where((c) => selectedContactIds.contains(c.id)).toList();
                          final effectiveGroupKey = groupKey.isNotEmpty
                              ? groupKey
                              : ((await EncryptionHelper.getRoomKey(widget.roomId)) ?? '');

                          final prefs = await SharedPreferences.getInstance();
                          final mySenderName = getSavedUsername(prefs);
                          final effectiveSender = mySenderName.isNotEmpty ? mySenderName : (myUsername.isNotEmpty ? myUsername : 'Gruppenmitglied');

                          for (final contact in selectedContacts) {
                            final directRoomId = EncryptionHelper.deriveRoomId(myContactId, contact.id);
                            final directKey = (await EncryptionHelper.getRoomKey(directRoomId)) ?? 
                                              EncryptionHelper.deriveDeterministicRoomKey(directRoomId);

                            final invitePayload = {
                              'action': 'adlos_group',
                              'id': widget.roomId,
                              'name': widget.roomName,
                              'group_key': effectiveGroupKey,
                              'home_server': widget.serverUrl,
                              'invited_by': effectiveSender,
                            };

                            final jsonPayload = jsonEncode(invitePayload);
                            final encryptedInvite = directKey.isNotEmpty
                                ? EncryptionHelper.encryptText(jsonPayload, directKey)
                                : jsonPayload;

                            final targetPb = (contact.serverUrl.isNotEmpty && contact.serverUrl != widget.serverUrl)
                                ? PocketBase(contact.serverUrl)
                                : _pb;

                            try {
                              await targetPb.collection('messages').create(body: {
                                'room': directRoomId,
                                'type': 'group_invite',
                                'text': encryptedInvite,
                                'sender': effectiveSender,
                              });
                            } catch (e) {
                              debugPrint("Fehler beim Senden der Gruppeneinladung an ${contact.name}: $e");
                            }

                            // Post notice to the group
                            try {
                              final noticeText = '${contact.name} wurde zur Gruppe hinzugefügt.';
                              final encryptedNotice = effectiveGroupKey.isNotEmpty
                                  ? EncryptionHelper.encryptText(noticeText, effectiveGroupKey)
                                  : noticeText;

                              await _pb.collection('messages').create(body: {
                                'room': widget.roomId,
                                'type': 'text',
                                'text': encryptedNotice,
                                'sender': 'System',
                              });
                            } catch (e) {
                              debugPrint("Fehler beim Posten der Gruppennotiz: $e");
                            }
                          }

                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext);
                          }

                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('${selectedContacts.length} Kontakt(e) zur Gruppe hinzugefügt!')),
                            );
                          }
                        } catch (e) {
                          debugPrint("Fehler beim Hinzufügen der Kontakte zur Gruppe: $e");
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Fehler: $e')),
                            );
                          }
                        }
                      },
              ),
            ],
          );
        },
      ),
    );
  }

  void _showSettings() {
    final isContactChat = _roomRecord == null && !widget.isGroup;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1E1E2E),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (context) => Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.9,
        ),
        padding: const EdgeInsets.all(24.0),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_isHomeAssistantRoom) ...[
                const Icon(Icons.home_outlined, color: Color(0xFF03A9F4), size: 48),
                const SizedBox(height: 8),
                const Text('Home Assistant Chat', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text('Server: ${widget.serverUrl}', style: const TextStyle(fontSize: 12, color: Colors.white54)),
                const SizedBox(height: 20),
                ListTile(
                  leading: const Icon(Icons.settings_input_component, color: Color(0xFF03A9F4)),
                  title: const Text('Verbindung & Token anpassen'),
                  onTap: () async {
                    Navigator.pop(context);
                    final prefs = await SharedPreferences.getInstance();
                    final curUrl = prefs.getString('ha_url') ?? widget.serverUrl;
                    final curToken = prefs.getString('ha_token') ?? '';
                    if (context.mounted) {
                      _showHomeAssistantSetupModal(
                        context,
                        HomeAssistantScanResult(url: curUrl, token: curToken),
                        onComplete: (newUrl) {
                          _loadMessages();
                        },
                      );
                    }
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.cleaning_services, color: Colors.orangeAccent),
                  title: const Text('Chatverlauf leeren'),
                  onTap: () async {
                    Navigator.pop(context);
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.remove('ha_chat_messages_homeassistant_bot');
                    setState(() { messages.clear(); });
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Chatverlauf geleert.')),
                      );
                    }
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.delete_forever, color: Colors.redAccent),
                  title: const Text('Chat entfernen', style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold)),
                  onTap: () async {
                    Navigator.pop(context);
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setBool('ha_bot_deleted', true);
                    await prefs.remove('ha_url');
                    await prefs.remove('ha_token');
                    await prefs.remove('ha_webhook_id');
                    await prefs.remove('ha_chat_enabled');
                    await prefs.remove('ha_chat_messages_homeassistant_bot');
                    await ChatDatabaseHelper.instance.deleteMessagesForRoom('homeassistant_bot');
                    await removeContact('homeassistant_bot');
                    final activeIds = prefs.getStringList('active_chats') ?? [];
                    activeIds.remove('homeassistant_bot');
                    await prefs.setStringList('active_chats', activeIds);
                    if (context.mounted) {
                      Navigator.pop(context);
                    }
                  },
                ),
              ] else ...[
                if (widget.isGroup) ...[
                  FutureBuilder<Contact?>(
                    future: getContactById(widget.roomId),
                    builder: (context, snapshot) {
                      final groupContact = snapshot.data;
                      final avatarProvider = groupContact != null ? getAvatarProvider(groupContact) : null;
                      return Column(
                        children: [
                          CircleAvatar(
                            radius: 36,
                            backgroundColor: Colors.blueAccent.withValues(alpha: 0.2),
                            backgroundImage: avatarProvider,
                            child: avatarProvider == null
                                ? const Icon(Icons.group, size: 36, color: Colors.blueAccent)
                                : null,
                          ),
                          const SizedBox(height: 6),
                          TextButton.icon(
                            icon: const Icon(Icons.photo_camera, size: 16),
                            label: const Text('Gruppenbild ändern', style: TextStyle(fontSize: 13)),
                            onPressed: () async {
                              final base64 = await _pickAvatarAsBase64();
                              if (base64 != null) {
                                await updateGroupAvatar(widget.roomId, base64, _pb, widget.serverUrl);
                                _loadLocalContact();
                                if (context.mounted) {
                                  Navigator.pop(context);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Gruppenbild geändert & synchronisiert!')),
                                  );
                                }
                              }
                            },
                          ),
                          const SizedBox(height: 10),
                        ],
                      );
                    },
                  ),
                ],
                Text(widget.roomName, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                if (!isContactChat)
                  FutureBuilder<String?>(
                    future: EncryptionHelper.getRoomKey(widget.roomId),
                  builder: (context, snapshot) {
                    final key = snapshot.data;
                    final shareText = widget.isGroup
                        ? jsonEncode({
                            'action': 'adlos_group',
                            'id': widget.roomId,
                            'name': widget.roomName,
                            'group_key': key ?? '',
                            'home_server': widget.serverUrl,
                          })
                        : (key != null ? 'adlos://join?room=${widget.roomId}&key=$key' : widget.roomId);
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SelectableText(
                              'ID: ${widget.roomId}',
                              style: const TextStyle(fontSize: 12, color: Colors.grey),
                            ),
                            const SizedBox(width: 8),
                            IconButton(
                              icon: const Icon(Icons.copy, size: 16, color: Colors.grey),
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: shareText));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(key != null ? 'Einladungslink in Zwischenablage kopiert' : 'Raum-ID in Zwischenablage kopiert')),
                                );
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        const Text('Einladungscode scannen:'),
                        const SizedBox(height: 16),
                        Container(
                          color: Colors.white,
                          padding: const EdgeInsets.all(12),
                          child: QrImageView(data: shareText, version: QrVersions.auto, size: 180.0),
                        ),
                        if (widget.isGroup) ...[
                          const SizedBox(height: 16),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: Colors.blueAccent,
                                padding: const EdgeInsets.symmetric(vertical: 12),
                              ),
                              icon: const Icon(Icons.group_add, size: 20),
                              label: const Text('Kontakte zur Gruppe hinzufügen', style: TextStyle(fontWeight: FontWeight.bold)),
                              onPressed: () {
                                Navigator.pop(context);
                                _showAddContactsToGroupDialog(key ?? '');
                              },
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                )
              else
                SelectableText(
                  'Direktchat ID: ${widget.roomId}',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              const SizedBox(height: 24),
              if (_roomRecord != null)
                ListTile(
                  leading: const Icon(Icons.image),
                  title: const Text('Raum-Icon ändern'),
                  onTap: () async {
                    final picker = ImagePicker();
                    final file = await picker.pickImage(source: ImageSource.gallery, imageQuality: 80);
                    if (file != null) {
                      try {
                        final multipartFile = await http.MultipartFile.fromPath('icon', file.path);
                        await _pb.collection('rooms').update(widget.roomId, files: [multipartFile]);
                        if (mounted) Navigator.pop(context);
                      } catch (e) {
                        debugPrint('Fehler beim Hochladen des Icons: $e');
                      }
                    }
                  },
                ),

              ListTile(
                leading: const Icon(Icons.lock_outline, color: Colors.blue),
                title: const Text('PIN-Schutz einrichten'),
                onTap: () {
                  Navigator.pop(context);
                  _showPinConfigDialog();
                },
              ),
              if (!isContactChat && !widget.isGroup) ...[
                ListTile(
                  leading: const Icon(Icons.exit_to_app, color: Colors.orange),
                  title: const Text('Raum verlassen (Nur für mich entfernen)', style: TextStyle(color: Colors.orange, fontWeight: FontWeight.bold)),
                  onTap: () async {
                    final prefs = await SharedPreferences.getInstance();
                    List<String> mySavedRoomIds = prefs.getStringList('my_rooms') ?? [];
                    mySavedRoomIds.remove(widget.roomId);
                    await prefs.setStringList('my_rooms', mySavedRoomIds);

                    if (mounted) {
                      Navigator.pop(context);
                      Navigator.pop(context);
                    }
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.delete_forever, color: Colors.red),
                  title: const Text('Raum für alle löschen (Aus Datenbank entfernen)', style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
                  onTap: () async {
                    final confirm = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: const Text('Raum für alle löschen?'),
                        content: const Text('Dies löscht den Raum unwiderruflich für alle Teilnehmer aus der Datenbank.'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Abbrechen')),
                          FilledButton(
                            onPressed: () => Navigator.pop(context, true), 
                            style: FilledButton.styleFrom(backgroundColor: Colors.red),
                            child: const Text('Löschen'),
                          ),
                        ],
                      ),
                    );

                    if (confirm == true) {
                      try {
                        await _pb.collection('rooms').delete(widget.roomId);
                        final prefs = await SharedPreferences.getInstance();
                        List<String> mySavedRoomIds = prefs.getStringList('my_rooms') ?? [];
                        mySavedRoomIds.remove(widget.roomId);
                        await prefs.setStringList('my_rooms', mySavedRoomIds);

                        if (mounted) {
                          Navigator.pop(context);
                          Navigator.pop(context);
                        }
                      } catch (e) {
                        debugPrint("Fehler beim Löschen des Raums für alle: $e");
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Fehler beim Löschen: $e')),
                          );
                        }
                      }
                    }
                  },
                ),
              ] else ...[
                ListTile(
                  leading: const Icon(Icons.delete_forever, color: Colors.red),
                  title: Text(widget.isGroup ? 'Gruppe verlassen / löschen' : 'Kontakt entfernen', style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
                  onTap: () async {
                    final confirm = await showDialog<bool>(
                      context: this.context,
                      builder: (dialogContext) => AlertDialog(
                        title: Text(widget.isGroup ? 'Gruppe verlassen / löschen' : 'Kontakt entfernen'),
                        content: Text(widget.isGroup 
                            ? 'Möchtest du die Gruppe "${widget.roomName}" wirklich verlassen und löschen?' 
                            : 'Möchtest du ${widget.roomName} wirklich aus deinen Kontakten und aktiven Chats entfernen?'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Abbrechen')),
                          FilledButton(
                            onPressed: () => Navigator.pop(dialogContext, true),
                            style: FilledButton.styleFrom(backgroundColor: Colors.red),
                            child: Text(widget.isGroup ? 'Verlassen' : 'Entfernen'),
                          ),
                        ],
                      ),
                    );

                    if (confirm == true) {
                      final prefs = await SharedPreferences.getInstance();
                      final contacts = await getContacts();
                      final index = contacts.indexWhere((c) => (widget.isGroup ? c.id == widget.roomId : EncryptionHelper.deriveRoomId(myContactId, c.id) == widget.roomId));
                      final matchedContact = index >= 0 ? contacts[index] : null;

                      if (widget.isGroup && matchedContact != null && matchedContact.creatorId == myContactId) {
                        // Dissolve group for all members
                        try {
                          final msgs = await _pb.collection('messages').getList(filter: 'room = "${widget.roomId}"');
                          for (final m in msgs.items) {
                            try { await _pb.collection('messages').delete(m.id); } catch (_) {}
                          }
                          await _pb.collection('messages').create(body: {
                            'room': widget.roomId,
                            'type': 'group_dissolved',
                            'sender': myUsername,
                            'text': 'Gruppe wurde vom Ersteller aufgelöst.',
                          });
                        } catch (e) {
                          debugPrint("Error dissolving group: $e");
                        }
                      } else if (!widget.isGroup && widget.roomId != 'homeassistant_bot') {
                        // Clear 1:1 chat and remove contact for both users
                        try {
                          final msgs = await _pb.collection('messages').getList(filter: 'room = "${widget.roomId}"');
                          for (final m in msgs.items) {
                            try { await _pb.collection('messages').delete(m.id); } catch (_) {}
                          }
                          await _pb.collection('messages').create(body: {
                            'room': widget.roomId,
                            'type': 'contact_removed',
                            'sender': myUsername,
                            'text': 'Kontakt wurde entfernt.',
                          });
                        } catch (e) {
                          debugPrint("Error clearing contact: $e");
                        }
                      }

                      contacts.removeWhere((c) => (widget.isGroup ? c.id == widget.roomId : EncryptionHelper.deriveRoomId(myContactId, c.id) == widget.roomId));
                      await saveContacts(contacts);

                      final activeChats = prefs.getStringList('active_chats') ?? [];
                      activeChats.removeWhere((id) => (widget.isGroup ? id == widget.roomId : EncryptionHelper.deriveRoomId(myContactId, id) == widget.roomId));
                      await prefs.setStringList('active_chats', activeChats);
                      syncCloudVault();

                      if (mounted) {
                        Navigator.pop(context); // Close bottom sheet
                        Navigator.pop(context); // Exit chat room screen back to HomeScreen
                      }
                    }
                  },
                ),
              ],
            ],
          ],
        ),
        ),
      ),
    );
  }



  Widget _buildLockScreen() {
    return Scaffold(
      backgroundColor: const Color(0xFF0B131B),
      appBar: AppBar(
        title: const Text('PIN'),
        centerTitle: true,
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF00B4D8).withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.lock_outline, size: 48, color: Color(0xFF00E5FF)),
              ),
              const SizedBox(height: 24),
              const Text(
                'PIN eingeben',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: 200,
                child: TextField(
                  controller: _pinInputController,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 24, letterSpacing: 16, color: Colors.white),
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    counterText: '',
                  ),
                  onChanged: (val) async {
                    if (val.length == 4) {
                      final prefs = await SharedPreferences.getInstance();
                      final correctPin = prefs.getString('room_pin_${widget.roomId}') ?? '';
                      final deletePin = prefs.getString('room_delete_pin_${widget.roomId}') ?? '';

                      if (val == correctPin) {
                        setState(() {
                          _isUnlocked = true;
                        });
                      } else if (deletePin.isNotEmpty && val == deletePin) {
                        // 1. Remove from contacts
                        final contacts = await getContacts();
                        contacts.removeWhere((c) => (widget.isGroup ? c.id == widget.roomId : EncryptionHelper.deriveRoomId(myContactId, c.id) == widget.roomId || c.id == widget.roomId));
                        await saveContacts(contacts);

                        // 2. Remove from active chats
                        final activeChats = prefs.getStringList('active_chats') ?? [];
                        activeChats.removeWhere((id) => (widget.isGroup ? id == widget.roomId : EncryptionHelper.deriveRoomId(myContactId, id) == widget.roomId || id == widget.roomId));
                        await prefs.setStringList('active_chats', activeChats);

                        // 3. Remove from my_rooms
                        List<String> mySavedRoomIds = prefs.getStringList('my_rooms') ?? [];
                        mySavedRoomIds.remove(widget.roomId);
                        await prefs.setStringList('my_rooms', mySavedRoomIds);

                        // 4. Remove room keys & pins
                        await prefs.remove('room_pin_${widget.roomId}');
                        await prefs.remove('room_delete_pin_${widget.roomId}');
                        await prefs.remove('room_key_${widget.roomId}');

                        // 5. If home assistant room, remove HA messages
                        if (widget.roomId == 'homeassistant_bot') {
                          await prefs.remove('ha_chat_messages_homeassistant_bot');
                        }

                        // 6. Sync vault
                        syncCloudVault();

                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Chat wurde vom Gerät gelöscht.')),
                          );
                          Navigator.pop(context, true);
                        }
                      } else {
                        _pinInputController.clear();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Falsche PIN'),
                              backgroundColor: Colors.redAccent,
                              duration: Duration(seconds: 2),
                            ),
                          );
                        }
                      }
                    }
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _startCall({required bool isVideo}) async {
    final manager = WebRTCCallManager();
    final ok = await manager.startCall(
      roomId: widget.roomId,
      targetServerUrl: widget.serverUrl,
      peerName: widget.roomName,
      isVideo: isVideo,
    );
    if (!ok) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Konnte Anruf nicht starten (Berechtigung verweigert oder Fehler)')),
        );
      }
      return;
    }
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => CallScreen(
          isCaller: true,
          isVideo: isVideo,
          peerName: widget.roomName,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_isUnlocked) {
      return _buildLockScreen();
    }
    return Scaffold(
      appBar: AppBar(
        title: InkWell(
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => MediaGalleryScreen(
                  roomId: widget.roomId,
                  roomName: widget.roomName,
                  serverUrl: widget.serverUrl,
                  roomKey: _roomKey,
                ),
              ),
            );
          },
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_roomRecord != null && _roomRecord!.getStringValue('icon').isNotEmpty)
                  CircleAvatar(
                    radius: 16,
                    backgroundImage: NetworkImage(_pb.files.getUrl(_roomRecord!, _roomRecord!.getStringValue('icon')).toString()),
                  )
                else if (_localContact != null && getAvatarProvider(_localContact!) != null)
                  CircleAvatar(
                    radius: 16,
                    backgroundImage: getAvatarProvider(_localContact!),
                  )
                else
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: _isSelfRoom
                        ? const Color(0xFF00E5FF).withValues(alpha: 0.2)
                        : (widget.isGroup ? const Color(0xFF10B981).withValues(alpha: 0.2) : const Color(0xFF38BDF8).withValues(alpha: 0.15)),
                    child: Icon(
                      _isSelfRoom
                          ? Icons.bookmark_rounded
                          : (widget.isGroup ? Icons.group_outlined : Icons.person_outline),
                      size: 18,
                      color: _isSelfRoom
                          ? const Color(0xFF00E5FF)
                          : (widget.isGroup ? const Color(0xFF34D399) : const Color(0xFF38BDF8)),
                    ),
                  ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(widget.roomName, style: const TextStyle(fontSize: 18, color: Colors.white70)),
                    if (_isSelfRoom)
                      const Text('Notizen an mich', style: TextStyle(fontSize: 11, color: Colors.white38)),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          if (!widget.isGroup && !_isSelfRoom && !_isHomeAssistantRoom) ...[
            IconButton(
              icon: const Icon(Icons.phone_rounded, color: Color(0xFF00E5FF)),
              tooltip: 'Sprachanruf',
              onPressed: () => _startCall(isVideo: false),
            ),
            IconButton(
              icon: const Icon(Icons.videocam_rounded, color: Color(0xFF00E5FF)),
              tooltip: 'Videoanruf',
              onPressed: () => _startCall(isVideo: true),
            ),
          ],
          if (widget.isGroup)
            IconButton(
              icon: const Icon(Icons.person_add_alt_1),
              tooltip: 'Kontakte zur Gruppe hinzufügen',
              onPressed: () => _showAddContactsToGroupDialog(_roomKey ?? ''),
            ),
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: _showSettings,
          )
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(16),
              reverse: true,
              itemCount: messages.length,
              itemBuilder: (context, index) {
                final message = messages[index];
                final type = message.getStringValue('type');
                
                if (type == 'handshake') {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 12.0),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.lock, size: 14, color: Colors.white30),
                          SizedBox(width: 6),
                          Text(
                            'Sicherer Chat gestartet',
                            style: TextStyle(color: Colors.white30, fontSize: 13, fontStyle: FontStyle.italic),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                String text = message.getStringValue('text');
                if (text.isNotEmpty && !_isHomeAssistantRoom && type != 'missed_call' && type != 'call_event') {
                  final keyToUse = _roomKey ?? EncryptionHelper.deriveDeterministicRoomKey(widget.roomId);
                  text = EncryptionHelper.decryptText(text, keyToUse, roomId: widget.roomId);
                }
                final sender = message.getStringValue('sender');
                bool isMe;
                if (_isHomeAssistantRoom) {
                  final senderLower = sender.toLowerCase().trim();
                  final isHaSender = senderLower.isEmpty || 
                                     senderLower.contains('home') || 
                                     senderLower.contains('assistant') || 
                                     senderLower.contains('bot') || 
                                     senderLower == 'ha';
                  isMe = !isHaSender;
                } else {
                  isMe = isMeSender(sender) || sender == 'Du' || (myUsername.isEmpty && sender != 'Home Assistant');
                }

                final createdStr = message.created;
                final updatedStr = message.updated;
                final createdDate = DateTime.tryParse(createdStr)?.toLocal();
                final updatedDate = DateTime.tryParse(updatedStr)?.toLocal();
                String timeText = '';
                if (createdDate != null) {
                  timeText = ' • ${createdDate.day.toString().padLeft(2, '0')}.${createdDate.month.toString().padLeft(2, '0')}. ${createdDate.hour.toString().padLeft(2, '0')}:${createdDate.minute.toString().padLeft(2, '0')}';
                }
                final isEdited = createdDate != null && updatedDate != null && updatedDate.difference(createdDate).inSeconds > 1;
                if (isEdited) {
                  timeText += ' (bearbeitet)';
                }

                if (type == 'missed_call' || type == 'call_event') {
                  final isMissed = type == 'missed_call';
                  final isVideo = text.contains('Video') || message.getStringValue('extra_json').contains('"isVideo":true');
                  return Center(
                    child: Container(
                      margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 20),
                      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
                      decoration: BoxDecoration(
                        color: isMissed 
                            ? Colors.redAccent.withValues(alpha: 0.12)
                            : const Color(0xFF10B981).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isMissed 
                              ? Colors.redAccent.withValues(alpha: 0.35)
                              : const Color(0xFF10B981).withValues(alpha: 0.35),
                          width: 1.2,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isMissed 
                                ? (isVideo ? Icons.videocam_off_rounded : Icons.phone_missed_rounded)
                                : (isVideo ? Icons.videocam_rounded : Icons.phone_callback_rounded),
                            size: 22,
                            color: isMissed ? Colors.redAccent : const Color(0xFF10B981),
                          ),
                          const SizedBox(width: 12),
                          Flexible(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  text,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: isMissed ? Colors.redAccent : Colors.white,
                                  ),
                                ),
                                if (timeText.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                      timeText.replaceFirst(' • ', ''),
                                      style: const TextStyle(fontSize: 11, color: Colors.white38),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            icon: Icon(
                              isVideo ? Icons.videocam_rounded : Icons.phone_rounded,
                              size: 20,
                              color: const Color(0xFF00E5FF),
                            ),
                            tooltip: 'Zurückrufen',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => _startCall(isVideo: isVideo),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                String fileUrl = '';
                final fileLocalPath = message.getStringValue('file_local_path');
                final fileField = message.getStringValue('file');
                if (fileLocalPath.isNotEmpty && File(fileLocalPath).existsSync()) {
                  fileUrl = fileLocalPath;
                } else if (fileField.isNotEmpty) {
                  if (fileField.startsWith('/') ||
                      fileField.startsWith('file://') ||
                      fileField.startsWith('http://') ||
                      fileField.startsWith('https://') ||
                      fileField.startsWith('data:') ||
                      fileField.startsWith('camera.')) {
                    fileUrl = fileField;
                  } else {
                    fileUrl = _pb.files.getUrl(message, fileField).toString();
                  }
                } else {
                  final rawData = message.data;
                  final attach = rawData['file_local_path'] ??
                      rawData['file'] ??
                      rawData['attachment'] ??
                      rawData['image'] ??
                      rawData['file_url'] ??
                      rawData['url'] ??
                      _extractMediaFromHaJson(rawData);
                  if (attach is String && attach.isNotEmpty) {
                    fileUrl = attach;
                  } else if (attach is Map) {
                    fileUrl = attach['url']?.toString() ?? attach['image']?.toString() ?? '';
                  }
                }

                Widget messageWidget;

                final hasImage = (type == 'image' || (fileUrl.isNotEmpty && type != 'video' && type != 'audio' && type != 'task'));

                if (hasImage && fileUrl.isNotEmpty) {
                  final imageWidget = ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: EncryptedImage(
                      fileUrl: fileUrl,
                      roomKey: _roomKey ?? '',
                      height: 200,
                    ),
                  );

                  if (text.trim().isNotEmpty) {
                    messageWidget = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        imageWidget,
                        const SizedBox(height: 8),
                        _buildLinkifiedText(text),
                      ],
                    );
                  } else {
                    messageWidget = imageWidget;
                  }
                } else if (type == 'video') {
                  messageWidget = InkWell(
                    onTap: () async {
                      if (fileUrl.isNotEmpty) {
                        _playEncryptedVideo(fileUrl);
                      }
                    },
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      height: 150,
                      width: 200,
                      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
                      child: const Center(child: Icon(Icons.play_circle_outline, size: 50, color: Colors.white)),
                    ),
                  );
                } else if (type == 'link') {
                  messageWidget = InkWell(
                    onTap: () => launchUrl(Uri.parse(text)),
                    child: Text(text, style: const TextStyle(color: Colors.lightBlue, decoration: TextDecoration.underline, fontSize: 16)),
                  );
                } else if (type == 'audio') {
                  messageWidget = AudioBubble(key: ValueKey(message.id), fileUrl: fileUrl, roomKey: _roomKey);
                } else if (type == 'task') {
                  messageWidget = TaskCardWidget(textPayload: text, fileUrl: fileUrl, roomKey: _roomKey, roomId: widget.roomId);
                } else if (type == 'group_invite') {
                  messageWidget = GroupInviteCardWidget(
                    textPayload: text,
                    roomKey: _roomKey,
                    roomId: widget.roomId,
                    onOpenGroup: (id, name, server) {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => ChatRoomScreen(
                            roomId: id,
                            roomName: name,
                            serverUrl: server.isNotEmpty ? server : widget.serverUrl,
                            isGroup: true,
                          ),
                        ),
                      );
                    },
                  );
                } else if (type == 'avatar_update') {
                  messageWidget = Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.account_circle, size: 18, color: Colors.blueAccent),
                      const SizedBox(width: 6),
                      Text(isMe ? 'Du hast dein Profilbild geändert' : '$sender hat das Profilbild geändert', style: const TextStyle(fontSize: 13, fontStyle: FontStyle.italic, color: Colors.white70)),
                    ],
                  );
                } else if (type == 'group_avatar_update') {
                  messageWidget = Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.group, size: 18, color: Colors.blueAccent),
                      const SizedBox(width: 6),
                      Text('$sender hat das Gruppenbild geändert', style: const TextStyle(fontSize: 13, fontStyle: FontStyle.italic, color: Colors.white70)),
                    ],
                  );
                } else {
                  messageWidget = _buildLinkifiedText(text);
                }

                return Align(
                  key: ValueKey(message.id),
                  alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                  child: Column(
                    crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: EdgeInsets.only(left: isMe ? 0 : 8, right: isMe ? 8 : 0, bottom: 2),
                        child: Text(
                          "${sender.isEmpty ? 'Unbekannt' : sender}$timeText",
                          style: const TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      ),
                      GestureDetector(
                        onLongPress: (type == 'text' || type == 'link')
                            ? () => _showEditDeleteBottomSheet(message, text)
                            : null,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            gradient: isMe 
                                ? const LinearGradient(
                                    colors: [Color(0xFF0284C7), Color(0xFF0D9488)],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  )
                                : null,
                            color: isMe 
                                ? null 
                                : (_isHomeAssistantRoom 
                                    ? const Color(0xFF0C2738) 
                                    : const Color(0xFF162736)),
                            border: (_isHomeAssistantRoom && !isMe)
                                ? Border.all(color: const Color(0xFF00E5FF).withValues(alpha: 0.4), width: 1)
                                : (!isMe ? Border.all(color: const Color(0xFF00B4D8).withValues(alpha: 0.15), width: 1) : null),
                            boxShadow: [
                              BoxShadow(
                                color: isMe ? const Color(0xFF00B4D8).withValues(alpha: 0.25) : Colors.black.withValues(alpha: 0.2),
                                blurRadius: 4,
                                offset: const Offset(0, 2),
                              ),
                            ],
                            borderRadius: BorderRadius.only(
                              topLeft: const Radius.circular(16),
                              topRight: const Radius.circular(16),
                              bottomLeft: Radius.circular(isMe ? 16 : 0),
                              bottomRight: Radius.circular(isMe ? 0 : 16),
                            ),
                          ),
                          child: messageWidget,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_editingMessage != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  color: const Color(0xFF00B4D8).withValues(alpha: 0.15),
                  child: Row(
                    children: [
                      const Icon(Icons.edit, size: 16, color: Color(0xFF00E5FF)),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Nachricht bearbeiten',
                          style: TextStyle(color: Color(0xFF00E5FF), fontSize: 13, fontWeight: FontWeight.bold),
                        ),
                      ),
                      GestureDetector(
                        onTap: () {
                          setState(() {
                            _editingMessage = null;
                            _messageController.clear();
                          });
                        },
                        child: const Icon(Icons.close, size: 20, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
              if (_isUploading)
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
                              _uploadStatusText,
                              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (_uploadProgress > 0)
                            Text(
                              '${(_uploadProgress * 100).toInt()}%',
                              style: const TextStyle(color: Color(0xFF00E5FF), fontSize: 12, fontWeight: FontWeight.bold),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: _uploadProgress > 0 ? _uploadProgress : null,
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
                      onPressed: _showMediaOptions,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _messageController,
                        decoration: InputDecoration(
                          hintText: 'Nachricht oder Link...',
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
                    _messageController.text.trim().isEmpty && _editingMessage == null
                        ? (_isHomeAssistantRoom
                            ? const SizedBox.shrink()
                            : IconButton.filled(
                                onPressed: _toggleRecording,
                                icon: Icon(_isRecording ? Icons.stop : Icons.mic),
                                style: IconButton.styleFrom(
                                  backgroundColor: _isRecording ? Colors.red : const Color(0xFF00B4D8),
                                  foregroundColor: Colors.white,
                                ),
                              ))
                        : IconButton.filled(
                            onPressed: _sendTextMessage,
                            icon: Icon(_editingMessage != null ? Icons.check : Icons.send),
                            style: IconButton.styleFrom(
                              backgroundColor: const Color(0xFF00B4D8),
                              foregroundColor: Colors.white,
                            ),
                          ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLinkifiedText(String text) {
    final RegExp urlRegex = RegExp(
      r'(https?:\/\/[^\s]+)',
      caseSensitive: false,
    );

    final matches = urlRegex.allMatches(text);
    if (matches.isEmpty) {
      return Text(text, style: const TextStyle(fontSize: 16));
    }

    final List<InlineSpan> spans = [];
    int lastEnd = 0;

    for (final match in matches) {
      if (match.start > lastEnd) {
        spans.add(TextSpan(
          text: text.substring(lastEnd, match.start),
        ));
      }

      final url = match.group(0)!;
      spans.add(TextSpan(
        text: url,
        style: const TextStyle(
          color: Colors.lightBlue,
          decoration: TextDecoration.underline,
        ),
        recognizer: TapGestureRecognizer()
          ..onTap = () async {
            try {
              await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
            } catch (e) {
              debugPrint("Fehler beim Öffnen des Links: $e");
            }
          },
      ));

      lastEnd = match.end;
    }

    if (lastEnd < text.length) {
      spans.add(TextSpan(
        text: text.substring(lastEnd),
      ));
    }

    return Text.rich(
      TextSpan(children: spans),
      style: const TextStyle(fontSize: 16),
    );
  }
}

// --- QR SCANNER ---
class ScannerOverlayPainter extends CustomPainter {
  final Rect scanArea;
  final double borderRadius;
  final double borderWidth;
  final Color borderColor;

  ScannerOverlayPainter({
    required this.scanArea,
    this.borderRadius = 12.0,
    this.borderWidth = 4.0,
    this.borderColor = Colors.yellowAccent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.black.withOpacity(0.6)
      ..style = PaintingStyle.fill;

    // Draw background outside scan area
    final backgroundPath = Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height))
      ..addRRect(RRect.fromRectAndRadius(scanArea, Radius.circular(borderRadius)))
      ..fillType = PathFillType.evenOdd;
    
    canvas.drawPath(backgroundPath, paint);

    // Draw borders of scan area
    final borderPaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = borderWidth;

    final rrect = RRect.fromRectAndRadius(scanArea, Radius.circular(borderRadius));
    canvas.drawRRect(rrect, borderPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class QRScannerScreen extends StatefulWidget {
  final Function(String) onScanSuccess;
  final VoidCallback? onManualAdd;

  const QRScannerScreen({
    super.key,
    required this.onScanSuccess,
    this.onManualAdd,
  });

  @override
  State<QRScannerScreen> createState() => _QRScannerScreenState();
}

class _QRScannerScreenState extends State<QRScannerScreen> {
  final MobileScannerController controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    facing: CameraFacing.back,
  );
  bool _hasScanned = false;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_hasScanned) return;
    final List<Barcode> barcodes = capture.barcodes;
    for (final barcode in barcodes) {
      final String scannedValue = barcode.rawValue ?? '';
      if (scannedValue.isNotEmpty) {
        setState(() {
          _hasScanned = true;
        });
        debugPrint('Scanned QR code via camera: $scannedValue');
        Navigator.pop(context);
        widget.onScanSuccess(scannedValue);
        break;
      }
    }
  }

  void _scanFromGallery() async {
    final ImagePicker picker = ImagePicker();
    final XFile? pickedFile = await picker.pickImage(source: ImageSource.gallery);
    if (pickedFile == null) return;
    
    try {
      final BarcodeCapture? capture = await controller.analyzeImage(pickedFile.path);
      if (capture != null && capture.barcodes.isNotEmpty) {
        final code = capture.barcodes.first.rawValue ?? '';
        if (code.isNotEmpty && !_hasScanned) {
          setState(() {
            _hasScanned = true;
          });
          debugPrint('Scanned QR code from gallery via analyzeImage: $code');
          if (mounted) Navigator.pop(context);
          widget.onScanSuccess(code);
          return;
        }
      }
      throw Exception("Code nicht im Bild gefunden");
    } catch (e1) {
      debugPrint("analyzeImage error: $e1");
      try {
        final Uint8List bytes = await pickedFile.readAsBytes();
        final img.Image? decodedImage = img.decodeImage(bytes);
        if (decodedImage == null) throw Exception("Bild fehlerhaft.");
        final RGBLuminanceSource luminanceSource = RGBLuminanceSource(
          decodedImage.width,
          decodedImage.height,
          decodedImage.getBytes(order: img.ChannelOrder.rgba).buffer.asInt32List(),
        );
        final BinaryBitmap bitmap = BinaryBitmap(HybridBinarizer(luminanceSource));
        final MultiFormatReader reader = MultiFormatReader();
        final Result result = reader.decode(bitmap);
        final String scannedId = result.text;
        if (scannedId.isNotEmpty && !_hasScanned) {
          setState(() {
            _hasScanned = true;
          });
          debugPrint('Scanned QR code from gallery via ZXing: $scannedId');
          if (mounted) Navigator.pop(context);
          widget.onScanSuccess(scannedId);
        } else {
          throw Exception("Code leer.");
        }
      } catch (e2) {
        debugPrint("ZXing error: $e2");
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('QR-Code nicht erkannt. Bitte nah, flach und scharf abfotografieren!'),
              duration: Duration(seconds: 4),
            ),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final scanAreaSize = size.width * 0.65;
    final scanArea = Rect.fromLTWH(
      (size.width - scanAreaSize) / 2,
      (size.height - scanAreaSize) / 2 - 40,
      scanAreaSize,
      scanAreaSize,
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Einladung scannen'),
        actions: [
          IconButton(
            icon: const Icon(Icons.flash_on, color: Colors.white70),
            onPressed: () => controller.toggleTorch(),
          ),
          IconButton(
            icon: const Icon(Icons.switch_camera, color: Colors.white70),
            onPressed: () => controller.switchCamera(),
          ),
          if (widget.onManualAdd != null)
            IconButton(
              icon: const Icon(Icons.keyboard, color: Colors.white),
              onPressed: () {
                Navigator.pop(context);
                widget.onManualAdd!();
              },
            ),
        ],
      ),
      body: Stack(
        children: [
          MobileScanner(
            controller: controller,
            onDetect: _onDetect,
          ),
          Positioned.fill(
            child: CustomPaint(
              painter: ScannerOverlayPainter(scanArea: scanArea),
            ),
          ),
          Positioned(
            bottom: 40,
            left: 20,
            right: 20,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'QR-Code im Kasten positionieren',
                  style: TextStyle(color: Colors.white70, fontSize: 14, fontWeight: FontWeight.w500),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  icon: const Icon(Icons.photo_library),
                  label: const Text('QR-Code aus Galerie wählen'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
                    backgroundColor: Colors.deepPurpleAccent,
                  ),
                  onPressed: _scanFromGallery,
                ),
                const SizedBox(height: 16),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Abbrechen', style: TextStyle(color: Colors.grey, fontSize: 16)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// --- AUDIO BUBBLE ---
class AudioBubble extends StatefulWidget {
  final String fileUrl;
  final String? roomKey;
  const AudioBubble({super.key, required this.fileUrl, this.roomKey});

  @override
  State<AudioBubble> createState() => _AudioBubbleState();
}

class _AudioBubbleState extends State<AudioBubble> {
  late AudioPlayer _audioPlayer;
  bool _isPlaying = false;
  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;
  
  File? _decryptedFile;
  bool _isDecrypting = false;
  String? _decryptError;

  Source _getSource() {
    if (widget.roomKey != null && _decryptedFile != null) {
      return DeviceFileSource(_decryptedFile!.path);
    }
    if (widget.fileUrl.startsWith('http://') || widget.fileUrl.startsWith('https://')) {
      return UrlSource(widget.fileUrl);
    } else {
      return DeviceFileSource(widget.fileUrl);
    }
  }

  @override
  void initState() {
    super.initState();
    _audioPlayer = AudioPlayer();
    
    if (widget.roomKey != null) {
      _loadAndDecrypt();
    } else {
      _audioPlayer.setSource(_getSource()).catchError((_) {});
    }

    _audioPlayer.onPlayerStateChanged.listen((state) {
      if (mounted) {
        setState(() {
          _isPlaying = state == PlayerState.playing;
        });
      }
    });

    _audioPlayer.onDurationChanged.listen((newDuration) {
      if (mounted) setState(() => _duration = newDuration);
    });

    _audioPlayer.onPositionChanged.listen((newPosition) {
      if (mounted) setState(() => _position = newPosition);
    });

    _audioPlayer.onPlayerComplete.listen((_) {
      if (mounted) {
        setState(() {
          _isPlaying = false;
          _position = Duration.zero;
        });
      }
    });
  }

  Future<void> _loadAndDecrypt() async {
    if (widget.roomKey == null) return;
    setState(() {
      _isDecrypting = true;
      _decryptError = null;
    });

    try {
      String cleanPath = widget.fileUrl.startsWith('file://') ? widget.fileUrl.replaceFirst('file://', '') : widget.fileUrl;
      if (cleanPath.startsWith('/') && File(cleanPath).existsSync()) {
        final localFile = File(cleanPath);
        final bytes = await localFile.readAsBytes();
        // Check if WAV header (RIFF)
        final isPlainWav = (bytes.length >= 4 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46);
        if (isPlainWav || widget.roomKey == null) {
          if (mounted) {
            setState(() {
              _decryptedFile = localFile;
              _isDecrypting = false;
            });
            _audioPlayer.setSource(DeviceFileSource(localFile.path)).catchError((_) {});
          }
          return;
        } else {
          try {
            final decryptedBytes = EncryptionHelper.decryptBytes(bytes, widget.roomKey!);
            final tempDir = await getTemporaryDirectory();
            final tempDecrypted = File('${tempDir.path}/decrypted_audio_${DateTime.now().millisecondsSinceEpoch}.wav');
            await tempDecrypted.writeAsBytes(decryptedBytes);
            if (mounted) {
              setState(() {
                _decryptedFile = tempDecrypted;
                _isDecrypting = false;
              });
              _audioPlayer.setSource(DeviceFileSource(tempDecrypted.path)).catchError((_) {});
            }
            return;
          } catch (_) {
            if (mounted) {
              setState(() {
                _decryptedFile = localFile;
                _isDecrypting = false;
              });
              _audioPlayer.setSource(DeviceFileSource(localFile.path)).catchError((_) {});
            }
            return;
          }
        }
      }

      final urlBytes = utf8.encode(widget.fileUrl);
      final urlHash = sha256.convert(urlBytes).toString();
      final tempDir = await getTemporaryDirectory();
      final localFile = File('${tempDir.path}/decrypted_audio_$urlHash.wav');

      if (await localFile.exists()) {
        if (mounted) {
          setState(() {
            _decryptedFile = localFile;
            _isDecrypting = false;
          });
          _audioPlayer.setSource(DeviceFileSource(localFile.path)).catchError((_) {});
        }
        return;
      }

      final response = await http.get(Uri.parse(widget.fileUrl));
      if (response.statusCode != 200) {
        throw Exception('Download failed: ${response.statusCode}');
      }

      final decryptedBytes = EncryptionHelper.decryptBytes(response.bodyBytes, widget.roomKey!);
      await localFile.writeAsBytes(decryptedBytes);

      if (mounted) {
        setState(() {
          _decryptedFile = localFile;
          _isDecrypting = false;
        });
        _audioPlayer.setSource(DeviceFileSource(localFile.path)).catchError((_) {});
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _decryptError = e.toString();
          _isDecrypting = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _audioPlayer.dispose();
    super.dispose();
  }

  void _playPause() async {
    if (_isDecrypting) return;
    if (_isPlaying) {
      await _audioPlayer.pause();
    } else {
      if (_position == Duration.zero || (_duration != Duration.zero && _position >= _duration)) {
        await _audioPlayer.play(_getSource());
      } else {
        await _audioPlayer.resume();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget playIcon = _isDecrypting
        ? const SizedBox(
            width: 36,
            height: 36,
            child: Padding(
              padding: EdgeInsets.all(8.0),
              child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF00E5FF)),
            ),
          )
        : IconButton(
            icon: Icon(_isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled, size: 36),
            color: _decryptError != null ? Colors.redAccent : const Color(0xFF00E5FF),
            onPressed: _playPause,
          );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        playIcon,
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 150,
              child: Slider(
                min: 0.0,
                max: _duration.inMilliseconds > 0 ? _duration.inMilliseconds.toDouble() : 1.0,
                value: _duration.inMilliseconds > 0 
                    ? _position.inMilliseconds.toDouble().clamp(0.0, _duration.inMilliseconds.toDouble())
                    : 0.0,
                onChanged: (value) async {
                  if (_duration.inMilliseconds > 0) {
                    await _audioPlayer.seek(Duration(milliseconds: value.toInt()));
                  }
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 8.0),
              child: Text(
                "${_position.inMinutes}:${(_position.inSeconds % 60).toString().padLeft(2, '0')} / ${_duration.inMinutes}:${(_duration.inSeconds % 60).toString().padLeft(2, '0')}",
                style: const TextStyle(fontSize: 10, color: Colors.white70),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// FIX 2: Rückgabetyp von void auf Future<void> geändert
Future<void> initializeBackgroundService() async {
  final service = FlutterBackgroundService();

  await service.configure(
    androidConfiguration: AndroidConfiguration(
      onStart: onStart,
      autoStart: false, // Fix für Android 14+ Watchdog Crash
      autoStartOnBoot: false, // Wichtig für Android 14+, sonst crasht der Watchdog
      isForegroundMode: true,
      notificationChannelId: 'adlos_foreground_service',
      initialNotificationTitle: 'Adlos aktiv',
      initialNotificationContent: 'Läuft im Hintergrund...',
      foregroundServiceTypes: [AndroidForegroundType.remoteMessaging],
    ),
    iosConfiguration: IosConfiguration(autoStart: false),
  );

  if (!await service.isRunning()) {
    await service.startService();
  } else {
    service.invoke('reloadListeners');
  }
}

@pragma('vm:entry-point')
void onStart(ServiceInstance service) async {
  DartPluginRegistrant.ensureInitialized();

  final FlutterLocalNotificationsPlugin bgNotifications = FlutterLocalNotificationsPlugin();
  const AndroidInitializationSettings initializationSettingsAndroid =
      AndroidInitializationSettings('@mipmap/launcher_icon');
  const InitializationSettings initializationSettings =
      InitializationSettings(android: initializationSettingsAndroid);
  await bgNotifications.initialize(initializationSettings);

  final AndroidFlutterLocalNotificationsPlugin? androidImplementation =
      bgNotifications.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
  
  if (androidImplementation != null) {
    final AndroidNotificationChannel chatChannel = AndroidNotificationChannel(
      'adlos_chat_notifications_v4',
      'Adlos Benachrichtigungen',
      description: 'Benachrichtigungen mit Ton & Vibration für neue Chat-Nachrichten und Termine',
      importance: Importance.max,
      playSound: true,
      enableVibration: true,
      vibrationPattern: Int64List.fromList([0, 250, 200, 250]),
      audioAttributesUsage: AudioAttributesUsage.notification,
    );

    const AndroidNotificationChannel foregroundChannel = AndroidNotificationChannel(
      'adlos_foreground_service',
      'Adlos Hintergrunddienst',
      description: 'Hintergrund-Synchronisation für neue Nachrichten',
      importance: Importance.low,
      playSound: false,
      enableVibration: false,
    );

    try {
      await androidImplementation.deleteNotificationChannel('adlos_chat_notifications');
      await androidImplementation.deleteNotificationChannel('adlos_chat_notifications_v3');
    } catch (_) {}
    await androidImplementation.createNotificationChannel(chatChannel);
    await androidImplementation.createNotificationChannel(foregroundChannel);
  }

  final prefs = await SharedPreferences.getInstance();
  final bgServerUrl = prefs.getString('server_url') ?? 'https://pocket.nextbee.org';

  final Set<String> bgUniqueServers = { bgServerUrl };
  try {
    final contactsJson = prefs.getString('contacts_list') ?? '[]';
    final List<dynamic> decoded = jsonDecode(contactsJson);
    for (final c in decoded) {
      final sUrl = c['server_url']?.toString() ?? '';
      if (sUrl.isNotEmpty) {
        bgUniqueServers.add(sUrl);
      }
    }
  } catch (_) {}

  final Map<String, Future<void> Function()> bgSubscriptions = {};
  final Set<String> bgNotifiedMessageIds = {};

  void setupBgListener(String url) async {
    try {
      final client = PocketBaseManager.getClient(url);
      final unsub = await client.collection('messages').subscribe('*', (e) async {
        if ((e.action == 'create' || e.action == 'update') && e.record != null) {
          final msgId = e.record!.id;
          if (bgNotifiedMessageIds.contains(msgId)) return;
          final sender = e.record!.getStringValue('sender');
          final roomId = e.record!.getStringValue('room');
          final type = e.record!.getStringValue('type');

          final prefs = await SharedPreferences.getInstance();
          await prefs.reload();
          final currentBgContactId = (prefs.getString('my_contact_id') ?? "").trim();

          // Don't notify if I am the sender of this message
          if (isMeSender(sender, prefs)) {
            return;
          }

          // Don't notify for notes to self
          final selfRoomId = EncryptionHelper.deriveRoomId(currentBgContactId, currentBgContactId);
          if (roomId == selfRoomId || roomId == currentBgContactId || roomId.startsWith('self_') || roomId.contains('self')) {
            return;
          }

          try {
            if (type == 'handshake') {
              if (await isHandshakeProcessed(e.record!.id)) return;
              try {
                final payloadText = e.record!.getStringValue('text');
                final payload = jsonDecode(payloadText);
                if (payload['type'] == 'handshake') {
                  final senderId = payload['sender_id']?.toString() ?? '';
                  final senderName = payload['sender_name']?.toString() ?? '';
                  final proposedServer = payload['server_url']?.toString() ?? bgServerUrl;
                  final roomKey = payload['room_key']?.toString() ?? '';
                  if (senderId.isNotEmpty && senderName.isNotEmpty && roomKey.isNotEmpty) {
                    final prefs = await SharedPreferences.getInstance();
                    
                    final contactsJson = prefs.getString('contacts_list') ?? '[]';
                    final List<dynamic> decoded = jsonDecode(contactsJson);
                    final existingIndex = decoded.indexWhere((c) => c['id'] == senderId);
                    if (existingIndex >= 0) {
                      decoded[existingIndex] = {
                        'id': senderId,
                        'name': senderName,
                        'server_url': proposedServer,
                      };
                    } else {
                      decoded.add({
                        'id': senderId,
                        'name': senderName,
                        'server_url': proposedServer,
                      });
                    }
                    await prefs.setString('contacts_list', jsonEncode(decoded));

                    await prefs.setString('room_key_$roomId', roomKey);

                    final activeIds = prefs.getStringList('active_chats') ?? [];
                    if (!activeIds.contains(senderId)) {
                      activeIds.add(senderId);
                      await prefs.setStringList('active_chats', activeIds);
                    }

                    await markHandshakeProcessed(e.record!.id);
                    try {
                      await client.collection('messages').delete(e.record!.id);
                    } catch (_) {}

                    service.invoke('room_updated', {'roomId': roomId});
                    
                    if (!bgSubscriptions.containsKey(proposedServer)) {
                      setupBgListener(proposedServer);
                    }
                  }
                }
              } catch (_) {}
              return;
            }

            final prefs = await SharedPreferences.getInstance();
            final contactsJson = prefs.getString('contacts_list') ?? '[]';
            List<dynamic> decoded = [];
            try {
              decoded = jsonDecode(contactsJson);
            } catch (_) {}
            final bgMyContactId = prefs.getString('my_contact_id') ?? '';
            final haToken = (prefs.getString('ha_token') ?? '').trim();
            final isHaDeleted = prefs.getBool('ha_bot_deleted') ?? false;
            final isHaConfigured = haToken.isNotEmpty && !isHaDeleted && decoded.any((c) => c is Map && c['id'] == 'homeassistant_bot');

            final expectedHaRoomId = EncryptionHelper.deriveRoomId(bgMyContactId, 'homeassistant_bot');
            final isHaBot = isHaConfigured && (roomId == 'homeassistant_bot' || roomId == 'home_assistant_local' || roomId == expectedHaRoomId);

            final matched = decoded.firstWhere((c) {
              if (c is! Map) return false;
              final cId = c['id']?.toString() ?? '';
              final isGroup = c['is_group'] == true;
              if (cId == 'homeassistant_bot') {
                return isHaBot && (roomId == 'homeassistant_bot' || roomId == 'home_assistant_local' || roomId == expectedHaRoomId);
              } else if (isGroup) {
                return cId == roomId;
              } else {
                final expectedRoomId = EncryptionHelper.deriveRoomId(bgMyContactId, cId);
                return expectedRoomId == roomId;
              }
            }, orElse: () => null);

            if (matched == null) {
              return;
            }

            final roomName = matched['name']?.toString() ?? (isHaBot ? 'Home Assistant' : sender);
            final contactId = matched['id']?.toString();
            if (contactId != null && contactId.isNotEmpty) {
              final activeIds = prefs.getStringList('active_chats') ?? [];
              if (!activeIds.contains(contactId)) {
                activeIds.add(contactId);
                await prefs.setStringList('active_chats', activeIds);
              }
            }

            final typeVal = e.record!.getStringValue('type');
            String content = 'Neue Nachricht';
            final rawText = e.record!.getStringValue('text');
            final roomKey = (await EncryptionHelper.getRoomKey(roomId)) ?? 
                            EncryptionHelper.deriveDeterministicRoomKey(roomId);
            String decryptedText = rawText;
            if (rawText.isNotEmpty) {
              try {
                decryptedText = EncryptionHelper.decryptText(rawText, roomKey, roomId: roomId);
              } catch (_) {
                decryptedText = rawText;
              }
            }

            if (isHaBot) {
              if (typeVal == 'image' || e.record!.getStringValue('file').isNotEmpty) {
                content = decryptedText.isNotEmpty ? '📷 $decryptedText' : '📷 Foto';
              } else {
                content = decryptedText.isNotEmpty ? decryptedText : 'Neue Nachricht';
              }
            } else if (typeVal == 'text' || typeVal == 'link') {
              content = decryptedText.isNotEmpty ? decryptedText : 'Neue Nachricht';
            } else if (typeVal == 'task') {
              final rawText = e.record!.getStringValue('text');
              final roomKey = (await EncryptionHelper.getRoomKey(roomId)) ?? 
                              EncryptionHelper.deriveDeterministicRoomKey(roomId);
              String taskTitle = 'Aufgabe / Termin';
              if (rawText.isNotEmpty) {
                try {
                  final decrypted = EncryptionHelper.decryptText(rawText, roomKey, roomId: roomId);
                  final taskMap = jsonDecode(decrypted);
                  taskTitle = taskMap['title'] ?? 'Aufgabe / Termin';
                  final fileField = e.record!.getStringValue('file');
                  String taskFileUrl = '';
                  if (fileField.isNotEmpty) {
                    taskFileUrl = pb.files.getUrl(e.record!, fileField).toString();
                  }
                  await saveIncomingTaskForCalendar(taskMap, e.record!.id, sender, fileUrl: taskFileUrl, roomKey: roomKey, roomId: roomId);
                } catch (_) {}
              }
              content = '📌 Aufgabe: $taskTitle';
            } else if (typeVal == 'group_invite') {
              final rawText = e.record!.getStringValue('text');
              final roomKey = (await EncryptionHelper.getRoomKey(roomId)) ?? 
                              EncryptionHelper.deriveDeterministicRoomKey(roomId);
              String groupName = 'Gruppe';
              if (rawText.isNotEmpty) {
                try {
                  final decrypted = EncryptionHelper.decryptText(rawText, roomKey, roomId: roomId);
                  final parsed = jsonDecode(decrypted);
                  if (parsed is Map<String, dynamic>) {
                    final groupId = parsed['id']?.toString() ?? '';
                    groupName = parsed['name']?.toString() ?? 'Gruppe';
                    final groupKey = parsed['group_key']?.toString() ?? '';
                    final homeServer = parsed['home_server']?.toString() ?? (prefs.getString('server_url') ?? 'https://pocket.nextbee.org');
                    final groupPhoto = parsed['group_photo']?.toString();

                    if (groupId.isNotEmpty && groupKey.isNotEmpty) {
                      await addContact(groupId, groupName, homeServer, isGroup: true, avatarBase64: groupPhoto);
                      await EncryptionHelper.saveRoomKey(groupId, groupKey);

                      final activeIds = prefs.getStringList('active_chats') ?? [];
                      if (!activeIds.contains(groupId)) {
                        activeIds.add(groupId);
                        await prefs.setStringList('active_chats', activeIds);
                      }
                    }
                  }
                } catch (_) {}
              }
              content = '👥 Du wurdest zur Gruppe "$groupName" hinzugefügt!';
            } else if (typeVal == 'avatar_update') {
              final rawText = e.record!.getStringValue('text');
              final roomKey = (await EncryptionHelper.getRoomKey(roomId)) ?? 
                              EncryptionHelper.deriveDeterministicRoomKey(roomId);
              String? newAvatar;
              final fileField = e.record!.getStringValue('file');
              if (fileField.isNotEmpty) {
                try {
                  final fileUrl = pb.files.getUrl(e.record!, fileField).toString();
                  final resp = await http.get(Uri.parse(fileUrl));
                  if (resp.statusCode == 200) {
                    final decryptedBytes = EncryptionHelper.decryptBytes(resp.bodyBytes, roomKey);
                    newAvatar = base64Encode(decryptedBytes);
                  }
                } catch (_) {}
              }

              if (rawText.isNotEmpty) {
                try {
                  final decrypted = EncryptionHelper.decryptText(rawText, roomKey, roomId: roomId);
                  final parsed = jsonDecode(decrypted);
                  if (parsed is Map<String, dynamic>) {
                    final contactId = parsed['contact_id']?.toString() ?? '';
                    newAvatar ??= parsed['avatar_base64']?.toString();

                    if (contactId.isNotEmpty && newAvatar != null && newAvatar.isNotEmpty) {
                      final contactsJson = prefs.getString('contacts_list') ?? '[]';
                      final List<dynamic> decoded = jsonDecode(contactsJson);
                      final existingIndex = decoded.indexWhere((c) => c is Map && c['id'] == contactId);
                      if (existingIndex >= 0) {
                        decoded[existingIndex]['avatar_base64'] = newAvatar;
                        await prefs.setString('contacts_list', jsonEncode(decoded));
                      }
                    }
                  }
                } catch (_) {}
              }
              content = '👤 Profilbild wurde aktualisiert.';
            } else if (typeVal == 'group_avatar_update') {
              final rawText = e.record!.getStringValue('text');
              final roomKey = (await EncryptionHelper.getRoomKey(roomId)) ?? 
                              EncryptionHelper.deriveDeterministicRoomKey(roomId);
              String? newAvatar;
              final fileField = e.record!.getStringValue('file');
              if (fileField.isNotEmpty) {
                try {
                  final fileUrl = pb.files.getUrl(e.record!, fileField).toString();
                  final resp = await http.get(Uri.parse(fileUrl));
                  if (resp.statusCode == 200) {
                    final decryptedBytes = EncryptionHelper.decryptBytes(resp.bodyBytes, roomKey);
                    newAvatar = base64Encode(decryptedBytes);
                  }
                } catch (_) {}
              }

              if (rawText.isNotEmpty) {
                try {
                  final decrypted = EncryptionHelper.decryptText(rawText, roomKey, roomId: roomId);
                  final parsed = jsonDecode(decrypted);
                  if (parsed is Map<String, dynamic>) {
                    final groupId = parsed['group_id']?.toString() ?? roomId;
                    newAvatar ??= parsed['group_photo']?.toString();

                    if (groupId.isNotEmpty && newAvatar != null && newAvatar.isNotEmpty) {
                      final contactsJson = prefs.getString('contacts_list') ?? '[]';
                      final List<dynamic> decoded = jsonDecode(contactsJson);
                      final existingIndex = decoded.indexWhere((c) => c is Map && c['id'] == groupId);
                      if (existingIndex >= 0) {
                        decoded[existingIndex]['avatar_base64'] = newAvatar;
                        await prefs.setString('contacts_list', jsonEncode(decoded));
                      }
                    }
                  }
                } catch (_) {}
              }
              content = '👥 Gruppenbild wurde aktualisiert.';
            } else if (typeVal == 'video') {
              content = '🎥 Video';
            } else if (typeVal == 'audio') {
              content = '🎤 Sprachnachricht';
            }

            debugPrint("DEBUG_NOTIF_BG: Versuche bgNotifications.show für Raum $roomId, Name: $roomName...");
            try {
              final AndroidNotificationDetails bgAndroidSpecifics =
                  AndroidNotificationDetails(
                'adlos_chat_notifications_v4',
                'Adlos Benachrichtigungen',
                channelDescription: 'Pop-up Benachrichtigungen für neue Chat-Nachrichten und Termine mit Ton und Vibration',
                importance: Importance.max,
                priority: Priority.high,
                icon: '@mipmap/launcher_icon',
                showWhen: true,
                playSound: true,
                enableVibration: true,
                vibrationPattern: Int64List.fromList([0, 250, 200, 250]),
                category: AndroidNotificationCategory.message,
                audioAttributesUsage: AudioAttributesUsage.notification,
                onlyAlertOnce: false,
              );
              final NotificationDetails bgPlatformChannelSpecifics =
                  NotificationDetails(android: bgAndroidSpecifics);

              final bgNotifId = roomId.hashCode & 0x7FFFFFFF;
              await bgNotifications.show(
                bgNotifId,
                roomName,
                content,
                bgPlatformChannelSpecifics,
                payload: jsonEncode({'roomId': roomId, 'roomName': roomName}),
              );
              debugPrint("DEBUG_NOTIF_BG: bgNotifications.show erfolgreich ausgeführt.");
            } catch (e, stack) {
              debugPrint("DEBUG_NOTIF_BG ERROR: Fehler beim Anzeigen der BG-Benachrichtigung: $e");
              debugPrint("DEBUG_NOTIF_BG STACK: $stack");
            }

          } catch (err) {
            debugPrint("Fehler im Hintergrund-Listener: $err");
          }
        }
      });
      bgSubscriptions[url] = unsub;
      debugPrint("DEBUG_NOTIF_BG: Abonniert auf $url im Hintergrund. ClientId: ${client.realtime.clientId}");
    } catch (e) {
      debugPrint("Fehler beim Abonnieren von $url im Hintergrund: $e");
    }
  }

  for (final url in bgUniqueServers) {
    setupBgListener(url);
  }

  // Listen for reload event to refresh connections and SharedPreferences
  service.on('reloadListeners').listen((event) async {
    await prefs.reload();
    final updatedServerUrl = prefs.getString('server_url') ?? 'https://pocket.nextbee.org';
    final Set<String> updatedServers = { updatedServerUrl };
    try {
      final contactsJson = prefs.getString('contacts_list') ?? '[]';
      final List<dynamic> decoded = jsonDecode(contactsJson);
      for (final c in decoded) {
        final sUrl = c['server_url']?.toString() ?? '';
        if (sUrl.isNotEmpty) {
          updatedServers.add(sUrl);
        }
      }
    } catch (_) {}

    // Unsubscribe from existing listeners
    for (final unsub in bgSubscriptions.values) {
      try { await unsub(); } catch (_) {}
    }
    bgSubscriptions.clear();

    // Setup new listeners
    for (final url in updatedServers) {
      setupBgListener(url);
    }
  });

  service.on('stopService').listen((event) async {
    for (final unsub in bgSubscriptions.values) {
      try { await unsub(); } catch (_) {}
    }
    bgSubscriptions.clear();
    service.stopSelf();
  });
}

// --- FULL SCREEN IMAGE SCREEN ---
class FullScreenImageScreen extends StatelessWidget {
  final String? imageUrl;
  final File? imageFile;
  final Uint8List? imageBytes;
  const FullScreenImageScreen({super.key, this.imageUrl, this.imageFile, this.imageBytes});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        actions: [
          IconButton(
            icon: const Icon(Icons.share, color: Colors.white),
            tooltip: 'Foto teilen',
            onPressed: () => _showSharePhotoModal(context, imageUrl: imageUrl, imageFile: imageFile, imageBytes: imageBytes),
          ),
        ],
      ),
      body: GestureDetector(
        onLongPress: () => _showSharePhotoModal(context, imageUrl: imageUrl, imageFile: imageFile, imageBytes: imageBytes),
        child: Center(
          child: InteractiveViewer(
          panEnabled: true,
          boundaryMargin: const EdgeInsets.all(20),
          minScale: 0.5,
          maxScale: 4.0,
          child: imageBytes != null
              ? Image.memory(imageBytes!)
              : imageFile != null
                  ? Image.file(imageFile!)
                  : (imageUrl != null && (imageUrl!.startsWith('/') || imageUrl!.startsWith('file://')))
                      ? Image.file(File(imageUrl!.startsWith('file://') ? imageUrl!.replaceFirst('file://', '') : imageUrl!))
                      : (imageUrl != null && (imageUrl!.startsWith('data:image/') || imageUrl!.startsWith('data:')))
                          ? Image.memory(base64Decode(imageUrl!.substring(imageUrl!.indexOf(',') + 1)))
                          : Image.network(
                              imageUrl ?? '',
                              loadingBuilder: (context, child, loadingProgress) {
                                if (loadingProgress == null) return child;
                                return Center(
                                  child: CircularProgressIndicator(
                                    value: loadingProgress.expectedTotalBytes != null
                                        ? loadingProgress.cumulativeBytesLoaded / loadingProgress.expectedTotalBytes!
                                        : null,
                                  ),
                                );
                              },
                              errorBuilder: (context, error, stackTrace) => const Center(
                                child: Icon(Icons.broken_image, size: 64, color: Colors.white30),
                              ),
                            ),
          ),
        ),
      ),
    );
  }
}

// --- MEDIA GALLERY SCREEN ---
class MediaGalleryScreen extends StatefulWidget {
  final String roomId;
  final String roomName;
  final String serverUrl;
  final String? roomKey;

  const MediaGalleryScreen({
    super.key,
    required this.roomId,
    required this.roomName,
    required this.serverUrl,
    required this.roomKey,
  });

  @override
  State<MediaGalleryScreen> createState() => _MediaGalleryScreenState();
}

class _MediaGalleryScreenState extends State<MediaGalleryScreen> {
  List<RecordModel> _mediaMessages = [];
  bool _isLoading = true;
  String? _error;

  PocketBase get _pb => PocketBaseManager.getClient(widget.serverUrl);

  @override
  void initState() {
    super.initState();
    _loadMedia();
  }

  void _loadMedia() async {
    try {
      final localMedia = await ChatDatabaseHelper.instance.getMediaForRoom(widget.roomId);
      if (mounted) {
        setState(() {
          _mediaMessages = localMedia.map((m) => m.toRecordModel()).toList();
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint("Fehler beim Laden der Galerie aus SQLite: $e");
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _playEncryptedVideo(String url) async {
    try {
      String cleanPath = url.startsWith('file://') ? url.replaceFirst('file://', '') : url;
      if (cleanPath.startsWith('/') && File(cleanPath).existsSync()) {
        final result = await OpenFilex.open(cleanPath);
        if (result.type != ResultType.done) {
          try {
            await launchUrl(
              Uri.file(cleanPath),
              mode: LaunchMode.externalApplication,
            );
          } catch (_) {}
        }
        return;
      }

      if (widget.roomKey == null) {
        try {
          await launchUrl(
            Uri.file(url),
            mode: LaunchMode.externalApplication,
          );
        } catch (e) {
          debugPrint("Fehler beim Abspielen des Videos: $e");
        }
        return;
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Video wird geladen und entschlüsselt...'), duration: Duration(seconds: 2)),
        );
      }

      final urlBytes = utf8.encode(url);
      final urlHash = sha256.convert(urlBytes).toString();
      final tempDir = await getTemporaryDirectory();
      final localFile = File('${tempDir.path}/decrypted_video_$urlHash.mp4');

      if (!await localFile.exists()) {
        final response = await http.get(Uri.parse(url));
        if (response.statusCode == 200) {
          final decrypted = EncryptionHelper.decryptBytes(response.bodyBytes, widget.roomKey!);
          await localFile.writeAsBytes(decrypted);
        } else {
          throw Exception('Download failed: ${response.statusCode}');
        }
      }

      final result = await OpenFilex.open(localFile.path);
      if (result.type != ResultType.done) {
        await launchUrl(
          Uri.file(localFile.path),
          mode: LaunchMode.externalApplication,
        );
      }
    } catch (e) {
      debugPrint("Fehler beim Entschlüsseln/Abspielen des Videos: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Fehler: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B131B),
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.roomName,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
            ),
            Text(
              'Geteilte Medien',
              style: TextStyle(fontSize: 12, color: const Color(0xFF00E5FF).withOpacity(0.8)),
            ),
          ],
        ),
        backgroundColor: const Color(0xFF12202C),
        elevation: 0,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Text(
                      'Fehler beim Laden: $_error',
                      style: const TextStyle(color: Colors.redAccent),
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : _mediaMessages.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.perm_media_outlined,
                            size: 64,
                            color: Colors.white24,
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'Keine geteilten Medien',
                            style: TextStyle(fontSize: 16, color: Colors.white54),
                          ),
                        ],
                      ),
                    )
                  : GridView.builder(
                      padding: const EdgeInsets.all(12),
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                        childAspectRatio: 1.0,
                      ),
                      itemCount: _mediaMessages.length,
                      itemBuilder: (context, index) {
                        final message = _mediaMessages[index];
                        final type = message.getStringValue('type');
                        final file = message.getStringValue('file');
                        
                        if (file.isEmpty) return const SizedBox.shrink();
                        
                        final fileUrl = _pb.files.getUrl(message, file).toString();

                        if (type == 'image') {
                          return ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              color: Colors.black26,
                              child: widget.roomKey != null
                                  ? EncryptedImage(
                                      fileUrl: fileUrl,
                                      roomKey: widget.roomKey!,
                                      fit: BoxFit.cover,
                                    )
                                  : GestureDetector(
                                      onTap: () {
                                        Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (context) => FullScreenImageScreen(
                                              imageUrl: fileUrl,
                                            ),
                                          ),
                                        );
                                      },
                                      onLongPress: () {
                                        _showSharePhotoModal(context, imageUrl: fileUrl, roomKey: widget.roomKey);
                                      },
                                      child: Image.network(
                                        fileUrl,
                                        fit: BoxFit.cover,
                                        errorBuilder: (context, error, stackTrace) => const Center(
                                          child: Icon(Icons.broken_image, color: Colors.white30),
                                        ),
                                      ),
                                    ),
                            ),
                          );
                        } else if (type == 'video') {
                          return ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: () => _playEncryptedVideo(fileUrl),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    Container(
                                      color: const Color(0xFF162736),
                                      child: const Icon(
                                        Icons.videocam,
                                        size: 40,
                                        color: Colors.white24,
                                      ),
                                    ),
                                    Center(
                                      child: Container(
                                        padding: const EdgeInsets.all(8),
                                        decoration: BoxDecoration(
                                          color: Colors.black45,
                                          shape: BoxShape.circle,
                                          border: Border.all(color: Colors.white70, width: 1.5),
                                        ),
                                        child: const Icon(
                                          Icons.play_arrow,
                                          size: 24,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      bottom: 6,
                                      right: 6,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: Colors.black87,
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        child: const Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(Icons.play_circle_fill, size: 10, color: Color(0xFF00E5FF)),
                                            SizedBox(width: 4),
                                            Text(
                                              'VIDEO',
                                              style: TextStyle(fontSize: 8, fontWeight: FontWeight.bold, color: Colors.white),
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
                        
                        return const SizedBox.shrink();
                      },
                    ),
    );
  }
}

// --- PHOTO SHARING & FORWARDING HELPER ---
void _showSharePhotoModal(BuildContext context, {String? imageUrl, File? imageFile, Uint8List? imageBytes, String? roomKey}) async {
  final contacts = await getContacts();
  if (contacts.isEmpty) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Keine Kontakte zum Teilen vorhanden.')),
      );
    }
    return;
  }

  final prefs = await SharedPreferences.getInstance();
  final myContactId = prefs.getString('contact_id') ?? '';
  final myUsername = prefs.getString('username') ?? '';
  final myServerUrl = prefs.getString('server_url') ?? 'https://pocket.nextbee.org';

  final Set<String> selectedContactIds = {};

  if (!context.mounted) return;

  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF12202C),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (modalContext) {
      return StatefulBuilder(
        builder: (context, setModalState) {
          return Padding(
            padding: const EdgeInsets.all(20.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Foto teilen mit...',
                      style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white70),
                      onPressed: () => Navigator.pop(modalContext),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height * 0.4,
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: contacts.length,
                    itemBuilder: (context, index) {
                      final contact = contacts[index];
                      final isSelected = selectedContactIds.contains(contact.id);
                      return CheckboxListTile(
                        activeColor: const Color(0xFF00E5FF),
                        checkColor: Colors.black,
                        title: Text(contact.name, style: const TextStyle(color: Colors.white)),
                        value: isSelected,
                        onChanged: (val) {
                          setModalState(() {
                            if (val == true) {
                              selectedContactIds.add(contact.id);
                            } else {
                              selectedContactIds.remove(contact.id);
                            }
                          });
                        },
                      );
                    },
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.send),
                    label: Text(
                      selectedContactIds.isEmpty
                          ? 'Wähle einen Kontakt'
                          : 'Teilen (${selectedContactIds.length})',
                    ),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      backgroundColor: const Color(0xFF00B4D8),
                    ),
                    onPressed: selectedContactIds.isEmpty
                        ? null
                        : () async {
                            Navigator.pop(modalContext);
                            _processSharePhoto(
                              context,
                              selectedContactIds: selectedContactIds,
                              contacts: contacts,
                              myContactId: myContactId,
                              myUsername: myUsername,
                              myServerUrl: myServerUrl,
                              imageUrl: imageUrl,
                              imageFile: imageFile,
                              roomKey: roomKey,
                            );
                          },
                  ),
                ),
              ],
            ),
          );
        },
      );
    },
  );
}

Future<void> _processSharePhoto(
  BuildContext context, {
  required Set<String> selectedContactIds,
  required List<Contact> contacts,
  required String myContactId,
  required String myUsername,
  required String myServerUrl,
  String? imageUrl,
  File? imageFile,
  String? roomKey,
}) async {
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Foto wird geteilt...')),
    );
  }

  try {
    Uint8List? rawBytes;
    if (imageFile != null && await imageFile.exists()) {
      rawBytes = await imageFile.readAsBytes();
    } else if (imageUrl != null && imageUrl.isNotEmpty) {
      final resp = await http.get(Uri.parse(imageUrl));
      if (resp.statusCode == 200) {
        if (roomKey != null && roomKey.isNotEmpty) {
          rawBytes = EncryptionHelper.decryptBytes(resp.bodyBytes, roomKey);
        } else {
          rawBytes = resp.bodyBytes;
        }
      }
    }

    if (rawBytes == null || rawBytes.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Fehler beim Laden des Fotos.')),
        );
      }
      return;
    }

    int successCount = 0;
    final tempDir = await getTemporaryDirectory();

    for (final contactId in selectedContactIds) {
      final contact = contacts.firstWhere((c) => c.id == contactId, orElse: () => Contact(id: '', name: '', serverUrl: ''));
      if (contact.id.isEmpty) continue;

      final targetRoomId = (contact.id == 'homeassistant_bot' || contact.isGroup) ? contact.id : EncryptionHelper.deriveRoomId(myContactId, contact.id);
      final targetRoomKey = await EncryptionHelper.getRoomKey(targetRoomId);

      File? tempFile;
      http.MultipartFile multipartFile;

      if (targetRoomKey != null) {
        final encryptedBytes = EncryptionHelper.encryptBytes(rawBytes, targetRoomKey);
        tempFile = File('${tempDir.path}/share_enc_${DateTime.now().millisecondsSinceEpoch}.jpg');
        await tempFile.writeAsBytes(encryptedBytes);
        multipartFile = await http.MultipartFile.fromPath('file', tempFile.path);
      } else {
        tempFile = File('${tempDir.path}/share_raw_${DateTime.now().millisecondsSinceEpoch}.jpg');
        await tempFile.writeAsBytes(rawBytes);
        multipartFile = await http.MultipartFile.fromPath('file', tempFile.path);
      }

      try {
        final targetServer = contact.serverUrl.isNotEmpty ? contact.serverUrl : myServerUrl;
        final targetPb = PocketBaseManager.getClient(targetServer);
        final newRecord = await targetPb.collection('messages').create(
          body: {
            'room': targetRoomId,
            'type': 'image',
            'sender': myUsername,
          },
          files: [multipartFile],
        );
        try {
          await targetPb.collection('messages').update(newRecord.id, body: {'updated': DateTime.now().toIso8601String()});
        } catch (_) {}
        successCount++;
      } catch (err) {
        debugPrint("Fehler beim Teilen an ${contact.name}: $err");
      } finally {
        if (tempFile != null) {
          try { await tempFile.delete(); } catch (_) {}
        }
      }
    }

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Foto erfolgreich an $successCount Kontakt(e) geteilt!')),
      );
    }
  } catch (e) {
    debugPrint("Fehler beim Teilen des Fotos: $e");
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Fehler beim Teilen: $e')),
      );
    }
  }
}

// --- ENCRYPTED IMAGE WIDGET ---
class EncryptedImage extends StatefulWidget {
  final String fileUrl;
  final String roomKey;
  final double? height;
  final BoxFit fit;
  final VoidCallback? onLongPress;

  const EncryptedImage({
    super.key,
    required this.fileUrl,
    required this.roomKey,
    this.height,
    this.fit = BoxFit.cover,
    this.onLongPress,
  });

  @override
  State<EncryptedImage> createState() => _EncryptedImageState();
}

class _EncryptedImageState extends State<EncryptedImage> {
  Uint8List? _decryptedBytes;
  File? _decryptedFile;
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadAndDecrypt();
  }

  @override
  void didUpdateWidget(EncryptedImage oldWidget) {
     super.didUpdateWidget(oldWidget);
     if (oldWidget.fileUrl != widget.fileUrl || oldWidget.roomKey != widget.roomKey) {
       _loadAndDecrypt();
     }
  }

  Future<void> _loadAndDecrypt() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      if (widget.fileUrl.isEmpty) {
        if (mounted) setState(() { _isLoading = false; });
        return;
      }

      // 1. Local file path check
      String cleanPath = widget.fileUrl.startsWith('file://') ? widget.fileUrl.replaceFirst('file://', '') : widget.fileUrl;
      if (cleanPath.startsWith('/') && !kIsWeb && File(cleanPath).existsSync()) {
        final localFile = File(cleanPath);
        final bytes = await localFile.readAsBytes();
        final isPlainImage = (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) || // JPEG
                             (bytes.length >= 4 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) || // PNG
                             (bytes.length >= 3 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) || // GIF
                             (bytes.length >= 4 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46); // WEBP
        Uint8List decryptedBytes;
        if (isPlainImage || widget.roomKey.isEmpty) {
          decryptedBytes = bytes;
        } else {
          try {
            decryptedBytes = EncryptionHelper.decryptBytes(bytes, widget.roomKey);
          } catch (_) {
            decryptedBytes = bytes;
          }
        }
        if (mounted) {
          setState(() {
            _decryptedFile = localFile;
            _decryptedBytes = decryptedBytes;
            _isLoading = false;
          });
        }
        return;
      }

      // If it's a foreign device file path that doesn't exist locally and isn't a HA endpoint
      if (cleanPath.startsWith('/') &&
          !cleanPath.startsWith('/api/') &&
          !cleanPath.startsWith('/local/') &&
          !cleanPath.startsWith('/media/') &&
          !cleanPath.startsWith('/auth/')) {
        if (mounted) {
          setState(() {
            _error = 'Datei auf diesem Gerät nicht lokal gefunden.';
            _isLoading = false;
          });
        }
        return;
      }

      // 2. Base64 data URI or raw base64 check
      if (widget.fileUrl.startsWith('data:image/') || widget.fileUrl.startsWith('data:')) {
        final commaIdx = widget.fileUrl.indexOf(',');
        final b64Str = commaIdx != -1 ? widget.fileUrl.substring(commaIdx + 1) : widget.fileUrl;
        final cleanB64 = b64Str.replaceAll(RegExp(r'\s+'), '');
        final decryptedBytes = base64Decode(cleanB64);
        if (mounted) {
          setState(() {
            _decryptedBytes = decryptedBytes;
            _isLoading = false;
          });
        }
        return;
      } else if (!widget.fileUrl.startsWith('http://') &&
                 !widget.fileUrl.startsWith('https://') &&
                 !widget.fileUrl.startsWith('/') &&
                 !widget.fileUrl.toLowerCase().startsWith('camera.') &&
                 widget.fileUrl.length > 50 &&
                 !widget.fileUrl.contains(' ')) {
        try {
          final cleanB64 = widget.fileUrl.replaceAll(RegExp(r'\s+'), '');
          final decryptedBytes = base64Decode(cleanB64);
          if (mounted) {
            setState(() {
              _decryptedBytes = decryptedBytes;
              _isLoading = false;
            });
          }
          return;
        } catch (_) {}
      }

      // 3. Resolve Home Assistant / relative URLs
      final prefs = await SharedPreferences.getInstance();
      final haUrl = (prefs.getString('ha_url') ?? '').trim();
      final haToken = (prefs.getString('ha_token') ?? '').trim();
      final cleanHaUrl = haUrl.endsWith('/') ? haUrl.substring(0, haUrl.length - 1) : haUrl;

      String effectiveUrl = widget.fileUrl;
      if (effectiveUrl.toLowerCase().startsWith('camera.')) {
        effectiveUrl = '$cleanHaUrl/api/camera_proxy/$effectiveUrl';
      } else if (effectiveUrl.startsWith('/')) {
        effectiveUrl = '$cleanHaUrl$effectiveUrl';
      } else if (!effectiveUrl.startsWith('http://') && !effectiveUrl.startsWith('https://')) {
        if (cleanHaUrl.isNotEmpty && (effectiveUrl.startsWith('api/') || effectiveUrl.startsWith('local/'))) {
          effectiveUrl = '$cleanHaUrl/$effectiveUrl';
        }
      }

      if (!kIsWeb) {
        final urlBytes = utf8.encode(effectiveUrl);
        final urlHash = sha256.convert(urlBytes).toString();
        final tempDir = await getTemporaryDirectory();
        final localFile = File('${tempDir.path}/decrypted_$urlHash.jpg');

        if (await localFile.exists()) {
          final bytes = await localFile.readAsBytes();
          if (mounted) {
            setState(() {
              _decryptedFile = localFile;
              _decryptedBytes = bytes;
              _isLoading = false;
            });
          }
          return;
        }
      }

      final headers = <String, String>{};
      if (haToken.isNotEmpty && (effectiveUrl.contains('/api/') || (cleanHaUrl.isNotEmpty && effectiveUrl.startsWith(cleanHaUrl)))) {
        headers['Authorization'] = 'Bearer $haToken';
      }

      var response = await http.get(Uri.parse(effectiveUrl), headers: headers);
      if (response.statusCode == 401 && haToken.isNotEmpty && !headers.containsKey('Authorization')) {
        headers['Authorization'] = 'Bearer $haToken';
        response = await http.get(Uri.parse(effectiveUrl), headers: headers);
      }

      if (response.statusCode != 200) {
        throw Exception('Download failed: ${response.statusCode}');
      }

      Uint8List decryptedBytes;
      final bytes = response.bodyBytes;
      final isPlainImage = (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) || // JPEG
                           (bytes.length >= 4 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) || // PNG
                           (bytes.length >= 3 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) || // GIF
                           (bytes.length >= 4 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46); // WEBP

      if (isPlainImage || widget.roomKey.isEmpty) {
        decryptedBytes = bytes;
      } else {
        try {
          decryptedBytes = EncryptionHelper.decryptBytes(bytes, widget.roomKey);
        } catch (decryptErr) {
          decryptedBytes = bytes;
        }
      }

      if (!kIsWeb) {
        try {
          final urlBytes = utf8.encode(effectiveUrl);
          final urlHash = sha256.convert(urlBytes).toString();
          final tempDir = await getTemporaryDirectory();
          final localFile = File('${tempDir.path}/decrypted_$urlHash.jpg');
          await localFile.writeAsBytes(decryptedBytes);
          _decryptedFile = localFile;
        } catch (_) {}
      }

      if (mounted) {
        setState(() {
          _decryptedBytes = decryptedBytes;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return SizedBox(
        height: widget.height ?? 200,
        width: 200,
        child: const Center(child: CircularProgressIndicator()),
      );
    }

    if (_error != null) {
      return Container(
        height: widget.height ?? 200,
        width: 200,
        color: Colors.black26,
        child: const Center(
          child: Icon(Icons.broken_image, color: Colors.white30, size: 40),
        ),
      );
    }

    if (_decryptedBytes != null || _decryptedFile != null) {
      return GestureDetector(
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => FullScreenImageScreen(
                imageFile: _decryptedFile,
                imageBytes: _decryptedBytes,
              ),
            ),
          );
        },
        onLongPress: widget.onLongPress ?? () {
          _showSharePhotoModal(context, imageFile: _decryptedFile, imageBytes: _decryptedBytes, imageUrl: widget.fileUrl, roomKey: widget.roomKey);
        },
        child: _decryptedBytes != null
            ? Image.memory(
                _decryptedBytes!,
                height: widget.height,
                fit: widget.fit,
                errorBuilder: (context, error, stackTrace) => Container(
                  height: widget.height ?? 140,
                  width: double.infinity,
                  color: Colors.black26,
                  child: const Center(
                    child: Icon(Icons.broken_image, color: Colors.white30, size: 36),
                  ),
                ),
              )
            : Image.file(
                _decryptedFile!,
                height: widget.height,
                fit: widget.fit,
                errorBuilder: (context, error, stackTrace) => Container(
                  height: widget.height ?? 140,
                  width: double.infinity,
                  color: Colors.black26,
                  child: const Center(
                    child: Icon(Icons.broken_image, color: Colors.white30, size: 36),
                  ),
                ),
              ),
      );
    }

    return const SizedBox.shrink();
  }
}

// --- MY QR DIALOG ---
class MyQRDialog extends StatefulWidget {
  final String myContactId;
  final String myUsername;
  final String serverUrl;

  const MyQRDialog({
    super.key,
    required this.myContactId,
    required this.myUsername,
    required this.serverUrl,
  });

  @override
  State<MyQRDialog> createState() => _MyQRDialogState();
}

class _MyQRDialogState extends State<MyQRDialog> {
  String? _inviteId;
  bool _isLoading = true;
  String? _error;
  PocketBase? _pbClient;
  UnsubscribeFunc? _unsubscribeInvite;

  @override
  void initState() {
    super.initState();
    _pbClient = PocketBaseManager.getClient(widget.serverUrl);
    _generateInvite();
  }

  Future<void> _generateInvite() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      if (_unsubscribeInvite != null) {
        try {
          await _unsubscribeInvite!();
        } catch (_) {}
        _unsubscribeInvite = null;
      }

      final random = Random.secure();
      const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
      final customId = List.generate(15, (index) => chars[random.nextInt(chars.length)]).join();

      final record = await _pbClient!.collection('invites').create(body: {
        'id': customId,
        'creator_id': widget.myContactId,
        'creator_name': widget.myUsername,
        'server_url': widget.serverUrl,
      });

      if (!mounted) {
        try {
          await _pbClient!.collection('invites').delete(record.id);
        } catch (_) {}
        return;
      }

      setState(() {
        _inviteId = record.id;
        _isLoading = false;
      });

      _unsubscribeInvite = await _pbClient!.collection('invites').subscribe(record.id, (e) async {
        if (e.action == 'delete') {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Kontakt erfolgreich verbunden!')),
          );
          _generateInvite();
        }
      });
    } catch (e) {
      debugPrint('Fehler beim Erstellen des QR-Codes: $e');
      if (e is ClientException) {
        debugPrint('PocketBase ClientException Response: ${e.response}');
      }
      if (mounted) {
        setState(() {
          _error = 'Fehler beim Erstellen des QR-Codes: $e';
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _cleanupInvite() async {
    if (_unsubscribeInvite != null) {
      try {
        await _unsubscribeInvite!();
      } catch (_) {}
      _unsubscribeInvite = null;
    }
    if (_inviteId != null && _pbClient != null) {
      final idToDelete = _inviteId!;
      _inviteId = null;
      try {
        await _pbClient!.collection('invites').delete(idToDelete);
      } catch (e) {
        debugPrint('Fehler beim Löschen des unbenutzten Tickets: $e');
      }
    }
  }

  @override
  void dispose() {
    _cleanupInvite();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget content;

    if (_isLoading) {
      content = const SizedBox(
        height: 200,
        child: Center(
          child: CircularProgressIndicator(),
        ),
      );
    } else if (_error != null) {
      content = SizedBox(
        height: 200,
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: Text(_error!, style: const TextStyle(color: Colors.red), textAlign: TextAlign.center),
              ),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: _generateInvite,
                child: const Text('Erneut versuchen'),
              ),
            ],
          ),
        ),
      );
    } else {
      final payload = jsonEncode({
        'action': 'adlos_invite',
        'invite_id': _inviteId,
        'home_server': widget.serverUrl,
      });

      content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Lass diesen Code von einem Kontakt scannen, um euch anonym und sicher zu verbinden:',
            style: TextStyle(fontSize: 14, color: Colors.white70),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          Container(
            color: Colors.white,
            padding: const EdgeInsets.all(12),
            child: QrImageView(
              data: payload,
              version: QrVersions.auto,
              size: 200.0,
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Einweg-Code (wird nach Scan entwertet):',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          SelectableText(
            _inviteId ?? '',
            style: const TextStyle(fontFamily: 'monospace', fontSize: 16, color: Colors.yellowAccent),
            textAlign: TextAlign.center,
          ),
        ],
      );
    }

    return AlertDialog(
      title: const Text('Mein Kontakt-QR-Code'),
      content: SizedBox(
        width: 320,
        child: content,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Schließen'),
        ),
      ],
    );
  }
}

// --- COLOR HELPER ---
Color getDistinctPersonColor(String name) {
  if (name.isEmpty) return Colors.blueAccent;
  final palette = [
    const Color(0xFFE57373), // Soft Red
    const Color(0xFF81C784), // Soft Green
    const Color(0xFF64B5F6), // Soft Blue
    const Color(0xFFFFB74D), // Soft Orange
    const Color(0xFFBA68C8), // Soft Purple
    const Color(0xFF4DD0E1), // Soft Cyan
    const Color(0xFFFFD54F), // Soft Amber
    const Color(0xFFF06292), // Soft Pink
    const Color(0xFFAED581), // Light Green
    const Color(0xFF4DB6AC), // Teal
  ];
  int hash = 0;
  for (int i = 0; i < name.length; i++) {
    hash = name.codeUnitAt(i) + ((hash << 5) - hash);
  }
  return palette[hash.abs() % palette.length];
}

// --- TASK ASSIGNMENT DIALOG ---
class TaskAssignmentDialog extends StatefulWidget {
  final String roomId;
  final String roomName;
  final String serverUrl;
  final String? roomKey;
  final PocketBase pb;
  final Contact? currentContact;

  const TaskAssignmentDialog({
    super.key,
    required this.roomId,
    required this.roomName,
    required this.serverUrl,
    required this.roomKey,
    required this.pb,
    this.currentContact,
  });

  @override
  State<TaskAssignmentDialog> createState() => _TaskAssignmentDialogState();
}

class _TaskAssignmentDialogState extends State<TaskAssignmentDialog> {
  final _titleController = TextEditingController();
  DateTime? _selectedDate = DateTime.now();
  TimeOfDay? _selectedTime = const TimeOfDay(hour: 12, minute: 0);
  TimeOfDay? _manualEndTime = const TimeOfDay(hour: 13, minute: 0);
  String _selectedDurationMode = '1h'; // '30min', '1h', 'allDay', 'manual'
  String _selectedRecurrence = 'none'; // 'none', 'daily', 'weekly', 'biweekly', 'monthly', 'yearly'
  bool _hasRecurrenceEndDate = false;
  DateTime? _recurrenceEndDate;
  List<Contact> _availableContacts = [];
  final Set<String> _selectedContactIds = {};
  Uint8List? _selectedPhotoBytes;
  bool _isSending = false;

  @override
  void initState() {
    super.initState();
    _loadContacts();
  }

  void _loadContacts() async {
    final contacts = await getContacts();
    if (mounted) {
      setState(() {
        _availableContacts = contacts;
        if (widget.currentContact != null) {
          if (!_availableContacts.any((c) => c.id == widget.currentContact!.id)) {
            _availableContacts.insert(0, widget.currentContact!);
          }
          _selectedContactIds.add(widget.currentContact!.id);
        } else if (_availableContacts.isNotEmpty) {
          _selectedContactIds.add(_availableContacts.first.id);
        }
      });
    }
  }

  TimeOfDay _calculateEndTime(TimeOfDay start, int addMinutes) {
    final startTotal = start.hour * 60 + start.minute;
    final endTotal = (startTotal + addMinutes) % (24 * 60);
    return TimeOfDay(hour: endTotal ~/ 60, minute: endTotal % 60);
  }

  int _calculateManualDurationMinutes(TimeOfDay start, TimeOfDay end) {
    int startTotal = start.hour * 60 + start.minute;
    int endTotal = end.hour * 60 + end.minute;
    if (endTotal < startTotal) {
      endTotal += 24 * 60;
    }
    return endTotal - startTotal;
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      if (!kIsWeb && Platform.isAndroid && source == ImageSource.camera) {
        var status = await Permission.camera.request();
        if (status.isDenied || status.isPermanentlyDenied) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Kamerarecht wurde abgelehnt. Bitte in den Einstellungen erlauben.')),
            );
          }
          return;
        }
      }

      final picker = ImagePicker();
      final XFile? file = await picker.pickImage(
        source: source,
        imageQuality: 70,
        maxWidth: 1920,
        maxHeight: 1920,
      );
      if (file != null) {
        final bytes = await file.readAsBytes();
        if (mounted) {
          setState(() {
            _selectedPhotoBytes = bytes;
          });
        }
      }
    } catch (e) {
      debugPrint("Fehler beim Auswählen des Fotos: $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Foto konnte nicht geladen werden: $e')),
        );
      }
    }
  }

  void _submitTask() async {
    final title = _titleController.text.trim();

    if (title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Bitte gib einen Namen für die Aufgabe / den Termin ein'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    setState(() => _isSending = true);

    try {
      final selectedDate = _selectedDate ?? DateTime.now();
      final selectedTime = _selectedTime ?? const TimeOfDay(hour: 12, minute: 0);

      final selectedContacts = _availableContacts.where((c) => _selectedContactIds.contains(c.id)).toList();
      List<String> assignedNames = selectedContacts.map((c) => c.name).toList();
      if (assignedNames.isEmpty) {
        assignedNames = [widget.roomName.isNotEmpty ? widget.roomName : 'Alle'];
      }

      final dateStr = '${selectedDate.year}-${selectedDate.month.toString().padLeft(2, '0')}-${selectedDate.day.toString().padLeft(2, '0')}';
      
      final bool isAllDay = _selectedDurationMode == 'allDay';
      String timeStr;
      String endTimeStr;
      int durationMinutes;

      if (isAllDay) {
        timeStr = '00:00';
        endTimeStr = '23:59';
        durationMinutes = 1440;
      } else if (_selectedDurationMode == '30min') {
        timeStr = '${selectedTime.hour.toString().padLeft(2, '0')}:${selectedTime.minute.toString().padLeft(2, '0')}';
        final end = _calculateEndTime(selectedTime, 30);
        endTimeStr = '${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}';
        durationMinutes = 30;
      } else if (_selectedDurationMode == '1h') {
        timeStr = '${selectedTime.hour.toString().padLeft(2, '0')}:${selectedTime.minute.toString().padLeft(2, '0')}';
        final end = _calculateEndTime(selectedTime, 60);
        endTimeStr = '${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}';
        durationMinutes = 60;
      } else {
        // manual
        timeStr = '${selectedTime.hour.toString().padLeft(2, '0')}:${selectedTime.minute.toString().padLeft(2, '0')}';
        final end = _manualEndTime ?? _calculateEndTime(selectedTime, 60);
        endTimeStr = '${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}';
        durationMinutes = _calculateManualDurationMinutes(selectedTime, end);
      }

      String? recurrenceEndDateStr;
      if (_selectedRecurrence != 'none' && _hasRecurrenceEndDate && _recurrenceEndDate != null) {
        recurrenceEndDateStr = '${_recurrenceEndDate!.year}-${_recurrenceEndDate!.month.toString().padLeft(2, '0')}-${_recurrenceEndDate!.day.toString().padLeft(2, '0')}';
      }

      final Map<String, dynamic> taskPayload = {
        'type': 'task',
        'title': title,
        'date': dateStr,
        'time': timeStr,
        'endTime': endTimeStr,
        'durationMode': _selectedDurationMode,
        'durationMinutes': durationMinutes,
        'isAllDay': isAllDay,
        'recurrence': _selectedRecurrence,
        if (recurrenceEndDateStr != null) 'recurrenceEndDate': recurrenceEndDateStr,
        'assignedTo': assignedNames,
        'assignedToIds': _selectedContactIds.toList(),
        'hasPhoto': _selectedPhotoBytes != null,
      };

      final effectiveKey = widget.roomKey ?? (await EncryptionHelper.getRoomKey(widget.roomId));
      final jsonString = jsonEncode(taskPayload);
      String textToSend = jsonString;
      if (effectiveKey.isNotEmpty) {
        textToSend = EncryptionHelper.encryptText(jsonString, effectiveKey);
      }

      http.MultipartFile? multipartFile;

      if (_selectedPhotoBytes != null) {
        try {
          final timestamp = DateTime.now().millisecondsSinceEpoch;
          Uint8List bytes = _selectedPhotoBytes!;

          if (bytes.length > 4 * 1024 * 1024) {
            try {
              final decoded = img.decodeImage(bytes);
              if (decoded != null) {
                img.Image resized = decoded;
                if (decoded.width > 2048 || decoded.height > 2048) {
                  resized = img.copyResize(decoded, width: decoded.width > decoded.height ? 2048 : null, height: decoded.height >= decoded.width ? 2048 : null);
                }
                bytes = Uint8List.fromList(img.encodeJpg(resized, quality: 80));
              }
            } catch (e) {
              debugPrint("Fehler beim Komprimieren des Fotos: $e");
            }
          }

          final encryptedBytes = effectiveKey.isNotEmpty
              ? EncryptionHelper.encryptBytes(bytes, effectiveKey)
              : bytes;

          multipartFile = http.MultipartFile.fromBytes(
            'file',
            encryptedBytes,
            filename: 'task_photo_$timestamp.jpg',
            contentType: MediaType('image', 'jpeg'),
          );
        } catch (e) {
          debugPrint("Fehler bei Foto-Verarbeitung: $e");
        }
      }

      final prefs = await SharedPreferences.getInstance();
      final senderName = getSavedUsername(prefs);
      final effectiveSender = senderName.isNotEmpty ? senderName : (myUsername.isNotEmpty ? myUsername : 'Du');

      final newRecord = await widget.pb.collection('messages').create(
        body: {
          'room': widget.roomId,
          'type': 'task',
          'text': textToSend,
          'sender': effectiveSender,
        },
        files: multipartFile != null ? [multipartFile] : [],
      );

      String localSavedFilePath = '';
      if (_selectedPhotoBytes != null) {
        try {
          final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
          final localFile = File('$mediaDir/${newRecord.id}_task_photo.jpg');
          await localFile.writeAsBytes(_selectedPhotoBytes!);
          localSavedFilePath = localFile.path;
        } catch (err) {
          debugPrint("Fehler beim lokalen Speichern des Task-Fotos in Chad: $err");
        }
      }

      // Save to SQLite for local chat history
      final localMsg = LocalChatMessage(
        id: newRecord.id,
        roomId: widget.roomId,
        sender: effectiveSender,
        type: 'task',
        text: jsonString,
        fileLocalPath: localSavedFilePath,
        created: newRecord.created.isNotEmpty ? newRecord.created : DateTime.now().toUtc().toIso8601String(),
        updated: newRecord.updated.isNotEmpty ? newRecord.updated : DateTime.now().toUtc().toIso8601String(),
        isMe: 1,
        isRead: 1,
      );
      await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);

      // Save locally to scheduled_tasks as well
      final uploadedFileField = newRecord.getStringValue('file');
      String taskFileUrl = localSavedFilePath;
      if (taskFileUrl.isEmpty && uploadedFileField.isNotEmpty) {
        taskFileUrl = widget.pb.files.getUrl(newRecord, uploadedFileField).toString();
      }
      final localPhotoBase64 = _selectedPhotoBytes != null ? base64Encode(_selectedPhotoBytes!) : null;
      await saveIncomingTaskForCalendar(
        taskPayload,
        newRecord.id,
        effectiveSender,
        fileUrl: taskFileUrl,
        roomKey: effectiveKey,
        roomId: widget.roomId,
        photoBase64: localPhotoBase64,
      );

      globalMessageStream.add(newRecord);
      try {
        await widget.pb.collection('messages').update(newRecord.id, body: {'updated': DateTime.now().toIso8601String()});
      } catch (_) {}

      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Aufgabe / Termin erfolgreich zugewiesen!')),
        );
      }
    } catch (e) {
      debugPrint("Fehler beim Erstellen der Aufgabe: $e");
      if (mounted) {
        setState(() => _isSending = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Fehler beim Zuweisen der Aufgabe: $e')),
        );
      }
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dateDisplay = _selectedDate == null
        ? 'Datum auswählen *'
        : '${_selectedDate!.day.toString().padLeft(2, '0')}.${_selectedDate!.month.toString().padLeft(2, '0')}.${_selectedDate!.year}';
    
    final startTime = _selectedTime ?? const TimeOfDay(hour: 12, minute: 0);
    final startTimeDisplay = '${startTime.hour.toString().padLeft(2, '0')}:${startTime.minute.toString().padLeft(2, '0')} Uhr';

    final screenWidth = MediaQuery.of(context).size.width;
    final dialogWidth = screenWidth > 450 ? 420.0 : (screenWidth * 0.90);

    return AlertDialog(
      backgroundColor: const Color(0xFF12202C),
      title: const Row(
        children: [
          Icon(Icons.event_available, color: Color(0xFF00E5FF)),
          SizedBox(width: 8),
          Text('Aufgabe / Termin zuweisen', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        ],
      ),
      content: SizedBox(
        width: dialogWidth,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Person(en) zuweisen *',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.grey),
              ),
              const SizedBox(height: 6),
              if (_availableContacts.isEmpty)
                const Text('Keine Kontakte vorhanden', style: TextStyle(color: Colors.grey, fontSize: 13))
              else
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: _availableContacts.map((contact) {
                    final isSelected = _selectedContactIds.contains(contact.id);
                    final color = getDistinctPersonColor(contact.name);
                    return FilterChip(
                      label: Text(contact.name),
                      selected: isSelected,
                      selectedColor: color.withValues(alpha: 0.3),
                      checkmarkColor: color,
                      labelStyle: TextStyle(
                        color: isSelected ? color : Colors.white70,
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                      ),
                      onSelected: (selected) {
                        setState(() {
                          if (selected) {
                            _selectedContactIds.add(contact.id);
                          } else {
                            _selectedContactIds.remove(contact.id);
                          }
                        });
                      },
                    );
                  }).toList(),
                ),
              const SizedBox(height: 16),
              TextField(
                controller: _titleController,
                decoration: const InputDecoration(
                  labelText: 'Name der Aufgabe / des Termins *',
                  hintText: 'z.B. Einkaufen, Zahnarzt...',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              
              // --- DATUM ---
              const Text(
                'Datum *',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.grey),
              ),
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.calendar_today, size: 18),
                  label: Text(dateDisplay, style: const TextStyle(fontSize: 13)),
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: _selectedDate ?? DateTime.now(),
                      firstDate: DateTime.now().subtract(const Duration(days: 365)),
                      lastDate: DateTime.now().add(const Duration(days: 3650)),
                    );
                    if (picked != null) {
                      setState(() => _selectedDate = picked);
                    }
                  },
                ),
              ),
              const SizedBox(height: 16),

              // --- DAUER DES TERMINS ---
              const Text(
                'Dauer des Termins *',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.grey),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    label: const Text('30 Min.'),
                    selected: _selectedDurationMode == '30min',
                    onSelected: (selected) {
                      if (selected) setState(() => _selectedDurationMode = '30min');
                    },
                  ),
                  ChoiceChip(
                    label: const Text('1 Std.'),
                    selected: _selectedDurationMode == '1h',
                    onSelected: (selected) {
                      if (selected) setState(() => _selectedDurationMode = '1h');
                    },
                  ),
                  ChoiceChip(
                    label: const Text('Ganztägig'),
                    selected: _selectedDurationMode == 'allDay',
                    onSelected: (selected) {
                      if (selected) setState(() => _selectedDurationMode = 'allDay');
                    },
                  ),
                  ChoiceChip(
                    label: const Text('Manuell'),
                    selected: _selectedDurationMode == 'manual',
                    onSelected: (selected) {
                      if (selected) setState(() => _selectedDurationMode = 'manual');
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // Zeit-Auswahl basierend auf Dauer-Modus
              if (_selectedDurationMode == 'allDay') ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF00B4D8).withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF00B4D8).withValues(alpha: 0.3)),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.wb_sunny_outlined, size: 18, color: Color(0xFF00E5FF)),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Ganztägiger Termin (keine Uhrzeit erforderlich)',
                          style: TextStyle(fontSize: 12, color: Colors.white70),
                        ),
                      ),
                    ],
                  ),
                ),
              ] else if (_selectedDurationMode == 'manual') ...[
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.access_time, size: 16),
                        label: Text('Von: $startTimeDisplay', style: const TextStyle(fontSize: 12)),
                        onPressed: () async {
                          final picked = await showTimePicker(
                            context: context,
                            initialTime: _selectedTime ?? TimeOfDay.now(),
                          );
                          if (picked != null) {
                            setState(() => _selectedTime = picked);
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.access_time_filled, size: 16),
                        label: Text(
                          'Bis: ${_manualEndTime != null ? '${_manualEndTime!.hour.toString().padLeft(2, '0')}:${_manualEndTime!.minute.toString().padLeft(2, '0')} Uhr' : 'Endzeit'}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        onPressed: () async {
                          final picked = await showTimePicker(
                            context: context,
                            initialTime: _manualEndTime ?? _calculateEndTime(startTime, 60),
                          );
                          if (picked != null) {
                            setState(() => _manualEndTime = picked);
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ] else ...[
                // 30min or 1h
                OutlinedButton.icon(
                  icon: const Icon(Icons.access_time, size: 18),
                  label: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Start: $startTimeDisplay', style: const TextStyle(fontSize: 12)),
                      Text(
                        'Ende: ${_selectedDurationMode == '30min' ? _calculateEndTime(startTime, 30).hour.toString().padLeft(2, '0') + ':' + _calculateEndTime(startTime, 30).minute.toString().padLeft(2, '0') : _calculateEndTime(startTime, 60).hour.toString().padLeft(2, '0') + ':' + _calculateEndTime(startTime, 60).minute.toString().padLeft(2, '0')} Uhr',
                        style: const TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                    ],
                  ),
                  onPressed: () async {
                    final picked = await showTimePicker(
                      context: context,
                      initialTime: _selectedTime ?? TimeOfDay.now(),
                    );
                    if (picked != null) {
                      setState(() => _selectedTime = picked);
                    }
                  },
                ),
              ],
              const SizedBox(height: 16),

              // --- SERIENTERMIN / WIEDERHOLUNG ---
              const Text(
                'Wiederholung (Serientermin)',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.grey),
              ),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                value: _selectedRecurrence,
                dropdownColor: const Color(0xFF162736),
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.repeat, size: 18, color: Color(0xFF00E5FF)),
                  contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                items: const [
                  DropdownMenuItem(value: 'none', child: Text('Einmalig (Keine Wiederholung)', style: TextStyle(fontSize: 13))),
                  DropdownMenuItem(value: 'daily', child: Text('Täglich', style: TextStyle(fontSize: 13))),
                  DropdownMenuItem(value: 'weekly', child: Text('Wöchentlich', style: TextStyle(fontSize: 13))),
                  DropdownMenuItem(value: 'biweekly', child: Text('Alle 2 Wochen', style: TextStyle(fontSize: 13))),
                  DropdownMenuItem(value: 'monthly', child: Text('Monatlich', style: TextStyle(fontSize: 13))),
                  DropdownMenuItem(value: 'yearly', child: Text('Jährlich', style: TextStyle(fontSize: 13))),
                ],
                onChanged: (val) {
                  if (val != null) {
                    setState(() => _selectedRecurrence = val);
                  }
                },
              ),

              if (_selectedRecurrence != 'none') ...[
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Enddatum für Wiederholung festlegen', style: TextStyle(fontSize: 12, color: Colors.white70)),
                  value: _hasRecurrenceEndDate,
                  activeColor: const Color(0xFF00E5FF),
                  controlAffinity: ListTileControlAffinity.leading,
                  onChanged: (val) {
                    setState(() {
                      _hasRecurrenceEndDate = val ?? false;
                      if (_hasRecurrenceEndDate && _recurrenceEndDate == null) {
                        _recurrenceEndDate = DateTime.now().add(const Duration(days: 90));
                      }
                    });
                  },
                ),
                if (_hasRecurrenceEndDate) ...[
                  OutlinedButton.icon(
                    icon: const Icon(Icons.event_busy, size: 16),
                    label: Text(
                      _recurrenceEndDate == null
                          ? 'Enddatum auswählen'
                          : 'Wiederholen bis: ${_recurrenceEndDate!.day.toString().padLeft(2, '0')}.${_recurrenceEndDate!.month.toString().padLeft(2, '0')}.${_recurrenceEndDate!.year}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _recurrenceEndDate ?? DateTime.now().add(const Duration(days: 90)),
                        firstDate: _selectedDate ?? DateTime.now(),
                        lastDate: DateTime.now().add(const Duration(days: 3650)),
                      );
                      if (picked != null) {
                        setState(() => _recurrenceEndDate = picked);
                      }
                    },
                  ),
                ],
              ],
              const SizedBox(height: 16),

              const Text(
                'Foto hinzufügen (optional)',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.grey),
              ),
              const SizedBox(height: 6),
              if (_selectedPhotoBytes != null)
                Stack(
                  alignment: Alignment.topRight,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.memory(
                        _selectedPhotoBytes!,
                        height: 120,
                        width: double.infinity,
                        fit: BoxFit.cover,
                      ),
                    ),
                    IconButton(
                      icon: const CircleAvatar(
                        backgroundColor: Colors.black54,
                        child: Icon(Icons.close, color: Colors.white, size: 18),
                      ),
                      onPressed: () => setState(() {
                        _selectedPhotoBytes = null;
                      }),
                    ),
                  ],
                )
              else
                Row(
                  children: [
                    ElevatedButton.icon(
                      icon: const Icon(Icons.photo_library, size: 18),
                      label: const Text('Galerie'),
                      onPressed: () => _pickPhoto(ImageSource.gallery),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.camera_alt, size: 18),
                      label: const Text('Kamera'),
                      onPressed: () => _pickPhoto(ImageSource.camera),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSending ? null : () => Navigator.pop(context),
          child: const Text('Abbrechen'),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF00B4D8),
          ),
          icon: _isSending
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.send),
          label: const Text('Zuweisen'),
          onPressed: _isSending ? null : _submitTask,
        ),
      ],
    );
  }
}

// --- TASK CARD WIDGET ---
class TaskCardWidget extends StatelessWidget {
  final String textPayload;
  final String fileUrl;
  final String? roomKey;
  final String? roomId;

  const TaskCardWidget({
    super.key,
    required this.textPayload,
    required this.fileUrl,
    required this.roomKey,
    this.roomId,
  });

  String _getRecurrenceLabel(String rec) {
    switch (rec) {
      case 'daily':
        return 'Täglich';
      case 'weekly':
        return 'Wöchentlich';
      case 'biweekly':
        return 'Alle 2 Wochen';
      case 'monthly':
        return 'Monatlich';
      case 'yearly':
        return 'Jährlich';
      default:
        return rec;
    }
  }

  @override
  Widget build(BuildContext context) {
    Map<String, dynamic> taskData = {};
    try {
      taskData = jsonDecode(textPayload);
    } catch (_) {
      taskData = {'title': textPayload, 'date': '', 'time': '', 'assignedTo': []};
    }

    final title = taskData['title'] ?? 'Aufgabe / Termin';
    final date = taskData['date'] ?? '';
    final time = taskData['time'] ?? '';
    final endTime = taskData['endTime']?.toString() ?? '';
    final durationMode = taskData['durationMode']?.toString() ?? '';
    final durationMinutes = taskData['durationMinutes'] is int
        ? taskData['durationMinutes'] as int
        : int.tryParse(taskData['durationMinutes']?.toString() ?? '');
    final bool isAllDay = taskData['isAllDay'] == true || durationMode == 'allDay';
    final recurrence = taskData['recurrence']?.toString() ?? 'none';
    final recurrenceEndDate = taskData['recurrenceEndDate']?.toString() ?? '';
    final List assignedTo = taskData['assignedTo'] is List ? taskData['assignedTo'] : [];
    final taskRoomKey = (taskData['room_key']?.toString().isNotEmpty == true ? taskData['room_key']?.toString() : null) ??
        (taskData['roomKey']?.toString().isNotEmpty == true ? taskData['roomKey']?.toString() : null);
    final effectiveRoomKey = taskRoomKey ??
        ((roomKey != null && roomKey!.isNotEmpty)
            ? roomKey!
            : (roomId != null ? EncryptionHelper.deriveDeterministicRoomKey(roomId!) : ''));

    final pBase64 = taskData['photoBase64']?.toString() ?? taskData['photo_base64']?.toString() ?? taskData['image']?.toString() ?? taskData['photo']?.toString();
    final taskFileUrl = taskData['fileUrl']?.toString() ?? taskData['file_url']?.toString() ?? '';
    String effectivePhotoUrl = fileUrl.isNotEmpty ? fileUrl : taskFileUrl;
    if (effectivePhotoUrl.isEmpty && pBase64 != null && pBase64.isNotEmpty) {
      effectivePhotoUrl = pBase64.startsWith('data:') ? pBase64 : 'data:image/jpeg;base64,$pBase64';
    } else if (effectivePhotoUrl.isNotEmpty && effectivePhotoUrl.startsWith('/') && !kIsWeb && !File(effectivePhotoUrl).existsSync()) {
      if (pBase64 != null && pBase64.isNotEmpty) {
        effectivePhotoUrl = pBase64.startsWith('data:') ? pBase64 : 'data:image/jpeg;base64,$pBase64';
      } else if (taskFileUrl.isNotEmpty && (!taskFileUrl.startsWith('/') || File(taskFileUrl).existsSync())) {
        effectivePhotoUrl = taskFileUrl;
      } else {
        effectivePhotoUrl = '';
      }
    }

    String dateFormatted = date;
    if (date.isNotEmpty) {
      final parts = date.split('-');
      if (parts.length == 3) {
        dateFormatted = '${parts[2]}.${parts[1]}.${parts[0]}';
      }
    }

    String recEndDateFormatted = recurrenceEndDate;
    if (recurrenceEndDate.isNotEmpty) {
      final rParts = recurrenceEndDate.split('-');
      if (rParts.length == 3) {
        recEndDateFormatted = '${rParts[2]}.${rParts[1]}.${rParts[0]}';
      }
    }

    String timeAndDurationDisplay = '';
    if (isAllDay) {
      timeAndDurationDisplay = 'Ganztägig';
    } else if (time.isNotEmpty) {
      if (endTime.isNotEmpty) {
        String durLabel = '';
        if (durationMinutes != null && durationMinutes > 0) {
          if (durationMinutes % 60 == 0) {
            durLabel = ' (${durationMinutes ~/ 60} Std.)';
          } else if (durationMinutes < 60) {
            durLabel = ' ($durationMinutes Min.)';
          } else {
            durLabel = ' (${durationMinutes ~/ 60} Std. ${durationMinutes % 60} Min.)';
          }
        }
        timeAndDurationDisplay = '$time - $endTime Uhr$durLabel';
      } else {
        timeAndDurationDisplay = '$time Uhr';
      }
    }

    return Container(
      width: 260,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF12202C),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF00B4D8).withValues(alpha: 0.35), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: const Color(0xFF00B4D8).withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.event_available, color: Color(0xFF00E5FF), size: 20),
              ),
              const SizedBox(width: 8),
              const Text(
                'AUFGABE / TERMIN',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF00E5FF), letterSpacing: 1),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
          ),
          const SizedBox(height: 8),
          if (dateFormatted.isNotEmpty || timeAndDurationDisplay.isNotEmpty)
            Row(
              children: [
                Icon(isAllDay ? Icons.wb_sunny_outlined : Icons.calendar_today, size: 14, color: const Color(0xFF38BDF8)),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '$dateFormatted ${timeAndDurationDisplay.isNotEmpty ? '• $timeAndDurationDisplay' : ''}',
                    style: const TextStyle(fontSize: 13, color: Colors.white70),
                  ),
                ),
              ],
            ),
          if (recurrence != 'none' && recurrence.isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.5)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.repeat, size: 13, color: Color(0xFF34D399)),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      'Serientermin: ${_getRecurrenceLabel(recurrence)}${recEndDateFormatted.isNotEmpty ? ' (bis $recEndDateFormatted)' : ''}',
                      style: const TextStyle(fontSize: 11, color: Color(0xFF34D399), fontWeight: FontWeight.bold),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (assignedTo.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: assignedTo.map<Widget>((name) {
                final nameStr = name.toString();
                final personColor = getDistinctPersonColor(nameStr);
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: personColor.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: personColor.withValues(alpha: 0.6)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.person, size: 12, color: personColor),
                      const SizedBox(width: 4),
                      Text(nameStr, style: TextStyle(fontSize: 11, color: personColor, fontWeight: FontWeight.bold)),
                    ],
                  ),
                );
              }).toList(),
            ),
          ],
          if (effectivePhotoUrl.isNotEmpty) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: EncryptedImage(
                fileUrl: effectivePhotoUrl,
                roomKey: effectiveRoomKey,
                height: 140,
              ),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF00E5FF),
                side: const BorderSide(color: Color(0xFF00E5FF)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                padding: const EdgeInsets.symmetric(vertical: 8),
              ),
              icon: const Icon(Icons.calendar_month, size: 16),
              label: const Text('In AdlosCal öffnen', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
              onPressed: () async {
                String? pBase64 = taskData['photoBase64']?.toString() ?? taskData['photo_base64']?.toString() ?? taskData['image']?.toString() ?? taskData['photo']?.toString();
                if ((pBase64 == null || pBase64.isEmpty) && effectivePhotoUrl.isNotEmpty) {
                  try {
                    String cleanPath = effectivePhotoUrl.startsWith('file://') ? effectivePhotoUrl.replaceFirst('file://', '') : effectivePhotoUrl;
                    if (cleanPath.startsWith('/') && File(cleanPath).existsSync()) {
                      final raw = await File(cleanPath).readAsBytes();
                      final decrypted = (effectiveRoomKey.isNotEmpty) ? EncryptionHelper.decryptBytes(raw, effectiveRoomKey) : raw;
                      pBase64 = base64Encode(decrypted);
                    }
                  } catch (e) {
                    debugPrint("Fehler beim Extrahieren von photoBase64 in TaskCardWidget: $e");
                  }
                }
                final pBase64Param = (pBase64 != null && pBase64.isNotEmpty) ? '&photoBase64=${Uri.encodeComponent(pBase64)}' : '';
                final durParam = '&durationMode=${Uri.encodeComponent(durationMode)}&durationMinutes=${durationMinutes ?? ''}&endTime=${Uri.encodeComponent(endTime)}&isAllDay=$isAllDay&recurrence=${Uri.encodeComponent(recurrence)}&recurrenceEndDate=${Uri.encodeComponent(recurrenceEndDate)}';
                final String uriStr = 'adloscal://add_task?title=${Uri.encodeComponent(title)}&date=$date&time=$time&persons=${Uri.encodeComponent(assignedTo.join(','))}&fileUrl=${Uri.encodeComponent(effectivePhotoUrl)}&roomKey=${Uri.encodeComponent(effectiveRoomKey)}&roomId=${Uri.encodeComponent(roomId ?? '')}$pBase64Param$durParam';
                final uri = Uri.parse(uriStr);
                try {
                  final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
                  if (!launched) {
                    Clipboard.setData(ClipboardData(text: uriStr));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('AdlosCal Link in Zwischenablage kopiert')),
                      );
                    }
                  }
                } catch (_) {
                  Clipboard.setData(ClipboardData(text: uriStr));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('AdlosCal Link in Zwischenablage kopiert')),
                    );
                  }
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}

// --- GROUP INVITE CARD WIDGET ---
class GroupInviteCardWidget extends StatelessWidget {
  final String textPayload;
  final String? roomKey;
  final String? roomId;
  final Function(String id, String name, String serverUrl) onOpenGroup;

  const GroupInviteCardWidget({
    super.key,
    required this.textPayload,
    required this.roomKey,
    this.roomId,
    required this.onOpenGroup,
  });

  @override
  Widget build(BuildContext context) {
    Map<String, dynamic> data = {};
    try {
      data = jsonDecode(textPayload);
    } catch (_) {
      data = {'name': 'Gruppe', 'id': '', 'home_server': ''};
    }

    final groupName = data['name']?.toString() ?? 'Gruppe';
    final groupId = data['id']?.toString() ?? '';
    final groupKey = data['group_key']?.toString() ?? '';
    final homeServer = data['home_server']?.toString() ?? '';
    final invitedBy = data['invited_by']?.toString() ?? '';

    if (groupId.isNotEmpty && groupKey.isNotEmpty) {
      EncryptionHelper.saveRoomKey(groupId, groupKey);
      addContact(groupId, groupName, homeServer, isGroup: true);
    }

    return Container(
      width: 250,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF12202C),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const CircleAvatar(
                radius: 18,
                backgroundColor: Color(0xFF10B981),
                child: Icon(Icons.group, color: Colors.white, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Gruppeneinladung', style: TextStyle(fontSize: 11, color: Colors.grey, fontWeight: FontWeight.bold)),
                    Text(groupName, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white), maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
            ],
          ),
          if (invitedBy.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('Eingeladen von: $invitedBy', style: const TextStyle(fontSize: 12, color: Colors.white70)),
          ],
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF10B981),
                padding: const EdgeInsets.symmetric(vertical: 8),
              ),
              icon: const Icon(Icons.chat, size: 16),
              label: const Text('Gruppe öffnen', style: TextStyle(fontSize: 13)),
              onPressed: groupId.isNotEmpty
                  ? () async {
                      if (groupKey.isNotEmpty) {
                        await addContact(groupId, groupName, homeServer, isGroup: true);
                        await EncryptionHelper.saveRoomKey(groupId, groupKey);
                        final prefs = await SharedPreferences.getInstance();
                        final activeIds = prefs.getStringList('active_chats') ?? [];
                        if (!activeIds.contains(groupId)) {
                          activeIds.add(groupId);
                          await prefs.setStringList('active_chats', activeIds);
                        }
                        syncCloudVault();
                      }
                      onOpenGroup(groupId, groupName, homeServer);
                    }
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

// --- INCOMING TASK DEEPLINK HANDLING ---
class IncomingTaskData {
  final String title;
  final String date;
  final String time;
  final String endTime;
  final String durationMode;
  final int durationMinutes;
  final String persons;
  final String description;
  final bool isAllDay;
  final String recurrence;
  final String? recurrenceEndDate;
  final String? photoBase64;

  IncomingTaskData({
    required this.title,
    required this.date,
    required this.time,
    required this.endTime,
    required this.durationMode,
    required this.durationMinutes,
    required this.persons,
    required this.description,
    required this.isAllDay,
    required this.recurrence,
    this.recurrenceEndDate,
    this.photoBase64,
  });

  factory IncomingTaskData.fromUri(Uri uri) {
    final q = uri.queryParameters;
    final title = q['title']?.trim().isNotEmpty == true ? q['title']!.trim() : 'Aufgabe / Termin';
    final now = DateTime.now();
    final todayStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final date = q['date']?.trim().isNotEmpty == true ? q['date']!.trim() : todayStr;
    final time = q['time']?.trim().isNotEmpty == true ? q['time']!.trim() : '12:00';
    final durationMode = q['durationMode']?.trim().isNotEmpty == true ? q['durationMode']!.trim() : (q['isAllDay'] == 'true' ? 'allDay' : '1h');
    final isAllDay = q['isAllDay'] == 'true' || durationMode == 'allDay';
    final endTime = q['endTime']?.trim().isNotEmpty == true ? q['endTime']!.trim() : (isAllDay ? '23:59' : '');
    final durationMinutesStr = q['durationMinutes'];
    final durationMinutes = int.tryParse(durationMinutesStr ?? '') ?? (durationMode == '30min' ? 30 : (durationMode == 'allDay' ? 1440 : 60));
    final persons = q['persons']?.trim() ?? '';
    final description = q['description']?.trim() ?? '';
    final recurrence = q['recurrence']?.trim().isNotEmpty == true ? q['recurrence']!.trim() : 'none';
    final recurrenceEndDate = q['recurrenceEndDate']?.trim().isNotEmpty == true ? q['recurrenceEndDate']!.trim() : null;
    final photoBase64 = q['photoBase64']?.trim().isNotEmpty == true ? q['photoBase64']!.trim() : null;

    return IncomingTaskData(
      title: title,
      date: date,
      time: time,
      endTime: endTime,
      durationMode: durationMode,
      durationMinutes: durationMinutes,
      persons: persons,
      description: description,
      isAllDay: isAllDay,
      recurrence: recurrence,
      recurrenceEndDate: recurrenceEndDate,
      photoBase64: photoBase64,
    );
  }
}

class IncomingTaskDialog extends StatefulWidget {
  final IncomingTaskData data;

  const IncomingTaskDialog({super.key, required this.data});

  @override
  State<IncomingTaskDialog> createState() => _IncomingTaskDialogState();
}

class _IncomingTaskDialogState extends State<IncomingTaskDialog> {
  List<Contact> _availableRooms = [];
  Contact? _selectedRoom;
  bool _isLoading = true;
  bool _isSending = false;

  @override
  void initState() {
    super.initState();
    _loadRooms();
  }

  Future<void> _loadRooms() async {
    final contacts = await getContacts();
    final validRooms = contacts.where((c) => c.id != 'homeassistant_bot').toList();

    validRooms.sort((a, b) {
      if (a.isGroup && !b.isGroup) return -1;
      if (!a.isGroup && b.isGroup) return 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

    Contact? defaultSelection;
    if (validRooms.isNotEmpty) {
      defaultSelection = validRooms.firstWhere((c) => c.isGroup, orElse: () => validRooms.first);
    }

    if (mounted) {
      setState(() {
        _availableRooms = validRooms;
        _selectedRoom = defaultSelection;
        _isLoading = false;
      });
    }
  }

  String _formatDate(String dateStr) {
    try {
      final parts = dateStr.split('-');
      if (parts.length == 3) {
        return '${parts[2]}.${parts[1]}.${parts[0]}';
      }
    } catch (_) {}
    return dateStr;
  }

  String _getRecurrenceLabel(String r) {
    switch (r) {
      case 'daily':
        return 'Täglich';
      case 'weekly':
        return 'Wöchentlich';
      case 'biweekly':
        return 'Alle 2 Wochen';
      case 'monthly':
        return 'Monatlich';
      case 'yearly':
        return 'Jährlich';
      default:
        return 'Keine';
    }
  }

  Future<void> _sendTask() async {
    if (_selectedRoom == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Bitte wähle einen Ziel-Chat aus.'), backgroundColor: Colors.orange),
      );
      return;
    }

    setState(() => _isSending = true);

    try {
      final targetContact = _selectedRoom!;
      final prefs = await SharedPreferences.getInstance();
      final curContactId = prefs.getString('my_contact_id') ?? myContactId;
      final curUsername = getSavedUsername(prefs);
      final effectiveSender = curUsername.isNotEmpty ? curUsername : (myUsername.isNotEmpty ? myUsername : 'Du');

      // 1. Determine roomId
      final targetRoomId = (targetContact.id == 'homeassistant_bot' || targetContact.isGroup)
          ? targetContact.id
          : (targetContact.isSelf ? 'self_$curContactId' : EncryptionHelper.deriveRoomId(curContactId, targetContact.id));

      // 2. Get encryption key
      final effectiveKey = await EncryptionHelper.getRoomKey(targetRoomId);

      // 3. Prepare assignedTo
      List<String> assignedNames = [];
      if (widget.data.persons.isNotEmpty) {
        assignedNames = widget.data.persons.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
      }
      if (assignedNames.isEmpty) {
        assignedNames = [targetContact.isGroup ? targetContact.name : targetContact.name];
      }

      // 4. Photo processing
      Uint8List? photoBytes;
      if (widget.data.photoBase64 != null && widget.data.photoBase64!.isNotEmpty) {
        try {
          photoBytes = base64Decode(widget.data.photoBase64!);
        } catch (e) {
          debugPrint("Fehler beim Dekodieren des Base64-Fotos: $e");
        }
      }

      final Map<String, dynamic> taskPayload = {
        'type': 'task',
        'title': widget.data.title,
        'date': widget.data.date,
        'time': widget.data.time,
        'endTime': widget.data.endTime,
        'durationMode': widget.data.durationMode,
        'durationMinutes': widget.data.durationMinutes,
        'isAllDay': widget.data.isAllDay,
        'recurrence': widget.data.recurrence,
        if (widget.data.recurrenceEndDate != null && widget.data.recurrenceEndDate!.isNotEmpty)
          'recurrenceEndDate': widget.data.recurrenceEndDate,
        if (widget.data.description.isNotEmpty)
          'description': widget.data.description,
        'assignedTo': assignedNames,
        'hasPhoto': photoBytes != null,
      };

      final jsonString = jsonEncode(taskPayload);
      String textToSend = jsonString;
      if (effectiveKey.isNotEmpty) {
        textToSend = EncryptionHelper.encryptText(jsonString, effectiveKey);
      }

      http.MultipartFile? multipartFile;
      if (photoBytes != null) {
        try {
          final timestamp = DateTime.now().millisecondsSinceEpoch;
          Uint8List bytes = photoBytes;
          if (bytes.length > 4 * 1024 * 1024) {
            try {
              final decoded = img.decodeImage(bytes);
              if (decoded != null) {
                img.Image resized = decoded;
                if (decoded.width > 2048 || decoded.height > 2048) {
                  resized = img.copyResize(decoded,
                      width: decoded.width > decoded.height ? 2048 : null,
                      height: decoded.height >= decoded.width ? 2048 : null);
                }
                bytes = Uint8List.fromList(img.encodeJpg(resized, quality: 80));
              }
            } catch (e) {
              debugPrint("Fehler beim Komprimieren des Task-Fotos: $e");
            }
          }

          final encryptedBytes = effectiveKey.isNotEmpty
              ? EncryptionHelper.encryptBytes(bytes, effectiveKey)
              : bytes;

          multipartFile = http.MultipartFile.fromBytes(
            'file',
            encryptedBytes,
            filename: 'task_photo_$timestamp.jpg',
            contentType: MediaType('image', 'jpeg'),
          );
        } catch (e) {
          debugPrint("Fehler bei Task-Foto-Verarbeitung: $e");
        }
      }

      final targetServerUrl = targetContact.serverUrl.isNotEmpty ? targetContact.serverUrl : serverUrl;
      final pbClient = PocketBaseManager.getClient(targetServerUrl);

      // 5. Send message to PocketBase
      final newRecord = await pbClient.collection('messages').create(
        body: {
          'room': targetRoomId,
          'type': 'task',
          'text': textToSend,
          'sender': effectiveSender,
        },
        files: multipartFile != null ? [multipartFile] : [],
      );

      // 6. Save local photo if present
      String localSavedFilePath = '';
      if (photoBytes != null) {
        try {
          final mediaDir = await ChatDatabaseHelper.getLocalMediaDirectory();
          final localFile = File('$mediaDir/${newRecord.id}_task_photo.jpg');
          await localFile.writeAsBytes(photoBytes);
          localSavedFilePath = localFile.path;
        } catch (err) {
          debugPrint("Fehler beim lokalen Speichern des Task-Fotos: $err");
        }
      }

      // 7. Save to local SQLite database
      final localMsg = LocalChatMessage(
        id: newRecord.id,
        roomId: targetRoomId,
        sender: effectiveSender,
        type: 'task',
        text: jsonString,
        fileLocalPath: localSavedFilePath,
        created: newRecord.getStringValue('created').isNotEmpty ? newRecord.getStringValue('created') : DateTime.now().toUtc().toIso8601String(),
        updated: newRecord.getStringValue('updated').isNotEmpty ? newRecord.getStringValue('updated') : DateTime.now().toUtc().toIso8601String(),
        isMe: 1,
        isRead: 1,
      );
      await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);

      // 8. Save locally to scheduled_tasks
      final uploadedFileField = newRecord.getStringValue('file');
      String taskFileUrl = localSavedFilePath;
      if (taskFileUrl.isEmpty && uploadedFileField.isNotEmpty) {
        taskFileUrl = pbClient.files.getUrl(newRecord, uploadedFileField).toString();
      }
      await saveIncomingTaskForCalendar(
        taskPayload,
        newRecord.id,
        effectiveSender,
        fileUrl: taskFileUrl,
        roomKey: effectiveKey,
        roomId: targetRoomId,
        photoBase64: widget.data.photoBase64,
      );

      // 9. Add room to active_chats
      final activeIds = prefs.getStringList('active_chats') ?? [];
      if (!activeIds.contains(targetContact.id)) {
        activeIds.add(targetContact.id);
        await prefs.setStringList('active_chats', activeIds);
      }

      // 10. Notify global streams
      globalMessageStream.add(newRecord);
      try {
        await pbClient.collection('messages').update(newRecord.id, body: {'updated': DateTime.now().toIso8601String()});
      } catch (_) {}

      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Termin "${widget.data.title}" erfolgreich an "${targetContact.name}" gesendet!'),
            backgroundColor: const Color(0xFF10B981),
          ),
        );
      }
    } catch (e) {
      debugPrint("Fehler beim Senden des Termins: $e");
      if (mounted) {
        setState(() => _isSending = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Fehler beim Senden: $e'), backgroundColor: Colors.redAccent),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF12202C),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF00B4D8).withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.event_available_rounded, color: Color(0xFF00E5FF), size: 28),
                    ),
                    const SizedBox(width: 14),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Termin aus AdlosCal',
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                          ),
                          Text(
                            'In einen Chat teilen',
                            style: TextStyle(fontSize: 13, color: Colors.white60),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Divider(color: Colors.white12),
                const SizedBox(height: 12),

                // Termin-Details Card
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF162736),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFF00B4D8).withValues(alpha: 0.2)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.data.title,
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                      const SizedBox(height: 10),
                      // Datum & Zeit
                      Row(
                        children: [
                          const Icon(Icons.calendar_today_rounded, size: 15, color: Color(0xFF00E5FF)),
                          const SizedBox(width: 8),
                          Text(
                            _formatDate(widget.data.date),
                            style: const TextStyle(fontSize: 14, color: Colors.white),
                          ),
                          const SizedBox(width: 16),
                          const Icon(Icons.access_time_rounded, size: 15, color: Color(0xFF00E5FF)),
                          const SizedBox(width: 8),
                          Text(
                            widget.data.isAllDay
                                ? 'Ganztägig'
                                : (widget.data.endTime.isNotEmpty
                                    ? '${widget.data.time} - ${widget.data.endTime}'
                                    : widget.data.time),
                            style: const TextStyle(fontSize: 14, color: Colors.white),
                          ),
                        ],
                      ),
                      // Personen
                      if (widget.data.persons.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            const Icon(Icons.people_alt_outlined, size: 15, color: Color(0xFF10B981)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                widget.data.persons,
                                style: const TextStyle(fontSize: 13, color: Colors.white70),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                      // Wiederholung
                      if (widget.data.recurrence != 'none') ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            const Icon(Icons.repeat_rounded, size: 15, color: Color(0xFF38BDF8)),
                            const SizedBox(width: 8),
                            Text(
                              'Wiederholung: ${_getRecurrenceLabel(widget.data.recurrence)}',
                              style: const TextStyle(fontSize: 13, color: Colors.white70),
                            ),
                          ],
                        ),
                      ],
                      // Beschreibung
                      if (widget.data.description.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.notes_rounded, size: 15, color: Colors.white54),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                widget.data.description,
                                style: const TextStyle(fontSize: 13, color: Colors.white70),
                              ),
                            ),
                          ],
                        ),
                      ],
                      // Foto Vorschau
                      if (widget.data.photoBase64 != null && widget.data.photoBase64!.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 120),
                            child: Image.memory(
                              base64Decode(widget.data.photoBase64!),
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Raumauswahl
                const Text(
                  'Ziel-Chat auswählen:',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white70),
                ),
                const SizedBox(height: 8),

                if (_isLoading)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: CircularProgressIndicator(),
                    ),
                  )
                else if (_availableRooms.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('Keine Chats gefunden.', style: TextStyle(color: Colors.white54)),
                  )
                else
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F1B24),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF00B4D8).withValues(alpha: 0.2)),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<Contact>(
                        value: _selectedRoom,
                        isExpanded: true,
                        dropdownColor: const Color(0xFF162736),
                        icon: const Icon(Icons.arrow_drop_down, color: Color(0xFF00E5FF)),
                        items: _availableRooms.map((c) {
                          return DropdownMenuItem<Contact>(
                            value: c,
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 14,
                                  backgroundColor: c.isGroup
                                      ? const Color(0xFF10B981).withValues(alpha: 0.2)
                                      : (c.isSelf
                                          ? const Color(0xFF00E5FF).withValues(alpha: 0.2)
                                          : const Color(0xFF38BDF8).withValues(alpha: 0.15)),
                                  backgroundImage: getAvatarProvider(c),
                                  child: getAvatarProvider(c) != null
                                      ? null
                                      : Icon(
                                          c.isGroup
                                              ? Icons.group
                                              : (c.isSelf ? Icons.bookmark_rounded : Icons.person),
                                          size: 16,
                                          color: c.isGroup
                                              ? const Color(0xFF34D399)
                                              : (c.isSelf ? const Color(0xFF00E5FF) : const Color(0xFF38BDF8)),
                                        ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    c.name,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: c.isGroup ? FontWeight.bold : FontWeight.normal,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (c.isGroup)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF10B981).withValues(alpha: 0.2),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: const Text(
                                      'Gruppe',
                                      style: TextStyle(fontSize: 10, color: Color(0xFF34D399), fontWeight: FontWeight.bold),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        }).toList(),
                        onChanged: _isSending ? null : (c) {
                          if (c != null) setState(() => _selectedRoom = c);
                        },
                      ),
                    ),
                  ),

                const SizedBox(height: 20),

                // Buttons
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: _isSending ? null : () => Navigator.pop(context),
                      child: const Text('Abbrechen', style: TextStyle(color: Colors.white60)),
                    ),
                    const SizedBox(width: 12),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF00B4D8),
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      onPressed: (_isSending || _selectedRoom == null) ? null : _sendTask,
                      icon: _isSending
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.send_rounded, size: 18),
                      label: Text(
                        _isSending ? 'Wird gesendet...' : 'In Chat senden',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}