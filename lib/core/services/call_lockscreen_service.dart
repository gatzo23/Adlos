import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Controls Android lock-screen wake/display for incoming & active calls
/// (WhatsApp-style full-screen incoming call over lock screen).
class CallLockScreenService {
  static const MethodChannel _channel = MethodChannel('com.kaitech.adlos/interlocking');

  /// Enables or disables showing MainActivity over the lock screen and keeping the display awake.
  static Future<void> setLockScreenMode(bool enabled) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('setCallLockScreenMode', {'enabled': enabled});
    } catch (e) {
      debugPrint('CallLockScreenService.setLockScreenMode($enabled) error: $e');
    }
  }

  /// On Android 14+ (API 34+), checks whether the user/system granted USE_FULL_SCREEN_INTENT.
  /// Always returns true on older Android versions or non-Android platforms.
  static Future<bool> canUseFullScreenIntent() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      final res = await _channel.invokeMethod<bool>('canUseFullScreenIntent');
      return res ?? true;
    } catch (e) {
      debugPrint('CallLockScreenService.canUseFullScreenIntent error: $e');
      return true;
    }
  }

  /// Opens Android's "Full-screen notifications" permission screen for Adlos (Android 14+).
  static Future<void> openFullScreenIntentSettings() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('openFullScreenIntentSettings');
    } catch (e) {
      debugPrint('CallLockScreenService.openFullScreenIntentSettings error: $e');
    }
  }
}
