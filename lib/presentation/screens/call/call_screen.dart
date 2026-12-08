import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../../../core/webrtc/webrtc_call_manager.dart';
import '../../../core/notifications/notification_constants.dart';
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

/// Dialog for Incoming Calls
class IncomingCallDialog extends StatelessWidget {
  final String callerName;
  final bool isVideo;
  final VoidCallback onAccept;
  final VoidCallback onReject;

  const IncomingCallDialog({
    super.key,
    required this.callerName,
    required this.isVideo,
    required this.onAccept,
    required this.onReject,
  });

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF12202C),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: const Color(0xFF00B4D8).withValues(alpha: 0.3), width: 1.5),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 28.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF162736),
                border: Border.all(color: const Color(0xFF00E5FF), width: 2),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF00E5FF).withValues(alpha: 0.3),
                    blurRadius: 20,
                  ),
                ],
              ),
              child: Icon(
                isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                size: 40,
                color: const Color(0xFF00E5FF),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              callerName,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              isVideo
                  ? tr('Eingehender Videoanruf...', 'Incoming video call...')
                  : tr('Eingehender Sprachanruf...', 'Incoming voice call...'),
              style: const TextStyle(
                fontSize: 14,
                color: Color(0xFF38BDF8),
              ),
            ),
            const SizedBox(height: 32),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                // Decline Button
                ElevatedButton.icon(
                  onPressed: onReject,
                  icon: const Icon(Icons.call_end, color: Colors.white),
                  label: Text(tr('Ablehnen', 'Decline'), style: const TextStyle(color: Colors.white)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.redAccent,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                ),

                // Accept Button
                ElevatedButton.icon(
                  onPressed: onAccept,
                  icon: Icon(isVideo ? Icons.videocam : Icons.call, color: Colors.white),
                  label: Text(tr('Annehmen', 'Accept'), style: const TextStyle(color: Colors.white)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
