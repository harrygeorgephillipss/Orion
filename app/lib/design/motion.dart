import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'tokens.dart';

/// The curves of EPISTO's motion (the same as the preview model's).
abstract final class EpCurves {
  /// Quick start, long soft landing: screens, crossfades, sheets.
  static const Curve ease = Cubic(0.32, 0.72, 0, 1);

  /// Finishing a gesture that was let go.
  static const Curve settle = Cubic(0.2, 0.8, 0.25, 1);

  /// Springing back with a small overshoot.
  static const Curve spring = Cubic(0.25, 1.15, 0.4, 1);

  /// A livelier overshoot (a message let go after a swipe to reply).
  static const Curve springy = Cubic(0.25, 1.25, 0.45, 1);

  /// Popping into place (the tab bar rising in).
  static const Curve pop = Cubic(0.3, 1.45, 0.5, 1);
}

abstract final class Motion {
  /// How long a let-go gesture takes to finish the remaining [distance]:
  /// quicker after a faster flick ([velocity] in pixels per millisecond),
  /// never shorter than [lo] or longer than [hi] milliseconds.
  static Duration settle(double distance, double velocity, int lo, int hi) {
    final ms = (distance.abs() / math.max(0.7, velocity.abs()) * 1.6).round();
    return Duration(milliseconds: math.min(hi, math.max(lo, ms)));
  }

  /// 0 below [a], 1 above [b], an S-curve between.
  static double smooth(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// Resistance past an edge: the further the finger goes, the less the
  /// screen follows, never more than [d].
  static double rubber(double x, double d) => x.sign * (1 - 1 / (x.abs() * 0.55 / d + 1)) * d;
}

/// A sideways drag that starts only when the finger moves mostly sideways,
/// so that a slanted swipe still scrolls the list underneath. With
/// [direction] 1 it starts only to the right, with -1 only to the left.
/// Pointers that go down closer than [minStartX] to the left edge of the
/// screen are left to whatever is behind (the back swipe, say), and
/// [enabled] is asked at each touch.
class EpSwipeRecognizer extends HorizontalDragGestureRecognizer {
  EpSwipeRecognizer({super.debugOwner, this.direction = 0, this.minStartX = 0, this.enabled});

  final int direction;
  final double minStartX;
  final ValueGetter<bool>? enabled;

  Offset? _from;
  Offset _to = Offset.zero;

  @override
  bool isPointerAllowed(PointerEvent event) {
    if (event is PointerDownEvent) {
      if (event.position.dx < minStartX) return false;
      if (enabled != null && !enabled!()) return false;
    }
    return super.isPointerAllowed(event);
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _from ??= event.position;
    _to = event.position;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) _to = event.position;
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(PointerDeviceKind pointerDeviceKind, double? deviceTouchSlop) {
    if (!super.hasSufficientGlobalDistanceToAccept(pointerDeviceKind, deviceTouchSlop)) return false;
    final from = _from;
    if (from == null) return true;
    final d = _to - from;
    if (d.dx.abs() <= d.dy.abs() * 1.25) return false;
    if (direction > 0 && d.dx <= 0) return false;
    if (direction < 0 && d.dx >= 0) return false;
    return true;
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _from = null;
    super.didStopTrackingLastPointer(pointer);
  }
}

/// Shrinks a little while pressed, like a physical button, and springs back.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.scale = 0.97, this.enabled = true});
  final Widget child;
  final double scale;
  final bool enabled;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;
  Offset _at = Offset.zero;

  void _set(bool down) {
    if (_down != down && mounted) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (e) {
        if (!widget.enabled) return;
        _at = e.position;
        _set(true);
      },
      // A finger that moves off (scrolling the list, say) lets go.
      onPointerMove: (e) {
        if (_down && (e.position - _at).distance > 12) _set(false);
      },
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down ? widget.scale : 1,
        duration: Duration(milliseconds: _down ? 90 : 260),
        curve: _down ? Curves.easeOut : EpCurves.spring,
        child: widget.child,
      ),
    );
  }
}

/// Fades the ends of a sideways list where there is more to scroll that way.
class EdgeFade extends StatefulWidget {
  const EdgeFade({super.key, required this.child, this.start = 22, this.end = 28});
  final Widget child;
  final double start;
  final double end;

  @override
  State<EdgeFade> createState() => _EdgeFadeState();
}

class _EdgeFadeState extends State<EdgeFade> {
  bool _left = false;
  bool _right = false;

  bool _metrics(ScrollMetrics m) {
    if (m.axis != Axis.horizontal) return false;
    final l = m.pixels > m.minScrollExtent + 2;
    final r = m.pixels < m.maxScrollExtent - 2;
    if (l != _left || r != _right) {
      setState(() {
        _left = l;
        _right = r;
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => n.depth == 0 && _metrics(n.metrics),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => n.depth == 0 && _metrics(n.metrics),
        child: TweenAnimationBuilder<Offset>(
          tween: Tween(end: Offset(_left ? 1 : 0, _right ? 1 : 0)),
          duration: const Duration(milliseconds: 250),
          builder: (context, f, child) => ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (r) {
              final w = math.max(1.0, r.width);
              final a = (widget.start / w).clamp(0.0, 0.5);
              final b = (1 - widget.end / w).clamp(0.5, 1.0);
              return LinearGradient(
                colors: [
                  Color.fromRGBO(0, 0, 0, 1 - f.dx.clamp(0.0, 1.0)),
                  const Color(0xFF000000),
                  const Color(0xFF000000),
                  Color.fromRGBO(0, 0, 0, 1 - f.dy.clamp(0.0, 1.0)),
                ],
                stops: [0, a, b, 1],
              ).createShader(r);
            },
            child: child,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

/// A section's scrolling page (Chats, Stories, Discover, Circles, Profile):
/// the big title fades and shrinks a little as the page scrolls ([EpLargeTitle]),
/// the top of the list fades instead of being cut off, and the list fades out
/// above the tab bar, which has no background of its own.
class EpTabBody extends StatefulWidget {
  const EpTabBody({super.key, required this.child});
  final Widget child;

  /// How far the page has scrolled under the title, 0 to 1.
  static ValueListenable<double>? progressOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_TabScroll>()?.progress;

  @override
  State<EpTabBody> createState() => _EpTabBodyState();
}

class _EpTabBodyState extends State<EpTabBody> {
  final ValueNotifier<double> _p = ValueNotifier(0);

  @override
  void dispose() {
    _p.dispose();
    super.dispose();
  }

  bool _scrolled(ScrollMetrics m) {
    if (m.axis != Axis.vertical) return false;
    final p = ((m.pixels - m.minScrollExtent) / 44).clamp(0.0, 1.0);
    if ((p - _p.value).abs() > 0.001 || (p == 0 && _p.value != 0) || (p == 1 && _p.value != 1)) _p.value = p;
    return false;
  }

  @override
  Widget build(BuildContext context) {
    // The section extends under the tab bar (and the phone's own buttons):
    // the bottom padding is where they begin.
    final bar = MediaQuery.paddingOf(context).bottom;
    return _TabScroll(
      progress: _p,
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) => n.depth == 0 && _scrolled(n.metrics),
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) => n.depth == 0 && _scrolled(n.metrics),
          child: ValueListenableBuilder<double>(
            valueListenable: _p,
            builder: (context, p, child) => ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (r) => fadeEdges(r, top: p * 30, bottomFrom: bar + 42, bottomTo: bar - 4),
              child: child,
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// A mask (for a [ShaderMask] in [BlendMode.dstIn]) that fades in over the
/// first [top] pixels and fades out between [bottomFrom] and [bottomTo]
/// pixels above the bottom.
Shader fadeEdges(Rect r, {double top = 0, double topFrom = 0, double bottomFrom = 0, double bottomTo = 0}) {
  final h = r.height;
  const solid = Color(0xFF000000);
  const clear = Color(0x00000000);
  if (h <= 1) return const LinearGradient(colors: [solid, solid]).createShader(r);
  double at(double y) => (y / h).clamp(0.0, 1.0);
  final t0 = at(topFrom);
  final t1 = math.max(t0, at(topFrom + top));
  final b0 = math.max(t1, at(h - bottomFrom));
  final b1 = math.max(b0, at(h - bottomTo));
  final fadesTop = top > 0.5;
  final fadesBottom = bottomFrom > bottomTo && bottomFrom > 0;
  return LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [fadesTop ? clear : solid, fadesTop ? clear : solid, solid, solid, fadesBottom ? clear : solid, fadesBottom ? clear : solid],
    stops: [0, t0, t1, b0, b1, 1],
  ).createShader(r);
}

class _TabScroll extends InheritedWidget {
  const _TabScroll({required this.progress, required super.child});
  final ValueListenable<double> progress;

  @override
  bool updateShouldNotify(_TabScroll old) => old.progress != progress;
}

/// A section's big title with its buttons. It fades and shrinks a little as
/// the page scrolls under it, instead of turning into a bar.
class EpLargeTitle extends StatelessWidget {
  const EpLargeTitle(
    this.title, {
    super.key,
    this.actions = const [],
    this.padding = const EdgeInsets.fromLTRB(EpSpace.xl, EpSpace.l, EpSpace.s, EpSpace.xs),
  });
  final String title;
  final List<Widget> actions;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final row = Padding(
      padding: padding,
      child: Row(children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: EpType.largeTitle.copyWith(color: p.ink)),
          ),
        ),
        ...actions,
      ]),
    );
    final progress = EpTabBody.progressOf(context);
    if (progress == null) return row;
    return ValueListenableBuilder<double>(
      valueListenable: progress,
      builder: (context, v, child) => IgnorePointer(
        ignoring: v > 0.7,
        child: Opacity(
          opacity: (1 - v * 1.25).clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, -6 * v),
            child: Transform.scale(scale: 1 - 0.03 * v, alignment: Alignment.centerLeft, child: child),
          ),
        ),
      ),
      child: row,
    );
  }
}
