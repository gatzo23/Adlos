import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/network/pocketbase_manager.dart';
import '../../data/repositories/contact_repository.dart';
import '../../domain/models/contact.dart';
import '../screens/auth/app_lock_screen.dart';

/// Dialog zum Einrichten oder Ändern des Kopplungs-PINs (für Web & Desktop)
void showSetOrChangePinDialog(
  BuildContext context, {
  required bool isInitialSetup,
  VoidCallback? onPinChanged,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final currentStoredPin = prefs.getString('web_pairing_pin') ?? '';

  final oldPinController = TextEditingController();
  final newPinController = TextEditingController();
  final confirmPinController = TextEditingController();

  if (!context.mounted) return;

  String? errorMessage;

  showDialog(
    context: context,
    builder: (dialogCtx) => StatefulBuilder(
      builder: (innerCtx, setInnerState) {
        return AlertDialog(
          title: Text(isInitialSetup ? 'Kopplungs-PIN einrichten' : 'Kopplungs-PIN ändern'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isInitialSetup
                      ? 'Lege einen geheimen PIN (mind. 4 Ziffern) fest. Dieser wird beim Verknüpfen von Web- und Desktop-Apps abgefragt, um dein Konto vor unbefugtem Klonen zu schützen.'
                      : 'Gib deinen alten PIN ein, um einen neuen Kopplungs-PIN festzulegen.',
                  style: const TextStyle(fontSize: 13, color: Colors.white70),
                ),
                const SizedBox(height: 16),
                if (!isInitialSetup) ...[
                  TextField(
                    controller: oldPinController,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Alter PIN',
                      prefixIcon: Icon(Icons.lock_outline),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: newPinController,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: isInitialSetup ? 'Neuer PIN (mind. 4 Ziffern)' : 'Neuer PIN',
                    prefixIcon: const Icon(Icons.pin),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: confirmPinController,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'PIN bestätigen',
                    prefixIcon: Icon(Icons.check_circle_outline),
                    border: OutlineInputBorder(),
                  ),
                ),
                if (errorMessage != null) ...[
                  const SizedBox(height: 12),
                  Text(errorMessage!, style: const TextStyle(color: Colors.redAccent, fontSize: 13)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF00B4D8)),
              onPressed: () async {
                final newPin = newPinController.text.trim();
                final confirmPin = confirmPinController.text.trim();

                if (!isInitialSetup) {
                  final oldPin = oldPinController.text.trim();
                  if (oldPin != currentStoredPin) {
                    setInnerState(() {
                      errorMessage = 'Der alte PIN ist nicht korrekt!';
                    });
                    return;
                  }
                }

                if (newPin.length < 4) {
                  setInnerState(() {
                    errorMessage = 'Der PIN muss mindestens 4 Stellen lang sein.';
                  });
                  return;
                }

                if (newPin != confirmPin) {
                  setInnerState(() {
                    errorMessage = 'Die eingegebenen PINs stimmen nicht überein.';
                  });
                  return;
                }

                await prefs.setString('web_pairing_pin', newPin);
                if (dialogCtx.mounted) {
                  Navigator.pop(dialogCtx);
                }
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(isInitialSetup ? 'Kopplungs-PIN erfolgreich eingerichtet!' : 'Kopplungs-PIN erfolgreich geändert!')),
                  );
                }
                onPinChanged?.call();
              },
              child: Text(isInitialSetup ? 'PIN speichern' : 'PIN ändern'),
            ),
          ],
        );
      },
    ),
  );
}

/// Zeigt das Dialogfenster für App-Einstellungen auf dem HomeScreen an
void showAppSettingsDialog({
  required BuildContext context,
  required String currentServerUrl,
  required String myUsername,
  required String myContactId,
  required ValueNotifier<bool> appLockStateNotifier,
  required Future<void> Function(String newUrl) onServerUrlChanged,
  required VoidCallback onRefreshContacts,
  required VoidCallback onShowMyQr,
  required VoidCallback onScanAndPairWebDevice,
  required VoidCallback onExportAccount,
  required VoidCallback onLogout,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final customTurnUrl = prefs.getString('webrtc_turn_url') ?? '';
  final customTurnUser = prefs.getString('webrtc_turn_user') ?? '';
  final customTurnPass = prefs.getString('webrtc_turn_pass') ?? '';

  final TextEditingController urlController = TextEditingController(text: currentServerUrl);
  final TextEditingController turnUrlController = TextEditingController(text: customTurnUrl);
  final TextEditingController turnUserController = TextEditingController(text: customTurnUser);
  final TextEditingController turnPassController = TextEditingController(text: customTurnPass);

  if (!context.mounted) return;

  showDialog(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('App Einstellungen'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: FutureBuilder<List<Contact>>(
                future: getContacts(),
                builder: (ctx, snapshot) {
                  final selfContact = snapshot.data?.firstWhere(
                    (c) => c.isSelf,
                    orElse: () => Contact(id: myContactId, name: myUsername, serverUrl: currentServerUrl, isSelf: true),
                  );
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
                                final base64 = await ContactRepository.pickAvatarAsBase64();
                                if (base64 != null) {
                                  await updateMyAvatar(base64);
                                  if (dialogContext.mounted) {
                                    Navigator.pop(dialogContext);
                                    onRefreshContacts();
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
                          final base64 = await ContactRepository.pickAvatarAsBase64();
                          if (base64 != null) {
                            await updateMyAvatar(base64);
                            if (dialogContext.mounted) {
                              Navigator.pop(dialogContext);
                              onRefreshContacts();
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
              decoration: const InputDecoration(labelText: 'Server URL (z.B. https://pb.adlos.de)', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            Container(
              decoration: BoxDecoration(
                color: const Color(0xFF0F1B24),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF00B4D8).withValues(alpha: 0.2)),
              ),
              child: Theme(
                data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  initiallyExpanded: customTurnUrl.isNotEmpty,
                  leading: const Icon(Icons.cell_tower, color: Color(0xFF00E5FF)),
                  title: const Text('Eigener TURN-Server (optional)', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                  subtitle: const Text(
                    'Für WebRTC Video- & Sprachanrufe über restriktive Netze (5G/Firewalls)',
                    style: TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                  childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                  children: [
                    const Text(
                      'Standardmäßig nutzt Adlos den integrierten Relay-Server. Falls du einen eigenen Coturn/TURN-Server betreibst, kannst du die Zugangsdaten hier hinterlegen.',
                      style: TextStyle(fontSize: 12, color: Colors.white60),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: turnUrlController,
                      decoration: const InputDecoration(
                        labelText: 'TURN Server URL',
                        hintText: 'turn:turn.beispiel.de:3478',
                        prefixIcon: Icon(Icons.link, size: 20),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: turnUserController,
                      decoration: const InputDecoration(
                        labelText: 'TURN Benutzername',
                        hintText: 'Benutzername (optional)',
                        prefixIcon: Icon(Icons.person_outline, size: 20),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: turnPassController,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'TURN Passwort / Secret',
                        hintText: 'Passwort (optional)',
                        prefixIcon: Icon(Icons.password, size: 20),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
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
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                icon: const Icon(Icons.qr_code),
                label: const Text('Mein QR-Code (Kontakt-Code)'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF00B4D8),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: onShowMyQr,
              ),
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
                        activeThumbColor: const Color(0xFF00E5FF),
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
            const Text('Kopplungs-PIN (Web & Desktop)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            StatefulBuilder(
              builder: (pinCtx, setPinState) {
                return FutureBuilder<String?>(
                  future: SharedPreferences.getInstance().then((p) => p.getString('web_pairing_pin')),
                  builder: (ctx, snap) {
                    final hasPin = snap.data != null && snap.data!.trim().isNotEmpty;
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F1B24),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: hasPin ? const Color(0xFF10B981).withValues(alpha: 0.3) : const Color(0xFF00B4D8).withValues(alpha: 0.2),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                hasPin ? Icons.lock_outline : Icons.lock_open,
                                color: hasPin ? const Color(0xFF10B981) : Colors.amber,
                                size: 24,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      hasPin ? 'Kopplungs-PIN aktiv (••••)' : 'Noch kein PIN vergeben',
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.bold,
                                        color: hasPin ? const Color(0xFF10B981) : Colors.white,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      hasPin
                                          ? 'Schützt vor unbefugtem Klonen bei QR-Scans.'
                                          : 'Kopplung gesperrt, bis hier ein PIN festgelegt wird.',
                                      style: const TextStyle(fontSize: 11, color: Colors.white70),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              icon: Icon(hasPin ? Icons.edit : Icons.add_moderator, size: 16),
                              label: Text(hasPin ? 'PIN ändern' : 'Kopplungs-PIN einrichten'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFF00E5FF),
                                side: const BorderSide(color: Color(0xFF00B4D8)),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                              onPressed: () {
                                showSetOrChangePinDialog(
                                  context,
                                  isInitialSetup: !hasPin,
                                  onPinChanged: () {
                                    setPinState(() {});
                                  },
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
            ),
            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 16),
            const Text('Datensynchronisation', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) ...[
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
                    Navigator.pop(dialogContext);
                    onScanAndPairWebDevice();
                  },
                ),
              ),
              const SizedBox(height: 8),
            ],
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.sync_alt, color: Color(0xFF00E5FF)),
                label: const Text('Konto exportieren (Sync QR)', style: TextStyle(color: Color(0xFF00E5FF))),
                onPressed: () {
                  Navigator.pop(dialogContext);
                  onExportAccount();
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
                      final client = PocketBaseManager.getClient(currentServerUrl);
                      await client.collection('messages').create(body: {
                        'room': 'vault_$myContactId',
                        'type': 'vault_revoke',
                        'sender': myUsername,
                        'text': 'Konto wurde abgemeldet.',
                      });
                    } catch (_) {}
                  }

                  if (choice == 'local' || choice == 'all') {
                    if (dialogContext.mounted) {
                      Navigator.pop(dialogContext);
                    }
                    onLogout();
                  }
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Abbrechen')),
        FilledButton(
          onPressed: () async {
            final newUrl = urlController.text.trim();
            final newTurnUrl = turnUrlController.text.trim();
            final newTurnUser = turnUserController.text.trim();
            final newTurnPass = turnPassController.text.trim();

            final p = await SharedPreferences.getInstance();
            if (newTurnUrl.isNotEmpty) {
              await p.setString('webrtc_turn_url', newTurnUrl);
            } else {
              await p.remove('webrtc_turn_url');
            }

            if (newTurnUser.isNotEmpty) {
              await p.setString('webrtc_turn_user', newTurnUser);
            } else {
              await p.remove('webrtc_turn_user');
            }

            if (newTurnPass.isNotEmpty) {
              await p.setString('webrtc_turn_pass', newTurnPass);
            } else {
              await p.remove('webrtc_turn_pass');
            }

            if (dialogContext.mounted) Navigator.pop(dialogContext);
            await onServerUrlChanged(newUrl);
          },
          child: const Text('Speichern'),
        ),
      ],
    ),
  );
}
