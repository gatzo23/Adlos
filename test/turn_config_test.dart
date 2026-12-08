import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:adlos/core/config/turn_config.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TurnConfig & Settings persistence tests', () {
    test('DefaultTurnConfig hasDefaultTurn matches dart-define values', () {
      final expectedHasDefault =
          DefaultTurnConfig.defaultTurnHost.isNotEmpty &&
          DefaultTurnConfig.defaultTurnUser.isNotEmpty &&
          DefaultTurnConfig.defaultTurnSecret.isNotEmpty;
      expect(DefaultTurnConfig.hasDefaultTurn, equals(expectedHasDefault));
    });

    test('Custom TURN preferences can be saved and removed cleanly', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      expect(prefs.getString('webrtc_turn_url'), isNull);
      expect(prefs.getString('webrtc_turn_user'), isNull);
      expect(prefs.getString('webrtc_turn_pass'), isNull);

      // Save custom values
      await prefs.setString('webrtc_turn_url', 'turn:turn.custom.org:3478');
      await prefs.setString('webrtc_turn_user', 'custom_user');
      await prefs.setString('webrtc_turn_pass', 'custom_secret');

      expect(prefs.getString('webrtc_turn_url'), equals('turn:turn.custom.org:3478'));
      expect(prefs.getString('webrtc_turn_user'), equals('custom_user'));
      expect(prefs.getString('webrtc_turn_pass'), equals('custom_secret'));

      // If user empties fields in UI, keys are removed
      await prefs.remove('webrtc_turn_url');
      await prefs.remove('webrtc_turn_user');
      await prefs.remove('webrtc_turn_pass');

      expect(prefs.getString('webrtc_turn_url'), isNull);
      expect(prefs.getString('webrtc_turn_user'), isNull);
      expect(prefs.getString('webrtc_turn_pass'), isNull);
    });
  });
}
