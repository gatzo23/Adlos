import 'package:flutter/material.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:http/http.dart' as http;

// Verbindung zu deinem PocketBase über den Cloudflare Tunnel
final pb = PocketBase('https://beetec.org');

void main() {
  runApp(const FamilyChatApp());
}

class FamilyChatApp extends StatelessWidget {
  const FamilyChatApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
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
      home: const HomeScreen(),
    );
  }
}

// --- COOL CHAD 3D LOGO WIDGET ---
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
        _buildALetter(), // Das spezielle A mit dem Stern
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
        fontWeight: FontWeight.w900, // KORREKTUR: w900 statt black für maximal fette Schrift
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
          top: fontSize * 0.42, // Positioniert den Stern im oberen Drittel des A
          child: Icon(
            Icons.star,
            size: fontSize * 0.35,
            color: const Color(0xFF121218), // Passt sich dem Hintergrund an ("ausgestanzt")
          ),
        ),
      ],
    );
  }
}

// --- HOMESCREEN (Übersicht der Räume) ---
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<RecordModel> rooms = [];
  final _roomNameController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadRooms();
    pb.collection('rooms').subscribe('*', (e) {
      _loadRooms();
    });
  }

  @override
  void dispose() {
    pb.collection('rooms').unsubscribe('*');
    super.dispose();
  }

  void _loadRooms() async {
    try {
      final result = await pb.collection('rooms').getFullList(sort: '-created');
      setState(() {
        rooms = result;
      });
    } catch (e) {
      debugPrint("Fehler beim Laden der Räume: $e");
    }
  }

  void _createNewRoom() async {
    if (_roomNameController.text.trim().isEmpty) return;

    try {
      final record = await pb.collection('rooms').create(body: {
        'name': _roomNameController.text.trim(),
      });
      
      _roomNameController.clear();
      if (mounted) Navigator.pop(context);
      _openRoom(record.id, record.getStringValue('name'));
    } catch (e) {
      debugPrint("Fehler beim Erstellen des Raums: $e");
    }
  }

  void _openRoom(String roomId, String roomName) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ChatRoomScreen(roomId: roomId, roomName: roomName),
      ),
    );
  }

  void _showCreateRoomDialog() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Neuen Raum erstellen'),
        content: TextField(
          controller: _roomNameController,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Name des Raums',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: _createNewRoom,
            child: const Text('Erstellen'),
          ),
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
            Navigator.pop(context);
            try {
              final room = await pb.collection('rooms').getOne(scannedRoomId);
              _openRoom(room.id, room.getStringValue('name'));
            } catch (e) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Raum wurde nicht gefunden!')),
                );
              }
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const ChadLogo(fontSize: 32), // CHAD 3D-Logo zentriert
        centerTitle: true,
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: rooms.isEmpty
          ? Center(
              child: Text(
                'Noch keine Räume.\nErstelle einen oder scanne einen QR-Code!',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey[400], fontSize: 16),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: rooms.length,
              itemBuilder: (context, index) {
                final room = rooms[index];
                return Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                    title: Text(room.getStringValue('name'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                    trailing: const Icon(Icons.arrow_forward_ios, size: 16),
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
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _showCreateRoomDialog,
                  icon: const Icon(Icons.add),
                  label: const Text('Neuer Raum'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// --- CHATRAUM SCREEN (Mit Text, Links, Fotos & Videos) ---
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

  @override
  void initState() {
    super.initState();
    _loadMessages();
    pb.collection('messages').subscribe('*', (e) {
      if (e.record != null && e.record!.getStringValue('room') == widget.roomId) {
        _loadMessages();
      }
    });
  }

  @override
  void dispose() {
    pb.collection('messages').unsubscribe('*');
    super.dispose();
  }

  void _loadMessages() async {
    try {
      final result = await pb.collection('messages').getList(
            filter: 'room = "${widget.roomId}"',
            sort: '-created',
          );
      setState(() {
        messages = result.items;
      });
    } catch (e) {
      debugPrint("Fehler beim Laden der Nachrichten: $e");
    }
  }

  void _sendTextMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty) return;

    final isLink = text.startsWith('http://') || text.startsWith('https://');
    _messageController.clear();

    await pb.collection('messages').create(body: {
      'room': widget.roomId,
      'text': text,
      'type': isLink ? 'link' : 'text',
    });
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
              onTap: () {
                Navigator.pop(context);
                _pickAndSendMedia(ImageSource.gallery, false);
              },
            ),
            ListTile(
              leading: const Icon(Icons.video_collection),
              title: const Text('Video aus Galerie'),
              onTap: () {
                Navigator.pop(context);
                _pickAndSendMedia(ImageSource.gallery, true);
              },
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
            const Text('Scannen, um diesem Raum beizutreten:'),
            const SizedBox(height: 16),
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(12),
              child: QrImageView(
                data: widget.roomId,
                version: QrVersions.auto,
                size: 180.0,
              ),
            ),
            const SizedBox(height: 24),
            ListTile(
              leading: const Icon(Icons.delete, color: Colors.red),
              title: const Text('Raum löschen', style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
              onTap: () async {
                await pb.collection('rooms').delete(widget.roomId);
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
            const ChadLogo(fontSize: 22), // Kleineres CHAD-Logo links in der Leiste
            const SizedBox(width: 12),
            Text(widget.roomName, style: const TextStyle(fontSize: 18, color: Colors.white70)),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: _showSettings,
          ),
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
                final text = message.getStringValue('text');
                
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
                } else {
                  messageWidget = Text(text, style: const TextStyle(fontSize: 16));
                }

                return Align(
                  alignment: Alignment.centerRight,
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: messageWidget,
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.attach_file),
                  onPressed: _showMediaOptions,
                ),
                Expanded(
                  child: TextField(
                    controller: _messageController,
                    decoration: InputDecoration(
                      hintText: 'Nachricht oder Link...',
                      filled: true,
                      fillColor: const Color(0xFF1E1E2E),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(24),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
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

// --- QR-CODE SCANNER SCREEN ---
class QRScannerScreen extends StatelessWidget {
  final Function(String) onScanSuccess;
  const QRScannerScreen({super.key, required this.onScanSuccess});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('QR-Code scannen')),
      body: MobileScanner(
        onDetect: (capture) {
          final List<Barcode> barcodes = capture.barcodes;
          for (final barcode in barcodes) {
            if (barcode.rawValue != null) {
              onScanSuccess(barcode.rawValue!);
              break;
            }
          }
        },
      ),
    );
  }
}