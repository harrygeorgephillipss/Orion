import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design/tokens.dart';
import '../../design/widgets.dart';

/// PIN dots above a number pad, for the lock screen and for choosing or
/// checking a PIN in Settings.
class PinPad extends StatefulWidget {
  const PinPad({
    super.key,
    required this.title,
    required this.onSubmit,
    this.subtitle,
    this.length,
    this.maxLength = 8,
    this.minLength = 4,
    this.onFingerprint,
    this.waitUntil,
    this.footer,
    this.showMark = false,
    this.notice,
  });

  final String title;
  final String? subtitle;

  /// The PIN's length when it is known: it is checked as soon as that many
  /// digits are in. Without it, a Next button appears from [minLength] on.
  final int? length;
  final int maxLength;
  final int minLength;

  /// Checks or takes the PIN. Returns a message to show (the dots shake and
  /// clear), or null when the PIN was accepted.
  final Future<String?> Function(String pin) onSubmit;

  /// Shows a fingerprint key.
  final VoidCallback? onFingerprint;

  /// PINs can't be entered until then (after too many wrong ones).
  final DateTime? waitUntil;
  final Widget? footer;
  final bool showMark;

  /// A line under the dots that is not an error (e.g. about the fingerprint).
  final String? notice;

  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> with SingleTickerProviderStateMixin {
  String _pin = '';
  String? _error;
  bool _busy = false;
  Timer? _tick;
  late final AnimationController _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));

  @override
  void initState() {
    super.initState();
    _watchWait();
  }

  @override
  void didUpdateWidget(PinPad old) {
    super.didUpdateWidget(old);
    if (old.waitUntil != widget.waitUntil) _watchWait();
  }

  @override
  void dispose() {
    _tick?.cancel();
    _shake.dispose();
    super.dispose();
  }

  /// Counts the wait down once a second.
  void _watchWait() {
    _tick?.cancel();
    if (_waiting == null) return;
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_waiting == null) _tick?.cancel();
      setState(() {});
    });
  }

  Duration? get _waiting {
    final w = widget.waitUntil;
    if (w == null) return null;
    final left = w.difference(DateTime.now());
    return left.isNegative ? null : left;
  }

  bool get _blocked => _busy || _waiting != null;

  void _digit(String d) {
    if (_blocked || _pin.length >= (widget.length ?? widget.maxLength)) return;
    HapticFeedback.selectionClick();
    setState(() {
      _pin += d;
      _error = null;
    });
    if (widget.length != null && _pin.length == widget.length) _submit();
  }

  void _delete() {
    if (_blocked || _pin.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  Future<void> _submit() async {
    if (_blocked) return;
    final pin = _pin;
    setState(() => _busy = true);
    String? error;
    try {
      error = await widget.onSubmit(pin);
    } catch (e) {
      error = 'Something went wrong. Try again.';
    }
    if (!mounted) return;
    if (error == null) {
      setState(() => _busy = false);
      return;
    }
    HapticFeedback.heavyImpact();
    setState(() {
      _busy = false;
      _error = error;
      _pin = '';
    });
    _watchWait();
    unawaited(_shake.forward(from: 0));
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final waiting = _waiting;
    final known = widget.length;
    final dots = known ?? math.max(widget.minLength, _pin.length);
    final message = waiting != null ? 'Too many tries. Try again in ${_clock(waiting)}.' : (_error ?? widget.notice);
    final isError = waiting != null || _error != null;
    final canNext = known == null && _pin.length >= widget.minLength && !_blocked;

    return LayoutBuilder(builder: (context, box) {
      // Keys as large as fit: the pad never needs scrolling, even on small phones.
      final byWidth = (math.min(box.maxWidth, 380.0) - 64 - 2 * 24) / 3;
      final byHeight = (box.maxHeight - (widget.showMark ? 300 : 250)) / 4.6;
      final key = math.min(byWidth, byHeight).clamp(46.0, 76.0);
      final gap = (key * 0.24).clamp(10.0, 20.0);
      return Column(
        children: [
          const Spacer(flex: 3),
          if (widget.showMark) ...[const EpistoMark(size: 40), const SizedBox(height: 18)],
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: EpSpace.xxl),
            child: Text(widget.title, textAlign: TextAlign.center, style: EpType.title.copyWith(color: p.ink)),
          ),
          if (widget.subtitle != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(EpSpace.xxl, 6, EpSpace.xxl, 0),
              child: Text(widget.subtitle!, textAlign: TextAlign.center, style: EpType.subhead.copyWith(color: p.secondary)),
            ),
          const SizedBox(height: 22),
          AnimatedBuilder(
            animation: _shake,
            builder: (context, child) {
              final t = _shake.value;
              return Transform.translate(offset: Offset(math.sin(t * math.pi * 6) * 12 * (1 - t), 0), child: child);
            },
            child: Semantics(
              label: '${_pin.length} of ${known ?? 'up to ${widget.maxLength}'} digits entered',
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < dots; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      width: 13,
                      height: 13,
                      margin: const EdgeInsets.symmetric(horizontal: 7),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: i < _pin.length ? (isError && _error != null ? p.danger : p.ink) : Colors.transparent,
                        border: Border.all(color: i < _pin.length ? Colors.transparent : p.secondary, width: 1.6),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 40,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: EpSpace.xxl),
              child: _busy
                  ? Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: p.secondary)))
                  : Text(
                      message ?? '',
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      style: EpType.footnote.copyWith(color: isError ? p.danger : p.secondary),
                    ),
            ),
          ),
          const Spacer(flex: 2),
          for (final row in const [
            ['1', '2', '3'],
            ['4', '5', '6'],
            ['7', '8', '9'],
          ])
            Padding(
              padding: EdgeInsets.only(bottom: gap),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < 3; i++) ...[
                    if (i > 0) const SizedBox(width: 24),
                    _Key(size: key, label: row[i], onTap: _blocked ? null : () => _digit(row[i])),
                  ],
                ],
              ),
            ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              widget.onFingerprint != null
                  ? _Key(size: key, label: 'Use fingerprint', icon: Icons.fingerprint_rounded, plain: true, onTap: _busy ? null : widget.onFingerprint)
                  : SizedBox.square(dimension: key),
              const SizedBox(width: 24),
              _Key(size: key, label: '0', onTap: _blocked ? null : () => _digit('0')),
              const SizedBox(width: 24),
              _Key(size: key, label: 'Delete digit', icon: Icons.backspace_outlined, plain: true, onTap: _pin.isEmpty || _blocked ? null : _delete),
            ],
          ),
          SizedBox(height: gap),
          if (known == null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: EpSpace.xxl),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(onPressed: canNext ? _submit : null, child: const Text('Next')),
              ),
            ),
          if (widget.footer != null) widget.footer!,
          const Spacer(),
        ],
      );
    });
  }

  static String _clock(Duration d) {
    final s = d.inSeconds + 1;
    final m = s ~/ 60;
    final r = (s % 60).toString().padLeft(2, '0');
    return '$m:$r';
  }
}

class _Key extends StatelessWidget {
  const _Key({required this.size, required this.label, this.icon, this.onTap, this.plain = false});
  final double size;
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;

  /// No circle behind it (the fingerprint and delete keys).
  final bool plain;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final enabled = onTap != null;
    final content = icon != null
        ? Icon(icon, size: size * 0.4, color: enabled ? p.ink : p.tertiary)
        : Text(label, style: TextStyle(fontSize: size * 0.4, fontWeight: FontWeight.w500, height: 1, color: enabled ? p.ink : p.tertiary));
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Ink(
        width: size,
        height: size,
        decoration: ShapeDecoration(color: plain ? Colors.transparent : p.surface, shape: const CircleBorder()),
        child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: Center(child: content)),
      ),
    );
  }
}
