import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/crypto/encryption_helper.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/services/phone_directory_service.dart';
import '../../../core/session/user_session.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/repositories/contact_repository.dart';
import '../../../data/services/sync_service.dart';

class _DeviceContactEntry {
  final String displayName;
  final String displayPhone;
  final String e164;
  final AdlosPhoneProfile? adlosProfile;

  const _DeviceContactEntry({
    required this.displayName,
    required this.displayPhone,
    required this.e164,
    this.adlosProfile,
  });

  bool get isOnAdlos => adlosProfile != null;
}

/// Phone-number & phonebook contact discovery screen.
///
/// - No intrusive popups asking whether someone has Adlos installed.
/// - Locally hashes phonebook numbers (SHA-256) and quietly marks contacts who
///   can be reached via Adlos with an inline "Über Adlos chatten" badge.
/// - Also lets users search/connect by typing any phone number directly.
class PhoneContactsScreen extends StatefulWidget {
  final void Function(String roomId, String roomName, String serverUrl) onStartChat;

  const PhoneContactsScreen({
    super.key,
    required this.onStartChat,
  });

  @override
  State<PhoneContactsScreen> createState() => _PhoneContactsScreenState();
}

class _PhoneContactsScreenState extends State<PhoneContactsScreen> {
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _myPhoneController = TextEditingController();

  bool _loadingContacts = false;
  bool _permissionDenied = false;
  bool _savingOwnPhone = false;
  bool _searchingDirect = false;
  bool _startingChat = false;

  String _mySavedPhone = '';
  String _directLookupHint = '';
  AdlosPhoneProfile? _directMatch;
  List<_DeviceContactEntry> _entries = const [];

  bool get _supportsDevicePhonebook => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _myPhoneController.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final saved = await PhoneDirectoryService.getSavedPhoneNumber();
    if (mounted) {
      setState(() {
        _mySavedPhone = saved;
        _myPhoneController.text = saved;
      });
    }
    if (_supportsDevicePhonebook) {
      await _loadPhonebookAndMatch();
    }
  }

  Future<void> _loadPhonebookAndMatch() async {
    if (!_supportsDevicePhonebook) return;
    setState(() {
      _loadingContacts = true;
      _permissionDenied = false;
    });

    try {
      final granted = await FlutterContacts.requestPermission(readonly: true);
      if (!granted) {
        if (mounted) {
          setState(() {
            _loadingContacts = false;
            _permissionDenied = true;
          });
        }
        return;
      }

      final contacts = await FlutterContacts.getContacts(withProperties: true);
      final rawItems = <({String name, String displayPhone, String e164})>[];
      final seenE164 = <String>{};

      for (final c in contacts) {
        final name = c.displayName.trim();
        for (final phone in c.phones) {
          final e164 = PhoneDirectoryService.normalizePhoneNumber(phone.number);
          if (e164.isEmpty || seenE164.contains(e164)) continue;
          if (e164 == _mySavedPhone) continue;
          seenE164.add(e164);
          rawItems.add((
            name: name.isNotEmpty ? name : phone.number.trim(),
            displayPhone: phone.number.trim(),
            e164: e164,
          ));
        }
      }

      final matched = await PhoneDirectoryService.lookupPhoneNumbers(
        rawItems.map((e) => e.e164),
      );

      final entries = rawItems
          .map((item) => _DeviceContactEntry(
                displayName: item.name,
                displayPhone: item.displayPhone,
                e164: item.e164,
                adlosProfile: matched[item.e164],
              ))
          .toList();

      entries.sort((a, b) {
        if (a.isOnAdlos != b.isOnAdlos) return a.isOnAdlos ? -1 : 1;
        return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
      });

      if (mounted) {
        setState(() {
          _entries = entries;
          _loadingContacts = false;
        });
      }
    } catch (e) {
      debugPrint('PhoneContactsScreen load failed: $e');
      if (mounted) {
        setState(() => _loadingContacts = false);
      }
    }
  }

  Future<void> _saveOwnPhone() async {
    final raw = _myPhoneController.text.trim();
    if (raw.isEmpty) return;
    setState(() => _savingOwnPhone = true);
    try {
      final normalized = await PhoneDirectoryService.registerMyPhoneNumber(raw);
      if (mounted) {
        setState(() {
          _mySavedPhone = normalized;
          _myPhoneController.text = normalized;
          _savingOwnPhone = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF10B981),
            content: Text(
              tr(
                'Telefonnummer gespeichert – du bist jetzt über Adlos auffindbar.',
                'Phone number saved – you can now be found via Adlos.',
              ),
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _savingOwnPhone = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.orangeAccent,
            content: Text(
              tr(
                'Bitte eine gültige Telefonnummer eingeben (z. B. +49 170 1234567).',
                'Please enter a valid phone number (e.g. +49 170 1234567).',
              ),
            ),
          ),
        );
      }
    }
  }

  Future<void> _lookupDirectNumber() async {
    final query = _searchController.text.trim();
    final e164 = PhoneDirectoryService.normalizePhoneNumber(query);
    if (e164.isEmpty) {
      setState(() {
        _directMatch = null;
        _directLookupHint = tr(
          'Bitte eine gültige Telefonnummer eingeben (z. B. +49 170 1234567).',
          'Please enter a valid phone number (e.g. +49 170 1234567).',
        );
      });
      return;
    }

    setState(() {
      _searchingDirect = true;
      _directLookupHint = '';
      _directMatch = null;
    });

    final match = await PhoneDirectoryService.lookupSinglePhoneNumber(e164);
    if (!mounted) return;
    setState(() {
      _searchingDirect = false;
      _directMatch = match;
      _directLookupHint = match == null
          ? tr(
              'Unter dieser Nummer ist noch kein Adlos-Konto hinterlegt.',
              'No Adlos account is registered under this number yet.',
            )
          : '';
    });
  }

  Future<void> _startAdlosChat(AdlosPhoneProfile profile, {String? preferredName}) async {
    if (_startingChat) return;
    setState(() => _startingChat = true);
    try {
      final displayName = (preferredName != null && preferredName.trim().isNotEmpty)
          ? preferredName.trim()
          : profile.name;
      await addContact(profile.contactId, displayName, profile.serverUrl);
      await sendContactHandshake(profile.contactId, profile.serverUrl);

      final prefs = await SharedPreferences.getInstance();
      final activeIds = prefs.getStringList('active_chats') ?? [];
      if (!activeIds.contains(profile.contactId)) {
        activeIds.add(profile.contactId);
        await prefs.setStringList('active_chats', activeIds);
      }
      await broadcastSyncData(includeHistory: false);

      final curContactId = myContactId.isNotEmpty ? myContactId : (prefs.getString('my_contact_id') ?? '');
      final roomId = EncryptionHelper.deriveRoomId(curContactId, profile.contactId);

      if (!mounted) return;
      Navigator.pop(context);
      widget.onStartChat(roomId, displayName, profile.serverUrl);
    } catch (e) {
      if (mounted) {
        setState(() => _startingChat = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${tr('Fehler:', 'Error:')} $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final ac = context.adlosColors;

    final q = _searchController.text.trim().toLowerCase();
    final qNormalized = PhoneDirectoryService.normalizePhoneNumber(_searchController.text);
    final looksLikePhone = qNormalized.isNotEmpty;

    final filtered = _entries.where((e) {
      if (q.isEmpty) return true;
      return e.displayName.toLowerCase().contains(q) ||
          e.displayPhone.toLowerCase().contains(q) ||
          e.e164.contains(q);
    }).toList();

    final adlosEntries = filtered.where((e) => e.isOnAdlos).toList();
    final otherEntries = filtered.where((e) => !e.isOnAdlos).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Telefonkontakte', 'Phone Contacts')),
        actions: [
          if (_supportsDevicePhonebook)
            IconButton(
              icon: const Icon(Icons.refresh_rounded),
              tooltip: tr('Kontakte aktualisieren', 'Refresh contacts'),
              onPressed: _loadingContacts ? null : _loadPhonebookAndMatch,
            ),
        ],
      ),
      body: Column(
        children: [
          // Optional inline banner to register own phone number (zero intrusive popups)
          if (_mySavedPhone.isEmpty)
            Container(
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: cs.primary.withValues(alpha: 0.3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.phone_android_rounded, size: 18, color: ac.accent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          tr(
                            'Eigene Nummer hinterlegen (optional)',
                            'Link your own number (optional)',
                          ),
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                            color: cs.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    tr(
                      'Damit dich Kollegen ohne QR-Code finden können. Deine Nummer wird nur gehasht gespeichert.',
                      'So colleagues can find you without a QR code. Your number is only stored hashed.',
                    ),
                    style: TextStyle(fontSize: 12, color: ac.textMuted),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _myPhoneController,
                          keyboardType: TextInputType.phone,
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: '+49 170 1234567',
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: _savingOwnPhone ? null : _saveOwnPhone,
                        child: _savingOwnPhone
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : Text(tr('Speichern', 'Save')),
                      ),
                    ],
                  ),
                ],
              ),
            ),

          // Search & direct phone number lookup bar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    onChanged: (_) => setState(() {
                      _directLookupHint = '';
                      _directMatch = null;
                    }),
                    onSubmitted: (_) {
                      if (looksLikePhone) _lookupDirectNumber();
                    },
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search_rounded),
                      hintText: tr(
                        'Name oder Telefonnummer suchen...',
                        'Search name or phone number...',
                      ),
                      filled: true,
                      fillColor: cs.surface,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(color: ac.borderSubtle),
                      ),
                    ),
                  ),
                ),
                if (looksLikePhone) ...[
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _searchingDirect ? null : _lookupDirectNumber,
                    icon: _searchingDirect
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.person_search_rounded, size: 18),
                    label: Text(tr('Suchen', 'Search')),
                  ),
                ],
              ],
            ),
          ),

          // Direct phone number lookup result (inline, no popup)
          if (_directMatch != null)
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.45)),
              ),
              child: ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFF10B981),
                  child: Icon(Icons.chat_rounded, color: Colors.white, size: 20),
                ),
                title: Text(_directMatch!.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text(_directMatch!.e164),
                trailing: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
                  onPressed: _startingChat ? null : () => _startAdlosChat(_directMatch!),
                  child: Text(tr('Über Adlos chatten', 'Chat on Adlos')),
                ),
              ),
            ),

          if (_directLookupHint.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(_directLookupHint, style: TextStyle(fontSize: 12.5, color: ac.textMuted)),
              ),
            ),

          Expanded(
            child: _loadingContacts
                ? const Center(child: CircularProgressIndicator())
                : _permissionDenied
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.contacts_outlined, size: 48, color: ac.textFaint),
                              const SizedBox(height: 12),
                              Text(
                                tr(
                                  'Kontaktzugriff nicht erteilt. Du kannst oben trotzdem direkt per Telefonnummer suchen.',
                                  'Contacts permission not granted. You can still search directly by phone number above.',
                                ),
                                textAlign: TextAlign.center,
                                style: TextStyle(color: ac.textMuted),
                              ),
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                onPressed: _loadPhonebookAndMatch,
                                icon: const Icon(Icons.lock_open_rounded),
                                label: Text(tr('Kontakte freigeben', 'Allow contacts')),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.only(bottom: 24),
                        children: [
                          if (adlosEntries.isNotEmpty) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                              child: Row(
                                children: [
                                  const Icon(Icons.verified_rounded, size: 16, color: Color(0xFF10B981)),
                                  const SizedBox(width: 6),
                                  Text(
                                    '${tr('Auf Adlos erreichbar', 'Available on Adlos')} (${adlosEntries.length})',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF10B981),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            ...adlosEntries.map((entry) => ListTile(
                                  leading: CircleAvatar(
                                    backgroundColor: const Color(0xFF10B981).withValues(alpha: 0.18),
                                    child: Text(
                                      entry.displayName.isNotEmpty ? entry.displayName[0].toUpperCase() : '?',
                                      style: const TextStyle(
                                        color: Color(0xFF10B981),
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  title: Text(
                                    entry.displayName,
                                    style: const TextStyle(fontWeight: FontWeight.w600),
                                  ),
                                  subtitle: Text(
                                    '${entry.displayPhone} · ${tr('Über Adlos chatten', 'Chat on Adlos')}',
                                    style: const TextStyle(fontSize: 12.5, color: Color(0xFF10B981)),
                                  ),
                                  trailing: FilledButton.tonalIcon(
                                    onPressed: _startingChat
                                        ? null
                                        : () => _startAdlosChat(
                                              entry.adlosProfile!,
                                              preferredName: entry.displayName,
                                            ),
                                    icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                                    label: const Text('Adlos'),
                                  ),
                                  onTap: _startingChat
                                      ? null
                                      : () => _startAdlosChat(
                                            entry.adlosProfile!,
                                            preferredName: entry.displayName,
                                          ),
                                )),
                          ],
                          if (otherEntries.isNotEmpty) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                              child: Text(
                                tr('Weitere Telefonkontakte', 'Other phone contacts'),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: ac.textMuted,
                                ),
                              ),
                            ),
                            ...otherEntries.map((entry) => ListTile(
                                  leading: CircleAvatar(
                                    backgroundColor: ac.surfaceAlt,
                                    child: Text(
                                      entry.displayName.isNotEmpty ? entry.displayName[0].toUpperCase() : '?',
                                      style: TextStyle(color: ac.textSecondary, fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                  title: Text(entry.displayName),
                                  subtitle: Text(
                                    entry.displayPhone,
                                    style: TextStyle(fontSize: 12.5, color: ac.textMuted),
                                  ),
                                )),
                          ],
                          if (!_supportsDevicePhonebook && _directMatch == null)
                            Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                tr(
                                  'Gib oben eine Telefonnummer ein (z. B. +49 170 1234567), um direkt einen verschlüsselten Adlos-Chat zu starten.',
                                  'Enter a phone number above (e.g. +49 170 1234567) to start an encrypted Adlos chat directly.',
                                ),
                                textAlign: TextAlign.center,
                                style: TextStyle(color: ac.textMuted),
                              ),
                            ),
                        ],
                      ),
          ),
        ],
      ),
    );
  }
}
