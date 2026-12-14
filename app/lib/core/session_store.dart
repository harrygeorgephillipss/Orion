import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Keeps the session token, device id and server address in the platform
/// keystore (Android Keystore-backed storage), never in plain preferences.
class SessionStore {
  SessionStore([FlutterSecureStorage? storage]) : _s = storage ?? const FlutterSecureStorage();
  final FlutterSecureStorage _s;

  static const _token = 'episto.token';
  static const _device = 'episto.deviceId';
  static const _deviceKey = 'episto.deviceKey';
  static const _server = 'episto.server';
  static const _theme = 'episto.theme';
  static const _local = 'episto.local';
  static const _previews = 'episto.previews';
  static const _capture = 'episto.pendingCapture';
  static const _lock = 'episto.lock';
  static const _notified = 'episto.notifiedSeq';
  static const _wallpaper = 'episto.wallpaper';

  Future<String?> token() => _read(_token);
  Future<String?> deviceId() => _read(_device);

  /// This phone's device key (32 random bytes): renews the session without a
  /// passkey prompt. The server keeps only its SHA-256.
  Future<String?> deviceKey() => _read(_deviceKey);
  Future<void> setDeviceKey(String? key) => key == null ? _s.delete(key: _deviceKey) : _s.write(key: _deviceKey, value: key);
  Future<String?> server() => _read(_server);
  Future<String?> theme() => _read(_theme);
  /// EPISTO runs on this phone only (no server account).
  Future<bool> local() async => (await _read(_local)) == '1';

  /// Notifications show who wrote and what they said (off by default).
  Future<bool> previews() async => (await _read(_previews)) == '1';

  /// What the camera was opened for, in case Android closes EPISTO meanwhile.
  Future<String?> pendingCapture() => _read(_capture);

  /// The app lock's settings (the PIN only as a salted hash).
  Future<String?> lockSettings() => _read(_lock);

  /// For the background check: the last message per chat already notified.
  Future<String?> notifiedSeq() => _read(_notified);
  Future<void> setNotifiedSeq(String value) => _s.write(key: _notified, value: value);

  Future<void> saveSession({required String token, required String deviceId}) async {
    await _s.write(key: _token, value: token);
    await _s.write(key: _device, value: deviceId);
  }

  Future<void> clearSession() async {
    await _s.delete(key: _token);
  }

  /// Signing out: this phone keeps nothing that could sign it back in.
  Future<void> forgetDevice() async {
    await _s.delete(key: _token);
    await _s.delete(key: _deviceKey);
    await _s.delete(key: _device);
    await _s.delete(key: _notified);
  }

  Future<void> setServer(String url) => _s.write(key: _server, value: url);
  Future<void> setTheme(String mode) => _s.write(key: _theme, value: mode);
  Future<void> setLocal(bool on) => on ? _s.write(key: _local, value: '1') : _s.delete(key: _local);
  Future<void> setPreviews(bool on) => on ? _s.write(key: _previews, value: '1') : _s.delete(key: _previews);
  Future<void> setPendingCapture(String? value) async {
    try {
      if (value == null) {
        await _s.delete(key: _capture);
      } else {
        await _s.write(key: _capture, value: value);
      }
    } catch (_) {
      // Only a convenience: losing it loses nothing else.
    }
  }

  /// The chat wallpaper's settings (which one, dim, soft focus, the photo's path).
  Future<String?> wallpaper() => _read(_wallpaper);
  Future<void> setWallpaper(String? value) => value == null ? _s.delete(key: _wallpaper) : _s.write(key: _wallpaper, value: value);

  Future<void> setLockSettings(String? value) => value == null ? _s.delete(key: _lock) : _s.write(key: _lock, value: value);

  Future<String?> _read(String key) async {
    try {
      return await _s.read(key: key);
    } catch (_) {
      // Keystore can fail after a device restore; treat as signed out.
      return null;
    }
  }
}
