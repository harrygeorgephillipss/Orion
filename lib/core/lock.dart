import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:local_auth/local_auth.dart';

import 'prefs.dart';

/// App lock and Vault gate: Face ID / Touch ID on iPhone, fingerprint or face
/// unlock on Android, falling back to the device passcode.
class AppLock extends ChangeNotifier with WidgetsBindingObserver {
  AppLock(this.prefs);

  final Prefs prefs;
  final LocalAuthentication _auth = LocalAuthentication();
  bool _unlocked = false;
  DateTime? _pausedAt;
  DateTime? _vaultAt;

  bool get enabled => prefs.lockEnabled;
  bool get locked => enabled && !_unlocked;
  bool get vaultOpen => _vaultAt != null && DateTime.now().difference(_vaultAt!) < const Duration(minutes: 5);

  /// Keeps the Vault open while it is in use.
  void touchVault() {
    if (vaultOpen) _vaultAt = DateTime.now();
  }

  void attach() => WidgetsBinding.instance.addObserver(this);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _pausedAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final away = _pausedAt == null ? Duration.zero : DateTime.now().difference(_pausedAt!);
      _pausedAt = null;
      if (away > const Duration(seconds: 60)) {
        _vaultAt = null;
        if (enabled) {
          _unlocked = false;
          notifyListeners();
        }
      }
    }
  }

  Future<bool> deviceSupported() async {
    try {
      return await _auth.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  Future<String> methodName() async {
    try {
      final types = await _auth.getAvailableBiometrics();
      if (types.contains(BiometricType.face)) return Platform.isIOS ? 'Face ID' : 'Face unlock';
      if (types.contains(BiometricType.fingerprint)) return Platform.isIOS ? 'Touch ID' : 'Fingerprint';
      if (types.isNotEmpty) return 'Biometrics';
    } catch (_) {}
    return 'Device passcode';
  }

  Future<bool> verify(String reason) async {
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(stickyAuth: true),
      );
    } catch (_) {
      return false;
    }
  }

  Future<bool> unlockApp() async {
    final ok = await verify('Unlock EIDOS');
    if (ok) {
      _unlocked = true;
      notifyListeners();
    }
    return ok;
  }

  /// Vault stays open for five minutes after the last use.
  Future<bool> openVault() async {
    if (vaultOpen) return true;
    final ok = await verify('Open your Vault');
    if (ok) _vaultAt = DateTime.now();
    return ok;
  }

  void lockNow() {
    _vaultAt = null;
    _unlocked = false;
    notifyListeners();
  }

  Future<bool> setEnabled(bool on) async {
    if (on) {
      final ok = await verify('Turn on app lock');
      if (!ok) return false;
      _unlocked = true;
    }
    await prefs.set('lock', on ? '1' : '0');
    notifyListeners();
    return true;
  }
}
