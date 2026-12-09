import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A few things only Android itself can do, answered by MainActivity.kt
/// (channel `app.episto/device`). Every call fails quietly where the channel
/// is missing (tests, other platforms).
class DeviceChannel {
  const DeviceChannel();

  static const _channel = MethodChannel('app.episto/device');

  /// Keeps EPISTO's screen out of the recent-apps preview and out of
  /// screenshots and screen recordings (Android's FLAG_SECURE).
  Future<void> setSecure(bool on) async {
    try {
      await _channel.invokeMethod<void>('setSecure', on);
    } catch (e) {
      debugPrint('EPISTO: could not change screen privacy: $e');
    }
  }

  /// Opens the phone's settings for adding a fingerprint.
  Future<bool> openBiometricSettings() async {
    try {
      return await _channel.invokeMethod<bool>('openBiometricSettings') ?? false;
    } catch (_) {
      return false;
    }
  }
}
