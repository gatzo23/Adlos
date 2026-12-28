import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/relay_config.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/network/pocketbase_manager.dart';
import '../../core/services/phone_directory_service.dart';
import '../../core/services/time_tracking_service.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories/contact_repository.dart';
import '../../domain/models/contact.dart';
import '../screens/auth/app_lock_screen.dart';
import '../widgets/time_tracking_bar.dart';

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
          title: Text(
            isInitialSetup
                ? tr('Kopplungs-PIN einrichten', 'Set up Pairing PIN')
                : tr('Kopplungs-PIN ändern', 'Change Pairing PIN'),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isInitialSetup
                      ? tr(
                          'Lege einen geheimen PIN (mind. 4 Ziffern) fest. Dieser wird beim Verknüpfen von Web- und Desktop-Apps abgefragt, um dein Konto vor unbefugtem Klonen zu schützen.',
                          'Set a secret PIN (at least 4 digits). This PIN is required when linking Web and Desktop apps to protect your account against unauthorized cloning.',
                        )
                      : tr(
                          'Gib deinen alten PIN ein, um einen neuen Kopplungs-PIN festzulegen.',
                          'Enter your old PIN to set a new Pairing PIN.',
                        ),
                  style: TextStyle(fontSize: 13, color: innerCtx.adlosColors.textSecondary),
                ),
                const SizedBox(height: 16),
                if (!isInitialSetup) ...[
                  TextField(
                    controller: oldPinController,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: tr('Alter PIN', 'Old PIN'),
                      prefixIcon: const Icon(Icons.lock_outline),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: newPinController,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: isInitialSetup
                        ? tr('Neuer PIN (mind. 4 Ziffern)', 'New PIN (min. 4 digits)')
                        : tr('Neuer PIN', 'New PIN'),
                    prefixIcon: const Icon(Icons.pin),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: confirmPinController,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: tr('PIN bestätigen', 'Confirm PIN'),
                    prefixIcon: const Icon(Icons.check_circle_outline),
                    border: const OutlineInputBorder(),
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
              child: Text(tr('Abbrechen', 'Cancel')),
            ),
            FilledButton(
              onPressed: () async {
                final newPin = newPinController.text.trim();
                final confirmPin = confirmPinController.text.trim();

                if (!isInitialSetup) {
                  final oldPin = oldPinController.text.trim();
                  if (oldPin != currentStoredPin) {
                    setInnerState(() {
                      errorMessage = tr('Der alte PIN ist nicht korrekt!', 'The old PIN is incorrect!');
                    });
                    return;
                  }
                }

                if (newPin.length < 4) {
                  setInnerState(() {
                    errorMessage = tr('Der PIN muss mindestens 4 Stellen lang sein.', 'The PIN must be at least 4 digits long.');
                  });
                  return;
                }

                if (newPin != confirmPin) {
                  setInnerState(() {
                    errorMessage = tr('Die eingegebenen PINs stimmen nicht überein.', 'The entered PINs do not match.');
                  });
                  return;
                }

                await prefs.setString('web_pairing_pin', newPin);
                if (dialogCtx.mounted) {
                  Navigator.pop(dialogCtx);
                }
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        isInitialSetup
                            ? tr('Kopplungs-PIN erfolgreich eingerichtet!', 'Pairing PIN set up successfully!')
                            : tr('Kopplungs-PIN erfolgreich geändert!', 'Pairing PIN changed successfully!'),
                      ),
                    ),
                  );
                }
                onPinChanged?.call();
              },
              child: Text(isInitialSetup ? tr('PIN speichern', 'Save PIN') : tr('PIN ändern', 'Change PIN')),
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

  final bool usingHiddenDefaultRelay = DefaultRelayConfig.isDefaultRelay(currentServerUrl);
  final TextEditingController urlController = TextEditingController(
    text: usingHiddenDefaultRelay ? '' : currentServerUrl,
  );
  final TextEditingController turnUrlController = TextEditingController(text: customTurnUrl);
  final TextEditingController turnUserController = TextEditingController(text: customTurnUser);
  final TextEditingController turnPassController = TextEditingController(text: customTurnPass);

  if (!context.mounted) return;

  showDialog(
    context: context,
    builder: (dialogContext) => ValueListenableBuilder<String>(
      valueListenable: appLanguageNotifier,
      builder: (context, currentLang, _) => ValueListenableBuilder<AppThemeMode>(
        valueListenable: appThemeNotifier,
        builder: (context, currentThemeMode, _) {
          final theme = Theme.of(context);
          final cs = theme.colorScheme;
          final ac = context.adlosColors;

          return AlertDialog(
        title: Text(tr('App Einstellungen', 'App Settings')),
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
                              backgroundColor: cs.primary.withValues(alpha: 0.2),
                              backgroundImage: avatarProvider,
                              child: avatarProvider == null
                                  ? Icon(Icons.person, size: 44, color: ac.accent)
                                  : null,
                            ),
                            CircleAvatar(
                              radius: 14,
                              backgroundColor: cs.primary,
                              child: IconButton(
                                padding: EdgeInsets.zero,
                                icon: Icon(Icons.camera_alt, size: 14, color: cs.onPrimary),
                                onPressed: () async {
                                  final base64 = await ContactRepository.pickAvatarAsBase64();
                                  if (base64 != null) {
                                    await updateMyAvatar(base64);
                                    if (dialogContext.mounted) {
                                      Navigator.pop(dialogContext);
                                      onRefreshContacts();
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            tr(
                                              'Profilbild aktualisiert und an Kontakte synchronisiert!',
                                              'Profile picture updated and synced with contacts!',
                                            ),
                                          ),
                                        ),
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
                          icon: Icon(Icons.photo_library, size: 16, color: ac.accentSoft),
                          label: Text(
                            tr('Profilbild ändern', 'Change profile picture'),
                            style: TextStyle(fontSize: 13, color: ac.accentSoft),
                          ),
                          onPressed: () async {
                            final base64 = await ContactRepository.pickAvatarAsBase64();
                            if (base64 != null) {
                              await updateMyAvatar(base64);
                              if (dialogContext.mounted) {
                                Navigator.pop(dialogContext);
                                onRefreshContacts();
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      tr(
                                        'Profilbild aktualisiert und an Kontakte synchronisiert!',
                                        'Profile picture updated and synced with contacts!',
                                      ),
                                    ),
                                  ),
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
              Row(
                children: [
                  Icon(Icons.language_rounded, size: 18, color: ac.accent),
                  const SizedBox(width: 8),
                  Text(
                    tr('App-Sprache', 'App Language'),
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                decoration: BoxDecoration(
                  color: ac.surfaceAlt,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: ac.borderSubtle),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: AppLanguage.supportedLanguages.any((l) => l.code == currentLang) ? currentLang : 'de',
                    isExpanded: true,
                    dropdownColor: theme.cardColor,
                    icon: Icon(Icons.arrow_drop_down, color: ac.accent),
                    items: AppLanguage.supportedLanguages.map((lang) {
                      return DropdownMenuItem<String>(
                        value: lang.code,
                        child: Row(
                          children: [
                            Text(lang.flag, style: const TextStyle(fontSize: 18)),
                            const SizedBox(width: 10),
                            Text(
                              lang.label,
                              style: TextStyle(color: cs.onSurface, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                    onChanged: (String? newLang) async {
                      if (newLang != null) {
                        await setAppLanguage(newLang);
                        onRefreshContacts();
                      }
                    },
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Icon(Icons.palette_rounded, size: 18, color: ac.accent),
                  const SizedBox(width: 8),
                  Text(
                    tr('Farbschema', 'Color Scheme'),
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Column(
                children: AppThemeMode.values.map((mode) {
                  final isSelected = currentThemeMode == mode;
                  final swatches = mode.previewColors;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () async {
                        await setAppTheme(mode);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: isSelected ? cs.primary.withValues(alpha: 0.14) : ac.surfaceAlt,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isSelected ? cs.primary : ac.borderSubtle,
                            width: isSelected ? 1.8 : 1.0,
                          ),
                        ),
                        child: Row(
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: swatches.map((color) {
                                return Container(
                                  width: 16,
                                  height: 16,
                                  margin: const EdgeInsets.only(right: 4),
                                  decoration: BoxDecoration(
                                    color: color,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: cs.onSurface.withValues(alpha: 0.28),
                                      width: 1,
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    mode.label,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.bold,
                                      color: cs.onSurface,
                                    ),
                                  ),
                                  Text(
                                    mode.subtitle,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: ac.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (isSelected)
                              Icon(Icons.check_circle_rounded, color: cs.primary, size: 20)
                            else
                              Icon(mode.icon, color: ac.textMuted, size: 18),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 8),
              Text(
                tr('PocketBase Server', 'PocketBase Server'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: urlController,
                decoration: InputDecoration(
                  labelText: tr('Eigener PocketBase Server (optional)', 'Custom PocketBase Server (optional)'),
                  hintText: DefaultRelayConfig.hasDefaultRelay
                      ? tr('Standard-Relay aktiv (leer lassen)', 'Default relay active (leave empty)')
                      : tr('https://your-pocketbase.example.com', 'https://your-pocketbase.example.com'),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Container(
                decoration: BoxDecoration(
                  color: ac.surfaceAlt,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: ac.borderSubtle),
                ),
                child: Theme(
                  data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    initiallyExpanded: customTurnUrl.isNotEmpty,
                    leading: Icon(Icons.cell_tower, color: ac.accent),
                    title: Text(
                      tr('Eigener TURN-Server (optional)', 'Custom TURN Server (optional)'),
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(
                      tr(
                        'Für WebRTC Video- & Sprachanrufe über restriktive Netze (5G/Firewalls)',
                        'For WebRTC video & voice calls across restrictive networks (5G/Firewalls)',
                      ),
                      style: TextStyle(fontSize: 11, color: ac.textSecondary),
                    ),
                    childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                    children: [
                      Text(
                        tr(
                          'Standardmäßig nutzt Adlos den integrierten Relay-Server. Falls du einen eigenen Coturn/TURN-Server betreibst, kannst du die Zugangsdaten hier hinterlegen.',
                          'By default, Adlos uses the built-in relay server. If you run your own Coturn/TURN server, you can enter its credentials here.',
                        ),
                        style: TextStyle(fontSize: 12, color: ac.textMuted),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: turnUrlController,
                        decoration: InputDecoration(
                          labelText: tr('TURN Server URL', 'TURN Server URL'),
                          hintText: 'turn:turn.example.com:3478',
                          prefixIcon: const Icon(Icons.link, size: 20),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: turnUserController,
                        decoration: InputDecoration(
                          labelText: tr('TURN Benutzername', 'TURN Username'),
                          hintText: tr('Benutzername (optional)', 'Username (optional)'),
                          prefixIcon: const Icon(Icons.person_outline, size: 20),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: turnPassController,
                        obscureText: true,
                        decoration: InputDecoration(
                          labelText: tr('TURN Passwort / Secret', 'TURN Password / Secret'),
                          hintText: tr('Passwort (optional)', 'Password (optional)'),
                          prefixIcon: const Icon(Icons.password, size: 20),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                tr('Mein Name (Benutzername)', 'My Name (Username)'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: TextEditingController(text: myUsername),
                enabled: false,
                readOnly: true,
                decoration: InputDecoration(
                  labelText: tr('Dein Name (nicht veränderbar)', 'Your Name (cannot be changed)'),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  icon: const Icon(Icons.qr_code),
                  label: Text(tr('Mein QR-Code (Kontakt-Code)', 'My QR Code (Contact Code)')),
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.primary,
                    foregroundColor: cs.onPrimary,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: onShowMyQr,
                ),
              ),
              const SizedBox(height: 16),
              const Divider(),
              const SizedBox(height: 16),
              Text(
                tr('Sicherheit', 'Security'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 8),
              StatefulBuilder(
                builder: (dialogCtx, setDialogState) {
                  return FutureBuilder<bool>(
                    future: SharedPreferences.getInstance().then((p) => p.getBool('app_lock_biometric_enabled') ?? false),
                    builder: (ctx, snap) {
                      final isLockOn = snap.data ?? appLockStateNotifier.value;
                      return Container(
                        decoration: BoxDecoration(
                          color: ac.surfaceAlt,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: ac.borderSubtle),
                        ),
                        child: SwitchListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                          secondary: Icon(Icons.fingerprint, color: ac.accent, size: 28),
                          title: Text(
                            tr('App-Sperre (Biometrie)', 'App Lock (Biometrics)'),
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                          ),
                          subtitle: Text(
                            tr(
                              'Sichert Adlos beim Start und im Hintergrund mit Fingerabdruck / Gesichtserkennung ab.',
                              'Secures Adlos on startup and in the background with fingerprint / face unlock.',
                            ),
                            style: TextStyle(fontSize: 11, color: ac.textSecondary),
                          ),
                          value: isLockOn,
                          activeThumbColor: ac.accent,
                          onChanged: (bool enable) async {
                            if (enable) {
                              final canAuth = await BiometricLockHelper.isBiometricAvailable();
                              if (!canAuth) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        tr(
                                          'Keine Biometrie oder Gerätesperre auf diesem Gerät eingerichtet.',
                                          'No biometrics or device lock set up on this device.',
                                        ),
                                      ),
                                    ),
                                  );
                                }
                                return;
                              }
                              final ok = await BiometricLockHelper.authenticate(
                                reason: tr(
                                  'Bestätige deinen Fingerabdruck, um die App-Sperre zu aktivieren.',
                                  'Confirm your fingerprint to enable App Lock.',
                                ),
                              );
                              if (!ok) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        tr(
                                          'Authentifizierung abgebrochen oder fehlgeschlagen.',
                                          'Authentication cancelled or failed.',
                                        ),
                                      ),
                                    ),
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
              Text(
                tr('Telefonnummer (Erreichbarkeit)', 'Phone Number (Discoverability)'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 6),
              Text(
                tr(
                  'Optional: Hinterlege deine Nummer, damit Kollegen dich im Telefonbuch als Adlos-Kontakt sehen (nur gehasht, kein Klartext auf dem Server).',
                  'Optional: Link your number so colleagues see you as an Adlos contact in their phonebook (hashed only, never plaintext on server).',
                ),
                style: TextStyle(fontSize: 11.5, color: ac.textSecondary),
              ),
              const SizedBox(height: 8),
              StatefulBuilder(
                builder: (phoneCtx, setPhoneState) {
                  return FutureBuilder<String>(
                    future: PhoneDirectoryService.getSavedPhoneNumber(),
                    builder: (ctx, snap) {
                      final savedPhone = snap.data ?? '';
                      final phoneCtrl = TextEditingController(text: savedPhone);
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: ac.surfaceAlt,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: ac.borderSubtle),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextField(
                              controller: phoneCtrl,
                              keyboardType: TextInputType.phone,
                              decoration: InputDecoration(
                                isDense: true,
                                prefixIcon: const Icon(Icons.phone_rounded, size: 18),
                                hintText: '+49 170 1234567',
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: FilledButton(
                                    onPressed: () async {
                                      try {
                                        final e164 = await PhoneDirectoryService.registerMyPhoneNumber(phoneCtrl.text);
                                        if (ctx.mounted) {
                                          ScaffoldMessenger.of(ctx).showSnackBar(
                                            SnackBar(
                                              backgroundColor: const Color(0xFF10B981),
                                              content: Text('${tr('Nummer gespeichert:', 'Number saved:')} $e164'),
                                            ),
                                          );
                                        }
                                        setPhoneState(() {});
                                      } catch (_) {
                                        if (ctx.mounted) {
                                          ScaffoldMessenger.of(ctx).showSnackBar(
                                            SnackBar(
                                              backgroundColor: Colors.orangeAccent,
                                              content: Text(tr('Bitte eine gültige Telefonnummer eingeben.', 'Please enter a valid phone number.')),
                                            ),
                                          );
                                        }
                                      }
                                    },
                                    child: Text(tr('Speichern', 'Save')),
                                  ),
                                ),
                                if (savedPhone.isNotEmpty) ...[
                                  const SizedBox(width: 8),
                                  OutlinedButton(
                                    onPressed: () async {
                                      await PhoneDirectoryService.unregisterMyPhoneNumber();
                                      if (ctx.mounted) {
                                        ScaffoldMessenger.of(ctx).showSnackBar(
                                          SnackBar(
                                            content: Text(tr('Telefonnummer entfernt.', 'Phone number removed.')),
                                          ),
                                        );
                                      }
                                      setPhoneState(() {});
                                    },
                                    child: Text(tr('Entfernen', 'Remove')),
                                  ),
                                ],
                              ],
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
              Text(
                tr('Arbeitszeiterfassung (Adlos Work)', 'Work Time Tracking (Adlos Work)'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 8),
              StatefulBuilder(
                builder: (ttCtx, setTtState) {
                  return FutureBuilder<bool>(
                    future: TimeTrackingService.isEnabled(),
                    builder: (ctx, snap) {
                      final isTtOn = snap.data ?? true;
                      return Container(
                        decoration: BoxDecoration(
                          color: ac.surfaceAlt,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: ac.borderSubtle),
                        ),
                        child: Column(
                          children: [
                            SwitchListTile(
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                              secondary: Icon(Icons.timer_outlined, color: ac.accent, size: 26),
                              title: Text(
                                tr('Zeiterfassungs-Leiste in Work-Räumen', 'Time tracking bar in Work rooms'),
                                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                              ),
                              subtitle: Text(
                                tr(
                                  'Zeigt Start, Pause und Feierabend automatisch oben in Baustellen-/Projekt-Räumen mit Adlos Work an.',
                                  'Automatically displays Start, Break, and Clock-out buttons in project rooms with Adlos Work.',
                                ),
                                style: TextStyle(fontSize: 11, color: ac.textSecondary),
                              ),
                              value: isTtOn,
                              activeThumbColor: ac.accent,
                              onChanged: (bool val) async {
                                await TimeTrackingService.setEnabled(val);
                                setTtState(() {});
                              },
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                              child: SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  icon: const Icon(Icons.assignment_outlined, size: 18),
                                  label: Text(tr('Mein Monatsnachweis (Stundenzettel)', 'My Monthly Timesheet')),
                                  onPressed: () {
                                    showMonthlyTimesheetDialog(
                                      context,
                                      employeeName: myUsername.isNotEmpty ? myUsername : 'Mitarbeiter',
                                    );
                                  },
                                ),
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
              Text(
                tr('Datensynchronisation', 'Data Synchronization'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 8),
              if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) ...[
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    icon: Icon(Icons.qr_code_scanner, color: cs.onPrimary),
                    label: Text(
                      tr('Web-Gerät verknüpfen (QR scannen)', 'Link Web Device (Scan QR)'),
                      style: TextStyle(color: cs.onPrimary, fontWeight: FontWeight.bold),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: cs.primary,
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
                  icon: Icon(Icons.sync_alt, color: ac.accent),
                  label: Text(
                    tr('Konto exportieren (Sync QR)', 'Export Account (Sync QR)'),
                    style: TextStyle(color: ac.accent),
                  ),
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
                  label: Text(
                    tr('Konto abmelden / Gerät entkoppeln', 'Log out / Unlink device'),
                    style: const TextStyle(color: Colors.redAccent),
                  ),
                  onPressed: () async {
                    final choice = await showDialog<String>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: Text(tr('Konto abmelden / löschen', 'Log out / Delete account')),
                        content: Text(
                          tr(
                            'Möchtest du dich nur auf diesem Gerät abmelden oder das Konto auf ALLEN synchronisierten Geräten abmelden / löschen?',
                            'Do you want to log out only on this device or log out / delete the account on ALL synced devices?',
                          ),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, 'cancel'),
                            child: Text(tr('Abbrechen', 'Cancel')),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, 'local'),
                            child: Text(tr('Nur dieses Gerät', 'This device only')),
                          ),
                          FilledButton(
                            style: FilledButton.styleFrom(backgroundColor: Colors.red),
                            onPressed: () => Navigator.pop(ctx, 'all'),
                            child: Text(tr('Auf allen Geräten', 'On all devices')),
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
              const SizedBox(height: 16),
              const Divider(),
              const SizedBox(height: 12),
              Text(
                tr('Rechtliches & Datenschutz', 'Legal & Privacy'),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  icon: Icon(Icons.privacy_tip_outlined, color: ac.accentSoft),
                  label: Text(
                    tr('Datenschutzerklärung & Kontolöschung', 'Privacy Policy & Account Deletion'),
                    style: TextStyle(color: ac.accentSoft),
                  ),
                  onPressed: () {
                    const privacyUrl = 'https://github.com/gatzo23/Adlos/blob/master/PRIVACY_POLICY.md';
                    showDialog(
                      context: context,
                      builder: (privacyCtx) => AlertDialog(
                        title: Row(
                          children: [
                            Icon(Icons.shield_outlined, color: privacyCtx.adlosColors.accent),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                tr('Datenschutz & Kontolöschung', 'Privacy & Account Deletion'),
                                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                        content: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                tr(
                                  '1. Zero-Storage & Ende-zu-Ende-Verschlüsselung (E2EE)\n'
                                  'Adlos speichert keine dauerhaften Nutzerkonten auf einem Server. Dein Profil, deine Kontakte und kryptografischen Schlüssel (AES-256) liegen ausschließlich lokal auf deinem Gerät. Nachrichten werden auf dem Relay-Server sofort nach Zustellung rückstandslos gelöscht.\n\n'
                                  '2. Berechtigungen (Kamera, Mikrofon, Standort)\n'
                                  '• Kamera & Mikrofon: Nur für QR-Scans, Medienaufnahmen und verschlüsselte WebRTC-Anrufe.\n'
                                  '• Standort (Vordergrund): Nur einmalig beim aktiven Tippen auf „Standort teilen“ im Chat. Kein Hintergrund-Tracking.\n\n'
                                  '3. Kontolöschung (Account Deletion)\n'
                                  'Über „Einstellungen ➔ Konto abmelden / Gerät entkoppeln“ kannst du dein lokales Profil, alle E2EE-Schlüssel und sämtliche Nachrichten jederzeit sofort auf diesem oder allen synchronisierten Geräten vollständig löschen.',
                                  '1. Zero-Storage & End-to-End Encryption (E2EE)\n'
                                  'Adlos does not store persistent user accounts on any server. Your profile, contacts, and cryptographic keys (AES-256) reside exclusively on your local device. Messages on the relay server are permanently deleted immediately upon delivery.\n\n'
                                  '2. Permissions (Camera, Microphone, Location)\n'
                                  '• Camera & Microphone: Used strictly for QR scans, media capture, and encrypted WebRTC calls.\n'
                                  '• Location (Foreground): Accessed once only when actively tapping "Share Location" in a chat. No background tracking.\n\n'
                                  '3. Account & Data Deletion\n'
                                  'Via "Settings ➔ Log out / Unlink device", you can immediately and permanently delete your local profile, all E2EE keys, and all messages on this device or across all synced devices at any time.',
                                ),
                                style: TextStyle(fontSize: 13, color: privacyCtx.adlosColors.textSecondary, height: 1.45),
                              ),
                            ],
                          ),
                        ),
                        actions: [
                          TextButton.icon(
                            icon: const Icon(Icons.open_in_new, size: 16),
                            label: Text(tr('Online öffnen', 'Open Online')),
                            onPressed: () async {
                              final uri = Uri.parse(privacyUrl);
                              await launchUrl(uri, mode: LaunchMode.externalApplication);
                            },
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(privacyCtx),
                            child: Text(tr('Schließen', 'Close')),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tr('Abbrechen', 'Cancel')),
          ),
          FilledButton(
            onPressed: () async {
              final typedUrl = urlController.text.trim();
              final newUrl = typedUrl.isEmpty && DefaultRelayConfig.hasDefaultRelay
                  ? DefaultRelayConfig.defaultRelayUrl
                  : typedUrl;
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
            child: Text(tr('Speichern', 'Save')),
          ),
        ],
      );
        },
      ),
    ),
  );
}
