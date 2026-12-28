import 'dart:async';
import 'dart:convert';
import 'package:archive/archive.dart' show GZipDecoder, GZipEncoder;
import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../crypto/encryption_helper.dart';
import '../../data/datasources/local/database_helper.dart';
import '../network/pocketbase_manager.dart';
import '../session/user_session.dart';
import '../events/app_events.dart';
import '../config/turn_config.dart';
import '../notifications/notification_constants.dart';
import '../services/call_lockscreen_service.dart';

/// Maximum age of an incoming `call_offer` before it is considered stale and discarded.
const Duration kCallOfferMaxAge = Duration(seconds: 55);

/// Automatic receiver ring timeout while waiting in [CallState.incoming].
const Duration kIncomingCallRingTimeout = Duration(seconds: 50);

/// Returns `true` if [createdStr] (UTC timestamp, e.g. PocketBase `record.created`)
/// is older than [maxAge] relative to [now].
/// Returns `false` if [createdStr] is null, empty, or unparseable.
bool isCallOfferStale(
  String? createdStr, {
  DateTime? now,
  Duration maxAge = kCallOfferMaxAge,
}) {
  if (createdStr == null || createdStr.trim().isEmpty) return false;
  final parsed = DateTime.tryParse(createdStr.trim())?.toUtc();
  if (parsed == null) return false;
  final current = (now ?? DateTime.now()).toUtc();
  return current.difference(parsed) > maxAge;
}

/// Result of compressing an SDP or ICE candidate batch string.
class SdpCompressionResult {
  final String data;
  final bool compressed;
  const SdpCompressionResult({required this.data, required this.compressed});
}

/// Compresses [sdp] with cross-platform RFC 1952 GZip + Base64URL (works on Web & Native).
/// Sets [SdpCompressionResult.compressed] to `true` only when compression succeeded.
SdpCompressionResult compressSdpWithStatus(String sdp) {
  if (sdp.isEmpty) {
    return SdpCompressionResult(data: sdp, compressed: false);
  }
  try {
    final bytes = utf8.encode(sdp);
    final zipped = GZipEncoder().encode(bytes);
    return SdpCompressionResult(
      data: base64Url.encode(zipped),
      compressed: true,
    );
  } catch (e) {
    debugPrint("compressSdp error: $e");
    return SdpCompressionResult(data: sdp, compressed: false);
  }
}

String compressSdp(String sdp) => compressSdpWithStatus(sdp).data;

String decompressSdp(String compressed) {
  if (compressed.isEmpty) return compressed;
  try {
    final bytes = base64Url.decode(compressed);
    final unzipped = GZipDecoder().decodeBytes(bytes);
    return utf8.decode(unzipped);
  } catch (e) {
    return compressed;
  }
}

/// Optimiert die SDP-Parameter für den Opus-Audiocodec (z. B. für Mobilfunk/5G):
/// - useinbandfec=1: Aktiviert In-band Forward Error Correction gegen Paketverluste im Mobilfunk
/// - maxaveragebitrate=64000: Setzt die Ziel-Audiobitrate auf 64 kbit/s (HD Voice)
String optimizeOpusAudioSdp(String sdp) {
  if (sdp.isEmpty) return sdp;

  final rtpmapReg = RegExp(r'a=rtpmap:(\d+)\s+opus/48000/2', caseSensitive: false);
  final match = rtpmapReg.firstMatch(sdp);
  if (match == null) return sdp;

  final pt = match.group(1);
  final fmtpPrefix = 'a=fmtp:$pt ';
  final delimiter = sdp.contains('\r\n') ? '\r\n' : '\n';
  final lines = sdp.split(delimiter);
  final newLines = <String>[];
  bool foundFmtp = false;

  for (final line in lines) {
    if (line.startsWith(fmtpPrefix)) {
      foundFmtp = true;
      final params = line.substring(fmtpPrefix.length).trim();
      final paramList = params.split(';').map((p) => p.trim()).where((p) => p.isNotEmpty).toList();

      void setOrAdd(String k, String v) {
        final idx = paramList.indexWhere((p) => p.startsWith('$k='));
        if (idx >= 0) {
          paramList[idx] = '$k=$v';
        } else {
          paramList.add('$k=$v');
        }
      }

      setOrAdd('useinbandfec', '1');
      setOrAdd('maxaveragebitrate', '64000');
      newLines.add('$fmtpPrefix${paramList.join(';')}');
    } else {
      newLines.add(line);
    }
  }

  if (!foundFmtp) {
    final result = <String>[];
    for (final line in newLines) {
      result.add(line);
      if (line.toLowerCase().startsWith('a=rtpmap:$pt opus/48000/2')) {
        result.add('${fmtpPrefix}minptime=10;useinbandfec=1;maxaveragebitrate=64000');
      }
    }
    return result.join(delimiter);
  }

  return newLines.join(delimiter);
}

enum CallState {
  idle,
  calling,
  incoming,
  connecting,
  connected,
  ended,
  rejected,
  busy,
}

class WebRTCCallManager {
  static final WebRTCCallManager _instance = WebRTCCallManager._internal();
  factory WebRTCCallManager() => _instance;
  WebRTCCallManager._internal();

  RTCPeerConnection? _peerConnection;
  MediaStream? _localStream;
  MediaStream? get localStream => _localStream;

  MediaStream? _remoteStream;
  MediaStream? get remoteStream => _remoteStream;

  CallState _callState = CallState.idle;
  CallState get callState => _callState;

  String? _currentCallId;
  String? get currentCallId => _currentCallId;

  String? _currentRoomId;
  String? get currentRoomId => _currentRoomId;

  String? _currentTargetServerUrl;
  String? get currentTargetServerUrl => _currentTargetServerUrl;

  String? _currentPeerName;
  String? get currentPeerName => _currentPeerName;

  bool _isVideoCall = true;
  bool get isVideoCall => _isVideoCall;

  bool _isAudioMuted = false;
  bool get isAudioMuted => _isAudioMuted;

  bool _isVideoMuted = false;
  bool get isVideoMuted => _isVideoMuted;

  bool _isSpeakerOn = true;
  bool get isSpeakerOn => _isSpeakerOn;

  bool _isFrontCamera = true;
  bool get isFrontCamera => _isFrontCamera;

  bool _hasSetRemoteDescription = false;
  final List<RTCIceCandidate> _pendingIceCandidates = [];
  final Map<String, List<RTCIceCandidate>> _earlyCandidatesByCallId = {};
  final Set<String> _processedCandidateStrings = {};
  bool _canSendIceCandidates = false;
  final List<Map<String, dynamic>> _queuedIceCandidatesToSend = [];
  Timer? _iceCandidateFlushTimer;

  Timer? _callDurationTimer;
  int _callDurationSeconds = 0;
  int get callDurationSeconds => _callDurationSeconds;

  Timer? _incomingRingTimer;

  static const int _maxEndedCallIds = 50;
  static const Duration _endedCallIdTtl = Duration(minutes: 15);
  final Map<String, DateTime> _endedCallIds = {};

  @visibleForTesting
  Duration incomingRingTimeout = kIncomingCallRingTimeout;

  @visibleForTesting
  Future<bool> Function({
    required String roomId,
    required String targetServerUrl,
    required String type,
    required Map<String, dynamic> payload,
  })? sendSignalingOverride;

  @visibleForTesting
  Future<void> Function()? cancelCallNotificationOverride;

  @visibleForTesting
  Future<void> Function(bool enabled)? setLockScreenModeOverride;

  @visibleForTesting
  Future<void> Function({
    required String roomId,
    required String callerName,
    required bool isVideo,
    required bool isMissed,
    required bool isIncoming,
    String? callId,
    String? createdAt,
  })? recordCallHistoryOverride;

  void _pruneEndedCallIds({DateTime? now}) {
    final current = (now ?? DateTime.now()).toUtc();
    _endedCallIds.removeWhere((_, ts) => current.difference(ts) > _endedCallIdTtl);
  }

  /// Marks [callId] as ended/rejected/timed-out so late or out-of-order `call_offer`
  /// signals for the same call are ignored without sending `call_reject`.
  void markCallEnded(String? callId, {DateTime? now}) {
    final trimmed = callId?.trim() ?? '';
    if (trimmed.isEmpty) return;
    final current = (now ?? DateTime.now()).toUtc();
    _pruneEndedCallIds(now: current);
    _endedCallIds.remove(trimmed);
    _endedCallIds[trimmed] = current;
    while (_endedCallIds.length > _maxEndedCallIds) {
      _endedCallIds.remove(_endedCallIds.keys.first);
    }
  }

  /// Returns whether [callId] has already ended/rejected/timed out within the TTL window.
  bool isCallEnded(String? callId, {DateTime? now}) {
    final trimmed = callId?.trim() ?? '';
    if (trimmed.isEmpty) return false;
    _pruneEndedCallIds(now: now);
    return _endedCallIds.containsKey(trimmed);
  }

  @visibleForTesting
  int get endedCallIdsCount => _endedCallIds.length;

  final StreamController<CallState> _stateController = StreamController<CallState>.broadcast();
  Stream<CallState> get onCallStateChanged => _stateController.stream;

  final StreamController<int> _durationController = StreamController<int>.broadcast();
  Stream<int> get onCallDurationChanged => _durationController.stream;

  final StreamController<MediaStream?> _localStreamController = StreamController<MediaStream?>.broadcast();
  Stream<MediaStream?> get onLocalStream => _localStreamController.stream;

  final StreamController<MediaStream?> _remoteStreamController = StreamController<MediaStream?>.broadcast();
  Stream<MediaStream?> get onRemoteStream => _remoteStreamController.stream;

  Future<Map<String, dynamic>> _getIceServersConfig() async {
    final prefs = await SharedPreferences.getInstance();

    final List<Map<String, dynamic>> iceServers = [
      {'urls': 'stun:stun.l.google.com:19302'},
      {'urls': 'stun:stun1.l.google.com:19302'},
      {'urls': 'stun:stun2.l.google.com:19302'},
      {'urls': 'stun:stun.cloudflare.com:3478'},
    ];

    String host = DefaultTurnConfig.defaultTurnHost;
    if (host.isEmpty) {
      try {
        final uri = Uri.parse(serverUrl);
        if (uri.host.isNotEmpty) host = uri.host;
      } catch (_) {}
    }

    // Add server STUN if available
    if (host.isNotEmpty) {
      iceServers.add({'urls': 'stun:$host:3478'});
    }

    // Check custom configured TURN from user settings or fallback to DefaultTurnConfig
    final customTurnUrl = prefs.getString('webrtc_turn_url')?.trim() ?? '';
    final customTurnUser = prefs.getString('webrtc_turn_user')?.trim() ?? '';
    final customTurnPass = prefs.getString('webrtc_turn_pass')?.trim() ?? '';

    if (customTurnUrl.isNotEmpty) {
      String formattedUrl = customTurnUrl;
      if (!formattedUrl.startsWith('turn:') && !formattedUrl.startsWith('turns:')) {
        formattedUrl = 'turn:$formattedUrl';
      }

      if (!formattedUrl.contains('transport=')) {
        iceServers.add({
          'urls': '$formattedUrl?transport=udp',
          if (customTurnUser.isNotEmpty) 'username': customTurnUser,
          if (customTurnPass.isNotEmpty) 'credential': customTurnPass,
        });
        iceServers.add({
          'urls': '$formattedUrl?transport=tcp',
          if (customTurnUser.isNotEmpty) 'username': customTurnUser,
          if (customTurnPass.isNotEmpty) 'credential': customTurnPass,
        });
      } else {
        iceServers.add({
          'urls': formattedUrl,
          if (customTurnUser.isNotEmpty) 'username': customTurnUser,
          if (customTurnPass.isNotEmpty) 'credential': customTurnPass,
        });
      }
    } else if (DefaultTurnConfig.hasDefaultTurn && host.isNotEmpty) {
      // Default Coturn setup on PB host (e.g. turn.example.org:3478)
      iceServers.add({
        'urls': 'turn:$host:3478?transport=udp',
        'username': DefaultTurnConfig.defaultTurnUser,
        'credential': DefaultTurnConfig.defaultTurnSecret,
      });
      iceServers.add({
        'urls': 'turn:$host:3478?transport=tcp',
        'username': DefaultTurnConfig.defaultTurnUser,
        'credential': DefaultTurnConfig.defaultTurnSecret,
      });
    }

    return {
      'iceServers': iceServers,
      'sdpSemantics': 'unified-plan',
      'iceCandidatePoolSize': 2,
    };
  }

  void _setCallState(CallState newState) {
    debugPrint("WebRTC [STATE]: $_callState -> $newState");
    _callState = newState;
    if (newState != CallState.incoming) {
      _stopIncomingRingTimer();
    }
    _stateController.add(newState);
    if (newState == CallState.connected) {
      _startDurationTimer();
    } else if (newState == CallState.ended || newState == CallState.rejected || newState == CallState.idle) {
      _stopDurationTimer();
    }
  }

  void _startIncomingRingTimer(String callId) {
    _stopIncomingRingTimer();
    _incomingRingTimer = Timer(incomingRingTimeout, () {
      unawaited(_handleIncomingRingTimeout(callId));
    });
  }

  void _stopIncomingRingTimer() {
    _incomingRingTimer?.cancel();
    _incomingRingTimer = null;
  }

  Future<void> _cancelCallNotification() async {
    try {
      if (cancelCallNotificationOverride != null) {
        await cancelCallNotificationOverride!();
      } else {
        await flutterLocalNotificationsPlugin.cancel(CALL_NOTIFICATION_ID);
      }
    } catch (_) {}
  }

  Future<void> _setLockScreenMode(bool enabled) async {
    try {
      if (setLockScreenModeOverride != null) {
        await setLockScreenModeOverride!(enabled);
      } else {
        await CallLockScreenService.setLockScreenMode(enabled);
      }
    } catch (_) {}
  }

  Future<void> _handleIncomingRingTimeout(String timedOutCallId) async {
    if (_callState != CallState.incoming || _currentCallId != timedOutCallId) {
      return;
    }
    debugPrint(
      "WebRTC: Incoming call $timedOutCallId timed out after ${incomingRingTimeout.inSeconds}s. Resetting state.",
    );
    markCallEnded(timedOutCallId);
    await _cancelCallNotification();
    await _setLockScreenMode(false);
    await _recordCallHistory(isMissed: true, isIncoming: true);
    _setCallState(CallState.ended);
    await cleanup(resetStateToIdle: true);
  }

  void _startDurationTimer() {
    _stopDurationTimer();
    _callDurationSeconds = 0;
    _durationController.add(0);
    _callDurationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _callDurationSeconds++;
      _durationController.add(_callDurationSeconds);
    });
  }

  void _stopDurationTimer() {
    _callDurationTimer?.cancel();
    _callDurationTimer = null;
    _callDurationSeconds = 0;
  }

  Future<bool> _requestPermissions({required bool isVideo}) async {
    if (kIsWeb) return true;
    try {
      final mic = await Permission.microphone.request();
      if (!mic.isGranted) {
        debugPrint("WebRTC: Microphone permission denied");
        return false;
      }
      if (isVideo) {
        final cam = await Permission.camera.request();
        if (!cam.isGranted) {
          debugPrint("WebRTC: Camera permission denied");
          return false;
        }
      }
      return true;
    } catch (e) {
      debugPrint("WebRTC: Error requesting permissions: $e");
      return true;
    }
  }

  /// Initiates an outgoing call
  Future<bool> startCall({
    required String roomId,
    required String targetServerUrl,
    required String peerName,
    required bool isVideo,
  }) async {
    await cleanup(resetStateToIdle: false);

    final permGranted = await _requestPermissions(isVideo: isVideo);
    if (!permGranted) {
      _setCallState(CallState.ended);
      return false;
    }

    _currentCallId = 'call_${DateTime.now().millisecondsSinceEpoch}';
    _currentRoomId = roomId;
    _currentTargetServerUrl = targetServerUrl.isNotEmpty ? targetServerUrl : serverUrl;
    _currentPeerName = peerName;
    _isVideoCall = isVideo;
    _isAudioMuted = false;
    _isVideoMuted = false;
    _isSpeakerOn = isVideo;
    _hasSetRemoteDescription = false;
    _canSendIceCandidates = false;
    _pendingIceCandidates.clear();
    _queuedIceCandidatesToSend.clear();
    _processedCandidateStrings.clear();

    _setCallState(CallState.calling);

    try {
      await _getUserMedia(isVideo: isVideo);
      await _createPeerConnection();

      final rawOffer = await _peerConnection!.createOffer({
        'offerToReceiveAudio': 1,
        'offerToReceiveVideo': isVideo ? 1 : 0,
      });
      final offer = RTCSessionDescription(
        optimizeOpusAudioSdp(rawOffer.sdp ?? ''),
        rawOffer.type,
      );
      await _peerConnection!.setLocalDescription(offer);

      final sdpResult = compressSdpWithStatus(offer.sdp ?? '');
      debugPrint(
        "WebRTC: Sending call_offer (raw: ${offer.sdp?.length} chars, "
        "compressed: ${sdpResult.data.length} chars, sdp_z: ${sdpResult.compressed}) to room $roomId...",
      );

      final sent = await sendSignalingMessage(
        roomId: _currentRoomId!,
        targetServerUrl: _currentTargetServerUrl!,
        type: 'call_offer',
        payload: {
          'callId': _currentCallId,
          'callerName': myUsername,
          'isVideo': isVideo,
          'sdp': sdpResult.data,
          'sdp_z': sdpResult.compressed,
          'type': offer.type,
        },
      );
      if (!sent) {
        debugPrint("WebRTC: Failed to send call_offer signaling message; aborting startCall.");
        markCallEnded(_currentCallId);
        _setCallState(CallState.ended);
        await cleanup(resetStateToIdle: false);
        return false;
      }

      // Now enable sending of ICE candidates
      _canSendIceCandidates = true;
      _flushQueuedIceCandidates();

      return true;
    } catch (e) {
      debugPrint("WebRTC startCall error: $e");
      await endCall();
      return false;
    }
  }

  /// Handles incoming call offer
  Future<bool> handleIncomingOffer({
    required String roomId,
    required String targetServerUrl,
    required String callId,
    required String callerName,
    required bool isVideo,
    required String sdp,
    required String sdpType,
    String? createdAt,
  }) async {
    debugPrint("WebRTC: handleIncomingOffer from $callerName, callId: $callId, isVideo: $isVideo");

    final trimmedCallId = callId.trim();
    if (trimmedCallId.isEmpty) {
      debugPrint("WebRTC: Ignoring call_offer with empty callId.");
      return false;
    }

    if (createdAt != null && isCallOfferStale(createdAt)) {
      debugPrint("WebRTC: Ignoring stale call_offer ($trimmedCallId, created=$createdAt) without call_reject.");
      markCallEnded(trimmedCallId);
      return false;
    }

    if (isCallEnded(trimmedCallId)) {
      debugPrint("WebRTC: Ignoring already ended/rejected call_offer ($trimmedCallId) without call_reject.");
      return false;
    }

    if (_currentCallId == trimmedCallId) {
      debugPrint("WebRTC: Duplicate call_offer for active callId ($trimmedCallId), ignoring without call_reject.");
      return false;
    }

    // Glare resolution: We called them simultaneously in the same room
    final bool isGlare = _callState == CallState.calling && _currentRoomId == roomId;

    if (isGlare) {
      debugPrint("WebRTC: Glare detected in room $roomId (simultaneous calling). Yielding to incoming offer.");
      await cleanup(resetStateToIdle: false);
    } else if (_callState != CallState.idle && _callState != CallState.ended && _callState != CallState.rejected) {
      debugPrint("WebRTC: Busy, rejecting incoming offer (current state: $_callState)");
      await sendSignalingMessage(
        roomId: roomId,
        targetServerUrl: targetServerUrl,
        type: 'call_reject',
        payload: {
          'callId': trimmedCallId,
          'reason': 'busy',
        },
      );
      return false;
    }

    _currentCallId = trimmedCallId;
    _currentRoomId = roomId;
    _currentTargetServerUrl = targetServerUrl;
    _currentPeerName = callerName;
    _isVideoCall = isVideo;
    _isAudioMuted = false;
    _isVideoMuted = false;
    _isSpeakerOn = isVideo;
    _hasSetRemoteDescription = false;
    _canSendIceCandidates = false;
    _pendingIceCandidates.clear();
    _queuedIceCandidatesToSend.clear();
    _processedCandidateStrings.clear();

    // Restore any candidates that arrived before the call offer
    final earlyCandidates = _earlyCandidatesByCallId[trimmedCallId];
    if (earlyCandidates != null && earlyCandidates.isNotEmpty) {
      debugPrint("WebRTC: Restoring ${earlyCandidates.length} pre-offer candidates for callId $trimmedCallId");
      _pendingIceCandidates.addAll(earlyCandidates);
    }

    _setCallState(CallState.incoming);
    _startIncomingRingTimer(trimmedCallId);
    return true;
  }

  /// Receiver accepts the call
  Future<void> acceptCall({
    required String sdpOffer,
  }) async {
    if (_currentRoomId == null || _currentCallId == null) return;
    debugPrint("WebRTC: Accepting call $_currentCallId");
    _setCallState(CallState.connecting);

    final permGranted = await _requestPermissions(isVideo: _isVideoCall);
    if (!permGranted) {
      await rejectCall();
      return;
    }

    try {
      await _getUserMedia(isVideo: _isVideoCall);
      await _createPeerConnection();

      final remoteDesc = RTCSessionDescription(optimizeOpusAudioSdp(sdpOffer), 'offer');
      await _peerConnection!.setRemoteDescription(remoteDesc);
      _hasSetRemoteDescription = true;

      // Transfer any candidates that arrived while acceptCall was in progress
      final earlyCandidates = _earlyCandidatesByCallId[_currentCallId];
      if (earlyCandidates != null && earlyCandidates.isNotEmpty) {
        for (final c in earlyCandidates) {
          if (!_pendingIceCandidates.any((item) => item.candidate == c.candidate)) {
            _pendingIceCandidates.add(c);
          }
        }
      }
      _drainPendingIceCandidates();

      final rawAnswer = await _peerConnection!.createAnswer({
        'offerToReceiveAudio': 1,
        'offerToReceiveVideo': _isVideoCall ? 1 : 0,
      });
      final answer = RTCSessionDescription(
        optimizeOpusAudioSdp(rawAnswer.sdp ?? ''),
        rawAnswer.type,
      );
      await _peerConnection!.setLocalDescription(answer);

      final sdpResult = compressSdpWithStatus(answer.sdp ?? '');
      debugPrint(
        "WebRTC: Sending call_answer (raw: ${answer.sdp?.length} chars, "
        "compressed: ${sdpResult.data.length} chars, sdp_z: ${sdpResult.compressed}) to room $_currentRoomId",
      );

      final sent = await sendSignalingMessage(
        roomId: _currentRoomId!,
        targetServerUrl: _currentTargetServerUrl!,
        type: 'call_answer',
        payload: {
          'callId': _currentCallId,
          'sdp': sdpResult.data,
          'sdp_z': sdpResult.compressed,
          'type': answer.type,
        },
      );
      if (!sent) {
        throw StateError('Failed to send call_answer signaling message');
      }

      _canSendIceCandidates = true;
      _flushQueuedIceCandidates();
    } catch (e) {
      debugPrint("WebRTC acceptCall error: $e");
      await endCall();
    }
  }

  Future<void> recordMissedIncomingCall({
    required String roomId,
    required String callerName,
    required bool isVideo,
    String? callId,
    String? createdAt,
  }) async {
    if (roomId.isEmpty) return;
    await _persistCallHistoryEntry(
      roomId: roomId,
      peerName: callerName,
      isVideo: isVideo,
      isMissed: true,
      isIncoming: true,
      durationSeconds: 0,
      callId: callId,
      createdAt: createdAt,
    );
  }

  Future<void> _recordCallHistory({
    required bool isMissed,
    required bool isIncoming,
  }) async {
    if (_currentRoomId == null || _currentRoomId!.isEmpty) return;
    await _persistCallHistoryEntry(
      roomId: _currentRoomId!,
      peerName: _currentPeerName ?? 'Kontakt',
      isVideo: _isVideoCall,
      isMissed: isMissed,
      isIncoming: isIncoming,
      durationSeconds: _callDurationSeconds,
      callId: _currentCallId,
    );
  }

  Future<void> _persistCallHistoryEntry({
    required String roomId,
    required String peerName,
    required bool isVideo,
    required bool isMissed,
    required bool isIncoming,
    required int durationSeconds,
    String? callId,
    String? createdAt,
  }) async {
    if (recordCallHistoryOverride != null) {
      await recordCallHistoryOverride!(
        roomId: roomId,
        callerName: peerName,
        isVideo: isVideo,
        isMissed: isMissed,
        isIncoming: isIncoming,
        callId: callId,
        createdAt: createdAt,
      );
      return;
    }
    try {
      final parsedCreated = (createdAt != null && createdAt.trim().isNotEmpty)
          ? DateTime.tryParse(createdAt.trim())?.toUtc()
          : null;
      final timestampStr = (parsedCreated ?? DateTime.now().toUtc()).toIso8601String();
      String text;
      final peer = peerName.isNotEmpty ? peerName : 'Kontakt';
      if (isMissed) {
        if (isIncoming) {
          text = isVideo ? '📹 Anruf in Abwesenheit (Video) von $peer' : '📞 Anruf in Abwesenheit von $peer';
        } else {
          text = isVideo ? '📹 Ausgehender Videoanruf (nicht erreicht)' : '📞 Ausgehender Anruf (nicht erreicht)';
        }
      } else {
        final m = (durationSeconds ~/ 60).toString().padLeft(2, '0');
        final s = (durationSeconds % 60).toString().padLeft(2, '0');
        final durationText = '$m:$s';
        text = isVideo ? '📹 Videoanruf ($durationText)' : '📞 Sprachanruf ($durationText)';
      }

      final trimmedCallId = callId?.trim() ?? '';
      final msgId = (isMissed && trimmedCallId.isNotEmpty)
          ? 'missed_call_$trimmedCallId'
          : 'call_${DateTime.now().millisecondsSinceEpoch}';

      final localMsg = LocalChatMessage(
        id: msgId,
        roomId: roomId,
        sender: isIncoming ? peer : myUsername,
        type: isMissed ? 'missed_call' : 'call_event',
        text: text,
        created: timestampStr,
        updated: timestampStr,
        isMe: isIncoming ? 0 : 1,
        isRead: isIncoming && isMissed ? 0 : 1,
        extraJson: jsonEncode({
          'isVideo': isVideo,
          'duration': durationSeconds,
          'callerName': peer,
          if (trimmedCallId.isNotEmpty) 'callId': trimmedCallId,
        }),
      );

      await ChatDatabaseHelper.instance.insertOrUpdateMessage(localMsg);
      globalMessageStream.add(localMsg.toRecordModel());
    } catch (e) {
      debugPrint("Error recording call history: $e");
    }
  }

  /// Receiver rejects the call
  Future<void> rejectCall() async {
    debugPrint("WebRTC: rejectCall triggered for $_currentCallId in room $_currentRoomId");
    _stopIncomingRingTimer();
    markCallEnded(_currentCallId);
    if (_currentRoomId != null && _currentCallId != null) {
      await _recordCallHistory(isMissed: true, isIncoming: true);
      await sendSignalingMessage(
        roomId: _currentRoomId!,
        targetServerUrl: _currentTargetServerUrl ?? serverUrl,
        type: 'call_reject',
        payload: {
          'callId': _currentCallId,
        },
      );
    }
    _setCallState(CallState.rejected);
    await cleanup(resetStateToIdle: false);
  }

  /// End / Hang up call
  Future<void> endCall() async {
    debugPrint("WebRTC: endCall triggered for $_currentCallId in room $_currentRoomId");
    _stopIncomingRingTimer();
    markCallEnded(_currentCallId);
    if (_currentRoomId != null && _currentCallId != null) {
      if (_callState == CallState.connected) {
        await _recordCallHistory(isMissed: false, isIncoming: false);
      } else if (_callState == CallState.calling) {
        await _recordCallHistory(isMissed: true, isIncoming: false);
      }
      try {
        await sendSignalingMessage(
          roomId: _currentRoomId!,
          targetServerUrl: _currentTargetServerUrl ?? serverUrl,
          type: 'call_hangup',
          payload: {
            'callId': _currentCallId,
          },
        );
      } catch (_) {}
    }
    _setCallState(CallState.ended);
    await cleanup(resetStateToIdle: false);
  }

  /// Process incoming answer
  Future<void> handleAnswer({
    required String callId,
    required String sdp,
    required String sdpType,
  }) async {
    debugPrint("WebRTC: handleAnswer for callId: $callId");
    if (_peerConnection == null || _currentCallId != callId) return;
    try {
      final answerDesc = RTCSessionDescription(optimizeOpusAudioSdp(sdp), sdpType);
      await _peerConnection!.setRemoteDescription(answerDesc);
      _hasSetRemoteDescription = true;

      // Transfer any early candidates that arrived for this callId
      final earlyCandidates = _earlyCandidatesByCallId[_currentCallId];
      if (earlyCandidates != null && earlyCandidates.isNotEmpty) {
        for (final c in earlyCandidates) {
          if (!_pendingIceCandidates.any((item) => item.candidate == c.candidate)) {
            _pendingIceCandidates.add(c);
          }
        }
      }

      _drainPendingIceCandidates();
      _setCallState(CallState.connected);
    } catch (e) {
      debugPrint("WebRTC handleAnswer error: $e");
    }
  }

  /// Process incoming ICE candidate
  Future<void> handleIceCandidate({
    required String callId,
    required String candidate,
    required String sdpMid,
    required int sdpMLineIndex,
  }) async {
    if (candidate.isEmpty) return;
    final rtcCandidate = RTCIceCandidate(candidate, sdpMid, sdpMLineIndex);

    // If this candidate is for current call and remote description is already active, add directly
    if (_currentCallId == callId && _peerConnection != null && _hasSetRemoteDescription) {
      if (!_processedCandidateStrings.contains(candidate)) {
        _processedCandidateStrings.add(candidate);
        try {
          await _peerConnection!.addCandidate(rtcCandidate);
          debugPrint("WebRTC: Directly added candidate: $candidate");
        } catch (e) {
          debugPrint("WebRTC handleIceCandidate error: $e");
        }
      }
      return;
    }

    // Otherwise buffer by callId
    final list = _earlyCandidatesByCallId.putIfAbsent(callId, () => []);
    if (!list.any((c) => c.candidate == candidate)) {
      list.add(rtcCandidate);
      debugPrint("WebRTC: Buffered early candidate for callId $callId (total: ${list.length})");
    }

    if (_currentCallId == callId) {
      if (!_pendingIceCandidates.any((c) => c.candidate == candidate)) {
        _pendingIceCandidates.add(rtcCandidate);
      }
    }
  }

  void _drainPendingIceCandidates() {
    if (_peerConnection == null || !_hasSetRemoteDescription) return;

    // Check if there are any remaining candidates in _earlyCandidatesByCallId
    if (_currentCallId != null) {
      final earlyList = _earlyCandidatesByCallId[_currentCallId];
      if (earlyList != null) {
        for (final c in earlyList) {
          if (!_pendingIceCandidates.any((item) => item.candidate == c.candidate)) {
            _pendingIceCandidates.add(c);
          }
        }
      }
    }

    debugPrint("WebRTC: Draining ${_pendingIceCandidates.length} pending ICE candidates for $_currentCallId");
    final candidatesToAdd = List<RTCIceCandidate>.from(_pendingIceCandidates);
    _pendingIceCandidates.clear();

    for (final candidate in candidatesToAdd) {
      final candStr = candidate.candidate ?? '';
      if (candStr.isNotEmpty && !_processedCandidateStrings.contains(candStr)) {
        _processedCandidateStrings.add(candStr);
        _peerConnection!.addCandidate(candidate).then((_) {
          debugPrint("WebRTC: Successfully drained candidate ($candStr)");
        }).catchError((err) {
          debugPrint("WebRTC: Error draining candidate: $err");
        });
      }
    }
  }

  void _scheduleIceCandidateFlush() {
    if (_iceCandidateFlushTimer?.isActive ?? false) return;
    _iceCandidateFlushTimer = Timer(const Duration(milliseconds: 180), () {
      _flushQueuedIceCandidates();
    });
  }

  void _flushQueuedIceCandidates() {
    _iceCandidateFlushTimer?.cancel();
    _iceCandidateFlushTimer = null;
    if (!_canSendIceCandidates || _currentRoomId == null || _currentCallId == null) return;
    if (_queuedIceCandidatesToSend.isEmpty) return;

    final allCandidates = List<Map<String, dynamic>>.from(_queuedIceCandidatesToSend);
    _queuedIceCandidatesToSend.clear();

    // Chunk candidates into small batches (max 3) and compress to stay far below PocketBase field limits
    for (int i = 0; i < allCandidates.length; i += 3) {
      final batch = allCandidates.sublist(i, (i + 3 > allCandidates.length) ? allCandidates.length : i + 3);
      final jsonBatch = jsonEncode(batch);
      final batchResult = compressSdpWithStatus(jsonBatch);

      sendSignalingMessage(
        roomId: _currentRoomId!,
        targetServerUrl: _currentTargetServerUrl ?? serverUrl,
        type: 'call_candidate',
        payload: {
          'callId': _currentCallId,
          if (batchResult.compressed) 'candidates_z': batchResult.data,
          if (!batchResult.compressed) 'candidates': batch,
        },
      );
    }
  }

  /// Process remote hangup
  Future<void> handleRemoteHangup({required String callId}) async {
    debugPrint("WebRTC: handleRemoteHangup for $callId");
    markCallEnded(callId);
    final matchesCurrent = (callId.isNotEmpty && _currentCallId == callId) ||
        (callId.isEmpty && _currentCallId != null);
    if (matchesCurrent) {
      _stopIncomingRingTimer();
      await _cancelCallNotification();
      if (_callState == CallState.incoming) {
        await _setLockScreenMode(false);
        await _recordCallHistory(isMissed: true, isIncoming: true);
      } else if (_callState == CallState.connected) {
        await _recordCallHistory(isMissed: false, isIncoming: true);
      }
      _setCallState(CallState.ended);
      await cleanup(resetStateToIdle: false);
    } else if (_currentCallId == null) {
      await _cancelCallNotification();
    }
  }

  /// Process remote rejection
  Future<void> handleRemoteReject({required String callId}) async {
    debugPrint("WebRTC: handleRemoteReject for $callId");
    markCallEnded(callId);
    final matchesCurrent = (callId.isNotEmpty && _currentCallId == callId) ||
        (callId.isEmpty && _currentCallId != null);
    if (matchesCurrent) {
      _stopIncomingRingTimer();
      await _cancelCallNotification();
      await _recordCallHistory(isMissed: true, isIncoming: false);
      _setCallState(CallState.rejected);
      await cleanup(resetStateToIdle: false);
    }
  }

  Future<void> _createPeerConnection() async {
    final iceConfig = await _getIceServersConfig();
    _peerConnection = await createPeerConnection(iceConfig);

    _peerConnection!.onIceCandidate = (RTCIceCandidate candidate) {
      if (_currentRoomId != null && _currentCallId != null && candidate.candidate != null) {
        final payload = {
          'candidate': candidate.candidate,
          'sdpMid': candidate.sdpMid,
          'sdpMLineIndex': candidate.sdpMLineIndex,
        };
        _queuedIceCandidatesToSend.add(payload);
        if (_canSendIceCandidates) {
          if (_queuedIceCandidatesToSend.length >= 3) {
            _flushQueuedIceCandidates();
          } else {
            _scheduleIceCandidateFlush();
          }
        }
      }
    };

    _peerConnection!.onConnectionState = (RTCPeerConnectionState state) {
      debugPrint("WebRTC PeerConnectionState: $state");
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _setCallState(CallState.connected);
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
                 state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        if (_callState == CallState.connected || _callState == CallState.connecting) {
          _setCallState(CallState.ended);
          cleanup(resetStateToIdle: false);
        }
      }
    };

    _peerConnection!.onIceConnectionState = (RTCIceConnectionState state) {
      debugPrint("WebRTC IceConnectionState: $state");
      if (state == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          state == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        _setCallState(CallState.connected);
      }
    };

    _peerConnection!.onTrack = (RTCTrackEvent event) {
      debugPrint("WebRTC onTrack: ${event.streams.length} streams, track kind: ${event.track.kind}");
      if (event.streams.isNotEmpty) {
        _remoteStream = event.streams[0];
        _remoteStreamController.add(_remoteStream);
      } else {
        if (_remoteStream == null) {
          createLocalMediaStream('remote_stream_${DateTime.now().millisecondsSinceEpoch}').then((stream) {
            _remoteStream = stream;
            _remoteStream!.addTrack(event.track);
            _remoteStreamController.add(_remoteStream);
          });
        } else {
          _remoteStream!.addTrack(event.track);
          _remoteStreamController.add(_remoteStream);
        }
      }
    };

    if (_localStream != null) {
      for (final track in _localStream!.getTracks()) {
        await _peerConnection?.addTrack(track, _localStream!);
      }
    }
  }

  Future<void> _getUserMedia({required bool isVideo}) async {
    final Map<String, dynamic> mediaConstraints = {
      'audio': {
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': true,
        'googEchoCancellation': true,
        'googAutoGainControl': true,
        'googNoiseSuppression': true,
        'googHighpassFilter': true,
        'googTypingNoiseDetection': true,
      },
      'video': isVideo,
    };

    _localStream = await navigator.mediaDevices.getUserMedia(mediaConstraints);
    _localStreamController.add(_localStream);

    if (_peerConnection != null) {
      for (final track in _localStream!.getTracks()) {
        await _peerConnection?.addTrack(track, _localStream!);
      }
    }

    _isFrontCamera = true;
    _isAudioMuted = false;
    _isVideoMuted = false;
  }

  /// Toggle audio mute
  void toggleMuteAudio() {
    if (_localStream != null) {
      final audioTracks = _localStream!.getAudioTracks();
      if (audioTracks.isNotEmpty) {
        final bool enabled = audioTracks[0].enabled;
        audioTracks[0].enabled = !enabled;
        _isAudioMuted = !audioTracks[0].enabled;
      }
    }
  }

  /// Toggle video mute
  void toggleMuteVideo() {
    if (_localStream != null && _isVideoCall) {
      final videoTracks = _localStream!.getVideoTracks();
      if (videoTracks.isNotEmpty) {
        final bool enabled = videoTracks[0].enabled;
        videoTracks[0].enabled = !enabled;
        _isVideoMuted = !videoTracks[0].enabled;
      }
    }
  }

  /// Switch front / rear camera
  Future<void> switchCamera() async {
    if (_localStream != null && _isVideoCall) {
      final videoTracks = _localStream!.getVideoTracks();
      if (videoTracks.isNotEmpty) {
        await Helper.switchCamera(videoTracks[0]);
        _isFrontCamera = !_isFrontCamera;
      }
    }
  }

  /// Toggle speakerphone
  Future<void> toggleSpeakerphone() async {
    _isSpeakerOn = !_isSpeakerOn;
    if (_localStream != null) {
      await Helper.setSpeakerphoneOn(_isSpeakerOn);
    }
  }

  /// Encrypted Ephemeral Signaling Dispatch.
  /// Returns `true` when the signaling record was accepted by PocketBase, `false` on error.
  Future<bool> sendSignalingMessage({
    required String roomId,
    required String targetServerUrl,
    required String type,
    required Map<String, dynamic> payload,
  }) async {
    if (sendSignalingOverride != null) {
      try {
        return await sendSignalingOverride!(
          roomId: roomId,
          targetServerUrl: targetServerUrl,
          type: type,
          payload: payload,
        );
      } catch (e, st) {
        debugPrint("WebRTC sendSignalingMessage override ERROR ($type): $e\n$st");
        return false;
      }
    }
    try {
      final roomKey = await EncryptionHelper.getRoomKey(roomId);
      final jsonPayload = jsonEncode(payload);
      final encryptedText = roomKey.isNotEmpty
          ? EncryptionHelper.encryptText(jsonPayload, roomKey)
          : jsonPayload;
      final targetUrl = targetServerUrl.isNotEmpty ? targetServerUrl : serverUrl;
      final client = PocketBaseManager.getClient(targetUrl);

      debugPrint("WebRTC: Posting $type (${encryptedText.length} chars) to $targetUrl in room $roomId...");
      await client.collection('messages').create(body: {
        'room': roomId,
        'sender': myUsername,
        'type': type,
        'text': encryptedText,
      });
      debugPrint("WebRTC: Signaling SUCCESS ($type) in room $roomId");
      return true;
    } catch (e, st) {
      debugPrint("WebRTC sendSignalingMessage ERROR ($type): $e\n$st");
      return false;
    }
  }

  /// Teardown hardware and connections
  Future<void> cleanup({bool resetStateToIdle = true}) async {
    _stopIncomingRingTimer();
    _stopDurationTimer();
    _iceCandidateFlushTimer?.cancel();
    _iceCandidateFlushTimer = null;
    _hasSetRemoteDescription = false;
    _canSendIceCandidates = false;
    _pendingIceCandidates.clear();
    _queuedIceCandidatesToSend.clear();
    _processedCandidateStrings.clear();
    if (_currentCallId != null) {
      _earlyCandidatesByCallId.remove(_currentCallId);
    }
    if (_earlyCandidatesByCallId.length > 20) {
      _earlyCandidatesByCallId.clear();
    }

    try {
      _localStream?.getTracks().forEach((track) {
        track.stop();
      });
      await _localStream?.dispose();
      _localStream = null;
      _localStreamController.add(null);
    } catch (_) {}

    try {
      _remoteStream?.getTracks().forEach((track) {
        track.stop();
      });
      await _remoteStream?.dispose();
      _remoteStream = null;
      _remoteStreamController.add(null);
    } catch (_) {}

    try {
      await _peerConnection?.close();
      await _peerConnection?.dispose();
      _peerConnection = null;
    } catch (_) {}

    _currentCallId = null;
    _currentRoomId = null;
    _currentTargetServerUrl = null;
    _currentPeerName = null;

    if (resetStateToIdle) {
      _callState = CallState.idle;
      _stateController.add(CallState.idle);
    }
  }

  @visibleForTesting
  Future<void> resetForTesting() async {
    _endedCallIds.clear();
    _earlyCandidatesByCallId.clear();
    incomingRingTimeout = kIncomingCallRingTimeout;
    sendSignalingOverride = null;
    cancelCallNotificationOverride = null;
    setLockScreenModeOverride = null;
    recordCallHistoryOverride = null;
    await cleanup(resetStateToIdle: true);
  }
}
