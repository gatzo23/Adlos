import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../core/network/pocketbase_manager.dart';
import '../../core/l10n/app_localizations.dart';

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
            SnackBar(content: Text(tr('Kontakt erfolgreich verbunden!', 'Contact successfully connected!'))),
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
          _error = '${tr('Fehler beim Erstellen des QR-Codes:', 'Error creating QR code:')} $e';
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
                child: Text(tr('Erneut versuchen', 'Try again')),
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
          Text(
            tr(
              'Lass diesen Code von einem Kontakt scannen, um euch anonym und sicher zu verbinden:',
              'Have a contact scan this code to connect anonymously and securely:',
            ),
            style: const TextStyle(fontSize: 14, color: Colors.white70),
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
          Text(
            tr('Einweg-Code (wird nach Scan entwertet):', 'One-time code (invalidated after scan):'),
            style: const TextStyle(fontWeight: FontWeight.bold),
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
      title: Text(tr('Mein Kontakt-QR-Code', 'My Contact QR Code')),
      content: SizedBox(
        width: 320,
        child: content,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Schließen', 'Close')),
        ),
      ],
    );
  }
}

