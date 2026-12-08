import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Keeps the session token, device id and server address in the platform
/// keystore (Android Keystore-backed storage), never in plain preferences.
class SessionStore {
  SessionStore([FlutterSecureStorage? storage]) : _s = storage ?? const FlutterSecureStorage();
  final FlutterSecureStorage _s;

  static const _token = 'episto.token';
  static const _device = 'episto.deviceId';
  static const _server = 'episto.server';
  static const _theme = 'episto.theme';
  static const _demo = 'episto.demo';

  Future<String?> token() => _read(_token);
  Future<String?> deviceId() => _read(_device);
  Future<String?> server() => _read(_server);
  Future<String?> theme() => _read(_theme);
  Future<bool> demo() async => (await _read(_demo)) == '1';

  Future<void> saveSession({required String token, required String deviceId}) async {
    await _s.write(key: _token, value: token);
    await _s.write(key: _device, value: deviceId);
  }

  Future<void> clearSession() async {
    await _s.delete(key: _token);
  }

  Future<void> setServer(String url) => _s.write(key: _server, value: url);
  Future<void> setTheme(String mode) => _s.write(key: _theme, value: mode);
  Future<void> setDemo(bool on) => on ? _s.write(key: _demo, value: '1') : _s.delete(key: _demo);

  Future<String?> _read(String key) async {
    try {
      return await _s.read(key: key);
    } catch (_) {
      // Keystore can fail after a device restore; treat as signed out.
      return null;
    }
  }
}
