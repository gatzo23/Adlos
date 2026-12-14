import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/contact.dart';
import '../../domain/models/bot_scan_result.dart';
import '../../data/repositories/contact_repository.dart';
import '../../data/services/home_assistant_service.dart';
import '../../core/network/pocketbase_manager.dart';
import '../../core/crypto/encryption_helper.dart';
import '../../core/l10n/app_localizations.dart';
import '../screens/scanner/qr_scanner_screen.dart';

// --- BOT SETUP & MODALS ---

Future<void> _showBotSetupModal(
  BuildContext context,
  BotScanResult scanResult, {
  Function(String url)? onComplete,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final directKey = await EncryptionHelper.getRoomKey(scanResult.id);
  final existingKey = directKey.isNotEmpty
      ? directKey
      : await EncryptionHelper.getRoomKey('homeassistant_bot');
  final TextEditingController nameController = TextEditingController(
    text: scanResult.name,
  );
  final TextEditingController urlController = TextEditingController(
    text: scanResult.url,
  );
  final TextEditingController tokenController = TextEditingController(
    text: scanResult.token ?? '',
  );
  final TextEditingController keyController = TextEditingController(
    text: (scanResult.encryptionKey != null && scanResult.encryptionKey!.isNotEmpty)
        ? scanResult.encryptionKey!
        : existingKey,
  );

  var currentScanResult = scanResult;
  bool isTesting = false;

  await showDialog(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            const Icon(Icons.smart_toy_outlined, color: Color(0xFF03A9F4), size: 28),
            const SizedBox(width: 10),
            Expanded(child: Text(tr('${currentScanResult.name} verknüpfen', 'Connect ${currentScanResult.name}'), style: const TextStyle(fontSize: 18))),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr(
                  'Gib bitte den Namen, die Server-/Webhook-Adresse und optional Token und E2EE-Schlüssel ein (oder scanne den QR-Code):',
                  'Please enter the name, server/webhook address, and optional token and E2EE key (or scan the QR code):',
                ),
                style: const TextStyle(fontSize: 14, color: Colors.white70),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.qr_code_scanner, color: Color(0xFF03A9F4)),
                  label: Text(tr('QR-Code scannen', 'Scan QR code')),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  onPressed: () async {
                    final scanned = await Navigator.push<String>(
                      context,
                      MaterialPageRoute(
                        builder: (scanCtx) => QRScannerScreen(
                          onScanSuccess: (data) {
                            Navigator.pop(scanCtx, data);
                          },
                        ),
                      ),
                    );
                    if (scanned != null && scanned.isNotEmpty) {
                      final parsed = parseBotPayload(scanned);
                      if (parsed != null) {
                        setDialogState(() {
                          if (parsed.name.isNotEmpty) {
                            nameController.text = parsed.name;
                          }
                          if (parsed.url.isNotEmpty) {
                            urlController.text = parsed.url;
                          }
                          if (parsed.token != null && parsed.token!.isNotEmpty) {
                            tokenController.text = parsed.token!;
                          }
                          if (parsed.encryptionKey != null && parsed.encryptionKey!.isNotEmpty) {
                            keyController.text = parsed.encryptionKey!;
                          }
                          currentScanResult = parsed;
                        });
                      }
                    }
                  },
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: nameController,
                decoration: InputDecoration(
                  labelText: tr('Name des Dienstes / Bots', 'Service / Bot name'),
                  hintText: tr('z.B. Proxmox, Home Assistant, Kalender', 'e.g. Proxmox, Home Assistant, Calendar'),
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.badge_outlined),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: urlController,
                decoration: InputDecoration(
                  labelText: tr('Dienst- / Webhook-URL', 'Service / Webhook URL'),
                  hintText: 'https://...',
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.link),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: tokenController,
                obscureText: true,
                maxLines: 1,
                decoration: InputDecoration(
                  labelText: tr('Auth Token / API-Key (Optional)', 'Auth Token / API Key (Optional)'),
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.key),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: keyController,
                obscureText: false,
                maxLines: 1,
                decoration: InputDecoration(
                  labelText: tr('Verschlüsselungsschlüssel (Optional)', 'Encryption Key (Optional)'),
                  hintText: tr('E2EE-Schlüssel aus QR-Code', 'E2EE key from QR code'),
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.security),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.copy, size: 20),
                    tooltip: tr('Schlüssel kopieren', 'Copy key'),
                    onPressed: () {
                      if (keyController.text.trim().isNotEmpty) {
                        Clipboard.setData(ClipboardData(text: keyController.text.trim()));
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(tr('Schlüssel in die Zwischenablage kopiert!', 'Key copied to clipboard!'))),
                        );
                      }
                    },
                  ),
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                icon: isTesting
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.wifi_find),
                label: Text(isTesting ? tr('Prüfe Verbindung...', 'Checking connection...') : tr('Verbindung testen', 'Test connection')),
                onPressed: isTesting
                    ? null
                    : () async {
                        setDialogState(() { isTesting = true; });
                        final testUrl = urlController.text.trim();
                        final testToken = tokenController.text.trim();
                        final cleanUrl = testUrl.endsWith('/') ? testUrl.substring(0, testUrl.length - 1) : testUrl;
                        final webhookId = currentScanResult.webhookId;

                        try {
                          bool success = false;
                          String successMsg = tr('✅ Verbindung erfolgreich!', '✅ Connection successful!');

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
                                successMsg = tr('✅ Verbindung zum Webhook erfolgreich!', '✅ Connected to webhook successfully!');
                              }
                            } catch (_) {}
                          }

                          if (!success && cleanUrl.isNotEmpty) {
                            try {
                              final healthEndpoint = Uri.parse('$cleanUrl/api/health');
                              final healthRes = await http.get(healthEndpoint).timeout(const Duration(seconds: 4));
                              if (healthRes.statusCode == 200) {
                                success = true;
                                successMsg = tr('✅ PocketBase Server erreichbar!', '✅ PocketBase server reachable!');
                              }
                            } catch (_) {}
                          }

                          if (!success && cleanUrl.isNotEmpty) {
                            try {
                              final headers = <String, String>{};
                              if (testToken.isNotEmpty) {
                                headers['Authorization'] = 'Bearer $testToken';
                              }
                              final endpoint = Uri.parse(cleanUrl);
                              final res = await http.get(
                                endpoint,
                                headers: headers,
                              ).timeout(const Duration(seconds: 5));

                              if (res.statusCode >= 200 && res.statusCode < 500) {
                                success = true;
                                successMsg = tr('✅ Server erreichbar (Status ${res.statusCode})!', '✅ Server reachable (status ${res.statusCode})!');
                              }
                            } catch (_) {}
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
                                SnackBar(
                                  backgroundColor: Colors.orangeAccent,
                                  content: Text(tr('⚠️ Keine Antwort oder Fehler. URL und Token prüfen.', '⚠️ No response or error. Please check URL and token.')),
                                ),
                              );
                            }
                          }
                        } catch (e) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                backgroundColor: Colors.redAccent,
                                content: Text(tr('❌ Keine Verbindung: $e', '❌ No connection: $e')),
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
            child: Text(tr('Abbrechen', 'Cancel'), style: const TextStyle(color: Colors.grey)),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.check),
            label: Text(tr('Verbinden & Chat öffnen', 'Connect & open chat')),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF03A9F4)),
            onPressed: () async {
              final finalName = nameController.text.trim().isNotEmpty
                  ? nameController.text.trim()
                  : currentScanResult.name;
              final finalUrl = urlController.text.trim();
              final finalToken = tokenController.text.trim();
              final cleanUrl = finalUrl.endsWith('/') ? finalUrl.substring(0, finalUrl.length - 1) : finalUrl;
              final botId = currentScanResult.id;

              if (cleanUrl.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(tr('Bitte eine URL eingeben!', 'Please enter a URL!'))),
                );
                return;
              }

              final prefs = await SharedPreferences.getInstance();
              final finalKey = keyController.text.trim();
              if (finalKey.isNotEmpty) {
                await EncryptionHelper.saveRoomKey(botId, finalKey);
              } else if (currentScanResult.encryptionKey != null && currentScanResult.encryptionKey!.trim().isNotEmpty) {
                await EncryptionHelper.saveRoomKey(botId, currentScanResult.encryptionKey!.trim());
              }

              if (botId == 'homeassistant_bot' || isHomeAssistantContact(Contact(id: botId, name: finalName, serverUrl: cleanUrl))) {
                await prefs.setBool('ha_bot_deleted', false);
                await prefs.setString('ha_url', cleanUrl);
                await prefs.setString('ha_token', finalToken);
                if (currentScanResult.webhookId != null && currentScanResult.webhookId!.isNotEmpty) {
                  await prefs.setString('ha_webhook_id', currentScanResult.webhookId!);
                } else {
                  await prefs.remove('ha_webhook_id');
                }
                await prefs.setBool('ha_chat_enabled', true);

                registerUserWithHomeAssistant(
                  haUrl: cleanUrl,
                  haToken: finalToken,
                  webhookId: currentScanResult.webhookId,
                );
              }

              await addContact(
                botId,
                finalName,
                cleanUrl,
                isGroup: false,
                isBot: true,
                isGroupOnly: currentScanResult.groupOnly,
                botUrl: cleanUrl,
                botToken: finalToken.isNotEmpty ? finalToken : null,
                botKey: finalKey.isNotEmpty ? finalKey : null,
              );

              final activeIds = prefs.getStringList('active_chats') ?? [];
              if (currentScanResult.groupOnly) {
                if (activeIds.remove(botId)) {
                  await prefs.setStringList('active_chats', activeIds);
                }
              } else if (!activeIds.contains(botId)) {
                activeIds.add(botId);
                await prefs.setStringList('active_chats', activeIds);
              }

              final isPocketBase = currentScanResult.groupOnly ||
                  (currentScanResult.homeServer != null && currentScanResult.homeServer!.isNotEmpty) ||
                  cleanUrl.contains('pocket') ||
                  cleanUrl.endsWith(':8090') ||
                  cleanUrl == serverUrl;
              if (isPocketBase) {
                await sendContactHandshake(
                  botId,
                  cleanUrl,
                  overrideKey: finalKey.isNotEmpty ? finalKey : null,
                );
              }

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

Future<void> _showHomeAssistantSetupModal(
  BuildContext context,
  BotScanResult scanResult, {
  Function(String url)? onComplete,
}) => _showBotSetupModal(context, scanResult, onComplete: onComplete);


Future<void> showBotSetupModal(
  BuildContext context,
  BotScanResult scanResult, {
  Function(String url)? onComplete,
}) => _showBotSetupModal(context, scanResult, onComplete: onComplete);

Future<void> showHomeAssistantSetupModal(
  BuildContext context,
  BotScanResult scanResult, {
  Function(String url)? onComplete,
}) => _showHomeAssistantSetupModal(context, scanResult, onComplete: onComplete);
