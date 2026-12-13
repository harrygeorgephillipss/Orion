import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/device_channel.dart';
import '../../core/lock/app_lock.dart';
import '../../core/lock/biometrics.dart';
import '../../design/async_view.dart';
import '../../design/tokens.dart';
import '../../design/sheet.dart';
import '../../design/widgets.dart';
import '../lock/pin_screens.dart';

abstract final class AppLockScreenLabels {
  static String after(int seconds) => switch (seconds) {
        0 => 'Immediately',
        60 => 'After 1 minute',
        300 => 'After 5 minutes',
        1800 => 'After 30 minutes',
        _ => 'After ${seconds ~/ 60} minutes',
      };
}

/// Settings → App lock: EPISTO's own PIN, fingerprint unlock, when to lock.
class AppLockScreen extends StatefulWidget {
  const AppLockScreen({super.key});

  @override
  State<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends State<AppLockScreen> {
  BiometricAvailability? _bio;
  bool _working = false;

  AppLock get _lock => AppScope.read(context).lock;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkBiometrics());
  }

  Future<void> _checkBiometrics() async {
    final a = await _lock.biometrics.availability();
    if (mounted) setState(() => _bio = a);
  }

  Future<void> _run(Future<void> Function() f) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      await f();
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _turnOn() => _run(() async {
        final pin = await PinSetupScreen.open(context);
        if (pin == null || !mounted) return;
        await _lock.setPin(pin);
        if (!mounted) return;
        if (_bio == BiometricAvailability.ready) {
          final also = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              scrollable: true,
              title: const Text('Unlock with your fingerprint too?'),
              content: const Text('Your PIN always works as well. Any fingerprint saved on this phone will be able to open EPISTO.'),
              actions: [
                TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Not now')),
                FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Use fingerprint')),
              ],
            ),
          );
          if (also == true) await _enableFingerprint(quiet: true);
        }
        if (mounted) showToast(context, 'App lock is on');
      });

  Future<void> _turnOff() => _run(() async {
        if (!await PinCheckScreen.open(context, _lock, title: 'Turn off app lock')) return;
        await _lock.turnOff();
        if (mounted) showToast(context, 'App lock is off');
      });

  Future<void> _changePin() => _run(() async {
        if (!await PinCheckScreen.open(context, _lock, title: 'Change PIN')) return;
        if (!mounted) return;
        final pin = await PinSetupScreen.open(context, title: 'New PIN');
        if (pin == null) return;
        await _lock.setPin(pin);
        if (mounted) showToast(context, 'PIN changed');
      });

  Future<void> _enableFingerprint({bool quiet = false}) async {
    final r = await _lock.confirmFingerprint('Confirm your fingerprint to use it for EPISTO');
    if (r == BiometricOutcome.success) {
      await _lock.setFingerprint(true);
      if (!quiet && mounted) showToast(context, 'Fingerprint unlock is on');
    } else if (r != BiometricOutcome.cancelled && mounted) {
      showToast(context, r == BiometricOutcome.lockedOut ? 'Fingerprint is locked for now. Try again later.' : 'Fingerprint didn’t work. Try again.');
    }
  }

  Future<void> _openFingerprintSettings() async {
    _lock.expectToLeave();
    final opened = await const DeviceChannel().openBiometricSettings();
    if (!opened && mounted) showToast(context, 'Open your phone’s Settings → Security to add a fingerprint.');
  }

  static String afterLabel(int seconds) => AppLockScreenLabels.after(seconds);

  void _pickAfter() {
    showEpSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final s in AppLock.afterChoices)
            ListTile(
              title: Text(afterLabel(s)),
              trailing: s == _lock.afterSeconds ? const Icon(Icons.check_rounded) : null,
              onTap: () {
                Navigator.of(sheetContext).pop();
                _run(() => _lock.setAfterSeconds(s));
              },
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final state = AppScope.of(context);
    final lock = state.lock;
    TextStyle note() => EpType.footnote.copyWith(color: p.secondary);

    return Scaffold(
      appBar: AppBar(title: const Text('App lock')),
      body: ListenableBuilder(
        listenable: lock,
        builder: (context, _) {
          if (!lock.enabled) {
            return ListView(
              padding: const EdgeInsets.fromLTRB(EpSpace.xxl, EpSpace.huge, EpSpace.xxl, EpSpace.huge),
              children: [
                Icon(Icons.lock_outline_rounded, size: 48, color: p.ink),
                const SizedBox(height: EpSpace.l),
                Text('Lock EPISTO with its own PIN', textAlign: TextAlign.center, style: EpType.title.copyWith(color: p.ink)),
                const SizedBox(height: EpSpace.m),
                Text(
                  'A PIN just for EPISTO, separate from your phone’s screen lock, so people who know your phone’s PIN still '
                  'can’t open your chats. You can also unlock with your fingerprint.',
                  textAlign: TextAlign.center,
                  style: EpType.callout.copyWith(color: p.secondary),
                ),
                const SizedBox(height: EpSpace.xxl),
                FilledButton(onPressed: _working ? null : _turnOn, child: const Text('Turn on app lock')),
              ],
            );
          }
          final bio = _bio;
          return ListView(
            padding: const EdgeInsets.only(bottom: EpSpace.huge),
            children: [
              SwitchListTile(
                secondary: const Icon(Icons.lock_outline_rounded),
                title: const Text('App lock'),
                subtitle: Text('EPISTO asks for your ${lock.pinLength}\u2011digit PIN', style: note()),
                value: true,
                onChanged: _working ? null : (_) => _turnOff(),
              ),
              ListTile(
                leading: const Icon(Icons.pin_outlined),
                title: const Text('Change PIN'),
                trailing: Icon(Icons.chevron_right_rounded, color: p.secondary),
                onTap: _working ? null : _changePin,
              ),
              if (bio == null || bio != BiometricAvailability.none)
                SwitchListTile(
                  secondary: const Icon(Icons.fingerprint_rounded),
                  title: const Text('Unlock with fingerprint'),
                  subtitle: Text(
                    switch (bio) {
                      BiometricAvailability.notEnrolled => 'Add a fingerprint in your phone’s settings first.',
                      _ => 'Uses your phone’s fingerprint sensor, under the screen or on the back. '
                          'Any fingerprint saved on this phone can open EPISTO; your PIN always works too.',
                    },
                    style: note(),
                  ),
                  value: lock.fingerprint,
                  onChanged: _working || bio != BiometricAvailability.ready
                      ? null
                      : (on) => _run(() async {
                            if (on) {
                              await _enableFingerprint();
                            } else {
                              await _lock.setFingerprint(false);
                            }
                          }),
                ),
              if (bio == BiometricAvailability.notEnrolled)
                Padding(
                  // The button's own 12 px inset puts its text under the title above.
                  padding: const EdgeInsets.only(left: 44),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(onPressed: _openFingerprintSettings, child: const Text('Add a fingerprint')),
                  ),
                ),
              ListTile(
                leading: const Icon(Icons.timer_outlined),
                title: const Text('Lock'),
                subtitle: Text(afterLabel(lock.afterSeconds), style: note()),
                trailing: Icon(Icons.chevron_right_rounded, color: p.secondary),
                onTap: _working ? null : _pickAfter,
              ),
              SwitchListTile(
                secondary: const Icon(Icons.visibility_off_outlined),
                title: const Text('Hide EPISTO in recent apps'),
                subtitle: Text('The app switcher shows a blank screen. This also blocks screenshots and screen recording in EPISTO.', style: note()),
                value: lock.hideInRecents,
                onChanged: _working ? null : (on) => _run(() => _lock.setHideInRecents(on)),
              ),
              if (state.previews)
                Padding(
                  padding: const EdgeInsets.fromLTRB(EpSpace.l, EpSpace.s, EpSpace.l, 0),
                  child: EpNotice(
                    icon: Icons.notifications_none_rounded,
                    text: 'Message previews are on, so notifications can show message text while EPISTO is locked.',
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(EpSpace.l, EpSpace.xl, EpSpace.l, 0),
                child: Text(
                  'Your PIN is kept only on this phone, as a salted hash in Android’s secure storage, so it can’t be read back. '
                  'If you forget it, EPISTO can’t reset it: you would erase EPISTO on this phone and start again. '
                  'App lock keeps people out of EPISTO on an unlocked phone; it doesn’t encrypt your chats, '
                  'and a 4 to 8 digit PIN can’t hold out against someone who takes over the phone itself.',
                  style: note(),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
