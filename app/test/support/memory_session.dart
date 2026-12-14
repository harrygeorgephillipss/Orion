import 'package:episto/core/session_store.dart';

/// In-memory session storage so tests never touch the platform keystore.
class MemorySession extends SessionStore {
  final Map<String, String> values = {};

  @override
  Future<String?> token() async => values['token'];
  @override
  Future<String?> deviceId() async => values['device'];
  @override
  Future<String?> server() async => values['server'];
  @override
  Future<String?> theme() async => values['theme'];
  @override
  Future<bool> local() async => values['local'] == '1';
  @override
  Future<bool> previews() async => values['previews'] == '1';
  @override
  Future<String?> pendingCapture() async => values['capture'];
  @override
  Future<String?> lockSettings() async => values['lock'];
  @override
  Future<void> setLockSettings(String? value) async {
    if (value == null) {
      values.remove('lock');
    } else {
      values['lock'] = value;
    }
  }
  @override
  Future<void> saveSession({required String token, required String deviceId}) async {
    values['token'] = token;
    values['device'] = deviceId;
  }

  @override
  Future<void> clearSession() async {
    values.remove('token');
  }

  @override
  Future<String?> deviceKey() async => values['deviceKey'];

  @override
  Future<void> setDeviceKey(String? key) async {
    if (key == null) {
      values.remove('deviceKey');
    } else {
      values['deviceKey'] = key;
    }
  }

  @override
  Future<void> forgetDevice() async {
    values
      ..remove('token')
      ..remove('deviceKey')
      ..remove('device')
      ..remove('notified');
  }

  @override
  Future<String?> notifiedSeq() async => values['notified'];

  @override
  Future<void> setNotifiedSeq(String value) async {
    values['notified'] = value;
  }

  @override
  Future<void> setServer(String url) async {
    values['server'] = url;
  }

  @override
  Future<void> setTheme(String mode) async {
    values['theme'] = mode;
  }

  @override
  Future<void> setLocal(bool on) async {
    if (on) {
      values['local'] = '1';
    } else {
      values.remove('local');
    }
  }

  @override
  Future<void> setPreviews(bool on) async {
    if (on) {
      values['previews'] = '1';
    } else {
      values.remove('previews');
    }
  }

  @override
  Future<void> setPendingCapture(String? value) async {
    if (value == null) {
      values.remove('capture');
    } else {
      values['capture'] = value;
    }
  }

  @override
  Future<String?> wallpaper() async => values['wallpaper'];

  @override
  Future<void> setWallpaper(String? value) async {
    if (value == null) {
      values.remove('wallpaper');
    } else {
      values['wallpaper'] = value;
    }
  }
}
