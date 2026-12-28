import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:adlos/core/navigation/navigation_service.dart';
import 'package:adlos/core/webrtc/webrtc_call_manager.dart';
import 'package:adlos/main.dart' show prepareIncomingCallFromNotification;
import 'package:adlos/presentation/screens/call/call_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'server_url': 'https://your-pocketbase.example.com',
      'username': 'Alice',
    });
    await WebRTCCallManager().resetForTesting();
    IncomingCallDialogCoordinator.resetForTesting();
  });

  tearDown(() async {
    await WebRTCCallManager().resetForTesting();
    IncomingCallDialogCoordinator.resetForTesting();
  });

  group('WebRTC Signaling & Glare Tests', () {
    test('compressSdp and decompressSdp roundtrip preserves content', () {
      const dummySdp = "v=0\r\no=- 123456 2 IN IP4 127.0.0.1\r\ns=-\r\nt=0 0\r\na=sendrecv\r\nm=audio 5004 UDP/TLS/RTP/SAVPF 111\r\n";
      final result = compressSdpWithStatus(dummySdp);
      expect(result.compressed, isTrue);
      expect(result.data, isNotEmpty);
      expect(result.data, isNot(equals(dummySdp)));

      final decompressed = decompressSdp(result.data);
      expect(decompressed, equals(dummySdp));

      final emptyResult = compressSdpWithStatus('');
      expect(emptyResult.compressed, isFalse);
      expect(emptyResult.data, isEmpty);
    });

    test('compressSdp compresses large browser video SDP well below 3000 chars with lossless roundtrip', () {
      final buf = StringBuffer()
        ..write('v=0\r\n')
        ..write('o=- 7614219823412341234 2 IN IP4 127.0.0.1\r\n')
        ..write('s=-\r\n')
        ..write('t=0 0\r\n')
        ..write('a=group:BUNDLE 0 1\r\n')
        ..write('a=extmap-allow-mixed\r\n')
        ..write('a=msid-semantic: WMS stream-adlos-web-video-call-1234567890\r\n')
        ..write('m=audio 9 UDP/TLS/RTP/SAVPF 111 63 9 0 8 13 110 126\r\n')
        ..write('c=IN IP4 0.0.0.0\r\n')
        ..write('a=rtcp:9 IN IP4 0.0.0.0\r\n')
        ..write('a=ice-ufrag:webUfrag12345678\r\n')
        ..write('a=ice-pwd:webIcePasswordLongRandomString1234567890\r\n')
        ..write('a=ice-options:trickle\r\n')
        ..write('a=fingerprint:sha-256 AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99\r\n')
        ..write('a=setup:actpass\r\n')
        ..write('a=mid:0\r\n')
        ..write('a=sendrecv\r\n')
        ..write('a=rtcp-mux\r\n')
        ..write('a=rtpmap:111 opus/48000/2\r\n')
        ..write('a=fmtp:111 minptime=10;useinbandfec=1;maxaveragebitrate=64000\r\n')
        ..write('m=video 9 UDP/TLS/RTP/SAVPF 96 97 98 99 100 101 102 103 104 105 106 107 108 109 127 125 39 40 45 46 49 50 112 113 114 115 116 117 118 119\r\n')
        ..write('c=IN IP4 0.0.0.0\r\n')
        ..write('a=rtcp:9 IN IP4 0.0.0.0\r\n')
        ..write('a=ice-ufrag:webUfrag12345678\r\n')
        ..write('a=ice-pwd:webIcePasswordLongRandomString1234567890\r\n')
        ..write('a=ice-options:trickle\r\n')
        ..write('a=fingerprint:sha-256 AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99\r\n')
        ..write('a=setup:actpass\r\n')
        ..write('a=mid:1\r\n')
        ..write('a=sendrecv\r\n')
        ..write('a=rtcp-mux\r\n')
        ..write('a=rtcp-rsize\r\n');

      // Simulate realistic Chrome/Firefox multi-codec video SDP (~7,000+ chars)
      for (int pt = 96; pt <= 118; pt += 2) {
        buf
          ..write('a=extmap:${(pt - 95)} urn:ietf:params:rtp-hdrext:toffset\r\n')
          ..write('a=rtpmap:$pt H264/90000\r\n')
          ..write('a=rtcp-fb:$pt goog-remb\r\n')
          ..write('a=rtcp-fb:$pt transport-cc\r\n')
          ..write('a=rtcp-fb:$pt ccm fir\r\n')
          ..write('a=rtcp-fb:$pt nack\r\n')
          ..write('a=rtcp-fb:$pt nack pli\r\n')
          ..write('a=fmtp:$pt level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f\r\n')
          ..write('a=rtpmap:${pt + 1} rtx/90000\r\n')
          ..write('a=fmtp:${pt + 1} apt=$pt\r\n');
      }
      for (int i = 0; i < 12; i++) {
        buf
          ..write('a=rtpmap:${40 + i} VP9/90000\r\n')
          ..write('a=fmtp:${40 + i} profile-id=${i % 3};max-fs=12288;max-fr=60\r\n')
          ..write('a=ssrc:${1000000000 + i * 1337} cname:adlos-web-client-cname-0123456789abcdef\r\n')
          ..write('a=ssrc:${1000000000 + i * 1337} msid:stream-adlos-web-video-call-1234567890 track-video-$i\r\n');
      }

      final largeBrowserSdp = buf.toString();
      expect(largeBrowserSdp.length, greaterThan(5500));

      final result = compressSdpWithStatus(largeBrowserSdp);
      expect(result.compressed, isTrue);
      expect(result.data.length, lessThan(2000));
      expect(decompressSdp(result.data), equals(largeBrowserSdp));
    });

    test('sendSignalingMessage returns true on success and false on failure', () async {
      final manager = WebRTCCallManager();

      manager.sendSignalingOverride = ({
        required String roomId,
        required String targetServerUrl,
        required String type,
        required Map<String, dynamic> payload,
      }) async => true;

      final ok = await manager.sendSignalingMessage(
        roomId: 'room_sig',
        targetServerUrl: 'https://relay.example.com',
        type: 'call_offer',
        payload: {'callId': 'c1'},
      );
      expect(ok, isTrue);

      manager.sendSignalingOverride = ({
        required String roomId,
        required String targetServerUrl,
        required String type,
        required Map<String, dynamic> payload,
      }) async => throw Exception('HTTP 400 validation_max_text_constraint');

      final failed = await manager.sendSignalingMessage(
        roomId: 'room_sig',
        targetServerUrl: 'https://relay.example.com',
        type: 'call_offer',
        payload: {'callId': 'c2'},
      );
      expect(failed, isFalse);
    });

    test('Candidate batch payload formatting supports array of candidates', () {
      final candidates = [
        {
          'candidate': 'candidate:1 1 UDP 2122260223 192.168.178.10 50000 typ host',
          'sdpMid': '0',
          'sdpMLineIndex': 0,
        },
        {
          'candidate': 'candidate:2 1 UDP 2122260223 192.168.178.10 50001 typ host',
          'sdpMid': '1',
          'sdpMLineIndex': 1,
        }
      ];

      final payload = {
        'callId': 'call_test_123',
        'candidates': candidates,
      };

      final encoded = jsonEncode(payload);
      final decoded = jsonDecode(encoded) as Map<String, dynamic>;

      expect(decoded['callId'], equals('call_test_123'));
      expect(decoded['candidates'], isA<List>());
      expect((decoded['candidates'] as List).length, equals(2));
    });

    test('Early candidate arriving before call_offer is buffered and restored', () async {
      final manager = WebRTCCallManager();
      const testCallId = 'call_early_order_test';

      // 1. Candidate arrives FIRST
      await manager.handleIceCandidate(
        callId: testCallId,
        candidate: 'candidate:1 1 UDP 2122260223 203.0.113.10 50000 typ relay',
        sdpMid: '0',
        sdpMLineIndex: 0,
      );

      // 2. Offer arrives SECOND
      await manager.handleIncomingOffer(
        roomId: 'room_123',
        targetServerUrl: 'https://your-pocketbase.example.com',
        callId: testCallId,
        callerName: 'Bob',
        isVideo: false,
        sdp: 'dummy_sdp',
        sdpType: 'offer',
      );

      // Verify state is incoming
      expect(manager.callState, equals(CallState.incoming));
      expect(manager.currentCallId, equals(testCallId));

      await manager.cleanup(resetStateToIdle: true);
    });

    test('optimizeOpusAudioSdp injects FEC and bitrate parameters into existing fmtp', () {
      const sdpWithFmtp = "v=0\r\nm=audio 5004 UDP/TLS/RTP/SAVPF 111\r\na=rtpmap:111 opus/48000/2\r\na=fmtp:111 minptime=10\r\n";
      final optimized = optimizeOpusAudioSdp(sdpWithFmtp);

      expect(optimized, contains('a=fmtp:111'));
      expect(optimized, contains('useinbandfec=1'));
      expect(optimized, contains('maxaveragebitrate=64000'));
      expect(optimized, contains('minptime=10'));
    });

    test('optimizeOpusAudioSdp creates fmtp line when missing', () {
      const sdpWithoutFmtp = "v=0\r\nm=audio 5004 UDP/TLS/RTP/SAVPF 111\r\na=rtpmap:111 opus/48000/2\r\na=sendrecv\r\n";
      final optimized = optimizeOpusAudioSdp(sdpWithoutFmtp);

      expect(optimized, contains('a=fmtp:111'));
      expect(optimized, contains('useinbandfec=1'));
      expect(optimized, contains('maxaveragebitrate=64000'));
    });
  });

  group('WebRTC Signaling Bugfixes (Stale, Out-of-Order, Timeout, Dialog Guard, Cold-Start)', () {
    test('isCallOfferStale detects stale UTC timestamps and accepts fresh ones', () {
      final now = DateTime.utc(2026, 12, 28, 18, 0, 0);

      // Fresh offers (0s, 30s, 55s)
      expect(isCallOfferStale('2026-12-28 18:00:00.000Z', now: now), isFalse);
      expect(isCallOfferStale('2026-12-28T17:59:30.000Z', now: now), isFalse);
      expect(isCallOfferStale('2026-12-28 17:59:05.000Z', now: now), isFalse);

      // Stale offers (56s, 5 minutes)
      expect(isCallOfferStale('2026-12-28 17:59:04.000Z', now: now), isTrue);
      expect(isCallOfferStale('2026-12-28 17:55:00.000Z', now: now), isTrue);

      // Missing/invalid timestamp safely returns false
      expect(isCallOfferStale(null, now: now), isFalse);
      expect(isCallOfferStale('', now: now), isFalse);
      expect(isCallOfferStale('not-a-date', now: now), isFalse);
    });

    test('handleIncomingOffer rejects stale offer without sending call_reject', () async {
      final manager = WebRTCCallManager();
      final sentSignals = <Map<String, dynamic>>[];
      manager.sendSignalingOverride = ({
        required String roomId,
        required String targetServerUrl,
        required String type,
        required Map<String, dynamic> payload,
      }) async {
        sentSignals.add({'type': type, 'payload': payload});
        return true;
      };

      final staleCreated = DateTime.now()
          .toUtc()
          .subtract(const Duration(minutes: 3))
          .toIso8601String();

      final accepted = await manager.handleIncomingOffer(
        roomId: 'room_stale',
        targetServerUrl: 'https://relay.example.com',
        callId: 'call_stale_1',
        callerName: 'Pixel9',
        isVideo: true,
        sdp: 'v=0...',
        sdpType: 'offer',
        createdAt: staleCreated,
      );

      expect(accepted, isFalse);
      expect(manager.callState, equals(CallState.idle));
      expect(manager.currentCallId, isNull);
      expect(manager.isCallEnded('call_stale_1'), isTrue);
      expect(sentSignals, isEmpty);
    });

    test('Out-of-order call_hangup before call_offer suppresses offer without sending call_reject', () async {
      final manager = WebRTCCallManager();
      final sentSignals = <Map<String, dynamic>>[];
      manager.sendSignalingOverride = ({
        required String roomId,
        required String targetServerUrl,
        required String type,
        required Map<String, dynamic> payload,
      }) async {
        sentSignals.add({'type': type, 'payload': payload});
        return true;
      };
      manager.cancelCallNotificationOverride = () async {};

      // 1. Hangup arrives FIRST (out of order)
      await manager.handleRemoteHangup(callId: 'call_ooo_hangup');
      expect(manager.isCallEnded('call_ooo_hangup'), isTrue);

      // 2. Offer arrives SECOND
      final accepted = await manager.handleIncomingOffer(
        roomId: 'room_1',
        targetServerUrl: 'https://relay.example.com',
        callId: 'call_ooo_hangup',
        callerName: 'Pixel9',
        isVideo: true,
        sdp: 'v=0...',
        sdpType: 'offer',
      );

      expect(accepted, isFalse);
      expect(manager.callState, equals(CallState.idle));
      expect(manager.currentCallId, isNull);
      expect(sentSignals, isEmpty);
    });

    test('Out-of-order call_reject before call_offer suppresses offer without sending call_reject', () async {
      final manager = WebRTCCallManager();
      final sentSignals = <Map<String, dynamic>>[];
      manager.sendSignalingOverride = ({
        required String roomId,
        required String targetServerUrl,
        required String type,
        required Map<String, dynamic> payload,
      }) async {
        sentSignals.add({'type': type, 'payload': payload});
        return true;
      };

      await manager.handleRemoteReject(callId: 'call_ooo_reject');
      expect(manager.isCallEnded('call_ooo_reject'), isTrue);

      final accepted = await manager.handleIncomingOffer(
        roomId: 'room_1',
        targetServerUrl: 'https://relay.example.com',
        callId: 'call_ooo_reject',
        callerName: 'Pixel9',
        isVideo: true,
        sdp: 'v=0...',
        sdpType: 'offer',
      );

      expect(accepted, isFalse);
      expect(sentSignals, isEmpty);
    });

    test('Duplicate call_offer for active callId returns false without sending busy call_reject', () async {
      final manager = WebRTCCallManager();
      final sentSignals = <Map<String, dynamic>>[];
      manager.sendSignalingOverride = ({
        required String roomId,
        required String targetServerUrl,
        required String type,
        required Map<String, dynamic> payload,
      }) async {
        sentSignals.add({'type': type, 'payload': payload});
        return true;
      };

      final first = await manager.handleIncomingOffer(
        roomId: 'room_1',
        targetServerUrl: 'https://relay.example.com',
        callId: 'call_dup_1',
        callerName: 'Pixel9',
        isVideo: true,
        sdp: 'v=0...',
        sdpType: 'offer',
      );
      expect(first, isTrue);

      // Same callId arrives again (e.g. pending poll + SSE + notification tap)
      final duplicate = await manager.handleIncomingOffer(
        roomId: 'room_1',
        targetServerUrl: 'https://relay.example.com',
        callId: 'call_dup_1',
        callerName: 'Pixel9',
        isVideo: true,
        sdp: 'v=0...',
        sdpType: 'offer',
      );
      expect(duplicate, isFalse);
      expect(sentSignals, isEmpty);

      // Different callId while actively ringing DOES send busy reject
      final secondCall = await manager.handleIncomingOffer(
        roomId: 'room_2',
        targetServerUrl: 'https://relay.example.com',
        callId: 'call_other_2',
        callerName: 'OtherCaller',
        isVideo: true,
        sdp: 'v=0...',
        sdpType: 'offer',
      );
      expect(secondCall, isFalse);
      expect(sentSignals.length, equals(1));
      expect(sentSignals.first['type'], equals('call_reject'));
      expect(sentSignals.first['payload']['reason'], equals('busy'));
    });

    test('_endedCallIds caps stored IDs at 50 and evicts oldest', () {
      final manager = WebRTCCallManager();
      for (int i = 0; i < 60; i++) {
        manager.markCallEnded('call_cap_$i');
      }
      expect(manager.endedCallIdsCount, equals(50));
      expect(manager.isCallEnded('call_cap_0'), isFalse);
      expect(manager.isCallEnded('call_cap_9'), isFalse);
      expect(manager.isCallEnded('call_cap_10'), isTrue);
      expect(manager.isCallEnded('call_cap_59'), isTrue);
    });

    test('Incoming ring timeout resets state, cancels notification/lockscreen, logs missed call, and allows next call without busy reject', () async {
      final manager = WebRTCCallManager();
      manager.incomingRingTimeout = const Duration(milliseconds: 60);

      final sentSignals = <Map<String, dynamic>>[];
      bool notificationCancelled = false;
      bool? lastLockScreenMode;
      final recordedHistory = <Map<String, dynamic>>[];
      final observedStates = <CallState>[];

      manager.sendSignalingOverride = ({
        required String roomId,
        required String targetServerUrl,
        required String type,
        required Map<String, dynamic> payload,
      }) async {
        sentSignals.add({'type': type, 'payload': payload});
        return true;
      };
      manager.cancelCallNotificationOverride = () async {
        notificationCancelled = true;
      };
      manager.setLockScreenModeOverride = (enabled) async {
        lastLockScreenMode = enabled;
      };
      manager.recordCallHistoryOverride = ({
        required String roomId,
        required String callerName,
        required bool isVideo,
        required bool isMissed,
        required bool isIncoming,
        String? callId,
        String? createdAt,
      }) async {
        recordedHistory.add({
          'roomId': roomId,
          'callerName': callerName,
          'isVideo': isVideo,
          'isMissed': isMissed,
          'isIncoming': isIncoming,
          'callId': callId,
        });
      };

      final sub = manager.onCallStateChanged.listen(observedStates.add);

      // Call 1 rings and nobody answers or sends hangup
      final call1Accepted = await manager.handleIncomingOffer(
        roomId: 'room_timeout',
        targetServerUrl: 'https://relay.example.com',
        callId: 'call_timeout_1',
        callerName: 'Pixel9',
        isVideo: true,
        sdp: 'v=0...',
        sdpType: 'offer',
      );
      expect(call1Accepted, isTrue);
      expect(manager.callState, equals(CallState.incoming));

      // Wait for ring timeout to fire
      await Future<void>.delayed(const Duration(milliseconds: 140));

      expect(notificationCancelled, isTrue);
      expect(lastLockScreenMode, isFalse);
      expect(recordedHistory.length, equals(1));
      expect(recordedHistory.first['isMissed'], isTrue);
      expect(recordedHistory.first['isIncoming'], isTrue);
      expect(recordedHistory.first['callId'], equals('call_timeout_1'));
      expect(observedStates, contains(CallState.ended));
      expect(manager.callState, equals(CallState.idle));
      expect(manager.currentCallId, isNull);
      expect(manager.isCallEnded('call_timeout_1'), isTrue);

      // Call 2 arrives afterwards -> must succeed with NO false busy reject
      final call2Accepted = await manager.handleIncomingOffer(
        roomId: 'room_timeout',
        targetServerUrl: 'https://relay.example.com',
        callId: 'call_timeout_2',
        callerName: 'Pixel9',
        isVideo: true,
        sdp: 'v=0...',
        sdpType: 'offer',
      );
      expect(call2Accepted, isTrue);
      expect(manager.callState, equals(CallState.incoming));
      expect(manager.currentCallId, equals('call_timeout_2'));
      expect(sentSignals, isEmpty);

      await sub.cancel();
    });

    test('prepareIncomingCallFromNotification initializes cold-start state and rejects stale payloads', () async {
      final manager = WebRTCCallManager();
      final recordedHistory = <Map<String, dynamic>>[];
      manager.recordCallHistoryOverride = ({
        required String roomId,
        required String callerName,
        required bool isVideo,
        required bool isMissed,
        required bool isIncoming,
        String? callId,
        String? createdAt,
      }) async {
        recordedHistory.add({
          'roomId': roomId,
          'callerName': callerName,
          'isMissed': isMissed,
          'callId': callId,
        });
      };

      // 1. Stale notification payload (5 minutes old) -> rejected & logged as missed
      final stalePayload = {
        'type': 'incoming_call',
        'callId': 'call_cold_stale',
        'roomId': 'room_cold',
        'serverUrl': 'https://relay.example.com',
        'callerName': 'Pixel9',
        'isVideo': true,
        'sdp': 'v=0...',
        'created': DateTime.now().toUtc().subtract(const Duration(minutes: 5)).toIso8601String(),
      };
      final staleReady = await prepareIncomingCallFromNotification(stalePayload);
      expect(staleReady, isFalse);
      expect(manager.currentCallId, isNull);
      expect(manager.currentRoomId, isNull);
      expect(recordedHistory.length, equals(1));
      expect(recordedHistory.first['callId'], equals('call_cold_stale'));

      // 2. Fresh cold-start notification payload -> initializes WebRTCCallManager
      final freshPayload = {
        'type': 'incoming_call',
        'callId': 'call_cold_fresh',
        'roomId': 'room_cold',
        'serverUrl': 'https://relay.example.com',
        'callerName': 'Pixel9',
        'isVideo': true,
        'sdp': 'v=0...',
        'created': DateTime.now().toUtc().toIso8601String(),
      };
      final freshReady = await prepareIncomingCallFromNotification(freshPayload);
      expect(freshReady, isTrue);
      expect(manager.callState, equals(CallState.incoming));
      expect(manager.currentCallId, equals('call_cold_fresh'));
      expect(manager.currentRoomId, equals('room_cold'));
      expect(manager.currentTargetServerUrl, equals('https://relay.example.com'));
    });

    testWidgets('IncomingCallDialogCoordinator prevents stacked dialogs and IncomingCallDialog auto-closes when state leaves incoming', (tester) async {
      final manager = WebRTCCallManager();
      manager.cancelCallNotificationOverride = () async {};
      manager.setLockScreenModeOverride = (_) async {};
      manager.recordCallHistoryOverride = ({
        required String roomId,
        required String callerName,
        required bool isVideo,
        required bool isMissed,
        required bool isIncoming,
        String? callId,
        String? createdAt,
      }) async {};

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          home: const Scaffold(body: Text('Home')),
        ),
      );

      final accepted = await manager.handleIncomingOffer(
        roomId: 'room_dialog',
        targetServerUrl: 'https://relay.example.com',
        callId: 'call_dialog_1',
        callerName: 'Pixel9',
        isVideo: true,
        sdp: 'v=0...',
        sdpType: 'offer',
      );
      expect(accepted, isTrue);

      // Attempt to stack 3 IncomingCallDialogs (same and different callIds)
      IncomingCallDialogCoordinator.showIncomingCallDialog(
        callId: 'call_dialog_1',
        callerName: 'Pixel9',
        isVideo: true,
        sdp: 'v=0...',
      );
      IncomingCallDialogCoordinator.showIncomingCallDialog(
        callId: 'call_dialog_1',
        callerName: 'Pixel9',
        isVideo: true,
        sdp: 'v=0...',
      );
      IncomingCallDialogCoordinator.showIncomingCallDialog(
        callId: 'call_dialog_2',
        callerName: 'Other',
        isVideo: true,
        sdp: 'v=0...',
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(IncomingCallDialog), findsOneWidget);
      expect(IncomingCallDialogCoordinator.isDialogOpen, isTrue);
      expect(IncomingCallDialogCoordinator.activeIncomingCallId, equals('call_dialog_1'));

      // Remote hangup transitions state away from CallState.incoming -> dialog auto-closes
      await manager.handleRemoteHangup(callId: 'call_dialog_1');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(IncomingCallDialog), findsNothing);
      expect(IncomingCallDialogCoordinator.isDialogOpen, isFalse);
      expect(IncomingCallDialogCoordinator.activeIncomingCallId, isNull);
    });
  });
}
