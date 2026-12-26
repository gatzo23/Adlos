import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../domain/models/contact.dart';
import '../../../data/repositories/contact_repository.dart';
import '../../../data/services/sync_service.dart';
import '../../../core/network/pocketbase_manager.dart';
import '../../../core/session/user_session.dart';
import '../../../core/services/background_message_service.dart';
import '../../../core/crypto/encryption_helper.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../data/datasources/local/database_helper.dart';
import '../../../core/network/http_factory/http_factory.dart';
import '../../widgets/adlos_logo.dart';
import '../scanner/qr_scanner_screen.dart';
import '../home/home_screen.dart';
import '../home/adaptive_main_screen.dart';

Future<String?> _pickAvatarAsBase64({ImageSource source = ImageSource.gallery}) =>
    ContactRepository.pickAvatarAsBase64(source: source);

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
  String _pairingSecretKey = '';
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
    _pairingSecretKey = EncryptionHelper.generateRandomKey();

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
          // Best-effort cleanup of the temporary pairing record on the relay
          if (record.id.isNotEmpty) {
            pb.collection('messages').delete(record.id).catchError((_) {});
          }
          if (payload.startsWith('ADLOS_SYNC_V2:')) {
            final encryptedData = payload.substring('ADLOS_SYNC_V2:'.length);
            final decryptedJson = EncryptionHelper.decryptText(encryptedData, _pairingSecretKey);
            if (decryptedJson.trim().startsWith('{')) {
              await _importAccountJson(decryptedJson, context);
            } else if (mounted) {
              setState(() => _receivedPairingData = false);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(tr('Anmeldung fehlgeschlagen: ungültiger Schlüssel. Bitte QR-Code neu laden.', 'Sign-in failed: invalid key. Please reload the QR code.'))),
              );
            }
          } else {
            _promptPasswordForReceivedPairing(payload);
          }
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
        title: Text(tr('Konto-Daten empfangen', 'Account data received'), style: const TextStyle(color: Colors.white)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr(
                'Dein Smartphone hat die Kontodaten übertragen. Gib bitte deinen Kopplungs-PIN ein:',
                'Your smartphone transferred the account data. Please enter your pairing PIN:',
              ),
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: passwordController,
              obscureText: true,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: tr('Kopplungs-PIN', 'Pairing PIN'),
                prefixIcon: const Icon(Icons.pin, color: Color(0xFF00E5FF)),
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Abbrechen', 'Cancel'), style: const TextStyle(color: Colors.white54)),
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
            child: Text(tr('Entschlüsseln & Einloggen', 'Decrypt & Log in'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  void _checkSiblingProfile() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      const channel = MethodChannel('com.kaitech.adlos/interlocking');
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
              title: Row(
                children: [
                  const Icon(Icons.link, color: Color(0xFF00E5FF)),
                  const SizedBox(width: 10),
                  Text(tr('AdlosCal-Profil gefunden', 'AdlosCal profile found'), style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr(
                      'Im Adlos Kalender wurde der Name "$siblingName" gefunden.',
                      'The name "$siblingName" was found in Adlos Calendar.',
                    ),
                    style: const TextStyle(color: Colors.white70, fontSize: 14),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    tr(
                      'Möchtest du diesen Namen für die Adlos App übernehmen?',
                      'Would you like to use this name for the Adlos app?',
                    ),
                    style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(tr('Nein, anderer Name', 'No, different name'), style: const TextStyle(color: Colors.white54)),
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
                  child: Text(tr('Namen übernehmen', 'Use name'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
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
    
    if (myContactId.isEmpty) {
      final savedId = prefs.getString('my_contact_id') ?? '';
      if (savedId.isNotEmpty) {
        myContactId = savedId;
      } else {
        final random = Random.secure();
        const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
        final contactId = List.generate(15, (index) => chars[random.nextInt(chars.length)]).join();
        await prefs.setString('my_contact_id', contactId);
        myContactId = contactId;
      }
    }

    try {
      if (!kIsWeb && Platform.isAndroid) {
        const channel = MethodChannel('com.kaitech.adlos/interlocking');
        await channel.invokeMethod('updateSiblingProfile', {
          'username': name,
          'my_contact_id': myContactId,
        });
      }
    } catch (_) {}

    if (mounted) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (context) => const AdaptiveMainScreen()),
      );
    }
  }

  Future<bool> _processImportPayload(String payload, String password, BuildContext targetContext) async {
    if (!payload.startsWith('ADLOS_SYNC:') && !payload.startsWith('CHAD_SYNC:')) {
      ScaffoldMessenger.of(targetContext).showSnackBar(
        SnackBar(content: Text(tr('Ungültiger Code-Typ!', 'Invalid code type!'))),
      );
      return false;
    }
    
    final isChadSync = payload.startsWith('CHAD_SYNC:');
    final prefixLength = isChadSync ? 'CHAD_SYNC:'.length : 'ADLOS_SYNC:'.length;
    final encryptedData = payload.substring(prefixLength);
    final decryptedJson = EncryptionHelper.decryptWithPassword(encryptedData, password);
    
    if (decryptedJson == null) {
      ScaffoldMessenger.of(targetContext).showSnackBar(
        SnackBar(content: Text(tr('Falsches Passwort oder beschädigter Code!', 'Wrong password or corrupted code!'))),
      );
      return false;
    }

    return _importAccountJson(decryptedJson, targetContext);
  }

  Future<bool> _importAccountJson(String decryptedJson, BuildContext targetContext) async {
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
        await EncryptionHelper.saveRoomKey(entry.key, entry.value.toString());
      }

      final myAvatar = data['my_avatar_base64']?.toString() ?? '';
      if (myAvatar.isNotEmpty) {
        await prefs.setString('my_avatar_base64', myAvatar);
      }

      if (data.containsKey('chat_history') && data['chat_history'] is Map) {
        final historyMap = Map<String, dynamic>.from(data['chat_history'] as Map);
        final List<LocalChatMessage> importedMessages = [];
        for (final entry in historyMap.entries) {
          if (entry.value is List) {
            for (final msgMap in entry.value) {
              if (msgMap is Map) {
                importedMessages.add(LocalChatMessage.fromMap(Map<String, dynamic>.from(msgMap)));
              }
            }
          }
        }
        if (importedMessages.isNotEmpty) {
          await ChatDatabaseHelper.instance.insertOrUpdateMessages(importedMessages);
        }
      }
      
      await prefs.setString('ha_url', haUrl);
      await prefs.setString('ha_token', haToken);
      await prefs.setString('ha_agent_id', haAgentId);
      await prefs.setString('ha_stt_engine_id', haSttEngineId);
      await prefs.setBool('ha_chat_enabled', haChatEnabled);
      
      myUsername = username;
      
      if (!kIsWeb && Platform.isAndroid) {
        unawaited(syncFcmTopics());
      }
      
      if (targetContext.mounted) {
        ScaffoldMessenger.of(targetContext).showSnackBar(
          SnackBar(content: Text(tr('Konto erfolgreich verknüpft & importiert!', 'Account successfully linked & imported!'))),
        );
        Navigator.pushReplacement(
          targetContext,
          MaterialPageRoute(builder: (context) => const AdaptiveMainScreen()),
        );
      }
      return true;
    } catch (e) {
      if (targetContext.mounted) {
        ScaffoldMessenger.of(targetContext).showSnackBar(
          SnackBar(content: Text('${tr('Fehler beim Importieren:', 'Import error:')} $e')),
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
        title: Text(tr('Konto importieren', 'Import account')),
        content: SizedBox(
          width: 350,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(tr(
                  'Füge den verschlüsselten Synchronisations-Code ein oder wähle einen abfotografierten QR-Code:',
                  'Paste the encrypted sync code or select a photographed QR code:',
                )),
                const SizedBox(height: 16),
                TextField(
                  controller: codeController,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: tr('Synchronisations-Code', 'Sync Code'),
                    hintText: 'ADLOS_SYNC:iv_base64:ciphertext_base64',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  icon: const Icon(Icons.qr_code_scanner),
                  label: Text(tr('QR-Code abfotografieren / importieren', 'Scan / import QR code')),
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
                Text(tr(
                  'Gib das Passwort ein, mit dem der Code verschlüsselt wurde:',
                  'Enter the password used to encrypt the code:',
                )),
                const SizedBox(height: 8),
                TextField(
                  controller: passwordController,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: tr('Passwort', 'Password'),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tr('Abbrechen', 'Cancel')),
          ),
          FilledButton(
            onPressed: () async {
              final payload = codeController.text.trim();
              final password = passwordController.text.trim();
              
              if (payload.isEmpty || password.isEmpty) return;
              Navigator.pop(dialogContext);
              await _processImportPayload(payload, password, context);
            },
            child: Text(tr('Importieren', 'Import')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentLang = appLanguageNotifier.value;
    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24.0, 56.0, 24.0, 24.0),
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const AdlosLogo(fontSize: 42),
                  const SizedBox(height: 28),
                  if (!_showManualCreate) ...[
                    Text(
                      tr('Willkommen bei Adlos', 'Welcome to Adlos'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 22, color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      tr(
                        'Öffne Adlos auf deinem Smartphone, scanne diesen QR-Code und tippe auf „Anmelden“.',
                        'Open Adlos on your smartphone, scan this QR code and tap "Sign in".',
                      ),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 13, color: Colors.white70),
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
                        data: 'ADLOS_PAIR_V2:$_pairingSessionId:$_pairingSecretKey:$serverUrl',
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
                                ? tr('Bestätigt! Melde an...', 'Confirmed! Signing in...')
                                : tr('Warte auf Scan vom Smartphone...', 'Waiting for smartphone scan...'),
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
                        label: Text(tr('Passwort eingeben & Einloggen', 'Enter password & log in'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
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
                      child: Text(
                        tr('Neues Konto auf diesem Gerät erstellen', 'Create a new account on this device'),
                        style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 12),
                      ),
                    ),
                  ] else ...[
                    Text(tr('Wie möchtest du im Chat heißen?', 'What should your name be in the chat?'), style: const TextStyle(fontSize: 18, color: Colors.white70)),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _nameController,
                      autofocus: true,
                      style: const TextStyle(fontSize: 18),
                      decoration: InputDecoration(
                        labelText: tr('Dein Name', 'Your Name'),
                        border: const OutlineInputBorder(),
                        filled: true,
                        fillColor: const Color(0xFF12202C),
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
                        child: Text(tr('Neues Konto erstellen (Los geht\'s!)', 'Create new account (Let\'s go!)'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Divider(),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.qr_code_scanner, color: Color(0xFF00E5FF)),
                        label: Text(tr('Bestehendes Konto synchronisieren / QR scannen', 'Sync existing account / Scan QR'), style: const TextStyle(color: Color(0xFF00E5FF), fontWeight: FontWeight.w600)),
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
                      label: Text(tr('Zurück zum QR-Code Pairing', 'Back to QR code pairing'), style: const TextStyle(color: Color(0xFF38BDF8))),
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
            Positioned(
              top: 10,
              right: 14,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF12202C).withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF00B4D8).withValues(alpha: 0.35)),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: AppLanguage.supportedLanguages.any((l) => l.code == currentLang) ? currentLang : 'de',
                    dropdownColor: const Color(0xFF12202C),
                    icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Color(0xFF38BDF8), size: 18),
                    isDense: true,
                    items: AppLanguage.supportedLanguages.map((lang) {
                      return DropdownMenuItem<String>(
                        value: lang.code,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(lang.flag, style: const TextStyle(fontSize: 15)),
                            const SizedBox(width: 6),
                            Text(
                              lang.code.toUpperCase(),
                              style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                    onChanged: (newLang) async {
                      if (newLang != null) {
                        await setAppLanguage(newLang);
                        if (mounted) setState(() {});
                      }
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
