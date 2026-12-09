import 'package:episto/core/lock/app_lock.dart';
import 'package:episto/core/lock/biometrics.dart';
import 'package:episto/core/lock/pin_hash.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/memory_session.dart';

class FakeBiometrics implements Biometrics {
  BiometricAvailability available = BiometricAvailability.ready;
  BiometricOutcome next = BiometricOutcome.success;
  int prompts = 0;

  @override
  Future<BiometricAvailability> availability() async => available;

  @override
  Future<BiometricOutcome> authenticate({required String reason}) async {
    prompts++;
    return next;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MemorySession session;
  late FakeBiometrics bio;
  late DateTime now;

  AppLock newLock() => AppLock(
        store: session,
        biometrics: bio,
        // The real PBKDF2, with few rounds so tests stay quick.
        derive: (pin, salt, rounds) async => PinHash.derive(pin, salt, rounds),
        clock: () => now,
        iterations: 20,
      );

  setUp(() {
    session = MemorySession();
    bio = FakeBiometrics();
    now = DateTime(2026, 12, 9, 10);
  });

  test('off until a PIN is set; then EPISTO starts locked', () async {
    final lock = newLock();
    await lock.load();
    expect(lock.enabled, isFalse);
    expect(lock.locked, isFalse);

    await lock.setPin('2580');
    expect(lock.enabled, isTrue);
    expect(lock.pinLength, 4);
    // Only a salted hash is stored.
    expect(session.values['lock'], isNot(contains('"2580"')));
    expect(session.values['lock'], contains('pbkdf2-sha256'));

    final next = newLock();
    await next.load();
    expect(next.locked, isTrue);
    expect(await next.unlockWithPin('1111'), PinResult.wrong);
    expect(next.locked, isTrue);
    expect(await next.unlockWithPin('2580'), PinResult.correct);
    expect(next.locked, isFalse);
  });

  test('wrong PINs: five free tries, then waits that grow', () async {
    final lock = newLock();
    await lock.load();
    await lock.setPin('135790');
    lock.lockNow();
    for (var i = 0; i < 4; i++) {
      expect(await lock.unlockWithPin('000000'), PinResult.wrong);
    }
    expect(lock.triesBeforeWait, 1);
    expect(await lock.unlockWithPin('000000'), PinResult.waiting);
    expect(lock.waitUntil, now.add(const Duration(seconds: 30)));
    // While waiting, even the right PIN is not tried.
    expect(await lock.unlockWithPin('135790'), PinResult.waiting);
    expect(lock.locked, isTrue);

    // The wait survives a restart of the app.
    final again = newLock();
    await again.load();
    expect(again.waitUntil, isNotNull);

    now = now.add(const Duration(seconds: 31));
    expect(await again.unlockWithPin('000000'), PinResult.waiting);
    expect(again.waitUntil, now.add(const Duration(minutes: 1)));
    now = now.add(const Duration(minutes: 2));
    expect(await again.unlockWithPin('135790'), PinResult.correct);
    expect(again.failures, 0);
    expect(again.waitUntil, isNull);
  });

  test('locks when EPISTO comes back after the chosen time', () async {
    final lock = newLock();
    await lock.load();
    await lock.setPin('2580');
    await lock.setAfterSeconds(60);

    lock.appLeft();
    now = now.add(const Duration(seconds: 30));
    lock.appReturned();
    expect(lock.locked, isFalse, reason: 'away for less than a minute');

    lock.appLeft();
    now = now.add(const Duration(seconds: 61));
    lock.appReturned();
    expect(lock.locked, isTrue);

    await lock.unlockWithPin('2580');
    await lock.setAfterSeconds(0);
    lock.appLeft();
    lock.appReturned();
    expect(lock.locked, isTrue, reason: 'immediately means any trip away');
  });

  test('the camera or a picker does not lock EPISTO, unless it takes too long', () async {
    final lock = newLock();
    await lock.load();
    await lock.setPin('2580');
    await lock.setAfterSeconds(0);

    await lock.hold(() async {
      lock.appLeft();
      now = now.add(const Duration(minutes: 2));
      lock.appReturned();
    });
    expect(lock.locked, isFalse);

    // The picker's answer may arrive before EPISTO is back on screen.
    await lock.hold(() async => lock.appLeft());
    now = now.add(const Duration(seconds: 5));
    lock.appReturned();
    expect(lock.locked, isFalse);

    await lock.hold(() async {
      lock.appLeft();
      now = now.add(const Duration(minutes: 11));
    });
    lock.appReturned();
    expect(lock.locked, isTrue, reason: 'away for longer than ${AppLock.maxHold}');

    // Android's settings, opened without waiting.
    await lock.unlockWithPin('2580');
    lock.expectToLeave();
    lock.appLeft();
    lock.appReturned();
    expect(lock.locked, isFalse);
  });

  test('fingerprint unlocks only when it is on and the check passes', () async {
    final lock = newLock();
    await lock.load();
    await lock.setPin('2580');
    lock.lockNow();
    expect(await lock.unlockWithFingerprint(), BiometricOutcome.unavailable);
    expect(bio.prompts, 0);

    await lock.setFingerprint(true);
    bio.next = BiometricOutcome.cancelled;
    expect(await lock.unlockWithFingerprint(), BiometricOutcome.cancelled);
    expect(lock.locked, isTrue);
    bio.next = BiometricOutcome.success;
    expect(await lock.unlockWithFingerprint(), BiometricOutcome.success);
    expect(lock.locked, isFalse);
  });

  test('turning off and forgetting remove everything', () async {
    final lock = newLock();
    await lock.load();
    await lock.setPin('2580');
    await lock.setHideInRecents(true);
    expect(lock.hideInRecents, isTrue);
    await lock.turnOff();
    expect(lock.enabled, isFalse);
    expect(session.values.containsKey('lock'), isFalse);
    lock.lockNow();
    expect(lock.locked, isFalse);
  });

  test('damaged settings are ignored rather than locking EPISTO for good', () async {
    session.values['lock'] = '{"v":1,"pin":{"kdf":"something-else"}}';
    final lock = newLock();
    await lock.load();
    expect(lock.enabled, isFalse);
  });
}
