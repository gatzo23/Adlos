import 'package:flutter/material.dart';
import 'package:pocketbase/pocketbase.dart';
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

  try {
    var status = await Permission.notification.status;
    if (!status.isGranted) {
      await Permission.notification.request();
    }
  } catch (e) {
    debugPrint("Rechte-Abfrage Fehler: $e");
  }

  String? initialRoutePayload;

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

  myUsername = prefs.getString('username') ?? "";

  try {
    await initializeBackgroundService();
  } catch (e) {
    debugPrint("Service Start Fehler: $e");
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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initPocketBaseConnection();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
      body,
      platformChannelSpecifics,
      payload: jsonEncode({'roomId': roomId, 'roomName': roomName}),
    );
  }

  void _createNewRoom() async {
    if (_roomNameController.text.trim().isEmpty) return;

    try {
      final record = await pb.collection('rooms').create(body: {
        'name': _roomNameController.text.trim(),
      });
      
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
      
      if (mounted) {
        setState(() {
          unreadCounts[roomId] = 0;
        });
      }
    }
  }

  void _showCreateRoomDialog() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Neuen Raum erstellen'),
        content: TextField(
          controller: _roomNameController,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Name des Raums', border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
          FilledButton(onPressed: _createNewRoom, child: const Text('Erstellen')),
        ],
      ),
    );
  }

  void _scanQRCode() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => QRScannerScreen(
          onScanSuccess: (scannedRoomId) async {
            try {
              final room = await pb.collection('rooms').getOne(scannedRoomId);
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

  void _showSettingsDialog() {
    final TextEditingController urlController = TextEditingController(text: serverUrl);
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('App Einstellungen'),
        content: TextField(
          controller: urlController,
          decoration: const InputDecoration(labelText: 'Server URL (z.B. https://beetec.org)', border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
          FilledButton(
            onPressed: () async {
              final newUrl = urlController.text.trim();
              if (newUrl.isNotEmpty && newUrl != serverUrl) {
                final prefs = await SharedPreferences.getInstance();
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
      body: rooms.isEmpty
          ? Center(
              child: Text(
                'Hallo $myUsername!\nNoch keine Räume.\nErstelle einen oder scanne einen QR-Code!',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey[400], fontSize: 16),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: rooms.length,
              itemBuilder: (context, index) {
                final room = rooms[index];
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

  void _loadRoomDetails() async {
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
            if (!messages.any((m) => m.id == record.id)) {
              messages.insert(0, record);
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
    _messageSubscription?.cancel();
    _roomSubscription?.cancel();
    _pollingTimer?.cancel();
    super.dispose();
  }

  void _loadMessages() async {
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

    final isLink = text.startsWith('http://') || text.startsWith('https://');
    _messageController.clear();

    final newRecord = await pb.collection('messages').create(body: {
      'room': widget.roomId,
      'text': text,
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

  void _showSettings() {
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
            const Text('Einladungscode scannen:'),
            const SizedBox(height: 16),
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(12),
              child: QrImageView(data: widget.roomId, version: QrVersions.auto, size: 180.0),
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
              leading: const Icon(Icons.delete, color: Colors.red),
              title: const Text('Raum verlassen/löschen', style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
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
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_roomRecord != null && _roomRecord!.getStringValue('icon').isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 12.0),
                child: CircleAvatar(
                  radius: 16,
                  backgroundImage: NetworkImage(pb.files.getUrl(_roomRecord!, _roomRecord!.getStringValue('icon')).toString()),
                ),
              )
            else
              const ChadLogo(fontSize: 22),
            if (_roomRecord == null || _roomRecord!.getStringValue('icon').isEmpty)
              const SizedBox(width: 12),
            Text(widget.roomName, style: const TextStyle(fontSize: 18, color: Colors.white70)),
          ],
        ),
        actions: [IconButton(icon: const Icon(Icons.settings), onPressed: _showSettings)],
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
                final text = message.getStringValue('text');
                final sender = message.getStringValue('sender');
                
                final isMe = sender == myUsername;

                final createdStr = message.created;
                final createdDate = DateTime.tryParse(createdStr)?.toLocal();
                String timeText = '';
                if (createdDate != null) {
                  timeText = ' • ${createdDate.day.toString().padLeft(2, '0')}.${createdDate.month.toString().padLeft(2, '0')}. ${createdDate.hour.toString().padLeft(2, '0')}:${createdDate.minute.toString().padLeft(2, '0')}';
                }

                final fileUrl = message.getStringValue('file').isEmpty 
                    ? '' 
                    : pb.files.getUrl(message, message.getStringValue('file')).toString();

                Widget messageWidget;

                if (type == 'image') {
                  messageWidget = ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.network(fileUrl, height: 200, fit: BoxFit.cover),
                  );
                } else if (type == 'video') {
                  messageWidget = Container(
                    height: 150,
                    width: 200,
                    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
                    child: const Center(child: Icon(Icons.play_circle_outline, size: 50, color: Colors.white)),
                  );
                } else if (type == 'link') {
                  messageWidget = InkWell(
                    onTap: () => launchUrl(Uri.parse(text)),
                    child: Text(text, style: const TextStyle(color: Colors.lightBlue, decoration: TextDecoration.underline, fontSize: 16)),
                  );
                } else if (type == 'audio') {
                  messageWidget = AudioBubble(key: ValueKey(message.id), fileUrl: fileUrl);
                } else {
                  messageWidget = Text(text, style: const TextStyle(fontSize: 16));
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
                IconButton(icon: const Icon(Icons.attach_file), onPressed: _showMediaOptions),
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

  @override
  void initState() {
    super.initState();
    _audioPlayer = AudioPlayer();
    _audioPlayer.setSource(UrlSource(widget.fileUrl)).catchError((_) {});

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
        await _audioPlayer.play(UrlSource(widget.fileUrl));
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
      foregroundServiceTypes: [AndroidForegroundType.dataSync],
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

  service.on('stopService').listen((event) {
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
        if (type == 'text' || type == 'link') content = e.record!.getStringValue('text');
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