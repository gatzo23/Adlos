import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../../../core/webrtc/webrtc_call_manager.dart';
import '../../../core/services/call_lockscreen_service.dart';
import '../../../core/notifications/notification_constants.dart';
import '../../../core/navigation/navigation_service.dart';
import '../../../core/l10n/app_localizations.dart';

class CallScreen extends StatefulWidget {
  final bool isCaller;
  final bool isVideo;
  final String peerName;
  final String? sdpOffer;

  const CallScreen({
    super.key,
    required this.isCaller,
    required this.isVideo,
    required this.peerName,
    this.sdpOffer,
  });

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  final WebRTCCallManager _callManager = WebRTCCallManager();
  final RTCVideoRenderer _localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer _remoteRenderer = RTCVideoRenderer();

  StreamSubscription<CallState>? _stateSub;
  StreamSubscription<int>? _durationSub;
  StreamSubscription<MediaStream?>? _localStreamSub;
  StreamSubscription<MediaStream?>? _remoteStreamSub;

  int _callDurationSeconds = 0;
  CallState _currentState = CallState.idle;
  bool _isDisposing = false;

  @override
  void initState() {
    super.initState();
    CallLockScreenService.setLockScreenMode(true);
    try {
      flutterLocalNotificationsPlugin.cancel(CALL_NOTIFICATION_ID);
    } catch (_) {}
    _initRenderers();
  }

  void _initRenderers() async {
    try {
      await _localRenderer.initialize();
      await _remoteRenderer.initialize();

      if (_callManager.localStream != null) {
        _localRenderer.srcObject = _callManager.localStream;
      }
      if (_callManager.remoteStream != null) {
        _remoteRenderer.srcObject = _callManager.remoteStream;
      }

      _currentState = _callManager.callState;

      _stateSub = _callManager.onCallStateChanged.listen((state) {
        if (!mounted) return;
        setState(() {
          _currentState = state;
        });
        if (state == CallState.ended || state == CallState.rejected) {
          _autoCloseScreen();
        }
      });

      _durationSub = _callManager.onCallDurationChanged.listen((secs) {
        if (mounted) {
          setState(() {
            _callDurationSeconds = secs;
          });
        }
      });

      _localStreamSub = _callManager.onLocalStream.listen((stream) {
        if (mounted) {
          setState(() {
            _localRenderer.srcObject = stream;
          });
        }
      });

      _remoteStreamSub = _callManager.onRemoteStream.listen((stream) {
        if (mounted) {
          setState(() {
            _remoteRenderer.srcObject = stream;
          });
        }
      });

      if (!widget.isCaller && widget.sdpOffer != null) {
        await _callManager.acceptCall(sdpOffer: widget.sdpOffer!);
      }

      if (_currentState == CallState.ended || _currentState == CallState.rejected) {
        _autoCloseScreen();
      }
    } catch (e) {
      debugPrint("CallScreen _initRenderers error: $e");
    }
  }

  void _autoCloseScreen() {
    if (_isDisposing) return;
    _isDisposing = true;
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (mounted && Navigator.canPop(context)) {
        Navigator.of(context).pop();
      }
    });
  }

  String _formatDuration(int seconds) {
    final m = (seconds ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String _getStatusText() {
    switch (_currentState) {
      case CallState.calling:
        return tr('Rufe an...', 'Calling...');
      case CallState.incoming:
        return tr('Eingehender Anruf...', 'Incoming call...');
      case CallState.connecting:
        return tr('Verbinde...', 'Connecting...');
      case CallState.connected:
        return _formatDuration(_callDurationSeconds);
      case CallState.ended:
        return tr('Anruf beendet', 'Call ended');
      case CallState.rejected:
        return tr('Anruf abgelehnt', 'Call declined');
      case CallState.busy:
        return tr('Besetzt', 'Busy');
      default:
        return '';
    }
  }

  @override
  void dispose() {
    CallLockScreenService.setLockScreenMode(false);
    _stateSub?.cancel();
    _durationSub?.cancel();
    _localStreamSub?.cancel();
    _remoteStreamSub?.cancel();

    _localRenderer.dispose();
    _remoteRenderer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isVideo = _callManager.isVideoCall;
    final hasRemoteVideo = isVideo && _remoteRenderer.srcObject != null && _remoteRenderer.srcObject!.getVideoTracks().isNotEmpty;
    final hasLocalVideo = isVideo && _localRenderer.srcObject != null && _localRenderer.srcObject!.getVideoTracks().isNotEmpty;

    return WillPopScope(
      onWillPop: () async {
        await _callManager.endCall();
        return true;
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0B131B),
        body: SafeArea(
          child: Stack(
            children: [
              // 1. Background Video Layer
              if (hasRemoteVideo)
                Positioned.fill(
                  child: RTCVideoView(
                    _remoteRenderer,
                    objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                  ),
                )
              else if (hasLocalVideo && _currentState != CallState.ended && _currentState != CallState.rejected)
                // Show own camera full-screen while calling/connecting
                Positioned.fill(
                  child: RTCVideoView(
                    _localRenderer,
                    mirror: _callManager.isFrontCamera,
                    objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                  ),
                )
              else
                Positioned.fill(
                  child: Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xFF101E2B), Color(0xFF0B131B)],
                      ),
                    ),
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 120,
                            height: 120,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xFF162736),
                              border: Border.all(
                                color: _currentState == CallState.rejected 
                                    ? Colors.redAccent 
                                    : const Color(0xFF00E5FF).withValues(alpha: 0.5), 
                                width: 3,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: _currentState == CallState.rejected 
                                      ? Colors.redAccent.withValues(alpha: 0.3)
                                      : const Color(0xFF00E5FF).withValues(alpha: 0.25),
                                  blurRadius: 30,
                                  spreadRadius: 6,
                                ),
                              ],
                            ),
                            child: Center(
                              child: Icon(
                                _currentState == CallState.rejected 
                                    ? Icons.call_end
                                    : (isVideo ? Icons.videocam : Icons.person),
                                size: 52,
                                color: _currentState == CallState.rejected 
                                    ? Colors.redAccent 
                                    : const Color(0xFF00E5FF),
                              ),
                            ),
                          ),
                          const SizedBox(height: 24),
                          Text(
                            widget.peerName,
                            style: const TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _getStatusText(),
                            style: TextStyle(
                              fontSize: 18,
                              color: _currentState == CallState.rejected 
                                  ? Colors.redAccent 
                                  : (_currentState == CallState.connected ? const Color(0xFF10B981) : const Color(0xFF38BDF8)),
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

              // 2. Top Info Header (during active video call)
              if (hasRemoteVideo || (hasLocalVideo && _currentState != CallState.ended && _currentState != CallState.rejected))
                Positioned(
                  top: 16,
                  left: 20,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.peerName,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          _getStatusText(),
                          style: TextStyle(
                            fontSize: 12,
                            color: _currentState == CallState.rejected 
                                ? Colors.redAccent 
                                : (_currentState == CallState.connected ? const Color(0xFF10B981) : Colors.white70),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              // 3. Local Camera Floating Preview (PiP) when remote video is showing
              if (hasRemoteVideo && hasLocalVideo)
                Positioned(
                  top: 16,
                  right: 16,
                  width: 110,
                  height: 155,
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.black,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFF00E5FF).withValues(alpha: 0.6), width: 2),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.5),
                          blurRadius: 10,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: RTCVideoView(
                      _localRenderer,
                      mirror: _callManager.isFrontCamera,
                      objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                    ),
                  ),
                ),

              // 4. Bottom Control Bar
              Positioned(
                bottom: 32,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    margin: const EdgeInsets.symmetric(horizontal: 20),
                    decoration: BoxDecoration(
                      color: const Color(0xFF12202C).withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(32),
                      border: Border.all(color: const Color(0xFF00B4D8).withValues(alpha: 0.3)),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.4),
                          blurRadius: 20,
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Audio Mute Toggle
                        IconButton(
                          iconSize: 28,
                          color: _callManager.isAudioMuted ? Colors.redAccent : Colors.white,
                          icon: Icon(_callManager.isAudioMuted ? Icons.mic_off : Icons.mic),
                          onPressed: () {
                            setState(() {
                              _callManager.toggleMuteAudio();
                            });
                          },
                        ),
                        const SizedBox(width: 8),

                        // Speakerphone Toggle
                        IconButton(
                          iconSize: 28,
                          color: _callManager.isSpeakerOn ? const Color(0xFF00E5FF) : Colors.white70,
                          icon: Icon(_callManager.isSpeakerOn ? Icons.volume_up : Icons.volume_down),
                          onPressed: () {
                            setState(() {
                              _callManager.toggleSpeakerphone();
                            });
                          },
                        ),
                        const SizedBox(width: 8),

                        // Video Specific Controls
                        if (isVideo) ...[
                          // Camera Mute
                          IconButton(
                            iconSize: 28,
                            color: _callManager.isVideoMuted ? Colors.redAccent : Colors.white,
                            icon: Icon(_callManager.isVideoMuted ? Icons.videocam_off : Icons.videocam),
                            onPressed: () {
                              setState(() {
                                _callManager.toggleMuteVideo();
                              });
                            },
                          ),
                          const SizedBox(width: 8),

                          // Switch Front/Rear Camera
                          IconButton(
                            iconSize: 28,
                            color: Colors.white,
                            icon: const Icon(Icons.switch_camera),
                            onPressed: () async {
                              await _callManager.switchCamera();
                              setState(() {});
                            },
                          ),
                          const SizedBox(width: 8),
                        ],

                        // Red Hang Up Button
                        FloatingActionButton(
                          heroTag: 'hangup_btn',
                          backgroundColor: Colors.redAccent,
                          elevation: 4,
                          mini: true,
                          onPressed: () async {
                            await _callManager.endCall();
                          },
                          child: const Icon(Icons.call_end, color: Colors.white, size: 24),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Central single-dialog guard ensuring that at most one [IncomingCallDialog]
/// can be displayed at a time across both foreground signaling (`HomeScreen`)
/// and notification taps (`main.dart`).
class IncomingCallDialogCoordinator {
  static String? _activeIncomingCallId;
  static BuildContext? _activeDialogContext;
  static bool _isDialogOpen = false;
  static bool _isPendingShow = false;
  static int _dialogToken = 0;

  static String? get activeIncomingCallId => _activeIncomingCallId;
  static bool get isDialogOpen => _isDialogOpen;

  /// Shows an [IncomingCallDialog] if no incoming call dialog is currently open
  /// or pending, and [WebRTCCallManager] is still in [CallState.incoming] for [callId].
  static void showIncomingCallDialog({
    required String callId,
    required String callerName,
    required bool isVideo,
    required String sdp,
  }) {
    final trimmedCallId = callId.trim();

    if (_isDialogOpen) {
      debugPrint(
        "WebRTC: IncomingCallDialog already open (activeCallId=$_activeIncomingCallId), "
        "suppressing duplicate dialog for $trimmedCallId.",
      );
      return;
    }

    if (_isPendingShow) {
      debugPrint(
        "WebRTC: IncomingCallDialog show already pending (activeCallId=$_activeIncomingCallId), "
        "suppressing duplicate request for $trimmedCallId.",
      );
      return;
    }

    if (trimmedCallId.isNotEmpty && _activeIncomingCallId == trimmedCallId) {
      debugPrint(
        "WebRTC: IncomingCallDialog already tracked for $trimmedCallId, suppressing duplicate.",
      );
      return;
    }

    _isPendingShow = true;
    _activeIncomingCallId = trimmedCallId.isNotEmpty ? trimmedCallId : null;

    _attemptShow(
      callId: trimmedCallId,
      callerName: callerName,
      isVideo: isVideo,
      sdp: sdp,
      attempts: 0,
    );
  }

  static void _attemptShow({
    required String callId,
    required String callerName,
    required bool isVideo,
    required String sdp,
    required int attempts,
  }) {
    if (!_isPendingShow || _isDialogOpen) return;
    if (callId.isNotEmpty && _activeIncomingCallId != callId) return;

    final manager = WebRTCCallManager();
    if (manager.callState != CallState.incoming ||
        (callId.isNotEmpty && manager.currentCallId != callId)) {
      debugPrint(
        "WebRTC: Aborting IncomingCallDialog for $callId "
        "(state=${manager.callState}, currentCallId=${manager.currentCallId}).",
      );
      _clearState(expectedCallId: callId);
      return;
    }

    final navCtx = navigatorKey.currentContext;
    if (navCtx == null) {
      if (attempts < 15) {
        debugPrint("WebRTC: navigatorKey.currentContext is null, retry $attempts in 200ms...");
        Future.delayed(
          const Duration(milliseconds: 200),
          () => _attemptShow(
            callId: callId,
            callerName: callerName,
            isVideo: isVideo,
            sdp: sdp,
            attempts: attempts + 1,
          ),
        );
      } else {
        _clearState(expectedCallId: callId);
      }
      return;
    }

    _isPendingShow = false;
    _isDialogOpen = true;
    _activeIncomingCallId = callId.isNotEmpty ? callId : null;
    final int token = ++_dialogToken;
    CallLockScreenService.setLockScreenMode(true);
    debugPrint("WebRTC: Showing IncomingCallDialog for $callerName (callId=$callId)");

    showDialog(
      context: navCtx,
      barrierDismissible: false,
      builder: (dialogCtx) {
        _activeDialogContext = dialogCtx;
        return IncomingCallDialog(
          callId: callId.isNotEmpty ? callId : null,
          callerName: callerName,
          isVideo: isVideo,
          onAccept: () {
            try {
              flutterLocalNotificationsPlugin.cancel(CALL_NOTIFICATION_ID);
            } catch (_) {}
            _clearState(expectedCallId: callId, expectedToken: token);
            if (Navigator.of(dialogCtx).canPop()) {
              Navigator.of(dialogCtx).pop();
            }
            navigatorKey.currentState?.push(
              MaterialPageRoute(
                builder: (context) => CallScreen(
                  isCaller: false,
                  isVideo: isVideo,
                  peerName: callerName,
                  sdpOffer: sdp,
                ),
              ),
            );
          },
          onReject: () {
            try {
              flutterLocalNotificationsPlugin.cancel(CALL_NOTIFICATION_ID);
            } catch (_) {}
            CallLockScreenService.setLockScreenMode(false);
            _clearState(expectedCallId: callId, expectedToken: token);
            if (Navigator.of(dialogCtx).canPop()) {
              Navigator.of(dialogCtx).pop();
            }
            WebRTCCallManager().rejectCall();
          },
        );
      },
    ).whenComplete(() {
      _clearState(expectedCallId: callId, expectedToken: token);
    });
  }

  /// Dismisses the currently open [IncomingCallDialog] (optionally scoped to [callId]).
  static void dismissIncomingCallDialog({String? callId}) {
    final trimmedCallId = callId?.trim() ?? '';
    if (trimmedCallId.isNotEmpty &&
        _activeIncomingCallId != null &&
        _activeIncomingCallId != trimmedCallId) {
      return;
    }

    final ctx = _activeDialogContext;
    _clearState();

    final state = WebRTCCallManager().callState;
    if (state != CallState.connecting && state != CallState.connected) {
      CallLockScreenService.setLockScreenMode(false);
    }

    if (ctx != null && ctx.mounted) {
      try {
        if (Navigator.of(ctx).canPop()) {
          Navigator.of(ctx).pop();
        }
      } catch (_) {}
    }
  }

  static void _clearState({String? expectedCallId, int? expectedToken}) {
    if (expectedToken != null && _dialogToken != expectedToken) {
      return;
    }
    if (expectedCallId != null &&
        expectedCallId.isNotEmpty &&
        _activeIncomingCallId != null &&
        _activeIncomingCallId != expectedCallId) {
      return;
    }
    _isDialogOpen = false;
    _isPendingShow = false;
    _activeIncomingCallId = null;
    _activeDialogContext = null;
  }

  @visibleForTesting
  static void resetForTesting() {
    _isDialogOpen = false;
    _isPendingShow = false;
    _activeIncomingCallId = null;
    _activeDialogContext = null;
    _dialogToken = 0;
  }
}

/// Full-Screen WhatsApp-Style Incoming Call Screen (also shown over Android lock screen)
class IncomingCallDialog extends StatefulWidget {
  final String? callId;
  final String callerName;
  final bool isVideo;
  final VoidCallback onAccept;
  final VoidCallback onReject;

  const IncomingCallDialog({
    super.key,
    this.callId,
    required this.callerName,
    required this.isVideo,
    required this.onAccept,
    required this.onReject,
  });

  @override
  State<IncomingCallDialog> createState() => _IncomingCallDialogState();
}

class _IncomingCallDialogState extends State<IncomingCallDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;
  StreamSubscription<CallState>? _callStateSub;
  bool _isDismissed = false;

  @override
  void initState() {
    super.initState();
    CallLockScreenService.setLockScreenMode(true);
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);

    _callStateSub = WebRTCCallManager().onCallStateChanged.listen((state) {
      if (state != CallState.incoming) {
        _autoDismiss();
      }
    });

    if (widget.callId != null && widget.callId!.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final manager = WebRTCCallManager();
        if (manager.callState != CallState.incoming ||
            manager.currentCallId != widget.callId) {
          _autoDismiss();
        }
      });
    }
  }

  void _autoDismiss() {
    if (_isDismissed || !mounted) return;
    _isDismissed = true;
    final state = WebRTCCallManager().callState;
    if (state != CallState.connecting && state != CallState.connected) {
      CallLockScreenService.setLockScreenMode(false);
    }
    try {
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _callStateSub?.cancel();
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final initial = widget.callerName.trim().isNotEmpty
        ? widget.callerName.trim()[0].toUpperCase()
        : '?';
    return Dialog.fullscreen(
      backgroundColor: const Color(0xFF0B141A),
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFF0B141A),
              Color(0xFF122634),
              Color(0xFF0A1218),
            ],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
            child: Column(
              children: [
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      widget.isVideo ? Icons.videocam_rounded : Icons.lock_rounded,
                      size: 16,
                      color: const Color(0xFF38BDF8),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      widget.isVideo
                          ? tr('Adlos Videoanruf (E2E verschlüsselt)', 'Adlos Video Call (E2E encrypted)')
                          : tr('Adlos Sprachanruf (E2E verschlüsselt)', 'Adlos Voice Call (E2E encrypted)'),
                      style: const TextStyle(
                        fontSize: 13,
                        color: Color(0xFF94A3B8),
                        letterSpacing: 0.2,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 28),
                Text(
                  widget.callerName,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 32,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  widget.isVideo
                      ? tr('Eingehender Videoanruf...', 'Incoming video call...')
                      : tr('Eingehender Sprachanruf...', 'Incoming voice call...'),
                  style: const TextStyle(
                    fontSize: 16,
                    color: Color(0xFF38BDF8),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const Spacer(),
                AnimatedBuilder(
                  animation: _pulseCtrl,
                  builder: (context, child) {
                    final scale = 1.0 + (_pulseCtrl.value * 0.14);
                    final glow = 0.25 + (_pulseCtrl.value * 0.35);
                    return Stack(
                      alignment: Alignment.center,
                      children: [
                        Transform.scale(
                          scale: scale,
                          child: Container(
                            width: 152,
                            height: 152,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xFF00E5FF).withValues(alpha: glow * 0.25),
                              border: Border.all(
                                color: const Color(0xFF00E5FF).withValues(alpha: glow),
                                width: 2,
                              ),
                            ),
                          ),
                        ),
                        child!,
                      ],
                    );
                  },
                  child: Container(
                    width: 124,
                    height: 124,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF162736),
                      border: Border.all(color: const Color(0xFF00E5FF), width: 2.5),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF00E5FF).withValues(alpha: 0.35),
                          blurRadius: 28,
                        ),
                      ],
                    ),
                    child: Center(
                      child: Text(
                        initial,
                        style: const TextStyle(
                          fontSize: 48,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
                const Spacer(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    // Decline Button (WhatsApp-style large circle)
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Material(
                          color: const Color(0xFFEF4444),
                          shape: const CircleBorder(),
                          elevation: 8,
                          shadowColor: const Color(0xFFEF4444).withValues(alpha: 0.5),
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () {
                              if (_isDismissed) return;
                              _isDismissed = true;
                              CallLockScreenService.setLockScreenMode(false);
                              widget.onReject();
                            },
                            child: const SizedBox(
                              width: 76,
                              height: 76,
                              child: Icon(Icons.call_end_rounded, color: Colors.white, size: 34),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          tr('Ablehnen', 'Decline'),
                          style: const TextStyle(color: Colors.white70, fontSize: 14, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                    // Accept Button (WhatsApp-style large circle)
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Material(
                          color: const Color(0xFF10B981),
                          shape: const CircleBorder(),
                          elevation: 8,
                          shadowColor: const Color(0xFF10B981).withValues(alpha: 0.5),
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () {
                              if (_isDismissed) return;
                              _isDismissed = true;
                              widget.onAccept();
                            },
                            child: SizedBox(
                              width: 76,
                              height: 76,
                              child: Icon(
                                widget.isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                                color: Colors.white,
                                size: 34,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          tr('Annehmen', 'Accept'),
                          style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
