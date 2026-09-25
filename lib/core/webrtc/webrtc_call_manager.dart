import 'dart:async';
import 'dart:convert';
import 'dart:io' show gzip;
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

String compressSdp(String sdp) {
  try {
    final bytes = utf8.encode(sdp);
    final zipped = gzip.encode(bytes);
    return base64Url.encode(zipped);
  } catch (e) {
    debugPrint("compressSdp error: $e");
    return sdp;
  }
}

String decompressSdp(String compressed) {
  try {
    final bytes = base64Url.decode(compressed);
    final unzipped = gzip.decode(bytes);
    return utf8.decode(unzipped);
  } catch (e) {
    return compressed;
  }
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
      // Default Coturn setup on PB host (e.g. 217.154.224.6:3478)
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
    _stateController.add(newState);
    if (newState == CallState.calling || newState == CallState.connecting) {
      _startFastSignalingPolling();
    } else {
      _stopFastSignalingPolling();
    }
    if (newState == CallState.connected) {
      _startDurationTimer();
    } else if (newState == CallState.ended || newState == CallState.rejected || newState == CallState.idle) {
      _stopDurationTimer();
    }
  }

  Timer? _signalingPollerTimer;
  bool _isPollingSignaling = false;

  void _startFastSignalingPolling() {
    _stopFastSignalingPolling();
    if (_currentRoomId == null) return;
    debugPrint("WebRTC: Starting fast signaling polling (250ms) for $_currentCallId in $_currentRoomId");

    _signalingPollerTimer = Timer.periodic(const Duration(milliseconds: 250), (_) async {
      if (_callState != CallState.calling && _callState != CallState.connecting) {
        _stopFastSignalingPolling();
        return;
      }
      if (_isPollingSignaling) return;
      _isPollingSignaling = true;
      try {
        await _pollSignalingOnce();
      } finally {
        _isPollingSignaling = false;
      }
    });
  }

  void _stopFastSignalingPolling() {
    if (_signalingPollerTimer != null) {
      debugPrint("WebRTC: Stopped fast signaling polling");
    }
    _signalingPollerTimer?.cancel();
    _signalingPollerTimer = null;
    _isPollingSignaling = false;
  }

  Future<void> _pollSignalingOnce() async {
    final room = _currentRoomId;
    final callId = _currentCallId;
    if (room == null || callId == null) return;

    try {
      final targetUrl = _currentTargetServerUrl ?? serverUrl;
      final client = PocketBaseManager.getClient(targetUrl);

      final records = await client.collection('messages').getList(
        page: 1,
        perPage: 10,
        filter: 'room = "$room"',
        sort: 'created',
      );

      for (final record in records.items) {
        final sender = record.getStringValue('sender');
        if (sender == myUsername) continue;

        final msgType = record.getStringValue('type');
        if (msgType == 'call_offer' ||
            msgType == 'call_answer' ||
            msgType == 'call_candidate' ||
            msgType == 'call_hangup' ||
            msgType == 'call_reject') {

          final key = await EncryptionHelper.getRoomKey(room);
          final keyToUse = key.isNotEmpty ? key : EncryptionHelper.deriveDeterministicRoomKey(room);
          final encryptedText = record.getStringValue('text');
          final decrypted = EncryptionHelper.decryptText(encryptedText, keyToUse, roomId: room);
          if (decrypted.isEmpty) continue;

          Map<String, dynamic> payload;
          try {
            payload = jsonDecode(decrypted) as Map<String, dynamic>;
          } catch (_) {
            continue;
          }

          final recCallId = payload['callId']?.toString() ?? '';

          if (msgType == 'call_answer') {
            final rawSdp = payload['sdp']?.toString() ?? '';
            final isZipped = payload['sdp_z'] == true;
            final sdp = isZipped ? decompressSdp(rawSdp) : rawSdp;
            final sdpType = payload['type']?.toString() ?? 'answer';
            if (recCallId == _currentCallId && sdp.isNotEmpty) {
              debugPrint("WebRTC [POLL] Fast received answer for callId $recCallId");
              await handleAnswer(callId: recCallId, sdp: sdp, sdpType: sdpType);
            }
          } else if (msgType == 'call_candidate') {
            if (recCallId == _currentCallId) {
              List candidatesList = [];
              if (payload['candidates_z'] != null) {
                try {
                  final decompressed = decompressSdp(payload['candidates_z']?.toString() ?? '');
                  final decoded = jsonDecode(decompressed);
                  if (decoded is List) candidatesList = decoded;
                } catch (_) {}
              } else if (payload['candidates'] is List) {
                candidatesList = payload['candidates'] as List;
              }
              for (final item in candidatesList) {
                if (item is Map) {
                  final candidate = item['candidate']?.toString() ?? '';
                  final sdpMid = item['sdpMid']?.toString() ?? '';
                  final sdpMLineIndex = item['sdpMLineIndex'] is int
                      ? item['sdpMLineIndex'] as int
                      : int.tryParse(item['sdpMLineIndex']?.toString() ?? '0') ?? 0;
                  if (candidate.isNotEmpty) {
                    await handleIceCandidate(
                      callId: recCallId,
                      candidate: candidate,
                      sdpMid: sdpMid,
                      sdpMLineIndex: sdpMLineIndex,
                    );
                  }
                }
              }
            }
          } else if (msgType == 'call_hangup') {
            if (recCallId == _currentCallId) {
              await handleRemoteHangup(callId: recCallId);
            }
          } else if (msgType == 'call_reject') {
            if (recCallId == _currentCallId) {
              await handleRemoteReject(callId: recCallId);
            }
          }

          // Burn signaling message immediately
          try {
            await client.collection('messages').delete(record.id);
          } catch (_) {}
        }
      }
    } catch (_) {}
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

      final RTCSessionDescription offer = await _peerConnection!.createOffer({
        'offerToReceiveAudio': 1,
        'offerToReceiveVideo': isVideo ? 1 : 0,
      });
      await _peerConnection!.setLocalDescription(offer);

      final compressedSdp = compressSdp(offer.sdp ?? '');
      debugPrint("WebRTC: Sending call_offer (raw: ${offer.sdp?.length} chars, compressed: ${compressedSdp.length} chars) to room $roomId...");

      await sendSignalingMessage(
        roomId: _currentRoomId!,
        targetServerUrl: _currentTargetServerUrl!,
        type: 'call_offer',
        payload: {
          'callId': _currentCallId,
          'callerName': myUsername,
          'isVideo': isVideo,
          'sdp': compressedSdp,
          'sdp_z': true,
          'type': offer.type,
        },
      );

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
  }) async {
    debugPrint("WebRTC: handleIncomingOffer from $callerName, callId: $callId, isVideo: $isVideo");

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
          'callId': callId,
          'reason': 'busy',
        },
      );
      return false;
    }

    _currentCallId = callId;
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
    final earlyCandidates = _earlyCandidatesByCallId[callId];
    if (earlyCandidates != null && earlyCandidates.isNotEmpty) {
      debugPrint("WebRTC: Restoring ${earlyCandidates.length} pre-offer candidates for callId $callId");
      _pendingIceCandidates.addAll(earlyCandidates);
    }

    _setCallState(CallState.incoming);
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

      final remoteDesc = RTCSessionDescription(sdpOffer, 'offer');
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

      final RTCSessionDescription answer = await _peerConnection!.createAnswer({
        'offerToReceiveAudio': 1,
        'offerToReceiveVideo': _isVideoCall ? 1 : 0,
      });
      await _peerConnection!.setLocalDescription(answer);

      final compressedSdp = compressSdp(answer.sdp ?? '');
      debugPrint("WebRTC: Sending call_answer (raw: ${answer.sdp?.length} chars, compressed: ${compressedSdp.length} chars) to room $_currentRoomId");

      await sendSignalingMessage(
        roomId: _currentRoomId!,
        targetServerUrl: _currentTargetServerUrl!,
        type: 'call_answer',
        payload: {
          'callId': _currentCallId,
          'sdp': compressedSdp,
          'sdp_z': true,
          'type': answer.type,
        },
      );

      _canSendIceCandidates = true;
      _flushQueuedIceCandidates();
    } catch (e) {
      debugPrint("WebRTC acceptCall error: $e");
      await endCall();
    }
  }

  Future<void> _recordCallHistory({
    required bool isMissed,
    required bool isIncoming,
  }) async {
    if (_currentRoomId == null || _currentRoomId!.isEmpty) return;
    try {
      final nowStr = DateTime.now().toUtc().toIso8601String();
      String text;
      final peer = _currentPeerName ?? 'Kontakt';
      if (isMissed) {
        if (isIncoming) {
          text = _isVideoCall ? '📹 Anruf in Abwesenheit (Video) von $peer' : '📞 Anruf in Abwesenheit von $peer';
        } else {
          text = _isVideoCall ? '📹 Ausgehender Videoanruf (nicht erreicht)' : '📞 Ausgehender Anruf (nicht erreicht)';
        }
      } else {
        final m = (_callDurationSeconds ~/ 60).toString().padLeft(2, '0');
        final s = (_callDurationSeconds % 60).toString().padLeft(2, '0');
        final durationText = '$m:$s';
        text = _isVideoCall ? '📹 Videoanruf ($durationText)' : '📞 Sprachanruf ($durationText)';
      }

      final localMsg = LocalChatMessage(
        id: 'call_${DateTime.now().millisecondsSinceEpoch}',
        roomId: _currentRoomId!,
        sender: isIncoming ? peer : myUsername,
        type: isMissed ? 'missed_call' : 'call_event',
        text: text,
        created: nowStr,
        updated: nowStr,
        isMe: isIncoming ? 0 : 1,
        isRead: isIncoming && isMissed ? 0 : 1,
        extraJson: jsonEncode({
          'isVideo': _isVideoCall,
          'duration': _callDurationSeconds,
          'callerName': peer,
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
      final answerDesc = RTCSessionDescription(sdp, sdpType);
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
    _iceCandidateFlushTimer = Timer(const Duration(milliseconds: 50), () {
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

    // Chunk candidates into batches of up to 8 (stays around ~800-900 chars compressed, far below 5000)
    for (int i = 0; i < allCandidates.length; i += 8) {
      final batch = allCandidates.sublist(i, (i + 8 > allCandidates.length) ? allCandidates.length : i + 8);
      final jsonBatch = jsonEncode(batch);
      final compressed = compressSdp(jsonBatch);

      sendSignalingMessage(
        roomId: _currentRoomId!,
        targetServerUrl: _currentTargetServerUrl ?? serverUrl,
        type: 'call_candidate',
        payload: {
          'callId': _currentCallId,
          'candidates_z': compressed,
          'candidates': batch,
        },
      );
    }
  }

  /// Process remote hangup
  Future<void> handleRemoteHangup({required String callId}) async {
    debugPrint("WebRTC: handleRemoteHangup for $callId");
    if (_currentCallId == callId || _currentCallId == null) {
      if (_callState == CallState.connected) {
        await _recordCallHistory(isMissed: false, isIncoming: true);
      } else if (_callState == CallState.incoming) {
        await _recordCallHistory(isMissed: true, isIncoming: true);
      }
      _setCallState(CallState.ended);
      await cleanup(resetStateToIdle: false);
    }
  }

  /// Process remote rejection
  Future<void> handleRemoteReject({required String callId}) async {
    debugPrint("WebRTC: handleRemoteReject for $callId");
    if (_currentCallId == callId || _currentCallId == null) {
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

  /// Encrypted Ephemeral Signaling Dispatch
  Future<void> sendSignalingMessage({
    required String roomId,
    required String targetServerUrl,
    required String type,
    required Map<String, dynamic> payload,
  }) async {
    try {
      final roomKey = await EncryptionHelper.getRoomKey(roomId);
      final keyToUse = roomKey.isNotEmpty ? roomKey : EncryptionHelper.deriveDeterministicRoomKey(roomId);
      final jsonPayload = jsonEncode(payload);
      final encryptedText = EncryptionHelper.encryptText(jsonPayload, keyToUse);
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
    } catch (e, st) {
      debugPrint("WebRTC sendSignalingMessage ERROR ($type): $e\n$st");
    }
  }

  /// Teardown hardware and connections
  Future<void> cleanup({bool resetStateToIdle = true}) async {
    _stopDurationTimer();
    _stopFastSignalingPolling();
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
}
