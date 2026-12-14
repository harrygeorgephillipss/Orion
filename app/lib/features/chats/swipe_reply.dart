import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design/motion.dart';
import '../../design/tokens.dart';

/// Swipe a message to the right to reply to it: the message follows the
/// finger, a reply arrow grows beside it, the phone ticks once when it has
/// gone far enough, and it springs back when let go.
class SwipeToReply extends StatefulWidget {
  const SwipeToReply({super.key, required this.child, required this.onReply, this.enabled = true});
  final Widget child;
  final VoidCallback onReply;
  final bool enabled;

  @override
  State<SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<SwipeToReply> with SingleTickerProviderStateMixin {
  /// Far enough to reply.
  static const _reach = 56.0;
  static const _most = 84.0;

  late final AnimationController _back = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  final ValueNotifier<double> _x = ValueNotifier(0);
  double _dx = 0;
  double _from = 0;
  bool _armed = false;

  @override
  void initState() {
    super.initState();
    _back.addListener(() => _x.value = _from * (1 - EpCurves.springy.transform(_back.value)));
  }

  @override
  void dispose() {
    _back.dispose();
    _x.dispose();
    super.dispose();
  }

  void _start(DragStartDetails d) {
    _back.stop();
    _dx = _x.value / 0.6;
    _armed = _x.value >= _reach;
  }

  void _update(DragUpdateDetails d) {
    _dx += d.primaryDelta ?? 0;
    final x = (_dx * 0.6).clamp(0.0, _most);
    _x.value = x;
    if (x >= _reach && !_armed) {
      _armed = true;
      HapticFeedback.lightImpact();
    } else if (x < _reach - 10) {
      _armed = false;
    }
  }

  void _end(DragEndDetails d) => _release();

  void _cancel() => _release(cancelled: true);

  void _release({bool cancelled = false}) {
    final reply = !cancelled && _x.value >= _reach;
    _from = _x.value;
    _armed = false;
    _back.forward(from: 0);
    if (reply) widget.onReply();
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return RawGestureDetector(
      gestures: <Type, GestureRecognizerFactory>{
        EpSwipeRecognizer: GestureRecognizerFactoryWithHandlers<EpSwipeRecognizer>(
          // Not from the very edge of the screen: that swipe goes back.
          () => EpSwipeRecognizer(debugOwner: this, direction: 1, minStartX: 28, enabled: () => widget.enabled),
          (r) => r
            ..onStart = _start
            ..onUpdate = _update
            ..onEnd = _end
            ..onCancel = _cancel,
        ),
      },
      child: ValueListenableBuilder<double>(
        valueListenable: _x,
        builder: (context, x, child) {
          final k = (x / _reach).clamp(0.0, 1.0);
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Transform.translate(offset: Offset(x, 0), child: child),
              if (x > 0.5)
                Positioned(
                  left: x - 38,
                  top: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    child: Center(
                      child: Opacity(
                        opacity: k,
                        child: Transform.scale(
                          scale: 0.6 + 0.4 * k,
                          child: Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(color: p.raised, shape: BoxShape.circle),
                            child: Icon(Icons.reply_rounded, size: 18, color: p.ink),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
        child: widget.child,
      ),
    );
  }
}
