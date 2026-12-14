import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'motion.dart';
import 'tokens.dart';

/// Screens slide in from the right over the one before, which moves a
/// little to the left and dims; going back reverses it. A swipe to the right
/// from anywhere on a screen takes you back, the screen following your finger.
class EpPageTransitionsBuilder extends PageTransitionsBuilder {
  const EpPageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 440);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 400);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return _EpPageTransition(route: route, animation: animation, secondaryAnimation: secondaryAnimation, child: child);
  }
}

class _EpPageTransition extends StatefulWidget {
  const _EpPageTransition({required this.route, required this.animation, required this.secondaryAnimation, required this.child});
  final PageRoute<dynamic> route;
  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final Widget child;

  @override
  State<_EpPageTransition> createState() => _EpPageTransitionState();
}

class _EpPageTransitionState extends State<_EpPageTransition> {
  late CurvedAnimation _in;
  late CurvedAnimation _under;

  /// The navigator while a back swipe is under way.
  NavigatorState? _swiping;
  double _width = 1;

  @override
  void initState() {
    super.initState();
    _curves();
  }

  void _curves() {
    _in = CurvedAnimation(parent: widget.animation, curve: EpCurves.ease, reverseCurve: EpCurves.ease.flipped);
    _under = CurvedAnimation(parent: widget.secondaryAnimation, curve: EpCurves.ease, reverseCurve: EpCurves.ease.flipped);
  }

  @override
  void didUpdateWidget(_EpPageTransition old) {
    super.didUpdateWidget(old);
    if (old.animation != widget.animation || old.secondaryAnimation != widget.secondaryAnimation) {
      _in.dispose();
      _under.dispose();
      _curves();
    }
  }

  @override
  void dispose() {
    _in.dispose();
    _under.dispose();
    final nav = _swiping;
    _swiping = null;
    if (nav != null) {
      // Gone in the middle of a swipe: the navigator must not keep waiting.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (nav.mounted) nav.didStopUserGesture();
      });
    }
    super.dispose();
  }

  // The route's own controller, as the iOS-style back swipe uses it.
  // ignore: invalid_use_of_protected_member
  AnimationController? get _controller => widget.route.controller;

  bool _canSwipe() => widget.route.isCurrent && widget.route.popGestureEnabled && _controller != null;

  void _start(DragStartDetails d) {
    final nav = widget.route.navigator;
    if (nav == null || _controller == null) return;
    _width = math.max(1, context.size?.width ?? MediaQuery.sizeOf(context).width);
    _swiping = nav;
    nav.didStartUserGesture();
  }

  void _update(DragUpdateDetails d) {
    final c = _controller;
    if (_swiping == null || c == null) return;
    c.value = (c.value - (d.primaryDelta ?? 0) / _width).clamp(0.0, 1.0);
  }

  void _end(DragEndDetails d) => _finish(d.velocity.pixelsPerSecond.dx / 1000);

  void _cancel() => _finish(0, cancelled: true);

  /// Back if the screen went far enough or was flicked; otherwise it springs
  /// back. [v] is the finger's speed in pixels per millisecond.
  void _finish(double v, {bool cancelled = false}) {
    final nav = _swiping;
    final c = _controller;
    _swiping = null;
    if (nav == null || c == null) return;
    final dx = (1 - c.value) * _width;
    final back = !cancelled && (dx > _width * 0.3 || v > 0.35) && !(v < -0.2);
    final time = Motion.settle(back ? _width - dx : dx, v, 170, 340);
    if (back) {
      nav.pop();
      if (c.isAnimating) c.animateBack(0, duration: time, curve: EpCurves.settle);
    } else {
      c.animateTo(1, duration: time, curve: EpCurves.settle);
    }
    if (c.isAnimating) {
      late final AnimationStatusListener done;
      done = (status) {
        nav.didStopUserGesture();
        c.removeStatusListener(done);
      };
      c.addStatusListener(done);
    } else {
      nav.didStopUserGesture();
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final p = EpPalette.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    // While a finger moves the screen, it follows the finger exactly.
    final linear = widget.route.navigator?.userGestureInProgress ?? false;
    final a = linear ? widget.animation.value : _in.value;
    final s = linear ? widget.secondaryAnimation.value : _under.value;
    final moving = a < 1;
    return Transform.translate(
      offset: Offset((1 - a) * w - 0.28 * w * s, 0),
      child: DecoratedBox(
        decoration: moving
            ? BoxDecoration(boxShadow: [
                BoxShadow(color: p.hairline, offset: const Offset(-1, 0)),
                const BoxShadow(color: Color(0x24000000), offset: Offset(-12, 0), blurRadius: 32),
              ])
            : const BoxDecoration(),
        child: RawGestureDetector(
          gestures: <Type, GestureRecognizerFactory>{
            EpSwipeRecognizer: GestureRecognizerFactoryWithHandlers<EpSwipeRecognizer>(
              () => EpSwipeRecognizer(debugOwner: this, direction: 1, enabled: _canSwipe),
              (r) => r
                ..onStart = _start
                ..onUpdate = _update
                ..onEnd = _end
                ..onCancel = _cancel,
            ),
          },
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              widget.child,
              // The screen underneath dims while another slides over it.
              if (s > 0)
                Positioned.fill(
                  child: IgnorePointer(child: ColoredBox(color: Color.fromRGBO(0, 0, 0, s * (dark ? 0.42 : 0.16)))),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
