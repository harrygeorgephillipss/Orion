import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../device_channel.dart';
import '../session_store.dart';
import 'biometrics.dart';
import 'pin_hash.dart';

/// Derives a PIN's hash; in a background isolate on the phone.
typedef PinDeriver = Future<Uint8List> Function(String pin, Uint8List salt, int iterations);

Future<Uint8List> _deriveInBackground(String pin, Uint8List salt, int iterations) =>
    Isolate.run(() => PinHash.derive(pin, salt, iterations));

enum PinResult { correct, wrong, waiting }

AppLock? _running;

/// Opens another app or a system screen (the camera, a picker, the share
/// sheet, a passkey prompt) without the app lock closing in when EPISTO
/// comes back from it.
Future<T> awayFromEpisto<T>(Future<T> Function() task) {
  final lock = _running;
  return lock == null ? task() : lock.hold(task);
}

/// Before opening a screen EPISTO doesn't wait for (Android's settings).
void leavingEpisto() => _running?.expectToLeave();

/// What the app lock keeps, as one JSON value in Android's secure storage
/// (Keystore-backed): the PIN's salted hash, never the PIN.
class LockSettings {
  const LockSettings({
    required this.pin,
    this.fingerprint = false,
    this.afterSeconds = 0,
    this.hideInRecents = false,
    this.failures = 0,
    this.waitUntil,
  });

  final PinHash pin;
  final bool fingerprint;

  /// How long EPISTO may be in the background before it locks (0: at once).
  final int afterSeconds;
  final bool hideInRecents;

  /// Wrong PINs in a row, and until when the next try has to wait.
  final int failures;
  final DateTime? waitUntil;

  LockSettings copyWith({PinHash? pin, bool? fingerprint, int? afterSeconds, bool? hideInRecents, int? failures, DateTime? waitUntil, bool clearWait = false}) =>
      LockSettings(
        pin: pin ?? this.pin,
        fingerprint: fingerprint ?? this.fingerprint,
        afterSeconds: afterSeconds ?? this.afterSeconds,
        hideInRecents: hideInRecents ?? this.hideInRecents,
        failures: failures ?? this.failures,
        waitUntil: clearWait ? null : (waitUntil ?? this.waitUntil),
      );

  String encode() => jsonEncode({
        'v': 1,
        'pin': pin.toJson(),
        'fp': fingerprint,
        'after': afterSeconds,
        'hide': hideInRecents,
        'fails': failures,
        if (waitUntil != null) 'wait': waitUntil!.millisecondsSinceEpoch,
      });

  static LockSettings? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return null;
      final pin = PinHash.fromJson(j['pin']);
      if (pin == null) return null;
      final after = j['after'];
      final fails = j['fails'];
      final wait = j['wait'];
      return LockSettings(
        pin: pin,
        fingerprint: j['fp'] == true,
        afterSeconds: after is int && after >= 0 ? after : 0,
        hideInRecents: j['hide'] == true,
        failures: fails is int && fails >= 0 ? fails : 0,
        waitUntil: wait is int ? DateTime.fromMillisecondsSinceEpoch(wait) : null,
      );
    } catch (_) {
      return null;
    }
  }
}

/// EPISTO's own lock: a PIN chosen in EPISTO (not the phone's screen lock),
/// and optionally the phone's fingerprint sensor. It keeps people who pick
/// up an unlocked phone out of EPISTO; it does not encrypt anything.
class AppLock extends ChangeNotifier {
  AppLock({
    required SessionStore store,
    Biometrics? biometrics,
    DeviceChannel device = const DeviceChannel(),
    PinDeriver? derive,
    DateTime Function()? clock,
    this.iterations = defaultIterations,
  })  : _store = store,
        biometrics = biometrics ?? DeviceBiometrics(),
        _device = device,
        _derive = derive ?? _deriveInBackground,
        _clock = clock ?? DateTime.now;

  /// PBKDF2 rounds for a new PIN (kept with each PIN, so it can change later).
  static const defaultIterations = 30000;

  /// Wrong PINs before the first wait.
  static const freeTries = 5;

  /// Each wrong PIN after the free tries waits longer than the last.
  static const waits = [Duration(seconds: 30), Duration(minutes: 1), Duration(minutes: 5), Duration(minutes: 15), Duration(hours: 1)];

  /// The camera, a picker or the share sheet may keep EPISTO in the
  /// background this long without it locking.
  static const maxHold = Duration(minutes: 10);

  /// Lock-after choices, in seconds.
  static const afterChoices = [0, 60, 300, 1800];

  final SessionStore _store;
  final Biometrics biometrics;
  final DeviceChannel _device;
  final PinDeriver _derive;
  final DateTime Function() _clock;
  final int iterations;

  LockSettings? _settings;
  bool _loaded = false;
  bool _locked = false;
  DateTime? _leftAt;
  DateTime? _heldLeftAt;
  int _holds = 0;
  DateTime? _holdStarted;
  DateTime? _leavingAt;

  bool get loaded => _loaded;
  bool get enabled => _settings != null;
  bool get locked => _locked;
  bool get fingerprint => _settings?.fingerprint ?? false;
  int get afterSeconds => _settings?.afterSeconds ?? 0;
  bool get hideInRecents => _settings?.hideInRecents ?? false;
  int get pinLength => _settings?.pin.length ?? 0;
  int get failures => _settings?.failures ?? 0;

  /// Wrong PINs left before a wait.
  int get triesBeforeWait => math.max(0, freeTries - failures);

  /// Until when PINs can't be tried, after too many wrong ones.
  DateTime? get waitUntil {
    final w = _settings?.waitUntil;
    return w != null && w.isAfter(_clock()) ? w : null;
  }

  /// Reads the settings; when the lock is on, EPISTO starts locked.
  Future<void> load() async {
    _running = this;
    _settings = LockSettings.decode(await _store.lockSettings());
    _locked = _settings != null;
    _loaded = true;
    if (hideInRecents) await _device.setSecure(true);
    notifyListeners();
  }

  Future<void> _write(LockSettings? next) async {
    await _store.setLockSettings(next?.encode());
    _settings = next;
    notifyListeners();
  }

  /// Turns the lock on with [pin], or changes the PIN when it is on.
  Future<void> setPin(String pin) async {
    if (!isValidPin(pin)) throw ArgumentError('A PIN is 4 to 8 digits.');
    final salt = PinHash.newSalt();
    final hash = await _derive(pin, salt, iterations);
    final next = PinHash(salt: salt, iterations: iterations, hash: hash, length: pin.length);
    final current = _settings;
    await _write(current == null ? LockSettings(pin: next) : current.copyWith(pin: next, failures: 0, clearWait: true));
  }

  /// Checks [pin]. Wrong PINs count towards a wait wherever they are
  /// entered, on the lock screen or in Settings.
  Future<PinResult> checkPin(String pin) async {
    final s = _settings;
    if (s == null) return PinResult.correct;
    if (waitUntil != null) return PinResult.waiting;
    final derived = await _derive(pin, s.pin.salt, s.pin.iterations);
    final now = _clock();
    if (s.pin.matches(derived)) {
      if (s.failures != 0 || s.waitUntil != null) await _write(s.copyWith(failures: 0, clearWait: true));
      return PinResult.correct;
    }
    final failures = s.failures + 1;
    DateTime? until;
    if (failures >= freeTries) {
      until = now.add(waits[math.min(failures - freeTries, waits.length - 1)]);
    }
    await _write(s.copyWith(failures: failures, waitUntil: until));
    return until == null ? PinResult.wrong : PinResult.waiting;
  }

  /// Unlocks EPISTO when [pin] is right.
  Future<PinResult> unlockWithPin(String pin) async {
    final r = await checkPin(pin);
    if (r == PinResult.correct) _unlock();
    return r;
  }

  /// The phone's fingerprint prompt; EPISTO unlocks when it passes.
  Future<BiometricOutcome> unlockWithFingerprint() async {
    if (!fingerprint) return BiometricOutcome.unavailable;
    final r = await confirmFingerprint('Use your fingerprint to open EPISTO');
    if (r == BiometricOutcome.success) {
      final s = _settings;
      if (s != null && (s.failures != 0 || s.waitUntil != null)) await _write(s.copyWith(failures: 0, clearWait: true));
      _unlock();
    }
    return r;
  }

  /// A fingerprint check that does not unlock anything by itself (to
  /// confirm a change in Settings).
  Future<BiometricOutcome> confirmFingerprint(String reason) => hold(() => biometrics.authenticate(reason: reason));

  void _unlock() {
    _locked = false;
    _leftAt = null;
    _heldLeftAt = null;
    notifyListeners();
  }

  /// Locks straight away (when the lock is on).
  void lockNow() {
    if (!enabled || _locked) return;
    _locked = true;
    notifyListeners();
  }

  Future<void> setFingerprint(bool on) async {
    final s = _settings;
    if (s != null) await _write(s.copyWith(fingerprint: on));
  }

  Future<void> setAfterSeconds(int seconds) async {
    final s = _settings;
    if (s != null) await _write(s.copyWith(afterSeconds: math.max(0, seconds)));
  }

  Future<void> setHideInRecents(bool on) async {
    final s = _settings;
    if (s == null) return;
    await _write(s.copyWith(hideInRecents: on));
    await _device.setSecure(on);
  }

  /// Turns the lock off; the caller has checked the PIN.
  Future<void> turnOff() async {
    final hide = hideInRecents;
    await _write(null);
    _locked = false;
    notifyListeners();
    if (hide) await _device.setSecure(false);
  }

  /// Forgets the lock completely (EPISTO was erased on this phone).
  Future<void> forget() => turnOff();

  // ── When EPISTO locks ─────────────────────────────────────────────────

  /// EPISTO went to the background.
  void appLeft() {
    final now = _clock();
    final leaving = _leavingAt;
    _leavingAt = null;
    if (!enabled || _locked) return;
    final holding = (_holds > 0 && _holdStarted != null && now.difference(_holdStarted!) < maxHold) ||
        (leaving != null && now.difference(leaving) < const Duration(seconds: 10));
    if (holding) {
      _heldLeftAt ??= now;
    } else {
      _leftAt ??= now;
    }
  }

  /// EPISTO is back on screen: it locks when it was away long enough.
  void appReturned() {
    final now = _clock();
    final left = _leftAt;
    final held = _heldLeftAt;
    _leftAt = null;
    _heldLeftAt = null;
    if (!enabled || _locked) return;
    final away = left != null && now.difference(left) >= Duration(seconds: afterSeconds);
    final heldTooLong = held != null && now.difference(held) >= maxHold;
    if (away || heldTooLong) {
      _locked = true;
      notifyListeners();
    }
  }

  /// EPISTO is about to open a screen of Android's own (its settings)
  /// without waiting for it: leaving for it doesn't lock EPISTO.
  void expectToLeave() => _leavingAt = _clock();

  /// Runs [task], which opens another app or a system screen (the camera,
  /// a picker, the share sheet, the fingerprint prompt), without locking
  /// EPISTO when it comes back.
  Future<T> hold<T>(Future<T> Function() task) async {
    if (_holds == 0) _holdStarted = _clock();
    _holds++;
    try {
      return await task();
    } finally {
      _holds--;
      if (_holds == 0) _holdStarted = null;
    }
  }
}
