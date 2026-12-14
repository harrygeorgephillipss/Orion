import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../design/motion.dart';

/// Which section the tab bar marks while a swipe between sections is under
/// way (null otherwise: the bar marks the current section).
class TabMarks extends ChangeNotifier {
  int? _swiping;
  int? get swiping => _swiping;

  void _mark(int? i) {
    if (i == _swiping) return;
    _swiping = i;
    notifyListeners();
  }

  /// The router has caught up with the swipe: what the bar shows is the same.
  void _settled() => _swiping = null;
}

enum _Mode { idle, drag, settle, tap, edge }

/// The five sections side by side. A sideways swipe crossfades to the next
/// section, following the finger, and past the first or last one the page
/// only stretches a little; changing section from the tab bar crossfades too.
class SwipeTabs extends StatefulWidget {
  const SwipeTabs({super.key, required this.shell, required this.children, required this.marks, this.backdrop, this.backdropTab = 0});
  final StatefulNavigationShell shell;
  final List<Widget> children;
  final TabMarks marks;

  /// Shown behind section [backdropTab] only (the chat wallpaper behind
  /// Chats), fading with it.
  final Widget? backdrop;
  final int backdropTab;

  @override
  State<SwipeTabs> createState() => _SwipeTabsState();
}

class _SwipeTabsState extends State<SwipeTabs> with TickerProviderStateMixin {
  late int _from = widget.shell.currentIndex;
  int? _to;

  /// 1 when moving to a section further right, -1 to the left.
  int _dir = 0;

  /// 0: [_from] fully shown, 1: [_to] fully shown.
  late final AnimationController _q = AnimationController(vsync: this);

  /// The stretch past the first or last section.
  late final AnimationController _edge = AnimationController.unbounded(vsync: this);
  _Mode _mode = _Mode.idle;

  /// Where a let-go swipe is settling.
  int? _goingTo;
  double _dx = 0;
  double _width = 1;
  int _token = 0;

  @override
  void didUpdateWidget(SwipeTabs old) {
    super.didUpdateWidget(old);
    final i = widget.shell.currentIndex;
    if (widget.marks.swiping == i) widget.marks._settled();
    if (i == _from || i == _to) return;
    // Another section was chosen (the tab bar, a notification): crossfade.
    _crossfadeTo(i);
  }

  @override
  void dispose() {
    _q.dispose();
    _edge.dispose();
    super.dispose();
  }

  void _crossfadeTo(int i) {
    final t = ++_token;
    _edge.stop();
    _edge.value = 0;
    if (_mode == _Mode.tap) {
      _from = _to ?? _from;
    } else if (_mode == _Mode.settle || _mode == _Mode.drag) {
      // A swipe was under way: the router's choice wins.
      _goingTo = null;
      widget.marks._settled();
    }
    _q.stop();
    _q.value = 0;
    _to = i;
    _dir = i > _from ? 1 : -1;
    _mode = _Mode.tap;
    _q.animateTo(1, duration: const Duration(milliseconds: 340), curve: EpCurves.ease).whenCompleteOrCancel(() {
      if (t != _token || !mounted) return;
      setState(() {
        _from = i;
        _to = null;
        _mode = _Mode.idle;
        _q.value = 0;
      });
    });
  }

  void _dragStart(DragStartDetails d) {
    ++_token;
    if (_mode == _Mode.tap) {
      // The router is already on the new section: start from there.
      _from = _to ?? _from;
    } else if (_mode == _Mode.settle) {
      // Caught while settling: start from where it was going.
      final target = _goingTo ?? _from;
      if (target != _from) {
        _from = target;
        widget.shell.goBranch(target);
      }
    }
    _q.stop();
    _edge.stop();
    _edge.value = 0;
    _q.value = 0;
    _to = null;
    _goingTo = null;
    _dir = 0;
    _dx = 0;
    _width = math.max(1, context.size?.width ?? 1);
    _mode = _Mode.drag;
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _dragUpdate(DragUpdateDetails d) {
    if (_mode != _Mode.drag && _mode != _Mode.edge) return;
    _dx += d.primaryDelta ?? 0;
    if (_dir == 0) {
      if (_dx == 0) return;
      _dir = _dx < 0 ? 1 : -1;
      final j = _from + _dir;
      if (j < 0 || j >= widget.children.length) {
        _mode = _Mode.edge;
      } else {
        setState(() => _to = j);
      }
    }
    if (_mode == _Mode.edge) {
      _edge.value = Motion.rubber(_dx, _width * 0.5);
      return;
    }
    final q = ((-_dir * _dx) / (_width * 0.9)).clamp(0.0, 1.0);
    _q.value = q;
    widget.marks._mark(q > 0.5 ? _to : null);
  }

  void _dragEnd(DragEndDetails d) => _letGo(d.velocity.pixelsPerSecond.dx / 1000);

  void _dragCancel() => _letGo(0, cancelled: true);

  void _letGo(double v, {bool cancelled = false}) {
    if (_mode == _Mode.edge) {
      _mode = _Mode.idle;
      _edge.animateTo(0, duration: const Duration(milliseconds: 500), curve: const Cubic(0.25, 1.2, 0.4, 1));
      return;
    }
    if (_mode != _Mode.drag) return;
    final to = _to;
    if (to == null) {
      _mode = _Mode.idle;
      return;
    }
    // The finger's direction for "go": left for the next section.
    final go = -_dir.toDouble();
    final travelled = (_dx * go).clamp(0.0, _width);
    final ok = !cancelled && (travelled > _width * 0.25 || v * go > 0.35) && !(v * go < -0.2);
    final time = Motion.settle(ok ? _width - travelled : travelled, v, 170, 330);
    _mode = _Mode.settle;
    _goingTo = ok ? to : _from;
    widget.marks._mark(ok ? to : null);
    final t = ++_token;
    _q.animateTo(ok ? 1.0 : 0.0, duration: time, curve: EpCurves.settle).whenCompleteOrCancel(() {
      if (t != _token || !mounted) return;
      setState(() {
        if (ok) _from = to;
        _to = null;
        _goingTo = null;
        _mode = _Mode.idle;
        _q.value = 0;
      });
      if (ok) {
        widget.shell.goBranch(to);
      } else {
        widget.marks._mark(null);
      }
    });
  }

  /// Where section [i] sits and how visible it is right now.
  (double x, double opacity) _place(int i) {
    final q = _q.value;
    if (i == _from) {
      if (_mode == _Mode.edge || (_to == null && _edge.value != 0)) return (_edge.value, 1.0);
      if (_to == null) return (0.0, 1.0);
      if (_mode == _Mode.tap) return (-_dir * 34 * q, 1 - q);
      return (-_dir * q * 0.3 * _width, 1 - Motion.smooth(0, 0.62, q));
    }
    if (i == _to) {
      if (_mode == _Mode.tap) return (_dir * 34 * (1 - q), q);
      return (_dir * (1 - q) * _width * 0.18, Motion.smooth(0.2, 0.95, q));
    }
    return (0.0, 0.0);
  }

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      gestures: <Type, GestureRecognizerFactory>{
        EpSwipeRecognizer: GestureRecognizerFactoryWithHandlers<EpSwipeRecognizer>(
          () => EpSwipeRecognizer(debugOwner: this),
          (r) => r
            ..onStart = _dragStart
            ..onUpdate = _dragUpdate
            ..onEnd = _dragEnd
            ..onCancel = _dragCancel,
        ),
      },
      child: AnimatedBuilder(
        animation: Listenable.merge([_q, _edge]),
        builder: (context, _) {
          final backdrop = widget.backdrop;
          final layers = <Widget>[
            if (backdrop != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: Opacity(opacity: _place(widget.backdropTab).$2.clamp(0.0, 1.0), child: backdrop),
                ),
              ),
          ];
          for (var i = 0; i < widget.children.length; i++) {
            final shown = i == _from || i == _to;
            final (x, o) = _place(i);
            layers.add(
              Positioned.fill(
                key: ValueKey<int>(i),
                child: Offstage(
                  offstage: !shown,
                  child: TickerMode(
                    enabled: shown,
                    child: IgnorePointer(
                      // Only the section that is (or is becoming) current takes touches.
                      ignoring: !((i == _from && _mode == _Mode.idle) || (i == _to && _mode == _Mode.tap)),
                      child: Opacity(
                        opacity: o.clamp(0.0, 1.0),
                        child: Transform.translate(offset: Offset(x, 0), child: widget.children[i]),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }
          return Stack(children: layers);
        },
      ),
    );
  }
}
