import 'package:flutter/services.dart';
import 'package:local_auth/error_codes.dart' as auth_error;
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';

/// Whether this phone can unlock EPISTO with a fingerprint.
enum BiometricAvailability {
  /// No fingerprint sensor (or Android does not offer it to apps).
  none,

  /// A sensor, but no fingerprint added in the phone's settings yet.
  notEnrolled,
  ready,
}

enum BiometricOutcome { success, cancelled, lockedOut, unavailable, failed }

/// The phone's fingerprint check. Android only lets apps use the sensor
/// through its own fingerprint prompt (BiometricPrompt): it uses whichever
/// sensor the phone has, under the screen or on the back, and EPISTO only
/// learns whether the check passed, never the fingerprint itself.
abstract class Biometrics {
  Future<BiometricAvailability> availability();
  Future<BiometricOutcome> authenticate({required String reason});
}

class DeviceBiometrics implements Biometrics {
  DeviceBiometrics([LocalAuthentication? auth]) : _auth = auth ?? LocalAuthentication();
  final LocalAuthentication _auth;

  @override
  Future<BiometricAvailability> availability() async {
    try {
      if (!await _auth.canCheckBiometrics) return BiometricAvailability.none;
      final enrolled = await _auth.getAvailableBiometrics();
      return enrolled.isEmpty ? BiometricAvailability.notEnrolled : BiometricAvailability.ready;
    } catch (_) {
      return BiometricAvailability.none;
    }
  }

  @override
  Future<BiometricOutcome> authenticate({required String reason}) async {
    try {
      final ok = await _auth.authenticate(
        localizedReason: reason,
        authMessages: const [
          AndroidAuthMessages(
            signInTitle: 'Unlock EPISTO',
            biometricHint: 'Touch the fingerprint sensor',
            cancelButton: 'Use PIN',
          ),
        ],
        // Fingerprint only: the prompt never offers the phone's own screen
        // lock instead. EPISTO's PIN is the other way in.
        options: const AuthenticationOptions(biometricOnly: true, useErrorDialogs: false, sensitiveTransaction: false),
      );
      return ok ? BiometricOutcome.success : BiometricOutcome.cancelled;
    } on PlatformException catch (e) {
      switch (e.code) {
        case auth_error.lockedOut:
        case auth_error.permanentlyLockedOut:
          return BiometricOutcome.lockedOut;
        case auth_error.notAvailable:
        case auth_error.notEnrolled:
        case auth_error.passcodeNotSet:
          return BiometricOutcome.unavailable;
        default:
          return BiometricOutcome.failed;
      }
    } catch (_) {
      return BiometricOutcome.failed;
    }
  }
}

/// For phones and tests without a fingerprint sensor.
class NoBiometrics implements Biometrics {
  const NoBiometrics();
  @override
  Future<BiometricAvailability> availability() async => BiometricAvailability.none;
  @override
  Future<BiometricOutcome> authenticate({required String reason}) async => BiometricOutcome.unavailable;
}
