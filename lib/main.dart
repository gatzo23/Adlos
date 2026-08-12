import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pocketbase/pocketbase.dart';
import 'encryption_helper.dart';
import 'package:path_provider/path_provider.dart';
import 'package:crypto/crypto.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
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
        (c) => c.isGroup ? c.id == roomId : EncryptionHelper.deriveRoomId(bgMyId, c.id) == roomId,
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
bool isMeSender(String sender) => sender == myUsername || myUsernameHistory.contains(sender);
String myContactId = "";

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  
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
          AndroidInitializationSettings('launcher_icon');
      const InitializationSettings initializationSettings = InitializationSettings(
        android: initializationSettingsAndroid,
      );
      await flutterLocalNotificationsPlugin.initialize(
        initializationSettings,
        onDidReceiveNotificationResponse: (NotificationResponse response) {
          final payload = response.payload;
          if (payload != null && payload.isNotEmpty) {
            _handleNotificationTap(payload);
          }
        },
      );

      final NotificationAppLaunchDetails? notificationAppLaunchDetails =
          await flutterLocalNotificationsPlugin.getNotificationAppLaunchDetails();
          
      if (notificationAppLaunchDetails?.didNotificationLaunchApp ?? false) {
        initialRoutePayload = notificationAppLaunchDetails?.notificationResponse?.payload;
      }

      const AndroidNotificationChannel channel = AndroidNotificationChannel(
        'adlos_chat_notifications_v4',
        'Adlos',
        description: 'Pop-up Benachrichtigungen für neue Chat-Nachrichten',
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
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
        await androidImplementation.createNotificationChannel(channel);
        await androidImplementation.createNotificationChannel(foregroundChannel);
        await androidImplementation.requestNotificationsPermission();
      }
    } catch (e) {
      debugPrint("Benachrichtigungen Fehler: $e");
    }
  }

  myUsername = prefs.getString('username') ?? "";
  myUsernameHistory = prefs.getStringList('username_history') ?? [];
  myContactId = prefs.getString('my_contact_id') ?? "";
  
  if (myUsername.isNotEmpty && myContactId.isEmpty) {
    final random = Random.secure();
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    myContactId = List.generate(15, (index) => chars[random.nextInt(chars.length)]).join();
    await prefs.setString('my_contact_id', myContactId);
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
class Contact {
  final String id;
  final String name;
  final String serverUrl;
  final bool isGroup;
  final String? avatarBase64;
  final bool isSelf;

  Contact({
    required this.id,
    required this.name,
    required this.serverUrl,
    this.isGroup = false,
    this.avatarBase64,
    this.isSelf = false,
  });

  factory Contact.fromJson(Map<String, dynamic> json) {
    return Contact(
      id: json['id'] ?? '',
      name: json['name'] ?? '',
      serverUrl: json['server_url'] ?? '',
      isGroup: json['is_group'] ?? false,
      avatarBase64: json['avatar_base64'],
      isSelf: json['is_self'] ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'server_url': serverUrl,
    'is_group': isGroup,
    if (avatarBase64 != null) 'avatar_base64': avatarBase64,
    'is_self': isSelf,
  };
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
    final selfContact = Contact(
      id: savedMyId,
      name: selfName,
      serverUrl: currentServer,
      isGroup: false,
      avatarBase64: selfIndex >= 0 ? list[selfIndex].avatarBase64 : null,
      isSelf: true,
    );

    if (selfIndex >= 0) {
      list[selfIndex] = selfContact;
    } else {
      list.insert(0, selfContact);
    }
  }

  return list;
}

Future<void> saveContacts(List<Contact> contacts) async {
  final prefs = await SharedPreferences.getInstance();
  final jsonStr = jsonEncode(contacts.map((e) => e.toJson()).toList());
  await prefs.setString('contacts_list', jsonStr);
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

Future<String?> _pickAvatarAsBase64() async {
  try {
    final picker = ImagePicker();
    final XFile? image = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 256,
      maxHeight: 256,
      imageQuality: 70,
    );
    if (image == null) return null;
    final bytes = await image.readAsBytes();
    return base64Encode(bytes);
  } catch (e) {
    debugPrint("Fehler beim Auswählen des Gruppenfotos: $e");
    return null;
  }
}

Future<bool> addContact(String id, String name, String sUrl, {bool isGroup = false, String? avatarBase64}) async {
  final contacts = await getContacts();
  final index = contacts.indexWhere((c) => c.id == id);
  if (index >= 0) {
    final existing = contacts[index];
    if (existing.name != name || existing.serverUrl != sUrl || existing.isGroup != isGroup || existing.avatarBase64 != avatarBase64) {
      contacts[index] = Contact(id: id, name: name, serverUrl: sUrl, isGroup: isGroup, avatarBase64: avatarBase64 ?? existing.avatarBase64);
      await saveContacts(contacts);
      if (!kIsWeb && Platform.isAndroid) {
        FlutterBackgroundService().invoke('reloadListeners');
      }
    }
    return false;
  }
  contacts.add(Contact(id: id, name: name, serverUrl: sUrl, isGroup: isGroup, avatarBase64: avatarBase64));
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

Future<void> saveIncomingTaskForCalendar(Map<String, dynamic> taskMap, String recordId, String senderName) async {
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

    final newTaskMap = {
      'id': 'task_$recordId',
      'title': title,
      'description': taskMap['description']?.toString() ?? 'Aus Adlos Chat von $senderName',
      'due': due,
      'creator': senderName,
      'assignedTo': taskMap['assignedTo'] ?? [senderName],
    };

    bool exists = scheduledTasks.any((t) => t is Map && (t['id'] == newTaskMap['id'] || (t['title'] == title && t['due'] == due)));
    if (!exists) {
      scheduledTasks.add(newTaskMap);
      await prefs.setString('scheduled_tasks', jsonEncode(scheduledTasks));
    }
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

class FamilyChatApp extends StatefulWidget {
  final String? initialRoutePayload;
  const FamilyChatApp({super.key, this.initialRoutePayload});

  @override
  State<FamilyChatApp> createState() => _FamilyChatAppState();
}

class _FamilyChatAppState extends State<FamilyChatApp> {
  @override
  void initState() {
    super.initState();
    if (widget.initialRoutePayload != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (myUsername.isNotEmpty) {
          _handleNotificationTap(widget.initialRoutePayload!);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      title: 'Adlos',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.deepPurple,
          brightness: Brightness.dark,
          surface: const Color(0xFF1E1E2E),
        ),
        scaffoldBackgroundColor: const Color(0xFF121218),
      ),
      home: myUsername.isEmpty ? const UsernameScreen() : const HomeScreen(),
    );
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
  bool _showManualCreate = !kIsWeb;
  String _pairingSessionId = '';
  UnsubscribeFunc? _pairingUnsubscribe;
  Timer? _pairingPollingTimer;
  bool _receivedPairingData = false;
  String? _encryptedPairingPayload;

  @override
  void initState() {
    super.initState();
    _checkSiblingProfile();
    if (kIsWeb) {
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

  void _handleIncomingPairingRecord(RecordModel? record) {
    if (record == null) return;
    final recordRoom = record.getStringValue('room');
    final recordType = record.getStringValue('type');
    if (recordRoom == _pairingSessionId && recordType == 'pairing_data') {
      final payload = record.getStringValue('text');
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
        backgroundColor: const Color(0xFF1E1E2E),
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
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF6366F1)),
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
              backgroundColor: const Color(0xFF1E1E2E),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              title: const Row(
                children: [
                  Icon(Icons.link, color: Color(0xFF6366F1)),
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
                    backgroundColor: const Color(0xFF6366F1),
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
                  const AdlosLogo(fontSize: 40),
                  const SizedBox(height: 28),
                  if (!_showManualCreate) ...[
                    const Text(
                      'Adlos Web mit Smartphone verknüpfen',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 20, color: Colors.white, fontWeight: FontWeight.bold),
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
                            color: const Color(0xFF6366F1).withValues(alpha: 0.25),
                            blurRadius: 20,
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
                            ? Colors.green.withValues(alpha: 0.2)
                            : Colors.white.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _receivedPairingData ? Colors.green : Colors.white12,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_receivedPairingData)
                            const Icon(Icons.check_circle, color: Colors.green, size: 18)
                          else
                            const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF6366F1)),
                            ),
                          const SizedBox(width: 10),
                          Text(
                            _receivedPairingData
                                ? 'Daten empfangen! Passwort eingeben...'
                                : 'Warte auf Scan vom Smartphone...',
                            style: TextStyle(
                              color: _receivedPairingData ? Colors.greenAccent : Colors.white70,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          icon: const Icon(Icons.refresh, size: 16, color: Colors.white70),
                          label: const Text('Jetzt manuell prüfen', style: TextStyle(color: Colors.white70, fontSize: 12)),
                          onPressed: () async {
                            try {
                              final result = await pb.collection('messages').getList(
                                filter: '(room = "$_pairingSessionId") && (type = "pairing_data")',
                                sort: '-created',
                                perPage: 1,
                              );
                              if (result.items.isNotEmpty && mounted) {
                                _handleIncomingPairingRecord(result.items.first);
                              } else if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Noch keine Daten empfangen (Session: $_pairingSessionId)')),
                                );
                              }
                            } catch (e) {
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Fehler bei Prüfung: $e')),
                                );
                              }
                            }
                          },
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.password, size: 16, color: Colors.yellowAccent),
                          label: const Text('Code / Backup importieren', style: TextStyle(color: Colors.yellowAccent, fontSize: 12)),
                          onPressed: () => _importAccount(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Session-ID: $_pairingSessionId | Server: $serverUrl',
                      style: const TextStyle(fontSize: 11, color: Colors.white38),
                    ),
                    if (_receivedPairingData) ...[
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        icon: const Icon(Icons.lock_open, color: Colors.white),
                        label: const Text('Passwort eingeben & Einloggen', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF6366F1)),
                        onPressed: () {
                          if (_encryptedPairingPayload != null) {
                            _promptPasswordForReceivedPairing(_encryptedPairingPayload!);
                          }
                        },
                      ),
                    ],
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _showManualCreate = true;
                        });
                      },
                      child: const Text(
                        'Neues Konto auf diesem Gerät erstellen',
                        style: TextStyle(color: Colors.white38, fontSize: 12),
                      ),
                    ),
                  ] else ...[
                    const Text('Wie möchtest du im Chat heißen?', style: TextStyle(fontSize: 18, color: Colors.white70)),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _nameController,
                      autofocus: true,
                      style: const TextStyle(fontSize: 18),
                      decoration: const InputDecoration(labelText: 'Dein Name', border: OutlineInputBorder(), filled: true, fillColor: Color(0xFF1E1E2E)),
                    ),
                    const SizedBox(height: 24),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _saveName,
                        style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
                        child: const Text('Los geht\'s!', style: TextStyle(fontSize: 16)),
                      ),
                    ),
                    const SizedBox(height: 24),
                    TextButton.icon(
                      icon: const Icon(Icons.qr_code_2_rounded, color: Color(0xFF6366F1)),
                      label: const Text('Zurück zum QR-Code Web-Pairing', style: TextStyle(color: Color(0xFF6366F1))),
                      onPressed: () {
                        setState(() {
                          _showManualCreate = false;
                        });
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
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildALetter(),
        _build3DLetter('D'),
        _build3DLetter('L'),
        _build3DLetter('O'),
        _build3DLetter('S'),
      ],
    );
  }

  Widget _build3DLetter(String char) {
    return Text(
      char,
      style: TextStyle(
        color: Colors.yellowAccent,
        fontSize: fontSize,
        fontWeight: FontWeight.w900,
        letterSpacing: 2,
        shadows: [
          Shadow(offset: const Offset(2, 2), color: Colors.orange.shade900, blurRadius: 2),
          Shadow(offset: const Offset(3, 3), color: Colors.black, blurRadius: 5),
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
          child: Icon(Icons.star, size: fontSize * 0.35, color: const Color(0xFF121218)),
        ),
      ],
    );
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
    
    final derivedRoomId = contact.isGroup ? contact.id : EncryptionHelper.deriveRoomId(myContactId, contact.id);
    
    if (mounted) {
      _loadContactsAndChats();
      _openRoom(derivedRoomId, contact.name, contact.serverUrl, isGroup: contact.isGroup);
    }
  }

  void _loadUnreadCounts() async {
    final prefs = await SharedPreferences.getInstance();
    Map<String, int> newCounts = {};
    for (final contact in _contacts) {
      final roomId = contact.isGroup ? contact.id : EncryptionHelper.deriveRoomId(myContactId, contact.id);
      final lastReadStr = prefs.getString('last_read_$roomId');
      if (lastReadStr != null) {
        try {
          final client = PocketBaseManager.getClient(contact.serverUrl.isEmpty ? serverUrl : contact.serverUrl);
          final result = await client.collection('messages').getList(
            page: 1,
            perPage: 1,
            filter: 'room="$roomId" && created > "$lastReadStr"',
          );
          newCounts[roomId] = result.totalItems;
        } catch (e) {
          debugPrint('Fehler beim Laden der ungelesenen Nachrichten für $roomId: $e');
        }
      } else {
        newCounts[roomId] = 0;
      }
    }
    
    if (mounted) setState(() { unreadCounts = newCounts; });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initPocketBaseConnection();
    _handshakePollTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      _checkForPendingHandshakes();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _handshakePollTimer?.cancel();
    _roomStreamSubscription?.cancel();
    _closePocketBaseConnection();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      debugPrint("App wieder im Vordergrund. Aktualisiere Verbindung...");
      _initPocketBaseConnection();
    }
  }

  void _initPocketBaseConnection() async {
    await _loadContactsAndChats();
    await _checkForPendingHandshakes();
    await _closePocketBaseConnection();

    try {
      await _startGlobalMessageListener();
      
      await _roomStreamSubscription?.cancel();
      _roomStreamSubscription = globalRoomStream.stream.listen((_) {
        _loadContactsAndChats();
      });
    } catch (e) {
      debugPrint("PocketBase Abo-Fehler: $e");
    }
  }

  bool _isCheckingHandshakes = false;

  Future<void> _checkForPendingHandshakes() async {
    if (myContactId.isEmpty || _isCheckingHandshakes) return;
    _isCheckingHandshakes = true;
    try {
      final threeDaysAgo = DateTime.now().subtract(const Duration(days: 3)).toUtc().toString().substring(0, 19);
      final client = PocketBaseManager.getClient(serverUrl);
      final result = await client.collection('messages').getList(
        page: 1,
        perPage: 50,
        filter: 'type = "handshake" && created >= "$threeDaysAgo"',
        sort: '-created',
      );

      bool contactsUpdated = false;

      for (final record in result.items) {
        if (await isHandshakeProcessed(record.id)) continue;
        try {
          final payloadText = record.getStringValue('text');
          final payload = jsonDecode(payloadText);
          if (payload['type'] == 'handshake') {
            final senderId = payload['sender_id']?.toString() ?? '';
            final senderName = payload['sender_name']?.toString() ?? '';
            final proposedServer = payload['server_url']?.toString() ?? serverUrl;
            final roomKey = payload['room_key']?.toString() ?? '';
            
            if (senderId.isNotEmpty && senderName.isNotEmpty && roomKey.isNotEmpty) {
              if (senderId == myContactId) {
                // This is our own handshake, mark it as processed locally so we skip it,
                // but do NOT delete it from the server so the recipient can still fetch it!
                await markHandshakeProcessed(record.id);
                continue;
              }

              final expectedRoomId = EncryptionHelper.deriveRoomId(myContactId, senderId);
              if (record.getStringValue('room') == expectedRoomId) {
                // This handshake is for us!
                final contacts = await getContacts();
                final existingIndex = contacts.indexWhere((c) => c.id == senderId);
                bool needsUpdate = false;
                if (existingIndex >= 0) {
                  final existing = contacts[existingIndex];
                  if (existing.name != senderName || existing.serverUrl != proposedServer) {
                    contacts[existingIndex] = Contact(id: senderId, name: senderName, serverUrl: proposedServer);
                    needsUpdate = true;
                  }
                } else {
                  contacts.add(Contact(id: senderId, name: senderName, serverUrl: proposedServer));
                  needsUpdate = true;
                }

                if (needsUpdate) {
                  await saveContacts(contacts);
                  await EncryptionHelper.saveRoomKey(expectedRoomId, roomKey);
                  
                  final prefs = await SharedPreferences.getInstance();
                  final activeIds = prefs.getStringList('active_chats') ?? [];
                  if (!activeIds.contains(senderId)) {
                    activeIds.add(senderId);
                    await prefs.setStringList('active_chats', activeIds);
                  }
                  contactsUpdated = true;
                }

                await markHandshakeProcessed(record.id);
                try {
                  await client.collection('messages').delete(record.id);
                } catch (_) {}
              } else {
                // Not for us, but mark as processed locally so we don't query/parse it again
                await markHandshakeProcessed(record.id);
              }
            } else {
              // Invalid handshake fields, clean it up
              await markHandshakeProcessed(record.id);
              try {
                await client.collection('messages').delete(record.id);
              } catch (_) {}
            }
          } else {
            // Not a handshake payload type, clean it up
            await markHandshakeProcessed(record.id);
            try {
              await client.collection('messages').delete(record.id);
            } catch (_) {}
          }
        } catch (e) {
          debugPrint("Fehler beim Prüfen eines ausstehenden Handshakes: $e");
          await markHandshakeProcessed(record.id);
          try {
            await client.collection('messages').delete(record.id);
          } catch (_) {}
        }
      }

      if (contactsUpdated) {
        await _loadContactsAndChats();
        await _closePocketBaseConnection();
        await _startGlobalMessageListener();
      }
    } catch (e) {
      debugPrint("Fehler beim Abrufen ausstehender Handshakes: $e");
    } finally {
      _isCheckingHandshakes = false;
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
            final incomingRoomId = e.record!.getStringValue('room');
            final sender = e.record!.getStringValue('sender');

            globalMessageStream.add(e.record!);

            if (_notifiedMessageIds.contains(e.record!.id)) return;
            _notifiedMessageIds.add(e.record!.id);

            if (isMeSender(sender)) return;

            // Check if this is a handshake message!
            final msgType = e.record!.getStringValue('type');
            if (msgType == 'handshake') {
              if (await isHandshakeProcessed(e.record!.id)) return;
              try {
                final payloadText = e.record!.getStringValue('text');
                final payload = jsonDecode(payloadText);
                if (payload['type'] == 'handshake') {
                  final senderId = payload['sender_id']?.toString() ?? '';
                  final senderName = payload['sender_name']?.toString() ?? '';
                  final proposedServer = payload['server_url']?.toString() ?? serverUrl;
                  final roomKey = payload['room_key']?.toString() ?? '';
                  if (senderId.isNotEmpty && senderName.isNotEmpty && roomKey.isNotEmpty) {
                    await addContact(senderId, senderName, proposedServer);
                    await EncryptionHelper.saveRoomKey(incomingRoomId, roomKey);
                    
                    // Add to active chats list so it shows up in Chats tab!
                    final prefs = await SharedPreferences.getInstance();
                    final activeIds = prefs.getStringList('active_chats') ?? [];
                    if (!activeIds.contains(senderId)) {
                      activeIds.add(senderId);
                      await prefs.setStringList('active_chats', activeIds);
                    }

                    await markHandshakeProcessed(e.record!.id);
                    try {
                      await client.collection('messages').delete(e.record!.id);
                    } catch (_) {}

                    _initPocketBaseConnection(); // Reconnect listeners to include the new server!
                    globalRoomStream.add(e.record!); // Signals other parts to reload
                  }
                }
              } catch (err) {
                debugPrint("Error parsing handshake message: $err");
              }
              return;
            }

            // Check if this room belongs to one of our contacts
            final matchedContact = _contacts.firstWhere(
              (c) => (c.isGroup ? c.id == incomingRoomId : EncryptionHelper.deriveRoomId(myContactId, c.id) == incomingRoomId),
              orElse: () => Contact(id: '', name: '', serverUrl: ''),
            );

            if (matchedContact.id.isNotEmpty) {
              if (mounted) {
                setState(() {
                  unreadCounts[incomingRoomId] = (unreadCounts[incomingRoomId] ?? 0) + 1;
                });
              }

              final type = e.record!.getStringValue('type');
              String content = 'Neue Nachricht';

              if (type == 'text' || type == 'link') {
                // Try to decrypt if key is present
                final key = await EncryptionHelper.getRoomKey(incomingRoomId);
                final encryptedText = e.record!.getStringValue('text');
                if (key != null) {
                  content = EncryptionHelper.decryptText(encryptedText, key);
                } else {
                  content = encryptedText;
                }
              } else if (type == 'task') {
                final key = await EncryptionHelper.getRoomKey(incomingRoomId);
                final encryptedText = e.record!.getStringValue('text');
                String taskTitle = 'Aufgabe / Termin';
                if (key != null) {
                  try {
                    final decrypted = EncryptionHelper.decryptText(encryptedText, key);
                    final taskMap = jsonDecode(decrypted);
                    taskTitle = taskMap['title'] ?? 'Aufgabe / Termin';
                    await saveIncomingTaskForCalendar(taskMap, e.record!.id, sender);
                  } catch (_) {}
                }
                content = '📌 Aufgabe: $taskTitle';
              } else if (type == 'image') {
                content = '📷 Foto';
              } else if (type == 'video') {
                content = '🎥 Video';
              } else if (type == 'audio') {
                content = '🎤 Sprachnachricht';
              }

              // Notification
              final isAndroid = !kIsWeb && Platform.isAndroid;
              if (isAndroid) {
                final displayTitle = matchedContact.isGroup ? '${matchedContact.name} ($sender)' : matchedContact.name;
                _showLocalNotification(incomingRoomId, displayTitle, content);
              }
            }
          }
        });
        _activeSubscriptions[url] = unsub;
        debugPrint("DEBUG_NOTIF: Abonniert auf $url. ClientId: ${client.realtime.clientId}");
      } catch (e) {
        debugPrint("Global listener setup error on server $url: $e");
      }
    }
  }

  void _showLocalNotification(String roomId, String title, String body) async {
    debugPrint("DEBUG_NOTIF: _showLocalNotification aufgerufen für Raum $roomId, Titel: $title");
    try {
      const AndroidNotificationDetails androidPlatformChannelSpecifics =
          AndroidNotificationDetails(
        'adlos_chat_notifications_v4',
        'Adlos',
        channelDescription: 'Pop-up Benachrichtigungen für neue Chat-Nachrichten',
        importance: Importance.max,
        priority: Priority.high,
        icon: 'launcher_icon',
        showWhen: true,
        playSound: true,
        enableVibration: true,
      );
      const NotificationDetails platformChannelSpecifics =
          NotificationDetails(android: androidPlatformChannelSpecifics);

      final displayBody = body.startsWith('[{') ? 'Neue Nachricht erhalten' : body;

      debugPrint("DEBUG_NOTIF: Rufe flutterLocalNotificationsPlugin.show auf...");
      await flutterLocalNotificationsPlugin.show(
        roomId.hashCode,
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

  void _openRoom(String roomId, String roomName, String chatServerUrl, {bool isGroup = false}) async {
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
          ),
        ),
      );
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
              const Text('Datensynchronisation', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.qr_code_scanner, color: Colors.white),
                  label: const Text('Web-Gerät verknüpfen (QR scannen)', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF6366F1),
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
                  icon: const Icon(Icons.sync_alt, color: Colors.yellowAccent),
                  label: const Text('Konto exportieren (Sync QR)', style: TextStyle(color: Colors.yellowAccent)),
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
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.clear();
                    myUsername = "";
                    myContactId = "";
                    if (mounted) {
                      Navigator.pop(context);
                      Navigator.pushReplacement(
                        this.context,
                        MaterialPageRoute(builder: (context) => const UsernameScreen()),
                      );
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
                final List<Map<String, dynamic>> contactsJson = contacts.map((c) {
                  final map = c.toJson();
                  map.remove('avatar_base64');
                  return map;
                }).toList();
                final List<String> activeChats = prefs.getStringList('active_chats') ?? [];

                final Map<String, String> roomKeys = {};
                for (final c in contacts) {
                  final roomId = c.isGroup ? c.id : EncryptionHelper.deriveRoomId(myContactId, c.id);
                  final key = prefs.getString('room_key_$roomId');
                  if (key != null && key.isNotEmpty) {
                    roomKeys[roomId] = key;
                  }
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
                  'active_chats': activeChats,
                  'room_keys': roomKeys,
                  'ha_url': haUrl,
                  'ha_token': haToken,
                  'ha_agent_id': haAgentId,
                  'ha_stt_engine_id': haSttEngineId,
                  'ha_chat_enabled': haChatEnabled,
                };

                final jsonStr = jsonEncode(accountData);
                final encryptedData = EncryptionHelper.encryptWithPassword(jsonStr, password);
                final syncPayload = 'ADLOS_SYNC:$encryptedData';

                final pairingPb = PocketBase(targetServer.isNotEmpty ? targetServer : serverUrl);
                await pairingPb.collection('messages').create(body: {
                  'room': sessionId,
                  'type': 'pairing_data',
                  'sender': username,
                  'text': syncPayload,
                });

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

  void _showCreateGroupDialog() {
    final TextEditingController nameController = TextEditingController();
    
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Gruppe erstellen'),
        content: TextField(
          controller: nameController,
          decoration: const InputDecoration(
            labelText: 'Gruppenname',
            border: OutlineInputBorder(),
          ),
          autofocus: true,
          maxLength: 30,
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
              await addContact(groupId, groupName, serverUrl, isGroup: true);
              
              final prefs = await SharedPreferences.getInstance();
              final activeIds = prefs.getStringList('active_chats') ?? [];
              if (!activeIds.contains(groupId)) {
                activeIds.add(groupId);
                await prefs.setStringList('active_chats', activeIds);
              }
              
              Navigator.pop(dialogContext);
              
              _loadContactsAndChats();
              _openRoom(groupId, groupName, serverUrl);
            },
            child: const Text('Erstellen'),
          ),
        ],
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
        final derivedRoomId = contact.isGroup ? contact.id : EncryptionHelper.deriveRoomId(myContactId, contact.id);

        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            leading: CircleAvatar(
              backgroundColor: contact.isSelf 
                  ? const Color(0xFF6366F1).withValues(alpha: 0.25)
                  : (contact.isGroup 
                      ? Colors.orange.withValues(alpha: 0.2) 
                      : Theme.of(context).colorScheme.primaryContainer),
              backgroundImage: getAvatarProvider(contact),
              child: getAvatarProvider(contact) != null 
                  ? null 
                  : Icon(
                      contact.isSelf 
                          ? Icons.bookmark_rounded 
                          : (contact.isGroup ? Icons.group : Icons.person), 
                      color: contact.isSelf 
                          ? const Color(0xFF818cf8) 
                          : (contact.isGroup ? Colors.orange : Colors.white),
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
                    padding: const EdgeInsets.all(6),
                    margin: const EdgeInsets.only(right: 8),
                    decoration: const BoxDecoration(
                      color: Colors.red,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '${unreadCounts[derivedRoomId]}',
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ),
                const Icon(Icons.arrow_forward_ios, size: 16),
              ],
            ),
            onTap: () => _openRoom(derivedRoomId, contact.name, contact.serverUrl, isGroup: contact.isGroup),
          ),
        );
      },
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
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                        leading: CircleAvatar(
                          backgroundColor: contact.isSelf
                              ? const Color(0xFF6366F1).withValues(alpha: 0.25)
                              : (contact.isGroup 
                                  ? Colors.orange.withValues(alpha: 0.2) 
                                  : const Color(0xFF4CAF50).withValues(alpha: 0.2)),
                          backgroundImage: getAvatarProvider(contact),
                          child: getAvatarProvider(contact) != null 
                              ? null 
                              : Icon(
                                  contact.isSelf
                                      ? Icons.bookmark_rounded
                                      : (contact.isGroup ? Icons.group : Icons.person), 
                                  color: contact.isSelf
                                      ? const Color(0xFF818cf8)
                                      : (contact.isGroup ? Colors.orange : const Color(0xFF4CAF50))
                                ),
                        ),
                        title: Text(contact.name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                        subtitle: Text(
                          contact.isSelf 
                              ? 'Notizen & Nachrichten an dich selbst'
                              : (contact.isGroup ? 'Gruppen-Chat' : 'ID: ${contact.id}'), 
                          style: TextStyle(color: contact.isSelf ? Colors.white54 : Colors.white30, fontSize: 11)
                        ),
                        trailing: const Icon(Icons.chat, color: Colors.white70),
                        onTap: () => _startChatWithContact(contact),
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
        backgroundColor: const Color(0xFF1E1E2E),
        selectedItemColor: Theme.of(context).colorScheme.primary,
        unselectedItemColor: Colors.grey,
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
      final List<Map<String, dynamic>> contactsJson = contacts.map((c) {
        final map = c.toJson();
        map.remove('avatar_base64');
        return map;
      }).toList();
      final List<String> activeChats = prefs.getStringList('active_chats') ?? [];

      final Map<String, String> roomKeys = {};
      for (final c in contacts) {
        final roomId = c.isGroup ? c.id : EncryptionHelper.deriveRoomId(myContactId, c.id);
        final key = prefs.getString('room_key_$roomId');
        if (key != null && key.isNotEmpty) {
          roomKeys[roomId] = key;
        }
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
        'active_chats': activeChats,
        'room_keys': roomKeys,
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

  const ChatRoomScreen({
    super.key,
    required this.roomId,
    required this.roomName,
    required this.serverUrl,
    this.isGroup = false,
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

  Contact? _localContact;

  void _loadLocalContact() async {
    final contact = await getContactById(widget.roomId);
    if (mounted) {
      setState(() {
        _localContact = contact;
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
    if (widget.isGroup) return; // Client-side group has no server room record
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
    
    _pollingTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      _loadMessages();
    });

    _messageController.addListener(() {
      if (mounted) setState(() {});
    });

    _messageSubscription = globalMessageStream.stream.listen((record) {
      if (record.getStringValue('room') == widget.roomId) {
        if (mounted) {
          setState(() {
            final index = messages.indexWhere((m) => m.id == record.id);
            if (index == -1) {
              messages.insert(0, record);
            } else {
              messages[index] = record;
            }
          });
        }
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

  void _loadMessages() async {
    if (_roomKey == null) {
      _roomKey = await EncryptionHelper.getRoomKey(widget.roomId);
    }
    try {
      final result = await _pb.collection('messages').getList(filter: 'room = "${widget.roomId}"', sort: '-created');
      if (mounted) {
        setState(() { messages = result.items; });
      }
      
      // Speichere den exakten Zeitstempel der neuesten Nachricht auf dem Server als gelesen
      if (result.items.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('last_read_${widget.roomId}', result.items.first.created);
      }
    } catch (e) {
      debugPrint("Fehler beim Laden: $e");
    }
  }

  Future<void> _playEncryptedVideo(String url) async {
    if (_roomKey == null) return;

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Video wird geladen und entschlüsselt...'), duration: Duration(seconds: 2)),
      );
    }

    try {
      final urlBytes = utf8.encode(url);
      final urlHash = sha256.convert(urlBytes).toString();
      final tempDir = await getTemporaryDirectory();
      final localFile = File('${tempDir.path}/decrypted_video_$urlHash.mp4');

      if (!await localFile.exists()) {
        final response = await http.get(Uri.parse(url));
        if (response.statusCode == 200) {
          final decrypted = EncryptionHelper.decryptBytes(response.bodyBytes, _roomKey!);
          await localFile.writeAsBytes(decrypted);
        } else {
          throw Exception('Download fehlgeschlagen (Status: ${response.statusCode})');
        }
      }

      await launchUrl(
        Uri.file(localFile.path),
        mode: LaunchMode.externalApplication,
      );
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

    if (_editingMessage != null) {
      final msgToUpdate = _editingMessage!;
      setState(() {
        _editingMessage = null;
      });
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
      final newRecord = await _pb.collection('messages').create(body: {
        'room': widget.roomId,
        'text': textToSend,
        'type': isLink ? 'link' : 'text',
        'sender': myUsername,
      });
      globalMessageStream.add(newRecord);
      try {
        await _pb.collection('messages').update(newRecord.id, body: {'updated': DateTime.now().toIso8601String()});
      } catch (_) {}
    }
  }

  bool _isRecording = false;
  final _audioRecorder = AudioRecorder();

  void _toggleRecording() async {
    if (_isRecording) {
      final path = await _audioRecorder.stop();
      setState(() => _isRecording = false);

      if (path == null) return;
      
      http.MultipartFile multipartFile;
      File? tempFile;
      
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
        final newRecord = await _pb.collection('messages').create(
          body: {
            'room': widget.roomId,
            'type': 'audio',
            'sender': myUsername,
          },
          files: [multipartFile],
        );
        globalMessageStream.add(newRecord);
        try {
          await _pb.collection('messages').update(newRecord.id, body: {'updated': DateTime.now().toIso8601String()});
        } catch (_) {}
      } catch (e) {
        debugPrint("Fehler beim Senden der Sprachnachricht: $e");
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
      if (!kIsWeb && Platform.isAndroid) {
        if (source == ImageSource.camera) {
          var status = await Permission.camera.request();
          if (status.isDenied || status.isPermanentlyDenied) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Kamerarecht wurde abgelehnt. Bitte in den Einstellungen erlauben.')),
              );
            }
            return;
          }
        } else {
          await Permission.photos.request();
          await Permission.storage.request();
        }
      }

      final ImagePicker picker = ImagePicker();
      final XFile? file = isVideo
          ? await picker.pickVideo(source: source)
          : await picker.pickImage(source: source, imageQuality: 80);

      if (file == null) return;

      Uint8List bytes = await file.readAsBytes();
      
      if (!isVideo && bytes.length > 4 * 1024 * 1024) {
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
          debugPrint("Fehler beim Komprimieren des Bildes: $e");
        }
      }

      final fileName = file.name.isNotEmpty ? file.name : 'media_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final extension = fileName.split('.').last.toLowerCase();
      final mediaType = isVideo
          ? MediaType('video', extension == 'mp4' ? 'mp4' : 'quicktime')
          : MediaType('image', (extension == 'png' || extension == 'webp' || extension == 'gif') ? extension : 'jpeg');

      http.MultipartFile multipartFile;

      if (_roomKey != null && _roomKey!.isNotEmpty) {
        try {
          final encryptedBytes = EncryptionHelper.encryptBytes(bytes, _roomKey!);
          multipartFile = http.MultipartFile.fromBytes(
            'file',
            encryptedBytes,
            filename: fileName,
            contentType: mediaType,
          );
        } catch (e) {
          debugPrint("Fehler bei Medien-Verschlüsselung: $e");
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

      try {
        final newRecord = await _pb.collection('messages').create(
          body: {
            'room': widget.roomId,
            'type': isVideo ? 'video' : 'image',
            'sender': myUsername,
          },
          files: [multipartFile],
        );
        globalMessageStream.add(newRecord);
        try {
          await _pb.collection('messages').update(newRecord.id, body: {'updated': DateTime.now().toIso8601String()});
        } catch (_) {}
      } catch (e) {
        debugPrint("Fehler beim Senden von Medium: $e");
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Fehler beim Senden: $e')),
          );
        }
      }
    } catch (e) {
      debugPrint("Fehler beim Auswählen von Medium: $e");
    }
  }

  void _showMediaOptions() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => Container(
        decoration: const BoxDecoration(
          color: Color(0xFF1E1E2E),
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
                  Icon(Icons.attach_file_rounded, color: Color(0xFF6366F1), size: 22),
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
                gradient: const [Color(0xFF6366F1), Color(0xFF8B5CF6)],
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
                gradient: const [Color(0xFF10B981), Color(0xFF059669)],
                title: 'Foto aus Galerie',
                subtitle: 'Bild aus deinen Medien auswählen',
                onTap: () {
                  Navigator.pop(context);
                  _pickAndSendMedia(ImageSource.gallery, false);
                },
              ),
              _buildAttachmentOptionTile(
                icon: Icons.video_library_rounded,
                gradient: const [Color(0xFF06B6D4), Color(0xFF0284C7)],
                title: 'Video aus Galerie',
                subtitle: 'Video aus deinen Medien auswählen',
                onTap: () {
                  Navigator.pop(context);
                  _pickAndSendMedia(ImageSource.gallery, true);
                },
              ),
              _buildAttachmentOptionTile(
                icon: Icons.camera_alt_rounded,
                gradient: const [Color(0xFFF59E0B), Color(0xFFD97706)],
                title: 'Foto aufnehmen',
                subtitle: 'Neues Foto direkt mit Kamera knipsen',
                onTap: () {
                  Navigator.pop(context);
                  _pickAndSendMedia(ImageSource.camera, false);
                },
              ),
              _buildAttachmentOptionTile(
                icon: Icons.videocam_rounded,
                gradient: const [Color(0xFFEF4444), Color(0xFFEC4899)],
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
              ] else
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
                      contacts.removeWhere((c) => (widget.isGroup ? c.id == widget.roomId : EncryptionHelper.deriveRoomId(myContactId, c.id) == widget.roomId));
                      await saveContacts(contacts);

                      final activeChats = prefs.getStringList('active_chats') ?? [];
                      activeChats.removeWhere((id) => (widget.isGroup ? id == widget.roomId : EncryptionHelper.deriveRoomId(myContactId, id) == widget.roomId));
                      await prefs.setStringList('active_chats', activeChats);

                      if (mounted) {
                        Navigator.pop(context); // Close bottom sheet
                        Navigator.pop(context); // Exit chat room screen back to HomeScreen
                      }
                    }
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }



  Widget _buildLockScreen() {
    return Scaffold(
      backgroundColor: const Color(0xFF13131A),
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
                  color: Colors.blueAccent.withOpacity(0.1),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.lock_outline, size: 48, color: Colors.blueAccent),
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
                        List<String> mySavedRoomIds = prefs.getStringList('my_rooms') ?? [];
                        mySavedRoomIds.remove(widget.roomId);
                        await prefs.setStringList('my_rooms', mySavedRoomIds);
                        await prefs.remove('room_pin_${widget.roomId}');
                        await prefs.remove('room_delete_pin_${widget.roomId}');

                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('PIN ungültig!')),
                          );
                          Navigator.pop(context);
                        }
                      } else {
                        _pinInputController.clear();
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('PIN ungültig!')),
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
                    backgroundColor: (_localContact?.isSelf == true || widget.roomId == EncryptionHelper.deriveRoomId(myContactId, myContactId))
                        ? const Color(0xFF6366F1).withValues(alpha: 0.25)
                        : Colors.blueAccent.withValues(alpha: 0.2),
                    child: Icon(
                      (_localContact?.isSelf == true || widget.roomId == EncryptionHelper.deriveRoomId(myContactId, myContactId))
                          ? Icons.bookmark_rounded
                          : (widget.isGroup ? Icons.group_outlined : Icons.person_outline),
                      size: 18,
                      color: (_localContact?.isSelf == true || widget.roomId == EncryptionHelper.deriveRoomId(myContactId, myContactId))
                          ? const Color(0xFF818cf8)
                          : Colors.blueAccent,
                    ),
                  ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(widget.roomName, style: const TextStyle(fontSize: 18, color: Colors.white70)),
                    if (_localContact?.isSelf == true || widget.roomId == EncryptionHelper.deriveRoomId(myContactId, myContactId))
                      const Text('Notizen an mich', style: TextStyle(fontSize: 11, color: Colors.white38)),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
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
                if (text.isNotEmpty) {
                  final keyToUse = _roomKey ?? EncryptionHelper.deriveDeterministicRoomKey(widget.roomId);
                  text = EncryptionHelper.decryptText(text, keyToUse, roomId: widget.roomId);
                }
                final sender = message.getStringValue('sender');
                
                final isMe = isMeSender(sender);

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

                String fileUrl = message.getStringValue('file').isEmpty 
                    ? '' 
                    : _pb.files.getUrl(message, message.getStringValue('file')).toString();

                Widget messageWidget;

                 if (type == 'image') {
                  messageWidget = ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: _roomKey != null
                        ? EncryptedImage(
                            fileUrl: fileUrl,
                            roomKey: _roomKey!,
                            height: 200,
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
                              _showSharePhotoModal(context, imageUrl: fileUrl);
                            },
                            child: Image.network(
                              fileUrl,
                              height: 200,
                              fit: BoxFit.cover,
                              errorBuilder: (context, error, stackTrace) => Container(
                                height: 200,
                                width: 200,
                                color: Colors.black26,
                                child: const Center(
                                  child: Icon(Icons.broken_image, color: Colors.white30, size: 40),
                                ),
                              ),
                            ),
                          ),
                  );
                } else if (type == 'video') {
                  messageWidget = InkWell(
                    onTap: () async {
                      if (fileUrl.isNotEmpty) {
                        if (_roomKey != null) {
                          _playEncryptedVideo(fileUrl);
                        } else {
                          try {
                            await launchUrl(
                              Uri.parse(fileUrl),
                              mode: LaunchMode.externalApplication,
                            );
                          } catch (e) {
                            debugPrint("Fehler beim Abspielen des Videos: $e");
                          }
                        }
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
                  messageWidget = TaskCardWidget(textPayload: text, fileUrl: fileUrl, roomKey: _roomKey);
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
                            color: isMe ? Theme.of(context).colorScheme.primaryContainer : const Color(0xFF2A2A3A),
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
                  color: Theme.of(context).colorScheme.primaryContainer.withOpacity(0.3),
                  child: Row(
                    children: [
                      const Icon(Icons.edit, size: 16, color: Colors.grey),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Nachricht bearbeiten',
                          style: TextStyle(color: Colors.grey, fontSize: 13, fontWeight: FontWeight.bold),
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
              Padding(
                padding: const EdgeInsets.all(16.0),
                child: Row(
                  children: [
                    IconButton(icon: const Icon(Icons.attach_file), onPressed: _showMediaOptions),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _messageController,
                        decoration: InputDecoration(
                          hintText: 'Nachricht oder Link...',
                          filled: true,
                          fillColor: const Color(0xFF1E1E2E),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _messageController.text.trim().isEmpty && _editingMessage == null
                        ? IconButton.filled(
                            onPressed: _toggleRecording,
                            icon: Icon(_isRecording ? Icons.stop : Icons.mic),
                            style: IconButton.styleFrom(
                              backgroundColor: _isRecording ? Colors.red : Theme.of(context).colorScheme.primary,
                            ),
                          )
                        : IconButton.filled(
                            onPressed: _sendTextMessage,
                            icon: Icon(_editingMessage != null ? Icons.check : Icons.send),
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
        widget.onScanSuccess(scannedValue);
        Navigator.pop(context);
        break;
      }
    }
  }

  void _scanFromGallery() async {
    final ImagePicker picker = ImagePicker();
    final XFile? pickedFile = await picker.pickImage(source: ImageSource.gallery, maxWidth: 800, maxHeight: 800);
    if (pickedFile == null) return;
    
    try {
      final BarcodeCapture? capture = await controller.analyzeImage(pickedFile.path);
      if (capture != null && capture.barcodes.isNotEmpty) {
        final code = capture.barcodes.first.rawValue ?? '';
        if (code.isNotEmpty && !_hasScanned) {
          setState(() {
            _hasScanned = true;
          });
          widget.onScanSuccess(code);
          if (mounted) Navigator.pop(context);
          return;
        }
      }
      throw Exception("Code nicht im Bild gefunden");
    } catch (_) {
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
          widget.onScanSuccess(scannedId);
          if (mounted) Navigator.pop(context);
        } else {
          throw Exception("Code leer.");
        }
      } catch (e) {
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
              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.yellowAccent),
            ),
          )
        : IconButton(
            icon: Icon(_isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled, size: 36),
            color: _decryptError != null ? Colors.redAccent : Colors.yellowAccent,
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
    const AndroidNotificationChannel channel = AndroidNotificationChannel(
      'adlos_chat_notifications_v4',
      'Adlos',
      description: 'Pop-up Benachrichtigungen für neue Chat-Nachrichten',
      importance: Importance.max,
      playSound: true,
      enableVibration: true,
    );

    const AndroidNotificationChannel foregroundChannel = AndroidNotificationChannel(
      'adlos_foreground_service',
      'Adlos Hintergrunddienst',
      description: 'Hintergrund-Synchronisation für neue Nachrichten',
      importance: Importance.low,
      playSound: false,
      enableVibration: false,
    );

    await androidImplementation.createNotificationChannel(channel);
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
          bgNotifiedMessageIds.add(msgId);

          final sender = e.record!.getStringValue('sender');
          debugPrint("DEBUG_NOTIF_BG: SSE Event empfangen von $url: ${e.action} - Room: ${e.record?.getStringValue('room')} - Sender: $sender");
          // Reload SharedPreferences in the background isolate to get latest keys/contacts
          final prefs = await SharedPreferences.getInstance();
          await prefs.reload();
          
          final currentBgUsername = prefs.getString('username') ?? "";
          if (sender == currentBgUsername) return;

          try {
            final roomId = e.record!.getStringValue('room');
            final type = e.record!.getStringValue('type');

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

            String roomName = 'Chat';
            try {
              final room = await client.collection('rooms').getOne(roomId);
              roomName = room.getStringValue('name');
            } catch (_) {
              final prefs = await SharedPreferences.getInstance();
              final contactsJson = prefs.getString('contacts_list') ?? '[]';
              final List<dynamic> decoded = jsonDecode(contactsJson);
              final bgMyContactId = prefs.getString('my_contact_id') ?? '';
              final matched = decoded.firstWhere((c) {
                final cId = c['id']?.toString() ?? '';
                final isGroup = c['is_group'] == true;
                if (isGroup) {
                  return cId == roomId;
                } else {
                  final expectedRoomId = EncryptionHelper.deriveRoomId(bgMyContactId, cId);
                  return expectedRoomId == roomId;
                }
              }, orElse: () => null);
              if (matched != null) {
                roomName = matched['name'] ?? sender;
                final contactId = matched['id']?.toString();
                if (contactId != null && contactId.isNotEmpty) {
                  final activeIds = prefs.getStringList('active_chats') ?? [];
                  if (!activeIds.contains(contactId)) {
                    activeIds.add(contactId);
                    await prefs.setStringList('active_chats', activeIds);
                  }
                }
              } else {
                roomName = sender;
              }
            }

            final typeVal = e.record!.getStringValue('type');
            String content = 'Neue Nachricht';
            if (typeVal == 'text' || typeVal == 'link') {
              final rawText = e.record!.getStringValue('text');
              final roomKey = await EncryptionHelper.getRoomKey(roomId);
              if (rawText.isNotEmpty) {
                content = EncryptionHelper.decryptText(rawText, roomKey);
              }
            } else if (typeVal == 'task') {
              final rawText = e.record!.getStringValue('text');
              final roomKey = await EncryptionHelper.getRoomKey(roomId);
              String taskTitle = 'Aufgabe / Termin';
              if (rawText.isNotEmpty) {
                try {
                  final decrypted = EncryptionHelper.decryptText(rawText, roomKey);
                  final taskMap = jsonDecode(decrypted);
                  taskTitle = taskMap['title'] ?? 'Aufgabe / Termin';
                  await saveIncomingTaskForCalendar(taskMap, e.record!.id, sender);
                } catch (_) {}
              }
              content = '📌 Aufgabe: $taskTitle';
            }
            if (typeVal == 'image') content = '📷 Foto';
            if (typeVal == 'video') content = '🎥 Video';
            if (typeVal == 'audio') content = '🎤 Sprachnachricht';

            debugPrint("DEBUG_NOTIF_BG: Versuche bgNotifications.show für Raum $roomId, Name: $roomName...");
            try {
              final AndroidNotificationDetails androidPlatformChannelSpecifics =
                  AndroidNotificationDetails(
                'adlos_chat_notifications_v5',
                'Adlos Nachrichten',
                channelDescription: 'Benachrichtigungen für neue Adlos Nachrichten und Termine',
                importance: Importance.max,
                priority: Priority.high,
                icon: 'launcher_icon',
                playSound: true,
                enableVibration: true,
                vibrationPattern: Int64List.fromList([0, 500, 250, 500]),
              );
              
              await bgNotifications.show(
                DateTime.now().millisecondsSinceEpoch ~/ 1000,
                'Adlos: $roomName ($sender)',
                content,
                NotificationDetails(android: androidPlatformChannelSpecifics),
                payload: jsonEncode({'roomId': roomId, 'roomName': roomName}),
              );
              debugPrint("DEBUG_NOTIF_BG: bgNotifications.show erfolgreich ausgeführt.");
            } catch (errShow) {
              debugPrint("DEBUG_NOTIF_BG ERROR: Fehler bei bgNotifications.show: $errShow");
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
                  : Image.network(
                      imageUrl!,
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
      final result = await _pb.collection('messages').getFullList(
        filter: 'room = "${widget.roomId}" && (type = "image" || type = "video")',
        sort: '-created',
      );
      if (mounted) {
        setState(() {
          _mediaMessages = result;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint("Fehler beim Laden der Galerie: $e");
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _playEncryptedVideo(String url) async {
    if (widget.roomKey == null) {
      try {
        await launchUrl(
          Uri.parse(url),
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

    try {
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

      await launchUrl(
        Uri.file(localFile.path),
        mode: LaunchMode.externalApplication,
      );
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
      backgroundColor: const Color(0xFF13131A),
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
              style: TextStyle(fontSize: 12, color: Colors.blueAccent.withOpacity(0.8)),
            ),
          ],
        ),
        backgroundColor: const Color(0xFF1E1E2E),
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
                                      color: const Color(0xFF1E1E2E),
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
                                            Icon(Icons.play_circle_fill, size: 10, color: Colors.blueAccent),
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
    backgroundColor: const Color(0xFF1E1E2E),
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
                        activeColor: Colors.deepPurpleAccent,
                        checkColor: Colors.white,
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
                      backgroundColor: Colors.deepPurpleAccent,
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

      final targetRoomId = contact.isGroup ? contact.id : EncryptionHelper.deriveRoomId(myContactId, contact.id);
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
      if (!kIsWeb) {
        final urlBytes = utf8.encode(widget.fileUrl);
        final urlHash = sha256.convert(urlBytes).toString();
        final tempDir = await getTemporaryDirectory();
        final localFile = File('${tempDir.path}/decrypted_$urlHash.jpg');

        if (await localFile.exists()) {
          if (mounted) {
            setState(() {
              _decryptedFile = localFile;
              _isLoading = false;
            });
          }
          return;
        }
      }

      final response = await http.get(Uri.parse(widget.fileUrl));
      if (response.statusCode != 200) {
        throw Exception('Download failed: ${response.statusCode}');
      }

      final decryptedBytes = EncryptionHelper.decryptBytes(response.bodyBytes, widget.roomKey);

      if (!kIsWeb) {
        try {
          final urlBytes = utf8.encode(widget.fileUrl);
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
              )
            : Image.file(
                _decryptedFile!,
                height: widget.height,
                fit: widget.fit,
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
  DateTime? _selectedDate;
  TimeOfDay? _selectedTime;
  List<Contact> _availableContacts = [];
  final Set<String> _selectedContactIds = {};
  File? _selectedPhoto;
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

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final XFile? file = await picker.pickImage(source: source, imageQuality: 80);
      if (file != null) {
        final photoFile = File(file.path);
        if (await photoFile.exists()) {
          if (mounted) {
            setState(() {
              _selectedPhoto = photoFile;
            });
          }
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

    final List<String> missingFields = [];
    if (_selectedContactIds.isEmpty) missingFields.add('Person(en)');
    if (_selectedDate == null) missingFields.add('Datum');
    if (_selectedTime == null) missingFields.add('Uhrzeit');
    if (title.isEmpty) missingFields.add('Name der Aufgabe / des Termins');

    if (missingFields.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Bitte fülle folgende Pflichtfelder aus: ${missingFields.join(', ')}'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    setState(() => _isSending = true);

    try {
      final selectedContacts = _availableContacts.where((c) => _selectedContactIds.contains(c.id)).toList();
      final assignedNames = selectedContacts.map((c) => c.name).toList();

      final dateStr = '${_selectedDate!.year}-${_selectedDate!.month.toString().padLeft(2, '0')}-${_selectedDate!.day.toString().padLeft(2, '0')}';
      final timeStr = '${_selectedTime!.hour.toString().padLeft(2, '0')}:${_selectedTime!.minute.toString().padLeft(2, '0')}';

      final Map<String, dynamic> taskPayload = {
        'type': 'task',
        'title': title,
        'date': dateStr,
        'time': timeStr,
        'assignedTo': assignedNames,
        'assignedToIds': _selectedContactIds.toList(),
        'hasPhoto': _selectedPhoto != null,
      };

      final jsonString = jsonEncode(taskPayload);
      String textToSend = jsonString;
      if (widget.roomKey != null) {
        textToSend = EncryptionHelper.encryptText(jsonString, widget.roomKey!);
      }

      http.MultipartFile? multipartFile;
      File? tempEncryptedFile;

      if (_selectedPhoto != null) {
        try {
          final timestamp = DateTime.now().millisecondsSinceEpoch;
          if (widget.roomKey != null) {
            final bytes = await _selectedPhoto!.readAsBytes();
            final encryptedBytes = EncryptionHelper.encryptBytes(bytes, widget.roomKey!);
            final tempDir = await getTemporaryDirectory();
            tempEncryptedFile = File('${tempDir.path}/encrypted_task_photo_$timestamp.jpg');
            await tempEncryptedFile.writeAsBytes(encryptedBytes);
            multipartFile = await http.MultipartFile.fromPath('file', tempEncryptedFile.path, filename: 'task_photo_$timestamp.jpg');
          } else {
            multipartFile = await http.MultipartFile.fromPath('file', _selectedPhoto!.path, filename: 'task_photo_$timestamp.jpg');
          }
        } catch (e) {
          debugPrint("Fehler bei Foto-Verschlüsselung: $e");
          multipartFile = await http.MultipartFile.fromPath('file', _selectedPhoto!.path, filename: 'task_photo_${DateTime.now().millisecondsSinceEpoch}.jpg');
        }
      }

      final newRecord = await widget.pb.collection('messages').create(
        body: {
          'room': widget.roomId,
          'type': 'task',
          'text': textToSend,
          'sender': myUsername,
        },
        files: multipartFile != null ? [multipartFile] : [],
      );

      globalMessageStream.add(newRecord);
      try {
        await widget.pb.collection('messages').update(newRecord.id, body: {'updated': DateTime.now().toIso8601String()});
      } catch (_) {}

      if (tempEncryptedFile != null) {
        try { await tempEncryptedFile.delete(); } catch (_) {}
      }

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
    final timeDisplay = _selectedTime == null
        ? 'Uhrzeit auswählen *'
        : '${_selectedTime!.hour.toString().padLeft(2, '0')}:${_selectedTime!.minute.toString().padLeft(2, '0')} Uhr';

    return AlertDialog(
      backgroundColor: const Color(0xFF1E1E2E),
      title: const Row(
        children: [
          Icon(Icons.event_available, color: Colors.blueAccent),
          SizedBox(width: 8),
          Text('Aufgabe / Termin zuweisen', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        ],
      ),
      content: SingleChildScrollView(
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
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.calendar_today, size: 18),
                    label: Text(dateDisplay, style: const TextStyle(fontSize: 12)),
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
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.access_time, size: 18),
                    label: Text(timeDisplay, style: const TextStyle(fontSize: 12)),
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
              ],
            ),
            const SizedBox(height: 16),
            const Text(
              'Foto hinzufügen (optional)',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.grey),
            ),
            const SizedBox(height: 6),
            if (_selectedPhoto != null)
              Stack(
                alignment: Alignment.topRight,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.file(
                      _selectedPhoto!,
                      height: 120,
                      width: double.infinity,
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stackTrace) => Container(
                        height: 120,
                        width: double.infinity,
                        color: Colors.black26,
                        child: const Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.broken_image, color: Colors.white30, size: 32),
                              SizedBox(height: 4),
                              Text('Vorschau nicht verfügbar', style: TextStyle(color: Colors.white30, fontSize: 12)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const CircleAvatar(
                      backgroundColor: Colors.black54,
                      child: Icon(Icons.close, color: Colors.white, size: 18),
                    ),
                    onPressed: () => setState(() => _selectedPhoto = null),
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
      actions: [
        TextButton(
          onPressed: _isSending ? null : () => Navigator.pop(context),
          child: const Text('Abbrechen'),
        ),
        FilledButton.icon(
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

  const TaskCardWidget({
    super.key,
    required this.textPayload,
    required this.fileUrl,
    required this.roomKey,
  });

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
    final List assignedTo = taskData['assignedTo'] is List ? taskData['assignedTo'] : [];

    String dateFormatted = date;
    if (date.isNotEmpty) {
      final parts = date.split('-');
      if (parts.length == 3) {
        dateFormatted = '${parts[2]}.${parts[1]}.${parts[0]}';
      }
    }

    return Container(
      width: 260,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E2E),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.blueAccent.withValues(alpha: 0.5), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.blueAccent.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.event_available, color: Colors.blueAccent, size: 20),
              ),
              const SizedBox(width: 8),
              const Text(
                'AUFGABE / TERMIN',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.blueAccent, letterSpacing: 1),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
          ),
          const SizedBox(height: 8),
          if (dateFormatted.isNotEmpty || time.isNotEmpty)
            Row(
              children: [
                const Icon(Icons.calendar_today, size: 14, color: Colors.grey),
                const SizedBox(width: 4),
                Text(
                  '$dateFormatted ${time.isNotEmpty ? '• $time Uhr' : ''}',
                  style: const TextStyle(fontSize: 13, color: Colors.white70),
                ),
              ],
            ),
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
          if (fileUrl.isNotEmpty) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: roomKey != null
                  ? EncryptedImage(fileUrl: fileUrl, roomKey: roomKey!, height: 140)
                  : Image.network(fileUrl, height: 140, width: double.infinity, fit: BoxFit.cover),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.blueAccent,
                side: const BorderSide(color: Colors.blueAccent),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                padding: const EdgeInsets.symmetric(vertical: 8),
              ),
              icon: const Icon(Icons.calendar_month, size: 16),
              label: const Text('In AdlosCal öffnen', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
              onPressed: () async {
                final String uriStr = 'adloscal://add_task?title=${Uri.encodeComponent(title)}&date=$date&time=$time&persons=${Uri.encodeComponent(assignedTo.join(','))}';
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