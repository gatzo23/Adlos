import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/datasources/local/database_helper.dart';
import '../../domain/models/contact.dart';
import '../../data/repositories/contact_repository.dart';
import '../../core/session/user_session.dart';
import '../../core/crypto/encryption_helper.dart';
import '../../core/l10n/app_localizations.dart';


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
  String? _configuredPin;

  @override
  void initState() {
    super.initState();
    _checkConfiguredPin();
  }

  void _checkConfiguredPin() async {
    final prefs = await SharedPreferences.getInstance();
    final pin = prefs.getString('web_pairing_pin');
    if (mounted && pin != null && pin.isNotEmpty) {
      setState(() {
        _configuredPin = pin;
        _passwordController.text = pin;
      });
    }
  }

  Future<void> _generateQR() async {
    final password = _passwordController.text.trim();
    if (password.isEmpty) {
      setState(() {
        _errorMessage = tr('Bitte gib einen PIN ein.', 'Please enter a PIN.');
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

      final allPrefKeys = prefs.getKeys();
      for (final k in allPrefKeys) {
        if (k.startsWith('room_key_')) {
          final rId = k.replaceFirst('room_key_', '');
          final val = prefs.getString(k)?.trim() ?? '';
          if (val.isNotEmpty) {
            roomKeys[rId] = val;
          }
        }
      }

      final effectiveContactId = contactIdVal.isNotEmpty ? contactIdVal : myContactId;
      for (final c in contacts) {
        final roomId = (c.id == 'homeassistant_bot' || c.isGroup || c.isBot)
            ? c.id
            : (c.isSelf ? 'self_$effectiveContactId' : EncryptionHelper.deriveRoomId(effectiveContactId, c.id));
        final key = prefs.getString('room_key_$roomId');
        if (key != null && key.isNotEmpty) {
          roomKeys[roomId] = key;
        }
        try {
          final msgs = await ChatDatabaseHelper.instance.getMessagesForRoom(roomId, limit: 40);
          if (msgs.isNotEmpty) {
            final List<Map<String, dynamic>> exportedMsgs = [];
            for (final m in msgs) {
              final map = m.toMap();
              map['file_local_path'] = '';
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
          _errorMessage = '${tr('Export fehlgeschlagen:', 'Export failed:')} $e';
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_generatedPayload == null
          ? tr('Konto exportieren', 'Export Account')
          : tr('Synchronisations-QR-Code', 'Sync QR Code')),
      content: SizedBox(
        width: 320,
        child: SingleChildScrollView(
          child: _generatedPayload == null
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _configuredPin != null
                          ? tr(
                              'Dein Kopplungs-PIN aus den Einstellungen wurde als Schlüssel vorausgewählt:',
                              'Your pairing PIN from settings has been preselected as the encryption key:',
                            )
                          : tr(
                              'Gib einen PIN oder ein Passwort ein, um deine Kontodaten sicher zu verschlüsseln:',
                              'Enter a PIN or password to securely encrypt your account data:',
                            ),
                      style: const TextStyle(fontSize: 14, color: Colors.white70),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _passwordController,
                      obscureText: true,
                      autofocus: true,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: _configuredPin != null
                            ? tr('Kopplungs-PIN (aus Einstellungen)', 'Pairing PIN (from settings)')
                            : tr('Kopplungs-PIN / Passwort', 'Pairing PIN / Password'),
                        prefixIcon: const Icon(Icons.pin, color: Color(0xFF00E5FF)),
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
                    Text(
                      tr(
                        'Scanne diesen QR-Code mit der Adlos-App auf deinem anderen Gerät (oder füge den verschlüsselten Code unten ein):',
                        'Scan this QR code with the Adlos app on your other device (or paste the encrypted code below):',
                      ),
                      style: const TextStyle(fontSize: 14, color: Colors.white70),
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
                          return Padding(
                            padding: const EdgeInsets.all(12.0),
                            child: Text(
                              tr(
                                'QR-Code ist zu groß für das Display.\nNutze bitte "In Zwischenablage kopieren".',
                                'QR code is too large for the screen.\nPlease use "Copy to clipboard".',
                              ),
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.black87, fontSize: 12),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      tr('Code für die Zwischenablage:', 'Code for clipboard:'),
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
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
                      label: Text(tr('In Zwischenablage kopieren', 'Copy to clipboard')),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _generatedPayload!));
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(tr('Code in Zwischenablage kopiert!', 'Code copied to clipboard!'))),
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
            child: Text(tr('Abbrechen', 'Cancel')),
          ),
          FilledButton(
            onPressed: _isLoading ? null : _generateQR,
            child: Text(tr('QR-Code generieren', 'Generate QR Code')),
          ),
        ] else ...[
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Schließen', 'Close')),
          ),
        ],
      ],
    );
  }
}

