import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../app/config.dart';
import '../../design/tokens.dart';

/// The animated introduction: the EPISTO mark draws itself, the name rises
/// letter by letter, then three short pages explain what makes EPISTO
/// different. Every frame is computed from the time since the view opened,
/// so the whole sequence is one timeline. With the system's "remove
/// animations" setting it shows the final state straight away.
class IntroView extends StatefulWidget {
  const IntroView({super.key, required this.actions, this.notice, this.onClose, this.username});

  /// The buttons under the pages.
  final Widget actions;

  /// A line shown above the buttons (for example a problem to explain).
  final Widget? notice;

  /// When set, a close button is shown (the intro replayed from Settings).
  final VoidCallback? onClose;

  /// Shown in the first page's username chip.
  final String? username;

  @override
  State<IntroView> createState() => _IntroViewState();
}

// The timeline, in seconds.
const _pagesStart = 2.45;
const _autoAdvance = 5.6;
const _ease = Cubic(0.32, 0.72, 0, 1);
const _draw = Cubic(0.6, 0, 0.2, 1);
const _soft = Cubic(0.2, 0.8, 0.2, 1);

/// Progress of a segment that starts at [start] and lasts [dur] seconds.
double _seg(double t, double start, double dur, [Curve curve = Curves.linear]) {
  final x = ((t - start) / dur).clamp(0.0, 1.0);
  return curve.transform(x);
}

/// For curves that overshoot: the curve's value is not clamped.
double _over(double t, double start, double dur, Curve curve) {
  final x = ((t - start) / dur).clamp(0.0, 1.0);
  if (x <= 0) return 0;
  if (x >= 1) return 1;
  return curve.transform(x);
}

class _IntroViewState extends State<IntroView> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  double _now = 0;
  bool _still = false;

  int _page = 0;
  int? _prev;
  double _pageAt = _pagesStart;
  double _prevAt = 0;
  double _advancedAt = _pagesStart;
  int _dir = 1;

  double _drag = 0;
  bool _dragging = false;
  double _released = 0;
  double _releasedAt = -10;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _tick(Duration elapsed) {
    if (_still) {
      // Nothing moves: one frame is enough.
      _ticker.stop();
      setState(() {});
      return;
    }
    final t = elapsed.inMicroseconds / 1e6;
    if (!_still && !_dragging && t >= _pagesStart && t - _advancedAt >= _autoAdvance) {
      _show(_page + 1, 1, t);
    }
    setState(() => _now = t);
  }

  /// Seconds into the intro; far in the future when animations are off.
  double get _t => _still ? 1000 : _now;

  void _show(int i, int dir, [double? at]) {
    final t = at ?? _now;
    final next = (i % 3 + 3) % 3;
    if (next == _page) return;
    _prev = _page;
    _prevAt = _pageAt;
    _page = next;
    _pageAt = t;
    _advancedAt = t;
    _dir = dir;
  }

  void _onDragStart(DragStartDetails d) {
    _dragging = true;
    _drag = 0;
  }

  void _onDragUpdate(DragUpdateDetails d) => setState(() => _drag += d.delta.dx);

  void _onDragEnd(DragEndDetails d, double width) {
    final v = d.primaryVelocity ?? 0;
    final go = _drag.abs() > width * 0.18 || v.abs() > 500;
    setState(() {
      if (go) {
        final dir = (_drag != 0 ? _drag : -v) < 0 ? 1 : -1;
        _show(_page + dir, dir);
        _drag = 0;
      } else {
        _released = _drag;
        _releasedAt = _now;
        _drag = 0;
      }
      _dragging = false;
      _advancedAt = _now;
    });
  }

  /// The current page's horizontal offset from the finger (or springing back).
  double get _offset {
    if (_dragging) return _drag;
    if (_still) return 0;
    final back = _seg(_now, _releasedAt, 0.3, Curves.easeOutCubic);
    return _released * (1 - back);
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final t = _t;
    final pad = MediaQuery.paddingOf(context);
    return LayoutBuilder(builder: (context, box) {
      final h = box.maxHeight;
      final w = box.maxWidth;
      // The brand starts large near the middle and glides to the top.
      final brandTop = pad.top + 34;
      final dy = h * 0.42 - (brandTop + 22);
      final glide = _seg(t, 2.1, 0.95, const Cubic(0.65, 0, 0.2, 1));
      final stage = _seg(t, 2.5, 0.75, _ease);
      final foot = _seg(t, 2.65, 0.75, _ease);
      return Stack(
        children: [
          Positioned.fill(child: IgnorePointer(child: _Glow(t: t, color: p.ink))),
          Positioned.fill(
            child: Padding(
              padding: EdgeInsets.only(top: brandTop, bottom: pad.bottom),
              child: Column(
                children: [
                  Transform(
                    alignment: Alignment.topCenter,
                    origin: const Offset(0, 22),
                    transform: Matrix4.translationValues(0, dy * (1 - glide), 0)..multiply(Matrix4.diagonal3Values(2 - glide, 2 - glide, 1)),
                    child: _Brand(t: t),
                  ),
                  Expanded(
                    child: Opacity(
                      opacity: stage,
                      child: Transform.translate(
                        offset: Offset(0, 26 * (1 - stage)),
                        child: IgnorePointer(
                          ignoring: stage < 0.5,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onHorizontalDragStart: _onDragStart,
                            onHorizontalDragUpdate: _onDragUpdate,
                            onHorizontalDragEnd: (d) => _onDragEnd(d, w),
                            child: _stage(t, w),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Opacity(
                    opacity: foot,
                    child: Transform.translate(
                      offset: Offset(0, 26 * (1 - foot)),
                      child: IgnorePointer(
                        ignoring: foot < 0.5,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(EpSpace.xl, 0, EpSpace.xl, EpSpace.l),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _Dots(page: _page, onTap: (i) => setState(() => _show(i, i > _page ? 1 : -1))),
                              const SizedBox(height: 14),
                              if (widget.notice != null) ...[widget.notice!, const SizedBox(height: EpSpace.m)],
                              widget.actions,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (widget.onClose != null)
            Positioned(
              top: pad.top + 4,
              left: 4,
              child: IconButton(tooltip: 'Close', onPressed: widget.onClose, icon: Icon(Icons.close_rounded, color: p.ink)),
            ),
        ],
      );
    });
  }

  _SlideLayout? _layout;

  /// Where the picture and the words go, the same on every page: the words
  /// get the height of the longest page and keep one place, the picture
  /// scales to the space that is left, and the whole sits a little above
  /// the middle. Measured again only when the size or text scale changes.
  _SlideLayout _measure(BuildContext context, Size size) {
    final scaler = MediaQuery.textScalerOf(context);
    final key = '${size.width.round()}x${size.height.round()}@${scaler.scale(100).round()}';
    final cached = _layout;
    if (cached != null && cached.key == key) return cached;
    final compact = size.height < 430;
    final base = DefaultTextStyle.of(context).style;
    final title = base.merge(TextStyle(fontSize: compact ? 22 : 25, fontWeight: FontWeight.w700, letterSpacing: -0.4, height: 1.15));
    final body = base.merge(TextStyle(fontSize: compact ? 14 : 15, height: 1.45));
    final textWidth = math.min(size.width - 56, 320.0);
    double height(String text, TextStyle style) {
      final tp = TextPainter(text: TextSpan(text: text, style: style), textAlign: TextAlign.center, textDirection: TextDirection.ltr, textScaler: scaler)
        ..layout(maxWidth: textWidth);
      final h = tp.height;
      tp.dispose();
      return h;
    }

    var textHeight = 0.0;
    for (final page in _pages) {
      textHeight = math.max(textHeight, height(page.title, title) + 10 + height(page.body, body));
    }
    textHeight += 2; // rounding between measuring and drawing
    const gap = 18.0;
    final art = (size.height - textHeight - gap - 8 - 18).clamp(0.0, 226.0);
    final free = size.height - (art + gap + textHeight);
    return _layout = _SlideLayout(
      key: key,
      top: math.max(8.0, free * 0.45),
      scale: art / 226,
      gap: gap,
      textWidth: textWidth,
      textHeight: textHeight,
      title: title,
      body: body,
    );
  }

  Widget _stage(double t, double width) {
    return LayoutBuilder(builder: (context, box) {
      final layout = _measure(context, box.biggest);
      final children = <Widget>[];
      for (var k = 0; k < 3; k++) {
        if (k == _page) {
          final local = t - _pageAt;
          // The new page fades in once the old one has faded out (0.22 s),
          // so two texts never sit on top of each other.
          final fade = _still ? 1.0 : _seg(local, 0.2, 0.36, Curves.ease);
          final slide = _still ? 0.0 : 44.0 * _dir * (1 - _seg(local, 0, 0.6, _ease));
          final off = _offset;
          final dim = (1 - off.abs() / (width * 0.9)).clamp(0.25, 1.0);
          children.add(_Slide(
            key: ValueKey('page$k'),
            index: k,
            t: _still ? 1000 : local,
            layout: layout,
            opacity: fade * dim,
            artShift: slide + off,
            textShift: slide + off * 0.6,
            username: widget.username,
          ));
        } else if (k == _prev && !_still) {
          final local = t - _pageAt;
          if (local < 0.6) {
            final out = _seg(local, 0, 0.22, Curves.ease);
            final shift = -44.0 * _dir * _seg(local, 0, 0.6, _ease);
            children.add(_Slide(
              key: ValueKey('page$k'),
              index: k,
              t: t - _prevAt,
              layout: layout,
              opacity: 1 - out,
              artShift: shift,
              textShift: shift,
              username: widget.username,
            ));
          }
        }
      }
      return Stack(fit: StackFit.expand, children: children);
    });
  }
}

/// The measured geometry shared by the three pages.
class _SlideLayout {
  const _SlideLayout({
    required this.key,
    required this.top,
    required this.scale,
    required this.gap,
    required this.textWidth,
    required this.textHeight,
    required this.title,
    required this.body,
  });

  final String key;
  final double top;
  final double scale;
  final double gap;
  final double textWidth;
  final double textHeight;
  final TextStyle title;
  final TextStyle body;
}

/// A soft light behind the mark that rises with it.
class _Glow extends StatelessWidget {
  const _Glow({required this.t, required this.color});
  final double t;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final grow = _seg(t, 0, 1.8, Curves.easeOut);
    final settle = _seg(t, 1.8, 1.2, Curves.easeInOut);
    final opacity = grow * (1 - 0.25 * settle);
    return Opacity(
      opacity: opacity,
      child: Transform.translate(
        offset: Offset(0, -MediaQuery.sizeOf(context).height * 0.14 * settle),
        child: Transform.scale(
          scale: 0.7 + 0.3 * grow,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0, -0.2),
                radius: 0.75,
                colors: [color.withValues(alpha: 0.09), color.withValues(alpha: 0)],
                stops: const [0, 0.72],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The mark, the name and the tagline.
class _Brand extends StatelessWidget {
  const _Brand({required this.t});
  final double t;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final spacing = 13 - 8 * _seg(t, 0.95, 1.2, _soft);
    final tagIn = _seg(t, 1.5, 0.7, Curves.ease);
    final tagOut = _seg(t, 2.1, 0.35, Curves.ease);
    return Semantics(
      label: 'EPISTO',
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(dimension: 44, child: CustomPaint(painter: _MarkPainter(t: t, ink: p.ink, inner: p.secondary, glint: p.online))),
              const SizedBox(height: 12),
              ExcludeSemantics(
                child: Padding(
                  padding: EdgeInsets.only(left: spacing),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < 6; i++) _Letter(char: 'EPISTO'[i], t: _seg(t, 0.95 + i * 0.065, 0.65, _soft), gap: spacing, color: p.ink),
                    ],
                  ),
                ),
              ),
            ],
          ),
          Positioned(
            bottom: -24,
            child: Opacity(
              opacity: (tagIn * (1 - tagOut)).clamp(0.0, 1.0),
              child: Transform.translate(
                offset: Offset(0, 6 * (1 - tagIn)),
                child: Text(AppConfig.tagline, maxLines: 1, softWrap: false, style: TextStyle(fontSize: 11.5, color: p.secondary)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Letter extends StatelessWidget {
  const _Letter({required this.char, required this.t, required this.gap, required this.color});
  final String char;
  final double t;
  final double gap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    // Each letter rises into place and comes into focus (a gentle scale
    // rather than a blur filter, which some graphics drivers handle badly).
    final letter = Text(char, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: color, height: 1.2));
    return Padding(
      padding: EdgeInsets.only(right: gap),
      child: Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, 9 * (1 - t)),
          child: Transform.scale(scale: 1 + 0.35 * (1 - t), child: letter),
        ),
      ),
    );
  }
}

Path _arc(double x1, double y1, double x2, double y2, double r, {bool large = true, bool clockwise = false}) => Path()
  ..moveTo(x1, y1)
  ..arcToPoint(Offset(x2, y2), radius: Radius.circular(r), largeArc: large, clockwise: clockwise);

/// The first [fraction] of [path].
Path _partial(Path path, double fraction) {
  final out = Path();
  if (fraction <= 0) return out;
  for (final m in path.computeMetrics()) {
    out.addPath(m.extractPath(0, m.length * fraction.clamp(0.0, 1.0)), Offset.zero);
  }
  return out;
}

class _MarkPainter extends CustomPainter {
  _MarkPainter({required this.t, required this.ink, required this.inner, required this.glint});
  final double t;
  final Color ink;
  final Color inner;
  final Color glint;

  static final _outer = _arc(38.72, 32.5, 32.5, 38.72, 17);
  static final _inner = _arc(31.79, 28.5, 28.5, 31.79, 9);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 48);
    // A ring that pulses out once the mark is drawn.
    if (t >= 1.2 && t < 2.6) {
      final x = _seg(t, 1.2, 1.4, Curves.easeOut);
      canvas.drawCircle(
        const Offset(24, 24),
        17 * (0.7 + 1.3 * x),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..color = ink.withValues(alpha: 0.55 * (1 - x)),
      );
    }
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round;
    final i = _seg(t, 0.2, 0.7, _draw);
    if (i > 0.002) canvas.drawPath(_partial(_inner, i), stroke..color = inner);
    final o = _seg(t, 0.42, 0.85, _draw);
    if (o > 0.002) canvas.drawPath(_partial(_outer, o), stroke..color = ink);
    final dot = _over(t, 0.02, 0.55, const Cubic(0.3, 1.6, 0.5, 1));
    if (dot > 0) canvas.drawCircle(const Offset(24, 24), 2.6 * dot, Paint()..color = ink);
    // Green, as everywhere in EPISTO: someone is there.
    final g = _over(t, 1.22, 0.5, const Cubic(0.3, 1.7, 0.5, 1));
    if (g > 0) {
      final blink = t > 2.4 ? 1 - 0.55 * (0.5 - 0.5 * math.cos(2 * math.pi * (t - 2.4) / 2.6)) : 1.0;
      canvas.drawCircle(const Offset(36.1, 36.1), 2.3 * g, Paint()..color = glint.withValues(alpha: blink.clamp(0.0, 1.0)));
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.t != t || old.ink != ink;
}

class _Dots extends StatelessWidget {
  const _Dots({required this.page, required this.onTap});
  final int page;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < 3; i++)
          Semantics(
            container: true,
            button: true,
            selected: i == page,
            label: 'Intro page ${i + 1} of 3',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onTap(i),
              child: SizedBox(
                width: 30,
                height: 24,
                child: Center(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 400),
                    curve: _ease,
                    width: i == page ? 22 : 7,
                    height: 7,
                    decoration: BoxDecoration(color: i == page ? p.ink : p.border, borderRadius: BorderRadius.circular(4)),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

const _pages = [
  (
    title: 'No phone number. Ever.',
    body: 'Pick a username. People can also find you by your permanent Episto\u00a0ID.',
  ),
  (
    title: 'Your screen lock is the password.',
    body: 'Passkeys mean there’s nothing to leak or forget. Recovery codes keep you in if you lose your\u00a0phone.',
  ),
  (
    title: 'Interests, not contacts.',
    body: 'Meet people through what you love, never your address book. Chats, Stories, Notes and Circles in one quiet\u00a0place.',
  ),
];

class _Slide extends StatelessWidget {
  const _Slide({
    super.key,
    required this.index,
    required this.t,
    required this.layout,
    required this.opacity,
    required this.artShift,
    required this.textShift,
    this.username,
  });

  final int index;
  final double t; // seconds since this page started
  final _SlideLayout layout;
  final double opacity;
  final double artShift;
  final double textShift;
  final String? username;

  // Each picture's content, centred in its 250 × 226 box.
  static const _nudge = [22.0, 24.0, 0.0];

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final page = _pages[index];
    final art = switch (index) {
      0 => _NameArt(t: t, username: username),
      1 => _LockArt(t: t),
      _ => _PeopleArt(t: t),
    };
    final s = layout.scale;
    return Opacity(
      opacity: opacity.clamp(0.0, 1.0),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            top: layout.top,
            left: 0,
            right: 0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (s > 0.05)
                  Transform.translate(
                    offset: Offset(artShift, 0),
                    child: SizedBox(
                      width: 250 * s,
                      height: 226 * s,
                      child: FittedBox(
                        alignment: Alignment.topCenter,
                        child: SizedBox(
                          width: 250,
                          height: 226,
                          // A picture: it keeps its proportions whatever the text size setting.
                          child: MediaQuery.withNoTextScaling(
                            child: Transform.translate(offset: Offset(0, _nudge[index]), child: art),
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  const SizedBox.shrink(),
                SizedBox(height: s > 0.05 ? layout.gap : 0),
                Transform.translate(
                  offset: Offset(textShift, 0),
                  child: ConstrainedBox(
                    // At least as tall as the longest page, so headings line up.
                    constraints: BoxConstraints.tightFor(width: layout.textWidth).copyWith(minHeight: layout.textHeight),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(page.title, textAlign: TextAlign.center, style: layout.title.copyWith(color: p.ink)),
                        const SizedBox(height: 10),
                        Text(page.body, textAlign: TextAlign.center, style: layout.body.copyWith(color: p.secondary)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Page 1: a phone keypad dissolves into a username and an Episto ID.
class _NameArt extends StatelessWidget {
  const _NameArt({required this.t, this.username});
  final double t;
  final String? username;

  static const _keys = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '*', '0', '#'];
  static const _delay = [2, 1, 2, 1, 0, 1, 2, 1, 2, 3, 2, 3];
  static const _id = 'EPI-K41N-1N00';

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final chip = _over(t, 1.05, 0.55, const Cubic(0.3, 1.45, 0.5, 1));
    final card = _seg(t, 1.3, 0.55, _ease);
    const mono = TextStyle(fontFamily: 'monospace', fontSize: 19, fontWeight: FontWeight.w600, letterSpacing: 1, height: 1.2);
    final typed = t < 1.55 ? 0 : math.min(_id.length, ((t - 1.55) / 0.055).floor() + 1);
    final cursorOn = t >= 1.55 && t < 4.55 && ((t - 1.55) % 1.0) < 0.5;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          top: 4,
          left: 48,
          child: SizedBox(
            width: 154,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < 12; i++)
                  Builder(builder: (context) {
                    final out = _seg(t, 0.45 + _delay[i] * 0.07, 0.5, const Cubic(0.5, 0, 0.75, 0));
                    return Opacity(
                      opacity: 1 - out,
                      child: Transform.scale(
                        scale: 1 - 0.7 * out,
                        child: Container(
                          width: 46,
                          height: 38,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(12)),
                          child: Text(_keys[i], style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: p.secondary)),
                        ),
                      ),
                    );
                  }),
              ],
            ),
          ),
        ),
        Positioned(
          top: 40,
          left: 0,
          right: 0,
          child: Center(
            child: Opacity(
              opacity: chip.clamp(0.0, 1.0),
              child: Transform.scale(
                scale: 0.55 + 0.45 * chip,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                  decoration: BoxDecoration(color: p.ink, borderRadius: BorderRadius.circular(999)),
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: '@', style: TextStyle(color: p.ground.withValues(alpha: 0.5))),
                      TextSpan(text: username ?? 'yourname'),
                    ]),
                    maxLines: 1,
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.w600, color: p.ground, height: 1.2),
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: 116,
          left: 18,
          child: Opacity(
            opacity: card,
            child: Transform.translate(
              offset: Offset(0, 16 * (1 - card)),
              child: Container(
                width: 214,
                padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
                decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Your permanent Episto ID', style: TextStyle(fontSize: 11, color: p.secondary)),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_id.substring(0, typed), style: mono.copyWith(color: p.ink)),
                        Opacity(
                          opacity: cursorOn ? 1 : 0,
                          child: Container(width: 2, height: 18, margin: const EdgeInsets.only(left: 2), color: p.ink),
                        ),
                      ],
                    ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Page 2: the screen lock is scanned, the ring closes, recovery codes appear.
class _LockArt extends StatelessWidget {
  const _LockArt({required this.t});
  final double t;

  static const _codes = ['7K2Q-9MXD', 'H4TN-2WQP', 'R8VC-5JLA'];
  static const _tilt = [-6.0, 2.0, 7.0];

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          top: 0,
          left: 59,
          child: SizedBox.square(
            dimension: 132,
            child: CustomPaint(painter: _LockPainter(t: t, ink: p.ink, line: p.secondary, track: p.border)),
          ),
        ),
        Positioned(
          top: 150,
          // The codes may be a little wider than the picture, as in the model.
          left: -90,
          right: -90,
          child: Center(
            child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var k = 0; k < 3; k++)
                Builder(builder: (context) {
                  final x = _over(t, 2.15 + k * 0.1, 0.5, const Cubic(0.3, 1.35, 0.5, 1));
                  return Padding(
                    padding: EdgeInsets.only(right: k < 2 ? 6 : 0),
                    child: Opacity(
                      opacity: x.clamp(0.0, 1.0),
                      child: Transform.translate(
                        offset: Offset(0, 14 * (1 - x)),
                        child: Transform.rotate(
                          angle: _tilt[k] * math.pi / 180 * (1 - x),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                            decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(9)),
                            child: Text(_codes[k],
                                style: TextStyle(fontFamily: 'monospace', fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 0.5, height: 1, color: p.ink)),
                          ),
                        ),
                      ),
                    ),
                  );
                }),
            ],
          ),
          ),
        ),
      ],
    );
  }
}

class _LockPainter extends CustomPainter {
  _LockPainter({required this.t, required this.ink, required this.line, required this.track});
  final double t;
  final Color ink;
  final Color line;
  final Color track;

  static final Path _print = Path()
    ..addPath(_arc(48, 79, 52, 48, 20, large: false, clockwise: true), Offset.zero)
    ..addPath(_arc(58, 44, 86, 62, 20, large: false, clockwise: true)..lineTo(86, 70), Offset.zero)
    ..addPath(_arc(58, 84, 54, 68, 12, large: false, clockwise: true), Offset.zero)
    ..addPath(_arc(60, 56, 76, 64, 10, large: false, clockwise: true)..lineTo(76, 74), Offset.zero)
    ..addPath(Path()
      ..moveTo(66, 62)
      ..lineTo(66, 82), Offset.zero);

  static final Path _ring = Path()..addArc(Rect.fromCircle(center: const Offset(66, 66), radius: 56), -math.pi / 2, math.pi * 2 - 0.0001);

  static final Path _check = Path()
    ..moveTo(47, 67)
    ..lineTo(60, 80)
    ..lineTo(86, 52);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 132);
    canvas.drawCircle(const Offset(66, 66), 56, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = track);

    final fade = _seg(t, 1.75, 0.4, Curves.ease);
    canvas.drawPath(
      _print,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..color = line.withValues(alpha: 1 - 0.88 * fade),
    );

    // The scan line sweeps down across the print.
    final s = ((t - 0.35) / 1.25).clamp(0.0, 1.0);
    if (t > 0.35 && s < 1) {
      final a = s < 0.15 ? s / 0.15 * 0.85 : (s > 0.85 ? (1 - s) / 0.15 * 0.85 : 0.85);
      final y = 84 * Curves.easeInOut.transform(s);
      canvas.save();
      canvas.clipPath(Path()..addOval(Rect.fromCircle(center: const Offset(66, 66), radius: 42)));
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(30, 24 + y, 72, 3), const Radius.circular(1.5)), Paint()..color = ink.withValues(alpha: a));
      canvas.restore();
    }

    final ring = _seg(t, 1.45, 0.7, _draw);
    if (ring > 0.002) {
      canvas.drawPath(
        _partial(_ring, ring),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round
          ..color = ink,
      );
    }
    final check = _seg(t, 1.9, 0.45, _draw);
    if (check > 0.002) {
      canvas.drawPath(
        _partial(_check, check),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = ink,
      );
    }
  }

  @override
  bool shouldRepaint(_LockPainter old) => old.t != t || old.ink != ink;
}

/// Page 3: a person with a Story ring, their interests, and a little chat.
class _PeopleArt extends StatelessWidget {
  const _PeopleArt({required this.t});
  final double t;

  static const _chips = [('Books', -92.0, -34.0), ('Music', 90.0, -46.0), ('Film', -100.0, 40.0), ('Writing', 96.0, 30.0)];

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final ring = _seg(t, 0.2, 0.5);
    final spin = t > 0.2 ? ((t - 0.2) / 7) % 1.0 : 0.0;
    final dot = _over(t, 0.55, 0.5, const Cubic(0.3, 1.7, 0.5, 1));
    final blink = t > 1.2 ? 1 - 0.55 * (0.5 - 0.5 * math.cos(2 * math.pi * (t - 1.2) / 2.4)) : 1.0;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          top: 34,
          left: 83,
          child: SizedBox.square(
            dimension: 84,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: -6,
                  top: -6,
                  right: -6,
                  bottom: -6,
                  child: Opacity(
                    opacity: ring,
                    child: Transform.rotate(angle: spin * 2 * math.pi, child: CustomPaint(painter: _RingPainter(colors: [p.ink, p.secondary, p.border, p.ink]))),
                  ),
                ),
                Positioned.fill(
                  left: 4,
                  top: 4,
                  right: 4,
                  bottom: 4,
                  child: Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: p.raised),
                    child: Text('MP', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600, color: p.ink)),
                  ),
                ),
                Positioned(
                  right: 2,
                  bottom: 2,
                  child: Opacity(
                    opacity: blink.clamp(0.0, 1.0),
                    child: Transform.scale(
                      scale: dot.clamp(0.0, 2.0),
                      child: Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: p.online, border: Border.all(color: p.ground, width: 3)),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        for (var d = 0; d < _chips.length; d++)
          Builder(builder: (context) {
            final (label, x, y) = _chips[d];
            final start = 0.45 + d * 0.1;
            final come = _over(t, start, 0.7, const Cubic(0.3, 1.3, 0.5, 1));
            final bobStart = 1.3 + d * 0.4;
            final bob = t > bobStart ? -4 * (0.5 - 0.5 * math.cos(2 * math.pi * (t - bobStart) / 4)) : 0.0;
            return Positioned(
              left: 125 + x * come - 60,
              top: 76 + y * come + bob - 16,
              width: 120,
              height: 32,
              child: Center(
                child: Opacity(
                  opacity: come.clamp(0.0, 1.0),
                  child: Transform.scale(
                    scale: 0.4 + 0.6 * come,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                      decoration: BoxDecoration(color: p.ground, borderRadius: BorderRadius.circular(999), border: Border.all(color: p.border)),
                      child: Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: p.ink, height: 1.2)),
                    ),
                  ),
                ),
              ),
            );
          }),
        Positioned(
          left: 4,
          top: 150,
          child: _Bubble(t: _over(t, 1.2, 0.5, const Cubic(0.3, 1.3, 0.5, 1)), text: 'Reading tonight?', mine: false),
        ),
        Positioned(
          right: 4,
          top: 190,
          child: _Bubble(t: _over(t, 1.65, 0.5, const Cubic(0.3, 1.3, 0.5, 1)), text: 'Saving you a seat', mine: true),
        ),
      ],
    );
  }
}

/// The Story ring, its colour turning once around the circle. Drawn as short
/// solid arcs rather than with a sweep-gradient shader: at this size it looks
/// the same, and it keeps to the simplest drawing every graphics driver has.
class _RingPainter extends CustomPainter {
  _RingPainter({required this.colors});
  final List<Color> colors;

  static const _steps = 72;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(1.5);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    const step = 2 * math.pi / _steps;
    final spans = colors.length - 1;
    for (var i = 0; i < _steps; i++) {
      final at = (i + 0.5) / _steps * spans;
      final k = math.min(at.floor(), spans - 1);
      paint.color = Color.lerp(colors[k], colors[k + 1], at - k)!;
      // A hair of overlap, so no seam shows between neighbouring arcs.
      canvas.drawArc(rect, i * step, step + 0.012, false, paint);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => false;
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.t, required this.text, required this.mine});
  final double t;
  final String text;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return Opacity(
      opacity: t.clamp(0.0, 1.0),
      child: Transform.translate(
        offset: Offset(0, 10 * (1 - t)),
        child: Transform.scale(
          scale: 0.9 + 0.1 * t,
          alignment: mine ? Alignment.bottomRight : Alignment.bottomLeft,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
            decoration: BoxDecoration(
              color: mine ? p.bubbleOut : p.bubbleIn,
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(18),
                topRight: const Radius.circular(18),
                bottomLeft: Radius.circular(mine ? 18 : 6),
                bottomRight: Radius.circular(mine ? 6 : 18),
              ),
            ),
            child: Text(text, style: TextStyle(fontSize: 14, color: mine ? p.onBubbleOut : p.ink, height: 1.3)),
          ),
        ),
      ),
    );
  }
}
