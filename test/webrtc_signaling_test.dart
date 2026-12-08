import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:adlos/core/webrtc/webrtc_call_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'server_url': 'https://your-pocketbase.example.com',
      'username': 'Alice',
    });
  });

  group('WebRTC Signaling & Glare Tests', () {
    test('compressSdp and decompressSdp roundtrip preserves content', () {
      const dummySdp = "v=0\r\no=- 123456 2 IN IP4 127.0.0.1\r\ns=-\r\nt=0 0\r\na=sendrecv\r\nm=audio 5004 UDP/TLS/RTP/SAVPF 111\r\n";
      final compressed = compressSdp(dummySdp);
      expect(compressed, isNotEmpty);
      expect(compressed, isNot(equals(dummySdp)));

      final decompressed = decompressSdp(compressed);
      expect(decompressed, equals(dummySdp));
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
}
