import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/sticker_pack.dart';
import '../../design/widgets.dart';

/// Shapes a sticker can be cut to.
enum StickerShape { circle, rounded, heart, burst, bubble }

/// The outline of [shape] inside [r].
Path stickerShapePath(StickerShape shape, Rect r) {
  switch (shape) {
    case StickerShape.circle:
      return Path()..addOval(r);
    case StickerShape.rounded:
      return Path()..addRRect(RRect.fromRectAndRadius(r, Radius.circular(r.shortestSide * 0.26)));
    case StickerShape.heart:
      Offset at(double x, double y) => Offset(r.left + r.width * x, r.top + r.height * y);
      final a = at(0.5, 0.94);
      final path = Path()..moveTo(a.dx, a.dy);
      void curve(Offset c1, Offset c2, Offset to) => path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, to.dx, to.dy);
      curve(at(0.16, 0.72), at(0.02, 0.5), at(0.04, 0.32));
      curve(at(0.06, 0.12), at(0.3, 0.04), at(0.42, 0.12));
      curve(at(0.46, 0.15), at(0.49, 0.19), at(0.5, 0.22));
      curve(at(0.51, 0.19), at(0.54, 0.15), at(0.58, 0.12));
      curve(at(0.7, 0.04), at(0.94, 0.12), at(0.96, 0.32));
      curve(at(0.98, 0.5), at(0.84, 0.72), a);
      return path..close();
    case StickerShape.burst:
      const points = 14;
      final c = r.center;
      final outer = r.shortestSide / 2;
      final inner = outer * 0.85;
      final path = Path();
      for (var i = 0; i < points * 2; i++) {
        final radius = i.isEven ? outer : inner;
        final angle = -math.pi / 2 + i * math.pi / points;
        final pt = c + Offset(math.cos(angle) * radius, math.sin(angle) * radius);
        if (i == 0) {
          path.moveTo(pt.dx, pt.dy);
        } else {
          path.lineTo(pt.dx, pt.dy);
        }
      }
      return path..close();
    case StickerShape.bubble:
      final body = Rect.fromLTWH(r.left, r.top + r.height * 0.06, r.width, r.height * 0.74);
      // Two outlines in one path: filled, they make one shape.
      return Path()
        ..addRRect(RRect.fromRectAndRadius(body, Radius.circular(body.height * 0.4)))
        ..moveTo(r.left + r.width * 0.24, body.bottom - 4)
        ..lineTo(r.left + r.width * 0.16, r.bottom - r.height * 0.04)
        ..lineTo(r.left + r.width * 0.46, body.bottom - 4)
        ..close();
  }
}

/// Paints a sticker's die-cut look: a white outline with a faint edge, so it
/// reads on light and dark chats alike, around a coloured shape.
class _CutPainter extends CustomPainter {
  const _CutPainter(this.shape, this.color);
  final StickerShape shape;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.shortestSide * 0.045;
    final path = stickerShapePath(shape, (Offset.zero & size).deflate(w + 1.5));
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0x24000000)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 2 + 2.5
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFFFFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 2
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_CutPainter old) => old.shape != shape || old.color != color;
}

class _Design {
  const _Design(this.color, this.ink, this.icon, this.word, this.tilt, this.shape, {this.mark = false});
  final Color color;
  final Color ink;
  final IconData? icon;
  final String word;
  final double tilt;
  final StickerShape shape;

  /// The EPISTO mark instead of an icon.
  final bool mark;
}

const _designs = <String, _Design>{
  'hi': _Design(Color(0xFFFFC857), Color(0xFF3B2A00), Icons.waving_hand_rounded, 'Hi!', -0.08, StickerShape.circle),
  'thanks': _Design(Color(0xFFFF7A70), Color(0xFFFFFFFF), Icons.favorite_rounded, 'Thanks', 0.06, StickerShape.rounded),
  'omw': _Design(Color(0xFF3FC1C9), Color(0xFF00363A), Icons.directions_run_rounded, 'On my way', -0.05, StickerShape.rounded),
  'haha': _Design(Color(0xFFFFE066), Color(0xFF3B2F00), null, 'HAHA', 0.07, StickerShape.bubble),
  'night': _Design(Color(0xFF4B4BB8), Color(0xFFFFF5CC), Icons.nightlight_round, 'Good night', -0.06, StickerShape.circle),
  'coffee': _Design(Color(0xFFC68B59), Color(0xFFFFFFFF), Icons.local_cafe_rounded, 'Coffee?', 0.05, StickerShape.rounded),
  'wow': _Design(Color(0xFFFF5DA2), Color(0xFFFFFFFF), Icons.auto_awesome_rounded, 'WOW', -0.07, StickerShape.burst),
  'okay': _Design(Color(0xFF7BD389), Color(0xFF053B12), Icons.check_rounded, 'Okay!', 0.06, StickerShape.circle),
  'study': _Design(Color(0xFF5BA8FF), Color(0xFFFFFFFF), Icons.menu_book_rounded, 'Study time', -0.04, StickerShape.rounded),
  'brb': _Design(Color(0xFFA29BFE), Color(0xFF221A5C), Icons.schedule_rounded, 'BRB', 0.08, StickerShape.circle),
  'yay': _Design(Color(0xFFFF9F43), Color(0xFFFFFFFF), Icons.celebration_rounded, 'Yay!', -0.06, StickerShape.burst),
  'miss': _Design(Color(0xFFFFB3C7), Color(0xFF5C0F27), null, 'Miss you', 0.05, StickerShape.rounded, mark: true),
};

/// One of EPISTO's own stickers, drawn at [size].
class EpistoSticker extends StatelessWidget {
  const EpistoSticker({super.key, required this.name, this.size = 120});
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final d = _designs[name];
    final label = '${stickerPack[name] ?? 'A'} sticker';
    if (d == null) {
      // A sticker from a newer EPISTO.
      return Semantics(
        label: label,
        child: SizedBox.square(dimension: size, child: Icon(Icons.emoji_emotions_outlined, size: size * 0.4, color: Theme.of(context).disabledColor)),
      );
    }
    final Widget art = d.mark
        ? EpistoMark(size: size * 0.34, outer: d.ink, inner: d.ink.withValues(alpha: 0.6), semanticLabel: '')
        : (d.icon == null ? const SizedBox.shrink() : Icon(d.icon, size: size * 0.34, color: d.ink));
    return Semantics(
      label: label,
      image: true,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: Transform.rotate(
          angle: d.tilt,
          child: CustomPaint(
            painter: _CutPainter(d.shape, d.color),
            child: Padding(
              padding: EdgeInsets.fromLTRB(size * 0.17, size * (d.shape == StickerShape.bubble ? 0.14 : 0.17), size * 0.17, size * (d.shape == StickerShape.bubble ? 0.3 : 0.17)),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (d.icon != null || d.mark) ...[art, SizedBox(height: size * 0.02)],
                    Text(
                      d.word,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: size * (d.icon == null && !d.mark ? 0.2 : 0.13),
                        fontWeight: FontWeight.w700,
                        height: 1.0,
                        letterSpacing: -0.2,
                        color: d.ink,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
