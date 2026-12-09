import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/lock/app_lock.dart';
import '../../core/lock/biometrics.dart';
import '../../design/tokens.dart';
import 'pin_pad.dart';

/// Covers EPISTO while it is locked. The screens underneath keep their
/// state (an open chat stays open) but are not drawn, can't be reached by
/// touch, screen readers or the keyboard, and their animations pause.
class LockGate extends StatelessWidget {
  const LockGate({super.key, required this.state, required this.child});
  final AppState state;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final lock = state.lock;
    return ListenableBuilder(
      listenable: lock,
      builder: (context, _) {
        final locked = lock.locked;
        return Stack(
          fit: StackFit.expand,
          children: [
            ExcludeFocus(
              excluding: locked,
              child: TickerMode(enabled: !locked, child: Offstage(offstage: locked, child: child)),
            ),
            if (locked) LockScreen(state: state),
          ],
        );
      },
    );
  }
}

class LockScreen extends StatefulWidget {
  const LockScreen({super.key, required this.state});
  final AppState state;

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  AppLock get _lock => widget.state.lock;
  String? _notice;
  bool _forgot = false;
  bool _confirmErase = false;
  bool _erasing = false;
  Timer? _confirmTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      FocusManager.instance.primaryFocus?.unfocus();
      // The fingerprint prompt comes up by itself; the PIN is always there.
      if (mounted && _lock.fingerprint && _lock.waitUntil == null) _fingerprint();
    });
  }

  @override
  void dispose() {
    _confirmTimer?.cancel();
    super.dispose();
  }

  Future<void> _fingerprint() async {
    final r = await _lock.unlockWithFingerprint();
    if (!mounted) return;
    final note = switch (r) {
      BiometricOutcome.success || BiometricOutcome.cancelled => null,
      BiometricOutcome.lockedOut => 'Fingerprint is locked for now after too many tries. Use your PIN.',
      BiometricOutcome.unavailable => 'Fingerprint isn’t available right now. Use your PIN.',
      BiometricOutcome.failed => 'Fingerprint didn’t work. Use your PIN.',
    };
    setState(() => _notice = note);
  }

  Future<String?> _submit(String pin) async {
    final r = await _lock.unlockWithPin(pin);
    if (r == PinResult.correct) return null;
    if (r == PinResult.waiting) return 'Wrong PIN.';
    final left = _lock.triesBeforeWait;
    if (left > 2) return 'Wrong PIN. Try again.';
    return 'Wrong PIN. ${left == 1 ? 'One more try' : '$left more tries'} before a short wait.';
  }

  void _eraseTapped() {
    if (_erasing) return;
    if (!_confirmErase) {
      // A second tap confirms, so a stray tap never erases anything.
      setState(() => _confirmErase = true);
      _confirmTimer?.cancel();
      _confirmTimer = Timer(const Duration(seconds: 5), () {
        if (mounted) setState(() => _confirmErase = false);
      });
      return;
    }
    setState(() => _erasing = true);
    unawaited(widget.state.startOver());
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return Material(
      color: p.ground,
      child: SafeArea(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          child: _forgot ? _forgotView(p) : _pinView(p),
        ),
      ),
    );
  }

  Widget _pinView(EpPalette p) {
    return KeyedSubtree(
      key: const ValueKey('pin'),
      child: ListenableBuilder(
        listenable: _lock,
        builder: (context, _) => PinPad(
          showMark: true,
          title: 'Enter your EPISTO PIN',
          length: _lock.pinLength,
          waitUntil: _lock.waitUntil,
          notice: _notice,
          onSubmit: _submit,
          onFingerprint: _lock.fingerprint ? _fingerprint : null,
          footer: TextButton(
            onPressed: () => setState(() {
              _forgot = true;
              _confirmErase = false;
            }),
            child: Text('Forgot PIN?', style: TextStyle(color: p.secondary)),
          ),
        ),
      ),
    );
  }

  Widget _forgotView(EpPalette p) {
    final server = widget.state.hasRepo && !widget.state.isLocal;
    return SingleChildScrollView(
      key: const ValueKey('forgot'),
      padding: const EdgeInsets.fromLTRB(EpSpace.xxl, EpSpace.huge, EpSpace.xxl, EpSpace.xxl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(Icons.lock_reset_rounded, size: 44, color: p.ink),
          const SizedBox(height: EpSpace.l),
          Text('Forgot your PIN?', textAlign: TextAlign.center, style: EpType.title.copyWith(color: p.ink)),
          const SizedBox(height: EpSpace.m),
          Text(
            'No one can look up or reset an EPISTO PIN, not even EPISTO: only a scrambled form of it is kept. '
            'To use EPISTO again, start over. That erases everything EPISTO keeps on this phone: chats, photos, videos, '
            'voice messages, files and stickers.'
            '${server ? ' You’ll be signed out; your account stays on your EPISTO server and you can sign in again with your passkey.' : ''}',
            textAlign: TextAlign.center,
            style: EpType.callout.copyWith(color: p.secondary),
          ),
          const SizedBox(height: EpSpace.xxl),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: p.danger, foregroundColor: const Color(0xFFFFFFFF)),
            onPressed: _erasing ? null : _eraseTapped,
            child: Text(_erasing ? 'Erasing…' : (_confirmErase ? 'Tap again to erase everything' : 'Erase and start over')),
          ),
          const SizedBox(height: EpSpace.s),
          TextButton(
            onPressed: _erasing ? null : () => setState(() => _forgot = false),
            child: const Text('Back to PIN'),
          ),
        ],
      ),
    );
  }
}
