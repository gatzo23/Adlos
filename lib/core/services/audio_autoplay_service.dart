import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../crypto/encryption_helper.dart';

/// Parsed metadata from an incoming `type: "audio"` message text payload.
///
/// Home Assistant (`adloshacs` v3.0.1+) embeds:
/// `{"adlos_audio_meta": true, "autoplay": true, "urgent": false, "text": "..."}`
class AdlosAudioMeta {
  final bool hasMeta;
  final bool autoplay;
  final bool urgent;
  final String displayText;

  const AdlosAudioMeta({
    required this.hasMeta,
    required this.autoplay,
    required this.urgent,
    required this.displayText,
  });

  /// Parses decrypted text of an audio message.
  /// Returns plain text unchanged if it is not an `adlos_audio_meta` JSON payload.
  factory AdlosAudioMeta.parse(String? rawDecryptedText) {
    final trimmed = (rawDecryptedText ?? '').trim();
    if (trimmed.isEmpty) {
      return const AdlosAudioMeta(
        hasMeta: false,
        autoplay: false,
        urgent: false,
        displayText: '',
      );
    }

    if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map<String, dynamic> && decoded['adlos_audio_meta'] == true) {
          final autoplay = decoded['autoplay'] == true;
          final urgent = decoded['urgent'] == true;
          final text = (decoded['text']?.toString() ?? '').trim();
          return AdlosAudioMeta(
            hasMeta: true,
            autoplay: autoplay,
            urgent: urgent,
            displayText: text,
          );
        }
      } catch (_) {
        // Not valid JSON; treat as regular text
      }
    }

    return AdlosAudioMeta(
      hasMeta: false,
      autoplay: false,
      urgent: false,
      displayText: trimmed,
    );
  }
}

/// Checks whether [bytes] match an unencrypted audio file container header.
bool isKnownPlainAudioBytes(Uint8List bytes) {
  if (bytes.length < 4) return false;
  // WAV: RIFF....WAVE
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x41 &&
      bytes[10] == 0x56 &&
      bytes[11] == 0x45) {
    return true;
  }
  // OGG: OggS
  if (bytes[0] == 0x4F && bytes[1] == 0x67 && bytes[2] == 0x67 && bytes[3] == 0x53) {
    return true;
  }
  // FLAC: fLaC
  if (bytes[0] == 0x66 && bytes[1] == 0x4C && bytes[2] == 0x61 && bytes[3] == 0x43) {
    return true;
  }
  // MP3 with ID3v2 header: ID3 + valid version (< 0xFF)
  if (bytes[0] == 0x49 && bytes[1] == 0x44 && bytes[2] == 0x33 && bytes[3] < 0xFF) {
    return true;
  }
  // M4A / MP4: ....ftyp
  if (bytes.length >= 8 &&
      bytes[4] == 0x66 &&
      bytes[5] == 0x74 &&
      bytes[6] == 0x79 &&
      bytes[7] == 0x70) {
    return true;
  }
  return false;
}

/// Detects the most appropriate audio file extension (`.wav`, `.mp3`, `.ogg`, `.m4a`, `.flac`)
/// from decrypted audio bytes, falling back to [fileNameOrUrl] and finally `.wav`.
String detectAudioExtension(Uint8List bytes, {String? fileNameOrUrl}) {
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x41 &&
      bytes[10] == 0x56 &&
      bytes[11] == 0x45) {
    return '.wav';
  }
  if (bytes.length >= 4 &&
      bytes[0] == 0x4F &&
      bytes[1] == 0x67 &&
      bytes[2] == 0x67 &&
      bytes[3] == 0x53) {
    return '.ogg';
  }
  if (bytes.length >= 4 &&
      bytes[0] == 0x66 &&
      bytes[1] == 0x4C &&
      bytes[2] == 0x61 &&
      bytes[3] == 0x43) {
    return '.flac';
  }
  if (bytes.length >= 8 &&
      bytes[4] == 0x66 &&
      bytes[5] == 0x74 &&
      bytes[6] == 0x79 &&
      bytes[7] == 0x70) {
    return '.m4a';
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0x49 &&
      bytes[1] == 0x44 &&
      bytes[2] == 0x33) {
    return '.mp3';
  }
  // Raw MP3 frame sync (MPEG1/2 Layer III)
  if (bytes.length >= 2 &&
      bytes[0] == 0xFF &&
      (bytes[1] == 0xFB || bytes[1] == 0xF3 || bytes[1] == 0xF2 || bytes[1] == 0xFA)) {
    return '.mp3';
  }

  if (fileNameOrUrl != null && fileNameOrUrl.isNotEmpty) {
    var clean = fileNameOrUrl.split('?').first.toLowerCase();
    if (clean.endsWith('.enc')) {
      clean = clean.substring(0, clean.length - 4);
    }
    for (final ext in const ['.wav', '.mp3', '.ogg', '.m4a', '.aac', '.flac', '.opus']) {
      if (clean.endsWith(ext)) {
        return ext == '.opus' ? '.ogg' : ext;
      }
    }
  }

  return '.wav';
}

/// Manages automatic playback of incoming audio/TTS messages across both
/// foreground and Android background isolates, with once-only deduplication
/// and per-contact autoplay preferences.
class AudioAutoplayService {
  static const String _playedIdsKey = 'autoplayed_audio_message_ids';
  static const String _contactAutoplayKey = 'autoplay_audio_rooms';
  static const int _maxTrackedIds = 200;

  static final Set<String> _inFlightIds = <String>{};
  static Future<void> _playbackQueue = Future<void>.value();

  /// Returns whether per-contact autoplay is enabled for [roomId] or [contactId].
  static Future<bool> isAutoplayEnabledForContact({
    required String roomId,
    String? contactId,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final list = prefs.getStringList(_contactAutoplayKey) ?? const <String>[];
      if (roomId.isNotEmpty && list.contains(roomId)) return true;
      if (contactId != null && contactId.isNotEmpty && list.contains(contactId)) {
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Enables or disables automatic playback for all incoming audio messages from a contact/room.
  static Future<void> setAutoplayEnabledForContact({
    required String roomId,
    String? contactId,
    required bool enabled,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final list = List<String>.from(prefs.getStringList(_contactAutoplayKey) ?? const <String>[]);
    final keys = <String>{
      if (roomId.isNotEmpty) roomId,
      if (contactId != null && contactId.isNotEmpty) contactId,
    };

    if (enabled) {
      for (final k in keys) {
        if (!list.contains(k)) list.add(k);
      }
    } else {
      list.removeWhere(keys.contains);
    }

    await prefs.setStringList(_contactAutoplayKey, list);
  }

  /// Atomically checks and marks [messageId] as autoplayed so each message plays at most once.
  static Future<bool> claimMessageForAutoplay(String messageId) async {
    final id = messageId.trim();
    if (id.isEmpty) return false;
    if (_inFlightIds.contains(id)) return false;

    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final played = List<String>.from(prefs.getStringList(_playedIdsKey) ?? const <String>[]);
    if (played.contains(id)) {
      _inFlightIds.add(id);
      return false;
    }

    _inFlightIds.add(id);
    played.add(id);
    if (played.length > _maxTrackedIds) {
      played.removeRange(0, played.length - _maxTrackedIds);
    }
    await prefs.setStringList(_playedIdsKey, played);
    return true;
  }

  /// Checks whether [messageId] was already autoplayed.
  static Future<bool> hasBeenAutoplayed(String messageId) async {
    final id = messageId.trim();
    if (id.isEmpty) return false;
    if (_inFlightIds.contains(id)) return true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final played = prefs.getStringList(_playedIdsKey) ?? const <String>[];
    return played.contains(id);
  }

  /// Clears in-memory deduplication state (for unit tests).
  @visibleForTesting
  static void resetInMemoryState() {
    _inFlightIds.clear();
  }

  /// Plays an incoming audio message automatically if either:
  /// - `meta.autoplay == true`
  /// - `meta.urgent == true`
  /// - or per-contact autoplay is enabled for [roomId] / [contactId].
  ///
  /// Ensures each [messageId] is played at most once across foreground and background isolates.
  static Future<bool> handleIncomingAudioAutoplay({
    required String messageId,
    required String roomId,
    String? contactId,
    required AdlosAudioMeta meta,
    String? localFilePath,
    String? remoteFileUrl,
    String? roomKey,
    String? myContactId,
    bool waitForCompletion = false,
  }) async {
    final contactAutoplay = await isAutoplayEnabledForContact(
      roomId: roomId,
      contactId: contactId,
    );
    final shouldPlay = meta.autoplay || meta.urgent || contactAutoplay;
    if (!shouldPlay) return false;

    final claimed = await claimMessageForAutoplay(messageId);
    if (!claimed) {
      debugPrint('AUDIO_AUTOPLAY: Message $messageId already autoplayed, skipping.');
      return false;
    }

    final playFuture = _enqueuePlayback(
      messageId: messageId,
      roomId: roomId,
      urgent: meta.urgent,
      localFilePath: localFilePath,
      remoteFileUrl: remoteFileUrl,
      roomKey: roomKey,
      myContactId: myContactId,
    );

    if (waitForCompletion) {
      await playFuture;
    } else {
      unawaited(playFuture);
    }
    return true;
  }

  static Future<void> _enqueuePlayback({
    required String messageId,
    required String roomId,
    required bool urgent,
    String? localFilePath,
    String? remoteFileUrl,
    String? roomKey,
    String? myContactId,
  }) {
    final next = _playbackQueue.then((_) => _downloadDecryptAndPlay(
          messageId: messageId,
          roomId: roomId,
          urgent: urgent,
          localFilePath: localFilePath,
          remoteFileUrl: remoteFileUrl,
          roomKey: roomKey,
          myContactId: myContactId,
        ));
    _playbackQueue = next.catchError((_) {});
    return next;
  }

  static Future<void> _downloadDecryptAndPlay({
    required String messageId,
    required String roomId,
    required bool urgent,
    String? localFilePath,
    String? remoteFileUrl,
    String? roomKey,
    String? myContactId,
  }) async {
    AudioPlayer? player;
    try {
      Uint8List? audioBytes;
      String? sourceHint = localFilePath ?? remoteFileUrl;

      // 1. Try local file first
      if (!kIsWeb && localFilePath != null && localFilePath.isNotEmpty) {
        final cleanPath = localFilePath.startsWith('file://')
            ? localFilePath.replaceFirst('file://', '')
            : localFilePath;
        final file = File(cleanPath);
        if (await file.exists()) {
          audioBytes = await file.readAsBytes();
        }
      }

      // 2. Handle base64 data URI (Web or synced)
      if (audioBytes == null &&
          localFilePath != null &&
          localFilePath.startsWith('data:') &&
          localFilePath.contains(',')) {
        try {
          audioBytes = base64Decode(localFilePath.split(',').last);
        } catch (_) {}
      }

      // 3. Fallback: download from remote PocketBase / HA URL
      if (audioBytes == null &&
          remoteFileUrl != null &&
          (remoteFileUrl.startsWith('http://') || remoteFileUrl.startsWith('https://'))) {
        final resp = await http.get(Uri.parse(remoteFileUrl)).timeout(const Duration(seconds: 20));
        if (resp.statusCode == 200) {
          audioBytes = resp.bodyBytes;
          sourceHint = remoteFileUrl;
        } else {
          debugPrint('AUDIO_AUTOPLAY: Download failed (${resp.statusCode}) for $messageId');
          return;
        }
      }

      if (audioBytes == null || audioBytes.isEmpty) {
        debugPrint('AUDIO_AUTOPLAY: No audio bytes available for $messageId');
        return;
      }

      // 4. Decrypt if not already plain audio
      if (!isKnownPlainAudioBytes(audioBytes)) {
        final effectiveKey = (roomKey != null && roomKey.isNotEmpty)
            ? roomKey
            : await EncryptionHelper.getRoomKey(roomId);
        audioBytes = EncryptionHelper.decryptBytes(
          audioBytes,
          effectiveKey,
          roomId: roomId,
          contactId: myContactId,
        );
      }

      final ext = detectAudioExtension(audioBytes, fileNameOrUrl: sourceHint);

      player = AudioPlayer();

      // Configure Android audio context:
      // - Alarm stream for urgent messages so critical alerts play even when muted
      // - AndroidAudioFocus.none so Android 15/16 AudioHardening does not block
      //   background FCM playback when requestAudioFocus() is denied without a foreground service.
      if (!kIsWeb && Platform.isAndroid) {
        await player.setAudioContext(
          AudioContext(
            android: AudioContextAndroid(
              isSpeakerphoneOn: false,
              stayAwake: true,
              contentType: urgent ? AndroidContentType.sonification : AndroidContentType.speech,
              usageType: urgent ? AndroidUsageType.alarm : AndroidUsageType.media,
              audioFocus: AndroidAudioFocus.none,
            ),
          ),
        );
      }

      await player.setVolume(1.0);
      debugPrint(
        'AUDIO_AUTOPLAY: Starting playback for $messageId '
        '(urgent=$urgent, ext=$ext, bytes=${audioBytes.length})',
      );

      final completer = Completer<void>();
      final sub = player.onPlayerComplete.listen((_) {
        debugPrint('AUDIO_AUTOPLAY: Playback completed for $messageId');
        if (!completer.isCompleted) completer.complete();
      });

      try {
        if (kIsWeb) {
          await player.play(BytesSource(audioBytes));
        } else {
          final tempDir = await getTemporaryDirectory();
          final safeId = messageId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
          final tempFile = File('${tempDir.path}/adlos_autoplay_$safeId$ext');
          await tempFile.writeAsBytes(audioBytes, flush: true);
          await player.play(DeviceFileSource(tempFile.path));
        }

        await completer.future.timeout(const Duration(seconds: 60), onTimeout: () {});
      } finally {
        await sub.cancel();
      }
    } catch (e) {
      debugPrint('AUDIO_AUTOPLAY: Playback error for $messageId: $e');
    } finally {
      try {
        await player?.dispose();
      } catch (_) {}
    }
  }
}
