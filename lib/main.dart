import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pocketbase/pocketbase.dart';
import 'ha_service.dart';
import 'encryption_helper.dart';
import 'package:qr_flutter/qr_flutter.dart';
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
import 'package:http/io_client.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'dart:ui';
import 'dart:convert';
import 'dart:async';
import 'package:http_parser/http_parser.dart';
import 'package:flutter/gestures.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
final StreamController<RecordModel> globalMessageStream = StreamController<RecordModel>.broadcast();
final StreamController<RecordModel> globalRoomStream = StreamController<RecordModel>.broadcast();

void _handleNotificationTap(String payload) async {
  try {
    final data = jsonDecode(payload);
    final roomId = data['roomId'];
    final roomName = data['roomName'];
    if (roomId != null && roomName != null) {
      navigatorKey.currentState?.push(
        MaterialPageRoute(
            builder: (context) =>
                ChatRoomScreen(roomId: roomId, roomName: roomName)),
      );
    }
  } catch (e) {
    debugPrint("Notification Tap Error: $e");
  }
}

String serverUrl = 'https://beetec.org';

PocketBase pb = PocketBase(
  serverUrl,
  httpClientFactory: () {
    final innerClient = HttpClient()
      ..badCertificateCallback = (X509Certificate cert, String host, int port) => true;
    return IOClient(innerClient);
  },
);
final FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin =
    FlutterLocalNotificationsPlugin();

String myUsername = "";

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  
  final prefs = await SharedPreferences.getInstance();
  serverUrl = prefs.getString('server_url') ?? 'https://beetec.org';
  pb = PocketBase(
    serverUrl,
    httpClientFactory: () {
      final innerClient = HttpClient()
        ..badCertificateCallback = (X509Certificate cert, String host, int port) => true;
      return IOClient(innerClient);
    },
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
        'chad_chat_notifications_v2',
        'CHAD Chat',
        description: 'Pop-up Benachrichtigungen für neue Chat-Nachrichten',
        importance: Importance.max,
        playSound: true,
      );

      final AndroidFlutterLocalNotificationsPlugin? androidImplementation =
          flutterLocalNotificationsPlugin.resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      
      if (androidImplementation != null) {
        await androidImplementation.createNotificationChannel(channel);
        await androidImplementation.requestNotificationsPermission();
      }
    } catch (e) {
      debugPrint("Benachrichtigungen Fehler: $e");
    }
  }

  myUsername = prefs.getString('username') ?? "";

  if (isAndroid) {
    try {
      await initializeBackgroundService();
    } catch (e) {
      debugPrint("Service Start Fehler: $e");
    }
  }

  runApp(FamilyChatApp(initialRoutePayload: initialRoutePayload));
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
      title: 'CHAD',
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

  void _saveName() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('username', name);
    myUsername = name;

    if (mounted) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (context) => const HomeScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const ChadLogo(fontSize: 40),
            const SizedBox(height: 24),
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
          ],
        ),
      ),
    );
  }
}

// --- CHAD 3D LOGO ---
class ChadLogo extends StatelessWidget {
  final double fontSize;
  const ChadLogo({super.key, this.fontSize = 28});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _build3DLetter('C'),
        _build3DLetter('H'),
        _buildALetter(),
        _build3DLetter('D'),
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
  final _roomNameController = TextEditingController();
  bool _isListeningToGlobalMessages = false;
  Map<String, int> unreadCounts = {};
  bool _haChatEnabled = true;

  void _loadHAChatSetting() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _haChatEnabled = prefs.getBool('ha_chat_enabled') ?? true;
      });
    }
  }

  void _loadUnreadCounts() async {
    final prefs = await SharedPreferences.getInstance();
    Map<String, int> newCounts = {};
    for (final room in rooms) {
      final lastReadStr = prefs.getString('last_read_${room.id}');
      if (lastReadStr != null) {
        try {
          final result = await pb.collection('messages').getList(
            page: 1,
            perPage: 1,
            filter: 'room="${room.id}" && created > "$lastReadStr"',
          );
          newCounts[room.id] = result.totalItems;
        } catch (e) {
          debugPrint('Fehler beim Laden der ungelesenen Nachrichten: $e');
        }
      } else {
        newCounts[room.id] = 0;
      }
    }
    if (mounted) setState(() { unreadCounts = newCounts; });
  }

  StreamSubscription<dynamic>? _haGlobalMessageSubscription;

  @override
  void initState() {
    super.initState();
    _loadHAChatSetting();
    WidgetsBinding.instance.addObserver(this);
    _initPocketBaseConnection();

    final isAndroid = !kIsWeb && Platform.isAndroid;
    if (isAndroid) {
      _haGlobalMessageSubscription = FlutterBackgroundService().on('ha_message_received').listen((event) {
        if (event != null) {
          final record = RecordModel(
            id: event['id'] ?? '',
            created: event['created'] ?? '',
            data: {
              'room': event['room'] ?? '',
              'text': event['text'] ?? '',
              'type': event['type'] ?? '',
              'sender': event['sender'] ?? '',
              'file': event['file'] ?? '',
            },
          );
          globalMessageStream.add(record);

          if (mounted) {
            setState(() {
              unreadCounts['home_assistant_local'] = (unreadCounts['home_assistant_local'] ?? 0) + 1;
            });
          }
        }
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _closePocketBaseConnection();
    _haGlobalMessageSubscription?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      debugPrint("App wieder im Vordergrund. Aktualisiere Verbindung...");
      _initPocketBaseConnection();
    }
  }

  // FIX 1: await vor initializeBackgroundService() entfernt, in main.dart verschoben
  void _initPocketBaseConnection() async {
    _loadRooms();
    
    _closePocketBaseConnection();

    try {
      pb.collection('rooms').subscribe('*', (e) {
        if (e.record != null) {
          globalRoomStream.add(e.record!);
        }
        _loadRooms();
      }).catchError((e) {
        debugPrint("Rooms subscription error: $e");
      });

      if (!_isListeningToGlobalMessages) {
        _startGlobalMessageListener();
      }
    } catch (e) {
      debugPrint("PocketBase Abo-Fehler: $e");
    }
  }

  void _closePocketBaseConnection() {
    try {
      pb.collection('rooms').unsubscribe('*');
      pb.collection('messages').unsubscribe('*');
      _isListeningToGlobalMessages = false;
    } catch (_) {}
  }

  void _loadRooms() async {
    try {
      final result = await pb.collection('rooms').getFullList(sort: '-created');
      final prefs = await SharedPreferences.getInstance();
      List<String> mySavedRoomIds = prefs.getStringList('my_rooms') ?? [];

      setState(() {
        rooms = result.where((room) => mySavedRoomIds.contains(room.id)).toList();
      });
      _loadUnreadCounts();
    } catch (e) {
      debugPrint("Fehler beim Laden der Räume: $e");
    }
  }

  void _saveRoomLocally(String roomId) async {
    final prefs = await SharedPreferences.getInstance();
    List<String> mySavedRoomIds = prefs.getStringList('my_rooms') ?? [];
    if (!mySavedRoomIds.contains(roomId)) {
      mySavedRoomIds.add(roomId);
      await prefs.setStringList('my_rooms', mySavedRoomIds);
      _loadRooms();
    }
  }

  void _startGlobalMessageListener() {
    _isListeningToGlobalMessages = true;
    try {
      pb.collection('messages').subscribe('*', (e) async {
        if (e.action == 'create' && e.record != null) {
          globalMessageStream.add(e.record!);
          final incomingRoomId = e.record!.getStringValue('room');
          final sender = e.record!.getStringValue('sender');

          if (sender == myUsername) return;
          
          final room = rooms.firstWhere((r) => r.id == incomingRoomId, orElse: () => RecordModel());

          if (room.id.isNotEmpty) {
            // Unread Count hochzählen, da wir eine neue Nachricht erhalten haben
            if (mounted) {
              setState(() {
                unreadCounts[incomingRoomId] = (unreadCounts[incomingRoomId] ?? 0) + 1;
              });
            }

            final roomName = room.getStringValue('name');
            final type = e.record!.getStringValue('type');
            String content = 'Neue Nachricht';

            if (type == 'text' || type == 'link') {
              content = e.record!.getStringValue('text');
            } else if (type == 'image') {
              content = '📷 Foto';
            } else if (type == 'video') {
              content = '🎥 Video';
            } else if (type == 'audio') {
              content = '🎤 Sprachnachricht';
            }

            _triggerLocalNotification('$roomName ($sender)', content, incomingRoomId, roomName);
          }
        }
      });
    } catch (e) {
      _isListeningToGlobalMessages = false;
    }
  }

  void _triggerLocalNotification(String title, String body, String roomId, String roomName) async {
    final prefs = await SharedPreferences.getInstance();
    final roomKey = prefs.getString('room_key_$roomId');
    String displayBody = body;
    if (roomKey != null && body.isNotEmpty) {
      displayBody = EncryptionHelper.decryptText(body, roomKey);
    }

    const AndroidNotificationDetails androidPlatformChannelSpecifics =
        AndroidNotificationDetails(
      'chad_chat_notifications_v2',
      'CHAD Chat',
      importance: Importance.max,
      priority: Priority.high,
      playSound: true,
      enableVibration: true,
    );
    
    const NotificationDetails platformChannelSpecifics =
        NotificationDetails(android: androidPlatformChannelSpecifics);
        
    await flutterLocalNotificationsPlugin.show(
      DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'CHAD: $title',
      displayBody,
      platformChannelSpecifics,
      payload: jsonEncode({'roomId': roomId, 'roomName': roomName}),
    );
  }

  void _createNewRoom(bool isEncrypted) async {
    if (_roomNameController.text.trim().isEmpty) return;

    try {
      final record = await pb.collection('rooms').create(body: {
        'name': _roomNameController.text.trim(),
      });
      
      if (isEncrypted) {
        final generatedKey = EncryptionHelper.generateRandomKey();
        await EncryptionHelper.saveRoomKey(record.id, generatedKey);
      }

      _roomNameController.clear();
      if (mounted) Navigator.pop(context);
      
      _saveRoomLocally(record.id);
      _openRoom(record.id, record.getStringValue('name'));
    } catch (e) {
      debugPrint("Fehler: $e");
    }
  }

  void _openRoom(String roomId, String roomName) async {
    if (mounted) {
      setState(() {
        unreadCounts[roomId] = 0;
      });
    }

    if (mounted) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => ChatRoomScreen(roomId: roomId, roomName: roomName)),
      );
      _loadRooms();
    }
  }

  void _showCreateRoomDialog() {
    bool isEncrypted = true;
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setStateDialog) => AlertDialog(
          title: const Text('Neuen Raum erstellen'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _roomNameController,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Name des Raums', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                title: const Text('Ende-zu-Ende-Verschlüsselung'),
                value: isEncrypted,
                onChanged: (val) {
                  setStateDialog(() {
                    isEncrypted = val ?? false;
                  });
                },
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
            FilledButton(
              onPressed: () => _createNewRoom(isEncrypted),
              child: const Text('Erstellen'),
            ),
          ],
        ),
      ),
    );
  }

  void _scanQRCode() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => QRScannerScreen(
          onScanSuccess: (scannedData) async {
            String targetRoomId = scannedData.trim();
            String? encryptionKey;

            if (scannedData.startsWith('chad://join')) {
              try {
                final uri = Uri.parse(scannedData);
                targetRoomId = uri.queryParameters['room'] ?? scannedData;
                encryptionKey = uri.queryParameters['key'];
              } catch (e) {
                debugPrint("Error parsing QR URI: $e");
              }
            }

            try {
              final room = await pb.collection('rooms').getOne(targetRoomId);

              if (encryptionKey != null) {
                await EncryptionHelper.saveRoomKey(room.id, encryptionKey);
              }

              _saveRoomLocally(room.id);
              _openRoom(room.id, room.getStringValue('name'));
            } catch (e) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Raum nicht gefunden!')));
              }
            }
          },
        ),
      ),
    );
  }

  void _showSettingsDialog() async {
    final prefs = await SharedPreferences.getInstance();
    final haUrl = prefs.getString('ha_url') ?? '';
    final haToken = prefs.getString('ha_token') ?? '';
    final haAgentId = prefs.getString('ha_agent_id') ?? 'conversation.google_ai_conversation';
    bool localHaChatEnabled = prefs.getBool('ha_chat_enabled') ?? true;

    final TextEditingController urlController = TextEditingController(text: serverUrl);
    final TextEditingController haUrlController = TextEditingController(text: haUrl);
    final TextEditingController haTokenController = TextEditingController(text: haToken);
    final TextEditingController haAgentController = TextEditingController(text: haAgentId);

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setStateDialog) => AlertDialog(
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
                  decoration: const InputDecoration(labelText: 'Server URL (z.B. https://beetec.org)', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 12),
                CheckboxListTile(
                  title: const Text('Home Assistant Chat anzeigen'),
                  value: localHaChatEnabled,
                  onChanged: (val) {
                    setStateDialog(() {
                      localHaChatEnabled = val ?? false;
                    });
                  },
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                ),
                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 16),
                const Text('Home Assistant API', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                const SizedBox(height: 8),
                TextField(
                  controller: haUrlController,
                  decoration: const InputDecoration(labelText: 'Home Assistant URL', hintText: 'https://xyz.org', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: haTokenController,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Access Token (LLAT)', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: haAgentController,
                  decoration: const InputDecoration(labelText: 'Conversation Agent ID', hintText: 'conversation.google_ai_conversation', border: OutlineInputBorder()),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
            FilledButton(
              onPressed: () async {
                final newUrl = urlController.text.trim();
                final newHaUrl = haUrlController.text.trim();
                final newHaToken = haTokenController.text.trim();
                final newHaAgentId = haAgentController.text.trim();

                final prefs = await SharedPreferences.getInstance();
                await prefs.setString('ha_url', newHaUrl);
                await prefs.setString('ha_token', newHaToken);
                await prefs.setString('ha_agent_id', newHaAgentId);
                await prefs.setBool('ha_chat_enabled', localHaChatEnabled);

                if (mounted) {
                  setState(() {
                    _haChatEnabled = localHaChatEnabled;
                  });
                }

                if (newUrl.isNotEmpty && newUrl != serverUrl) {
                  await prefs.setString('server_url', newUrl);
                  serverUrl = newUrl;
                  
                  _closePocketBaseConnection();
                  pb = PocketBase(
                    serverUrl,
                    httpClientFactory: () {
                      final innerClient = HttpClient()
                        ..badCertificateCallback = (X509Certificate cert, String host, int port) => true;
                      return IOClient(innerClient);
                    },
                  );
                  _initPocketBaseConnection();
                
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
              }
              if (mounted) Navigator.pop(context);
            },
            child: const Text('Speichern'),
          ),
        ],
      ),
    ),
  );
}

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const ChadLogo(fontSize: 32),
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
      body: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: rooms.length + (_haChatEnabled ? 1 : 0),
        itemBuilder: (context, index) {
          if (_haChatEnabled && index == 0) {
            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                leading: CircleAvatar(
                  backgroundColor: const Color(0xFF03A9F4).withOpacity(0.2),
                  child: const Icon(Icons.home, color: Color(0xFF03A9F4)),
                ),
                title: const Text('Home Assistant', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                subtitle: const Text('Direkte API-Verbindung', style: TextStyle(color: Colors.grey, fontSize: 13)),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if ((unreadCounts['home_assistant_local'] ?? 0) > 0)
                      Container(
                        padding: const EdgeInsets.all(6),
                        margin: const EdgeInsets.only(right: 8),
                        decoration: const BoxDecoration(
                          color: Colors.red,
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          '${unreadCounts['home_assistant_local']}',
                          style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ),
                    const Icon(Icons.arrow_forward_ios, size: 16),
                  ],
                ),
                onTap: () => _openRoom('home_assistant_local', 'Home Assistant'),
              ),
            );
          }

          final room = rooms[index - (_haChatEnabled ? 1 : 0)];
          final iconName = room.getStringValue('icon');
          final iconUrl = iconName.isEmpty ? '' : pb.files.getUrl(room, iconName).toString();

          return Card(
            margin: const EdgeInsets.only(bottom: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              leading: CircleAvatar(
                backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                backgroundImage: iconUrl.isNotEmpty ? NetworkImage(iconUrl) : null,
                child: iconUrl.isEmpty ? const Icon(Icons.groups, color: Colors.white) : null,
              ),
              title: Text(room.getStringValue('name'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if ((unreadCounts[room.id] ?? 0) > 0)
                    Container(
                      padding: const EdgeInsets.all(6),
                      margin: const EdgeInsets.only(right: 8),
                      decoration: const BoxDecoration(
                        color: Colors.red,
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        '${unreadCounts[room.id]}',
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                      ),
                    ),
                  const Icon(Icons.arrow_forward_ios, size: 16),
                ],
              ),
              onTap: () => _openRoom(room.id, room.getStringValue('name')),
            ),
          );
        },
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _scanQRCode,
                  icon: const Icon(Icons.qr_code_scanner),
                  label: const Text('Code scannen'),
                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _showCreateRoomDialog,
                  icon: const Icon(Icons.add),
                  label: const Text('Neuer Raum'),
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// --- CHATRAUM SCREEN ---
class ChatRoomScreen extends StatefulWidget {
  final String roomId;
  final String roomName;

  const ChatRoomScreen({super.key, required this.roomId, required this.roomName});

  @override
  State<ChatRoomScreen> createState() => _ChatRoomScreenState();
}

class _ChatRoomScreenState extends State<ChatRoomScreen> {
  List<RecordModel> messages = [];
  final _messageController = TextEditingController();
  RecordModel? _roomRecord;
  StreamSubscription<RecordModel>? _messageSubscription;
  StreamSubscription<RecordModel>? _roomSubscription;
  Timer? _pollingTimer;
  String? _haToken;
  String? _roomKey;
  bool _isUnlocked = true;
  final _pinInputController = TextEditingController();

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
    if (widget.roomId == 'home_assistant_local') {
      final creds = await HAService.getCredentials();
      if (mounted) {
        setState(() {
          _haToken = creds['token'];
        });
      }
      return;
    }
    try {
      final record = await pb.collection('rooms').getOne(widget.roomId);
      if (mounted) setState(() { _roomRecord = record; });
    } catch (e) {
      debugPrint("Fehler beim Laden des Raums: $e");
    }
  }

  @override
  void initState() {
    super.initState();
    _checkPinProtection();
    _loadRoomKey();
    _loadMessages();
    _loadRoomDetails();
    _loadQuickActions();
    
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
            if (!messages.any((m) => m.id == record.id)) {
              messages.insert(0, record);
            }
          });
        }
      }
    });

    if (widget.roomId != 'home_assistant_local') {
      _roomSubscription = globalRoomStream.stream.listen((record) {
        if (record.id == widget.roomId) {
          _loadRoomDetails();
        }
      });
    }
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

  void _loadMessages() async {
    if (widget.roomId == 'home_assistant_local') {
      final localMsgs = await HAService.getLocalMessages();
      if (mounted) {
        setState(() {
          messages = localMsgs.map((m) {
            return RecordModel(
              id: m['id'] ?? '',
              created: m['created'] ?? '',
              data: {
                'room': m['room'] ?? '',
                'text': m['text'] ?? '',
                'type': m['type'] ?? '',
                'sender': m['sender'] ?? '',
                'file': m['file'] ?? '',
              },
            );
          }).toList();
        });
      }
      return;
    }

    try {
      final result = await pb.collection('messages').getList(filter: 'room = "${widget.roomId}"', sort: '-created');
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

  void _sendTextMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty) return;

    if (widget.roomId == 'home_assistant_local') {
      _messageController.clear();
      final nowStr = DateTime.now().toUtc().toIso8601String();
      final userMsgMap = {
        'id': DateTime.now().millisecondsSinceEpoch.toString(),
        'room': 'home_assistant_local',
        'text': text,
        'type': 'text',
        'sender': myUsername,
        'created': nowStr,
      };

      final localMsgs = await HAService.getLocalMessages();
      localMsgs.insert(0, userMsgMap);
      await HAService.saveLocalMessages(localMsgs);
      _loadMessages();

      final responseText = await HAService.processConversationText(text);

      final responseMsgMap = {
        'id': (DateTime.now().millisecondsSinceEpoch + 1).toString(),
        'room': 'home_assistant_local',
        'text': responseText,
        'type': 'text',
        'sender': 'Home Assistant',
        'created': DateTime.now().toUtc().toIso8601String(),
      };

      final localMsgsUpdated = await HAService.getLocalMessages();
      localMsgsUpdated.insert(0, responseMsgMap);
      await HAService.saveLocalMessages(localMsgsUpdated);
      _loadMessages();
      return;
    }

    final isLink = text.startsWith('http://') || text.startsWith('https://');
    _messageController.clear();

    String textToSend = text;
    if (_roomKey != null) {
      textToSend = EncryptionHelper.encryptText(text, _roomKey!);
    }

    final newRecord = await pb.collection('messages').create(body: {
      'room': widget.roomId,
      'text': textToSend,
      'type': isLink ? 'link' : 'text',
      'sender': myUsername,
    });
    globalMessageStream.add(newRecord);
  }

  bool _isRecording = false;
  final _audioRecorder = AudioRecorder();

  void _toggleRecording() async {
    if (_isRecording) {
      final path = await _audioRecorder.stop();
      setState(() => _isRecording = false);

      if (path == null) return;

      if (widget.roomId == 'home_assistant_local') {
        _processLocalVoiceMessage(path);
        return;
      }
      
      final multipartFile = await http.MultipartFile.fromPath(
        'file', 
        path,
        contentType: MediaType('audio', 'wav'),
      );
      
      final newRecord = await pb.collection('messages').create(
        body: {
          'room': widget.roomId,
          'type': 'audio',
          'sender': myUsername,
        },
        files: [multipartFile],
      );
      globalMessageStream.add(newRecord);
    } else {
      if (await _audioRecorder.hasPermission()) {
        final Directory tempDir = Directory.systemTemp;
        final String tempPath = "${tempDir.path}/audio_${DateTime.now().millisecondsSinceEpoch}.wav";
        
        await _audioRecorder.start(const RecordConfig(encoder: AudioEncoder.wav, sampleRate: 16000, numChannels: 1), path: tempPath);
        if (mounted) setState(() => _isRecording = true);
      }
    }
  }

  void _processLocalVoiceMessage(String path) async {
    final String msgId = DateTime.now().millisecondsSinceEpoch.toString();
    final newMsg = {
      'id': msgId,
      'room': 'home_assistant_local',
      'text': 'Sprachnachricht wird verarbeitet...',
      'sender': myUsername,
      'type': 'audio',
      'file': path,
      'created': DateTime.now().toUtc().toIso8601String(),
    };

    final localMsgs = await HAService.getLocalMessages();
    localMsgs.insert(0, newMsg);
    await HAService.saveLocalMessages(localMsgs);
    _loadMessages();

    final prefs = await SharedPreferences.getInstance();
    final haUrl = prefs.getString('ha_url') ?? '';
    final haToken = prefs.getString('ha_token') ?? '';
    final haSttEngineId = prefs.getString('ha_stt_engine_id') ?? 'stt.google_ai_stt';

    if (haUrl.isEmpty || haToken.isEmpty) {
      await _updateLocalMessageText(msgId, 'Fehler: Home Assistant Zugangsdaten fehlen.');
      return;
    }

    String cleanUrl = haUrl.trim();
    if (cleanUrl.endsWith('/')) {
      cleanUrl = cleanUrl.substring(0, cleanUrl.length - 1);
    }

    final endpoint = Uri.parse('$cleanUrl/api/stt/$haSttEngineId');

    try {
      final fileBytes = await File(path).readAsBytes();
      final response = await http.post(
        endpoint,
        headers: {
          'Authorization': 'Bearer $haToken',
          'Content-Type': 'audio/wav',
          'X-Speech-Content': 'format=wav; codec=pcm; sample_rate=16000; bit_rate=16; channel=1; language=de-DE',
        },
        body: fileBytes,
      ).timeout(const Duration(seconds: 30));

      if (response.statusCode == 200 || response.statusCode == 201) {
        final sttData = jsonDecode(response.body);
        final String recognizedText = sttData['text'] ?? '';

        if (recognizedText.trim().isEmpty) {
          await _updateLocalMessageText(msgId, 'Fehler: Keine Sprache erkannt.');
          return;
        }

        await _updateLocalMessageText(msgId, '🎤 "$recognizedText"');

        final responseMsgId = (DateTime.now().millisecondsSinceEpoch + 1).toString();
        final responsePlaceholder = {
          'id': responseMsgId,
          'room': 'home_assistant_local',
          'text': 'Schreibt...',
          'sender': 'Home Assistant',
          'type': 'text',
          'created': DateTime.now().toUtc().toIso8601String(),
        };

        final localMsgs2 = await HAService.getLocalMessages();
        localMsgs2.insert(0, responsePlaceholder);
        await HAService.saveLocalMessages(localMsgs2);
        _loadMessages();

        final responseText = await HAService.processConversationText(recognizedText);
        await _updateLocalMessageText(responseMsgId, responseText);
      } else {
        await _updateLocalMessageText(msgId, 'STT-Fehler: Status ${response.statusCode}');
      }
    } catch (e) {
      await _updateLocalMessageText(msgId, 'Fehler bei der Sprachverarbeitung: $e');
    }
  }

  Future<void> _updateLocalMessageText(String msgId, String newText) async {
    final localMsgs = await HAService.getLocalMessages();
    final idx = localMsgs.indexWhere((m) => m['id'] == msgId);
    if (idx != -1) {
      localMsgs[idx]['text'] = newText;
      await HAService.saveLocalMessages(localMsgs);
      _loadMessages();
    }
  }

  void _pickAndSendMedia(ImageSource source, bool isVideo) async {
    final ImagePicker picker = ImagePicker();
    final XFile? file = isVideo
        ? await picker.pickVideo(source: source)
        : await picker.pickImage(source: source, imageQuality: 80);

    if (file == null) return;

    final multipartFile = await http.MultipartFile.fromPath('file', file.path);

    await pb.collection('messages').create(
      body: {
        'room': widget.roomId,
        'type': isVideo ? 'video' : 'image',
        'sender': myUsername,
      },
      files: [multipartFile],
    );
  }

  void _showMediaOptions() {
    showModalBottomSheet(
      context: context,
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('Foto aus Galerie'),
              onTap: () { Navigator.pop(context); _pickAndSendMedia(ImageSource.gallery, false); },
            ),
            ListTile(
              leading: const Icon(Icons.video_collection),
              title: const Text('Video aus Galerie'),
              onTap: () { Navigator.pop(context); _pickAndSendMedia(ImageSource.gallery, true); },
            ),
          ],
        ),
      ),
    );
  }

  void _showHASettingsBottomSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E1E2E),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (context) => Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.roomName, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            const Text(
              'Lokale Integration (Ohne PocketBase)',
              style: TextStyle(fontSize: 14, color: Colors.grey),
            ),
            const SizedBox(height: 24),
            ListTile(
              leading: const Icon(Icons.touch_app, color: Colors.blueAccent),
              title: const Text('Schnellaktionen (Home Assistant) einrichten'),
              onTap: () {
                Navigator.pop(context); // Close bottom sheet
                _showQuickActionsConfigDialog();
              },
            ),
            ListTile(
              leading: const Icon(Icons.settings, color: Colors.yellowAccent),
              title: const Text('Verbindungseinstellungen'),
              onTap: () {
                Navigator.pop(context); // Close bottom sheet
                _showHASettingsDialog();
              },
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  void _showHASettingsDialog() async {
    final prefs = await SharedPreferences.getInstance();
    final haUrl = prefs.getString('ha_url') ?? '';
    final haToken = prefs.getString('ha_token') ?? '';
    final haAgentId = prefs.getString('ha_agent_id') ?? 'conversation.google_ai_conversation';
    final haSttEngineId = prefs.getString('ha_stt_engine_id') ?? 'stt.google_ai_stt';

    final TextEditingController haUrlController = TextEditingController(text: haUrl);
    final TextEditingController haTokenController = TextEditingController(text: haToken);
    final TextEditingController haAgentController = TextEditingController(text: haAgentId);
    final TextEditingController haSttController = TextEditingController(text: haSttEngineId);

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Home Assistant Einstellungen'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Home Assistant API', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),
              TextField(
                controller: haUrlController,
                decoration: const InputDecoration(labelText: 'Server URL (z.B. https://xyz.org)', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: haTokenController,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Access Token (LLAT)', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: haAgentController,
                decoration: const InputDecoration(labelText: 'Conversation Agent ID', hintText: 'conversation.google_ai_conversation', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: haSttController,
                decoration: const InputDecoration(labelText: 'STT Engine ID', hintText: 'stt.google_ai_stt', border: OutlineInputBorder()),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
          FilledButton(
            onPressed: () async {
              final newHaUrl = haUrlController.text.trim();
              final newHaToken = haTokenController.text.trim();
              final newHaAgentId = haAgentController.text.trim();
              final newHaSttEngineId = haSttController.text.trim();

              await HAService.saveCredentials(newHaUrl, newHaToken);
              
              final localPrefs = await SharedPreferences.getInstance();
              await localPrefs.setString('ha_agent_id', newHaAgentId);
              await localPrefs.setString('ha_stt_engine_id', newHaSttEngineId);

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

              _loadRoomDetails();

              if (mounted) Navigator.pop(context);
            },
            child: const Text('Speichern'),
          ),
        ],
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
            FutureBuilder<String?>(
              future: EncryptionHelper.getRoomKey(widget.roomId),
              builder: (context, snapshot) {
                final key = snapshot.data;
                final shareText = key != null 
                    ? 'chad://join?room=${widget.roomId}&key=$key'
                    : widget.roomId;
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
            ),
            const SizedBox(height: 24),
            ListTile(
              leading: const Icon(Icons.image),
              title: const Text('Raum-Icon ändern'),
              onTap: () async {
                final picker = ImagePicker();
                final file = await picker.pickImage(source: ImageSource.gallery, imageQuality: 80);
                if (file != null) {
                  try {
                    final multipartFile = await http.MultipartFile.fromPath('icon', file.path);
                    await pb.collection('rooms').update(widget.roomId, files: [multipartFile]);
                    if (mounted) Navigator.pop(context); // Close bottom sheet after successful upload
                  } catch (e) {
                    debugPrint('Fehler beim Hochladen des Icons: $e');
                  }
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.touch_app, color: Colors.blueAccent),
              title: const Text('Schnellaktionen (Home Assistant) einrichten'),
              onTap: () {
                Navigator.pop(context); // Close bottom sheet
                _showQuickActionsConfigDialog();
              },
            ),
            ListTile(
              leading: const Icon(Icons.lock_outline, color: Colors.blue),
              title: const Text('PIN-Schutz einrichten'),
              onTap: () {
                Navigator.pop(context); // Close bottom sheet
                _showPinConfigDialog();
              },
            ),
            ListTile(
              leading: const Icon(Icons.exit_to_app, color: Colors.orange),
              title: const Text('Raum verlassen (Nur für mich entfernen)', style: TextStyle(color: Colors.orange, fontWeight: FontWeight.bold)),
              onTap: () async {
                final prefs = await SharedPreferences.getInstance();
                List<String> mySavedRoomIds = prefs.getStringList('my_rooms') ?? [];
                mySavedRoomIds.remove(widget.roomId);
                await prefs.setStringList('my_rooms', mySavedRoomIds);

                if (mounted) {
                  Navigator.pop(context); // Close bottom sheet
                  Navigator.pop(context); // Close ChatRoomScreen (Go back to HomeScreen)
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
                    await pb.collection('rooms').delete(widget.roomId);
                    final prefs = await SharedPreferences.getInstance();
                    List<String> mySavedRoomIds = prefs.getStringList('my_rooms') ?? [];
                    mySavedRoomIds.remove(widget.roomId);
                    await prefs.setStringList('my_rooms', mySavedRoomIds);

                    if (mounted) {
                      Navigator.pop(context); // Close bottom sheet
                      Navigator.pop(context); // Close ChatRoomScreen (Go back to HomeScreen)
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
          ],
        ),
      ),
    ),
  );
  }

  List<Map<String, dynamic>> _quickActions = [];
  final Map<int, bool> _haButtonLoading = {};

  void _loadQuickActions() async {
    final prefs = await SharedPreferences.getInstance();
    final String key = 'ha_buttons_${widget.roomId}';
    final buttonsJson = prefs.getString(key);
    List<Map<String, dynamic>> loadedButtons = [];
    if (buttonsJson != null) {
      try {
        final decoded = jsonDecode(buttonsJson) as List<dynamic>;
        loadedButtons = decoded
            .map((e) => Map<String, dynamic>.from(e))
            .where((btn) => btn['name'].toString().isNotEmpty && btn['service'].toString().isNotEmpty)
            .toList();
      } catch (e) {
        debugPrint("Error loading quick actions: $e");
      }
    }
    if (mounted) {
      setState(() {
        _quickActions = loadedButtons;
      });
    }
  }

  void _showQuickActionsConfigDialog() async {
    final prefs = await SharedPreferences.getInstance();
    final String key = 'ha_buttons_${widget.roomId}';
    final buttonsJson = prefs.getString(key);
    List<Map<String, dynamic>> buttons = [];
    if (buttonsJson != null) {
      try {
        final decoded = jsonDecode(buttonsJson) as List<dynamic>;
        buttons = decoded.map((e) => Map<String, dynamic>.from(e)).toList();
      } catch (e) {
        debugPrint("Fehler beim Dekodieren der Schnellaktionen: $e");
      }
    }
    
    // Ensure we have exactly 4 slots
    while (buttons.length < 4) {
      buttons.add({'name': '', 'service': '', 'entityId': '', 'icon': 'lightbulb'});
    }

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Home Assistant Schnellaktionen'),
              content: SizedBox(
                width: double.maxFinite,
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: 4,
                  itemBuilder: (context, index) {
                    final btn = buttons[index];
                    final isConfigured = btn['name'].toString().isNotEmpty && btn['service'].toString().isNotEmpty;
                    
                    IconData iconData = Icons.touch_app;
                    switch (btn['icon']) {
                      case 'lightbulb': iconData = Icons.lightbulb; break;
                      case 'power': iconData = Icons.power_settings_new; break;
                      case 'lock': iconData = Icons.lock; break;
                      case 'play': iconData = Icons.play_arrow; break;
                      case 'home': iconData = Icons.home; break;
                    }

                    return Card(
                      color: const Color(0xFF2A2A3A),
                      margin: const EdgeInsets.symmetric(vertical: 6),
                      child: ListTile(
                        leading: Icon(iconData, color: isConfigured ? Colors.yellowAccent : Colors.grey),
                        title: Text(
                          isConfigured ? btn['name'] : 'Slot ${index + 1}: Nicht konfiguriert',
                          style: TextStyle(fontWeight: isConfigured ? FontWeight.bold : FontWeight.normal),
                        ),
                        subtitle: isConfigured ? Text('${btn['service']} (${btn['entityId'] ?? '-'})', style: const TextStyle(fontSize: 12)) : null,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isConfigured)
                              IconButton(
                                icon: const Icon(Icons.clear, color: Colors.redAccent),
                                onPressed: () async {
                                  buttons[index] = {'name': '', 'service': '', 'entityId': '', 'icon': 'lightbulb'};
                                  await prefs.setString(key, jsonEncode(buttons));
                                  setDialogState(() {});
                                  _loadQuickActions(); // Update Room Screen action bar
                                },
                              ),
                            const Icon(Icons.edit, color: Colors.white70),
                          ],
                        ),
                        onTap: () {
                          _editQuickActionSlot(index, btn, (updatedBtn) async {
                            buttons[index] = updatedBtn;
                            await prefs.setString(key, jsonEncode(buttons));
                            setDialogState(() {});
                            _loadQuickActions(); // Update Room Screen action bar
                          });
                        },
                      ),
                    );
                  },
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Schließen'),
                ),
              ],
            );
          }
        );
      },
    );
  }

  void _editQuickActionSlot(int index, Map<String, dynamic> button, Function(Map<String, dynamic>) onSave) {
    final nameController = TextEditingController(text: button['name']);
    final serviceController = TextEditingController(text: button['service']);
    final entityController = TextEditingController(text: button['entityId']);
    String selectedIcon = button['icon'] ?? 'lightbulb';

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSubState) {
            return AlertDialog(
              title: Text('Aktion ${index + 1} bearbeiten'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(labelText: 'Anzeigename (z.B. Licht)', border: OutlineInputBorder()),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: serviceController,
                      decoration: const InputDecoration(labelText: 'HA Dienst (z.B. light.toggle)', border: OutlineInputBorder()),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: entityController,
                      decoration: const InputDecoration(labelText: 'Entity ID (z.B. light.wohnzimmer - optional)', border: OutlineInputBorder()),
                    ),
                    const SizedBox(height: 16),
                    const Text('Icon auswählen:'),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _buildIconButton(Icons.lightbulb, 'lightbulb', selectedIcon, (val) => setSubState(() => selectedIcon = val)),
                        _buildIconButton(Icons.power_settings_new, 'power', selectedIcon, (val) => setSubState(() => selectedIcon = val)),
                        _buildIconButton(Icons.lock, 'lock', selectedIcon, (val) => setSubState(() => selectedIcon = val)),
                        _buildIconButton(Icons.play_arrow, 'play', selectedIcon, (val) => setSubState(() => selectedIcon = val)),
                        _buildIconButton(Icons.home, 'home', selectedIcon, (val) => setSubState(() => selectedIcon = val)),
                      ],
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
                FilledButton(
                  onPressed: () {
                    final name = nameController.text.trim();
                    final service = serviceController.text.trim();
                    if (name.isEmpty || service.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Name und Dienst dürfen nicht leer sein!')),
                      );
                      return;
                    }
                    onSave({
                      'name': name,
                      'service': service,
                      'entityId': entityController.text.trim(),
                      'icon': selectedIcon,
                    });
                    Navigator.pop(context);
                  },
                  child: const Text('Speichern'),
                ),
              ],
            );
          }
        );
      },
    );
  }

  Widget _buildIconButton(IconData icon, String value, String currentValue, Function(String) onTap) {
    final isSelected = value == currentValue;
    return InkWell(
      onTap: () => onTap(value),
      borderRadius: BorderRadius.circular(24),
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: isSelected ? Colors.yellowAccent.withOpacity(0.2) : Colors.transparent,
          border: Border.all(color: isSelected ? Colors.yellowAccent : Colors.transparent, width: 2),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, color: isSelected ? Colors.yellowAccent : Colors.white70, size: 24),
      ),
    );
  }

  Widget _buildQuickActionsBar() {
    if (_quickActions.isEmpty) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      margin: const EdgeInsets.only(top: 8, left: 16, right: 16, bottom: 4),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E2E).withOpacity(0.8),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.08)),
      ),
      child: Row(
        children: List.generate(_quickActions.length, (index) {
          final action = _quickActions[index];
          final isLoading = _haButtonLoading[index] ?? false;

          IconData iconData = Icons.touch_app;
          switch (action['icon']) {
            case 'lightbulb': iconData = Icons.lightbulb_outline; break;
            case 'power': iconData = Icons.power_settings_new; break;
            case 'lock': iconData = Icons.lock_outline; break;
            case 'play': iconData = Icons.play_arrow_outlined; break;
            case 'home': iconData = Icons.home_outlined; break;
          }

          final buttonWidget = InkWell(
            onTap: isLoading ? null : () => _triggerQuickAction(index, action),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: Colors.white.withOpacity(0.04),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  isLoading
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.yellowAccent),
                        )
                      : Icon(iconData, color: Colors.yellowAccent, size: 24),
                  const SizedBox(height: 6),
                  Text(
                    action['name'],
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white70),
                  ),
                ],
              ),
            ),
          );

          return Expanded(
            child: Padding(
              padding: EdgeInsets.only(
                left: index == 0 ? 0 : 4,
                right: index == _quickActions.length - 1 ? 0 : 4,
              ),
              child: buttonWidget,
            ),
          );
        }),
      ),
    );
  }

  void _triggerQuickAction(int index, Map<String, dynamic> action) async {
    setState(() {
      _haButtonLoading[index] = true;
    });

    final success = await HAService.callService(
      action['service'],
      entityId: action['entityId'],
    );

    if (mounted) {
      setState(() {
        _haButtonLoading[index] = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            success
                ? 'Erfolgreich: ${action['name']} ausgeführt'
                : 'Fehler bei Schnellaktion ${action['name']}',
          ),
          backgroundColor: success ? Colors.green.shade800 : Colors.red.shade800,
          duration: const Duration(seconds: 2),
        ),
      );
    }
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
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.roomId == 'home_assistant_local')
              Padding(
                padding: const EdgeInsets.only(right: 12.0),
                child: CircleAvatar(
                  radius: 16,
                  backgroundColor: const Color(0xFF03A9F4).withOpacity(0.2),
                  child: const Icon(Icons.home, color: Color(0xFF03A9F4), size: 18),
                ),
              )
            else if (_roomRecord != null && _roomRecord!.getStringValue('icon').isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 12.0),
                child: CircleAvatar(
                  radius: 16,
                  backgroundImage: NetworkImage(pb.files.getUrl(_roomRecord!, _roomRecord!.getStringValue('icon')).toString()),
                ),
              )
            else
              const ChadLogo(fontSize: 22),
            if (widget.roomId != 'home_assistant_local' && (_roomRecord == null || _roomRecord!.getStringValue('icon').isEmpty))
              const SizedBox(width: 12),
            Text(widget.roomName, style: const TextStyle(fontSize: 18, color: Colors.white70)),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: widget.roomId == 'home_assistant_local' ? _showHASettingsBottomSheet : _showSettings,
          )
        ],
      ),
      body: Column(
        children: [
          _buildQuickActionsBar(),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(16),
              reverse: true,
              itemCount: messages.length,
              itemBuilder: (context, index) {
                final message = messages[index];
                final type = message.getStringValue('type');
                String text = message.getStringValue('text');
                if (_roomKey != null && text.isNotEmpty) {
                  text = EncryptionHelper.decryptText(text, _roomKey!);
                }
                final sender = message.getStringValue('sender');
                
                final isMe = sender == myUsername;

                final createdStr = message.created;
                final createdDate = DateTime.tryParse(createdStr)?.toLocal();
                String timeText = '';
                if (createdDate != null) {
                  timeText = ' • ${createdDate.day.toString().padLeft(2, '0')}.${createdDate.month.toString().padLeft(2, '0')}. ${createdDate.hour.toString().padLeft(2, '0')}:${createdDate.minute.toString().padLeft(2, '0')}';
                }

                String fileUrl = '';
                if (widget.roomId == 'home_assistant_local') {
                  if (type == 'image' || type == 'video') {
                    fileUrl = text;
                  } else if (type == 'audio') {
                    fileUrl = message.getStringValue('file');
                  }
                } else {
                  fileUrl = message.getStringValue('file').isEmpty 
                      ? '' 
                      : pb.files.getUrl(message, message.getStringValue('file')).toString();
                }

                Widget messageWidget;

                if (type == 'image') {
                  final headersMap = widget.roomId == 'home_assistant_local' && _haToken != null
                      ? {'Authorization': 'Bearer $_haToken'}
                      : <String, String>{};

                  messageWidget = GestureDetector(
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => FullScreenImageScreen(
                            imageUrl: fileUrl,
                            headers: headersMap.isNotEmpty ? headersMap : null,
                          ),
                        ),
                      );
                    },
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.network(
                        fileUrl,
                        height: 200,
                        fit: BoxFit.cover,
                        headers: headersMap.isNotEmpty ? headersMap : null,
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
                        try {
                          await launchUrl(
                            Uri.parse(fileUrl),
                            mode: LaunchMode.externalApplication,
                          );
                        } catch (e) {
                          debugPrint("Fehler beim Abspielen des Videos: $e");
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
                  messageWidget = AudioBubble(key: ValueKey(message.id), fileUrl: fileUrl);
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
                      Container(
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
                    ],
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Row(
              children: [
                if (widget.roomId != 'home_assistant_local')
                  IconButton(icon: const Icon(Icons.attach_file), onPressed: _showMediaOptions),
                if (widget.roomId != 'home_assistant_local')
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
                _messageController.text.trim().isEmpty
                    ? IconButton.filled(
                        onPressed: _toggleRecording,
                        icon: Icon(_isRecording ? Icons.stop : Icons.mic),
                        style: IconButton.styleFrom(
                          backgroundColor: _isRecording ? Colors.red : Theme.of(context).colorScheme.primary,
                        ),
                      )
                    : IconButton.filled(
                        onPressed: _sendTextMessage,
                        icon: const Icon(Icons.send),
                      ),
              ],
            ),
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
class QRScannerScreen extends StatelessWidget {
  final Function(String) onScanSuccess;
  const QRScannerScreen({super.key, required this.onScanSuccess});

  void _scanFromMedia(BuildContext context, ImageSource source) async {
    final ImagePicker picker = ImagePicker();
    final XFile? pickedFile = await picker.pickImage(source: source, maxWidth: 800, maxHeight: 800);

    if (pickedFile == null) return;

    try {
      final Uint8List bytes = await pickedFile.readAsBytes();
      
      final img.Image? decodedImage = img.decodeImage(bytes);
      if (decodedImage == null) throw Exception("Bild konnte nicht gelesen werden.");

      final RGBLuminanceSource luminanceSource = RGBLuminanceSource(
        decodedImage.width,
        decodedImage.height,
        decodedImage.getBytes(order: img.ChannelOrder.rgba).buffer.asInt32List(),
      );
      
      final BinaryBitmap bitmap = BinaryBitmap(HybridBinarizer(luminanceSource));
      
      final MultiFormatReader reader = MultiFormatReader();
      final Result result = reader.decode(bitmap);

      final String scannedId = result.text;
      
      if (scannedId.isNotEmpty) {
        onScanSuccess(scannedId);
        if (context.mounted) Navigator.pop(context);
      } else {
        throw Exception("Code leer.");
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('QR-Code nicht erkannt. Bitte nah, flach und scharf abfotografieren!'),
            duration: Duration(seconds: 4),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Einladung hinzufügen')),
      body: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Icon(Icons.qr_code_2, size: 100, color: Colors.yellowAccent),
            const SizedBox(height: 24),
            const Text(
              'Wähle eine Option, um den Raum freizuschalten:',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, color: Colors.white70),
            ),
            const SizedBox(height: 40),
            FilledButton.icon(
              icon: const Icon(Icons.camera_alt),
              label: const Text('QR-Code abfotografieren'),
              style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
              onPressed: () => _scanFromMedia(context, ImageSource.camera),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              icon: const Icon(Icons.photo_library),
              label: const Text('QR-Code aus Galerie wählen'),
              style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
              onPressed: () => _scanFromMedia(context, ImageSource.gallery),
            ),
            const SizedBox(height: 40),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Abbrechen', style: TextStyle(color: Colors.grey)),
            )
          ],
        ),
      ),
    );
  }
}

// --- AUDIO BUBBLE ---
class AudioBubble extends StatefulWidget {
  final String fileUrl;
  const AudioBubble({super.key, required this.fileUrl});

  @override
  State<AudioBubble> createState() => _AudioBubbleState();
}

class _AudioBubbleState extends State<AudioBubble> {
  late AudioPlayer _audioPlayer;
  bool _isPlaying = false;
  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;

  Source _getSource() {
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
    _audioPlayer.setSource(_getSource()).catchError((_) {});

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

  @override
  void dispose() {
    _audioPlayer.dispose();
    super.dispose();
  }

  void _playPause() async {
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
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: Icon(_isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled, size: 36),
          color: Colors.yellowAccent,
          onPressed: _playPause,
        ),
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
      notificationChannelId: 'chad_chat_notifications_v2',
      initialNotificationTitle: 'CHAD Chat aktiv',
      initialNotificationContent: 'Läuft im Hintergrund...',
      foregroundServiceTypes: [AndroidForegroundType.remoteMessaging],
    ),
    iosConfiguration: IosConfiguration(autoStart: false),
  );

  if (!await service.isRunning()) {
    await service.startService();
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

  final prefs = await SharedPreferences.getInstance();
  final bgServerUrl = prefs.getString('server_url') ?? 'https://beetec.org';

  // FIX 3: SSL-Bypass auch im Hintergrund-Isolate
  final bgPb = PocketBase(
    bgServerUrl,
    httpClientFactory: () {
      final innerClient = HttpClient()
        ..badCertificateCallback = (X509Certificate cert, String host, int port) => true;
      return IOClient(innerClient);
    },
  );

  final bgUsername = prefs.getString('username') ?? "";

  WebSocket? haSocket;
  Timer? reconnectTimer;
  Timer? pingTimer;

  void connectHAWebSocket() async {
    reconnectTimer?.cancel();
    pingTimer?.cancel();
    try {
      final haUrl = prefs.getString('ha_url') ?? '';
      final haToken = prefs.getString('ha_token') ?? '';

      if (haUrl.isEmpty || haToken.isEmpty) {
        debugPrint("WebSocket: HA credentials not set.");
        reconnectTimer = Timer(const Duration(seconds: 15), connectHAWebSocket);
        return;
      }

      String wsUrl = haUrl.trim().replaceFirst('https://', 'wss://').replaceFirst('http://', 'ws://');
      if (wsUrl.endsWith('/')) {
        wsUrl = wsUrl.substring(0, wsUrl.length - 1);
      }
      if (!wsUrl.endsWith('/api/websocket')) {
        wsUrl += '/api/websocket';
      }

      debugPrint("WebSocket: Connecting to $wsUrl...");
      haSocket = await WebSocket.connect(wsUrl).timeout(const Duration(seconds: 10));
      debugPrint("WebSocket: Connected successfully.");

      int msgId = 1;
      bool authenticated = false;

      pingTimer = Timer.periodic(const Duration(seconds: 30), (timer) {
        if (haSocket != null && authenticated) {
          try {
            haSocket!.add(jsonEncode({
              'id': msgId++,
              'type': 'ping',
            }));
          } catch (_) {}
        }
      });

      haSocket!.listen(
        (data) async {
          if (data is String) {
            final Map<String, dynamic> msg = jsonDecode(data);
            final type = msg['type'];

            if (type == 'auth_required') {
              haSocket!.add(jsonEncode({
                'type': 'auth',
                'access_token': haToken,
              }));
            } else if (type == 'auth_ok') {
              authenticated = true;
              debugPrint("WebSocket: Authenticated!");
              haSocket!.add(jsonEncode({
                'id': msgId++,
                'type': 'subscribe_events',
                'event_type': 'chad_notification',
              }));
            } else if (type == 'auth_invalid') {
              debugPrint("WebSocket: Auth invalid: ${msg['message']}");
              haSocket!.close();
            } else if (type == 'event') {
              final eventData = msg['event'];
              if (eventData != null && eventData['event_type'] == 'chad_notification') {
                final dataPayload = eventData['data'];
                if (dataPayload != null) {
                  final String text = dataPayload['text'] ?? '';
                  final String title = dataPayload['title'] ?? 'Home Assistant';
                  final String msgType = dataPayload['type'] ?? 'text';

                  final newMsg = {
                    'id': DateTime.now().millisecondsSinceEpoch.toString(),
                    'room': 'home_assistant_local',
                    'text': text,
                    'sender': title,
                    'type': msgType,
                    'created': DateTime.now().toUtc().toIso8601String(),
                  };

                  final localMsgs = await HAService.getLocalMessages();
                  localMsgs.insert(0, newMsg);
                  await HAService.saveLocalMessages(localMsgs);

                  service.invoke('ha_message_received', newMsg);

                  const AndroidNotificationDetails androidPlatformChannelSpecifics =
                      AndroidNotificationDetails(
                    'chad_chat_notifications_v2',
                    'CHAD Chat',
                    importance: Importance.max,
                    priority: Priority.high,
                    playSound: true,
                    enableVibration: true,
                  );
                  await bgNotifications.show(
                    DateTime.now().millisecondsSinceEpoch ~/ 1000,
                    title,
                    text.startsWith('http') && msgType == 'image' ? '📷 Foto' : (text.startsWith('http') && msgType == 'video' ? '🎥 Video' : text),
                    const NotificationDetails(android: androidPlatformChannelSpecifics),
                    payload: jsonEncode({'roomId': 'home_assistant_local', 'roomName': 'Home Assistant'}),
                  );
                }
              }
            }
          }
        },
        onError: (err) {
          debugPrint("WebSocket Error: $err");
          reconnectTimer?.cancel();
          pingTimer?.cancel();
          reconnectTimer = Timer(const Duration(seconds: 10), connectHAWebSocket);
        },
        onDone: () {
          debugPrint("WebSocket Connection Closed.");
          reconnectTimer?.cancel();
          pingTimer?.cancel();
          reconnectTimer = Timer(const Duration(seconds: 10), connectHAWebSocket);
        },
        cancelOnError: true,
      );
    } catch (e) {
      debugPrint("WebSocket Connection Error: $e");
      reconnectTimer?.cancel();
      pingTimer?.cancel();
      reconnectTimer = Timer(const Duration(seconds: 10), connectHAWebSocket);
    }
  }

  connectHAWebSocket();

  service.on('stopService').listen((event) {
    reconnectTimer?.cancel();
    pingTimer?.cancel();
    haSocket?.close();
    service.stopSelf();
  });
  
  bgPb.collection('messages').subscribe('*', (e) async {
    if (e.action == 'create' && e.record != null) {
      final sender = e.record!.getStringValue('sender');
      
      if (sender == bgUsername) return;

      try {
        final roomId = e.record!.getStringValue('room');
        final room = await bgPb.collection('rooms').getOne(roomId);
        final roomName = room.getStringValue('name');

        final type = e.record!.getStringValue('type');
        String content = 'Neue Nachricht';
        if (type == 'text' || type == 'link') {
          final rawText = e.record!.getStringValue('text');
          final prefs = await SharedPreferences.getInstance();
          final roomKey = prefs.getString('room_key_$roomId');
          if (roomKey != null && rawText.isNotEmpty) {
            content = EncryptionHelper.decryptText(rawText, roomKey);
          } else {
            content = rawText;
          }
        }
        if (type == 'image') content = '📷 Foto';
        if (type == 'video') content = '🎥 Video';
        if (type == 'audio') content = '🎤 Sprachnachricht';

        const AndroidNotificationDetails androidPlatformChannelSpecifics =
            AndroidNotificationDetails(
          'chad_chat_notifications_v2',
          'CHAD Chat',
          importance: Importance.max,
          priority: Priority.high,
          playSound: true,
          enableVibration: true,
        );
        
        await bgNotifications.show(
          DateTime.now().millisecondsSinceEpoch ~/ 1000,
          'CHAD: $roomName ($sender)',
          content,
          const NotificationDetails(android: androidPlatformChannelSpecifics),
          payload: jsonEncode({'roomId': roomId, 'roomName': roomName}),
        );
      } catch (err) {
        debugPrint("Fehler im Hintergrund-Listener: $err");
      }
    }
  });
}

// --- FULL SCREEN IMAGE SCREEN ---
class FullScreenImageScreen extends StatelessWidget {
  final String imageUrl;
  final Map<String, String>? headers;
  const FullScreenImageScreen({super.key, required this.imageUrl, this.headers});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: Center(
        child: InteractiveViewer(
          panEnabled: true,
          boundaryMargin: const EdgeInsets.all(20),
          minScale: 0.5,
          maxScale: 4.0,
          child: Image.network(
            imageUrl,
            headers: headers,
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
    );
  }
}