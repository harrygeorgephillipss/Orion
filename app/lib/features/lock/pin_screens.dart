import 'package:flutter/material.dart';

import '../../core/lock/app_lock.dart';
import '../../core/lock/biometrics.dart';
import '../../core/lock/pin_hash.dart';
import 'pin_pad.dart';

/// Choosing a PIN: once, then again to be sure. Returns the PIN, or null.
class PinSetupScreen extends StatefulWidget {
  const PinSetupScreen({super.key, this.title = 'Choose a PIN'});
  final String title;

  static Future<String?> open(BuildContext context, {String title = 'Choose a PIN'}) =>
      Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => PinSetupScreen(title: title)));

  @override
  State<PinSetupScreen> createState() => _PinSetupScreenState();
}

class _PinSetupScreenState extends State<PinSetupScreen> {
  String? _first;
  String? _mismatch;

  @override
  Widget build(BuildContext context) {
    final first = _first;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: SafeArea(
        top: false,
        child: first == null
            ? PinPad(
                key: const ValueKey('choose'),
                title: 'Choose a PIN for EPISTO',
                subtitle: _mismatch ?? '4 to 8 digits. Use one that isn’t your phone’s screen lock.',
                onSubmit: (pin) async {
                  if (!isValidPin(pin)) return 'Use 4 to 8 digits.';
                  setState(() {
                    _first = pin;
                    _mismatch = null;
                  });
                  return null;
                },
              )
            : PinPad(
                key: const ValueKey('confirm'),
                title: 'Enter it again',
                subtitle: 'To be sure it’s the one you meant.',
                length: first.length,
                onSubmit: (pin) async {
                  if (pin != first) {
                    // Start again from the first step.
                    setState(() {
                      _first = null;
                      _mismatch = 'Those didn’t match. Choose a PIN again.';
                    });
                    return 'Those didn’t match.';
                  }
                  if (context.mounted) Navigator.of(context).pop(pin);
                  return null;
                },
              ),
      ),
    );
  }
}

/// Asks for the current PIN (or the fingerprint, when that is on) before a
/// change to the lock. Returns true when it was right.
class PinCheckScreen extends StatelessWidget {
  const PinCheckScreen({super.key, required this.lock, required this.title});
  final AppLock lock;
  final String title;

  static Future<bool> open(BuildContext context, AppLock lock, {required String title}) async =>
      await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => PinCheckScreen(lock: lock, title: title))) ?? false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: lock,
          builder: (context, _) => PinPad(
            title: 'Enter your current PIN',
            length: lock.pinLength,
            waitUntil: lock.waitUntil,
            onFingerprint: lock.fingerprint
                ? () async {
                    final r = await lock.confirmFingerprint('Confirm it’s you');
                    if (r == BiometricOutcome.success && context.mounted) Navigator.of(context).pop(true);
                  }
                : null,
            onSubmit: (pin) async {
              final r = await lock.checkPin(pin);
              if (r == PinResult.correct) {
                if (context.mounted) Navigator.of(context).pop(true);
                return null;
              }
              if (r == PinResult.waiting) return 'Wrong PIN.';
              return 'Wrong PIN. Try again.';
            },
          ),
        ),
      ),
    );
  }
}
