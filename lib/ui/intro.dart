import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

/// EIDOS's first seconds, drawn live rather than played as a video.
///
/// Everything here follows the reference animation (EIDOS_intro.mp4) move
/// for move, in its own 1080 × 2340 frame scaled to cover the screen: a
/// point of light swells at the crescent's tail and travels round drawing the
/// crescent; the face draws itself stroke by stroke in the reference's order
/// (assets/intro/reveal.png holds, for every pixel of the mark, the frame it
/// appeared in, and [StrokeReveal] draws them in that order); the lines flare
/// and settle while the picture rises; the
/// letters rise one by one out of soft focus; the rule opens from the centre
/// and the Greek word rises under it. All timings were measured from the
/// reference. Then the mark and the name glide into the header while the app
/// settles in around them. There is no skip: it is the opening of the app.

/// Where the intro is.
enum IntroPhase { playing, handoff, done }

/// The current intro phase. Done when there is no intro.
final ValueNotifier<IntroPhase> introPhase = ValueNotifier<IntroPhase>(IntroPhase.done);

/// Seconds since the hand-off began, for the app's own entrance
/// ([IntroReveal]). Negative while the intro is drawing; [kIntroIdle] when no
/// entrance is running, so everything simply shows.
final ValueNotifier<double> introClock = ValueNotifier<double>(kIntroIdle);
const double kIntroIdle = 1e6;

/// Seconds into the drawing (for tests).
final ValueNotifier<double> introTime = ValueNotifier<double>(0);

/// The header's mark and name, where the intro's mark and name come to rest.
final GlobalKey headerMarkKey = GlobalKey(debugLabel: 'header mark');
final GlobalKey headerWordKey = GlobalKey(debugLabel: 'header word');

/// The intro's canvas (tests capture it).
final GlobalKey introCanvasKey = GlobalKey(debugLabel: 'intro canvas');

/// The header sizes: the intro's own pictures, made at the header's size for
/// each screen density (assets/header), so they land exactly and are never
/// shrunk a long way at draw time.
const Size kHeaderMarkSize = Size(30 * 512 / 559, 30);
const Size kHeaderWordSize = Size(12 * 532 / 97, 12);

// ---------------------------------------------------------------- geometry
const double _vw = 1080, _vh = 2340;
const Rect kIntroMarkBox = Rect.fromLTWH(194, 560, 690, 754);
const Rect kIntroWordBox = Rect.fromLTWH(271, 1422, 532, 97);
const Rect _markLocal = Rect.fromLTWH(0, 0, 690, 754);

/// While it draws, the picture sits this much lower, then rises.
const double _rise = 117;

/// Each letter's place in the name: left edge and width.
const List<(double, double)> _letterBoxes = [(9, 65), (125, 32), (206, 82), (340, 84), (476, 49)];

/// The moments of the intro, in seconds, measured from the reference.
abstract final class IntroTimeline {
  static const dot = (0.07, 0.33);
  static const dotOut = (1.62, 2.05);
  static const glowUp = (2.42, 2.74);
  static const glowDown = (3.0, 3.95);
  static const light = (2.2, 3.75);
  static const rise = (2.88, 3.68);
  static const letters = <(double, double)>[(2.92, 0.5), (2.98, 0.48), (3.0, 0.6), (3.12, 0.6), (3.24, 0.6)];
  static const line = (3.78, 4.4);
  static const greek = (4.02, 4.66);

  /// The finished picture holds until here, then the hand-off.
  static const handoff = 6.0;

  /// From here on every stroke is shown (the halo arrives with the flare).
  static const allStrokes = 2.45;
}

/// The hand-off, in seconds after it begins.
abstract final class IntroGlide {
  static const fade = 0.42;
  static const markDelay = 0.2;
  static const wordDelay = 0.28;
  static const duration = 1.25;
  static const end = wordDelay + duration + 0.04;

  /// The app's entrance has finished by here.
  static const settle = 2.25;
}

/// Across and up/scale run on different easings, so the path bends with no
/// corner and the speed never jumps.
const Cubic _glideX = Cubic(0.55, 0, 0.2, 1);
const Cubic _glideY = Cubic(0.33, 0.02, 0.12, 1);
const Cubic _fadeCurve = Cubic(0.4, 0, 0.2, 1);
const Cubic _settleCurve = Cubic(0.22, 1, 0.36, 1);

/// Where the point of light is (mark coordinates), measured frame by frame.
const List<List<double>> _path = [
  [0.333, 318, 650], [0.367, 318, 650], [0.4, 317, 650], [0.433, 316, 650], [0.467, 314, 650], [0.5, 311, 649],
  [0.533, 304, 647], [0.567, 295, 645], [0.6, 282, 641], [0.633, 266, 636], [0.667, 248, 629], [0.7, 226, 618],
  [0.733, 201, 604], [0.767, 175, 586], [0.8, 143, 560], [0.833, 113, 528], [0.867, 83, 486], [0.9, 58, 434],
  [0.933, 42, 373], [0.967, 42, 304], [1.0, 64, 230], [1.033, 108, 158], [1.067, 173, 98], [1.1, 247, 59],
  [1.133, 319, 40], [1.167, 386, 38], [1.2, 445, 48], [1.233, 496, 66], [1.267, 539, 91], [1.3, 573, 118],
  [1.333, 599, 146], [1.367, 618, 173], [1.4, 633, 198], [1.433, 644, 220], [1.467, 651, 238], [1.5, 656, 255],
  [1.533, 660, 266], [1.567, 662, 276], [1.6, 664, 284], [1.633, 664, 288], [1.667, 665, 291], [1.7, 665, 294],
];

double _clamp01(double x) => x < 0 ? 0 : (x > 1 ? 1 : x);
double _pr(double t, (double, double) r) => _clamp01((t - r.$1) / (r.$2 - r.$1));

/// easeInOutCubic.
double _io(double x) {
  if (x < 0.5) return 4 * x * x * x;
  final y = -2 * x + 2;
  return 1 - y * y * y / 2;
}

/// easeOutCubic.
double _out(double x) {
  final y = 1 - x;
  return 1 - y * y * y;
}

/// The point of light at [t] seconds, in mark coordinates.
Offset introPathAt(double t) {
  final first = _path.first;
  if (t <= first[0]) return Offset(first[1], first[2]);
  for (var i = 1; i < _path.length; i++) {
    final b = _path[i];
    if (t <= b[0]) {
      final a = _path[i - 1];
      final f = (t - a[0]) / (b[0] - a[0]);
      return Offset(a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f);
    }
  }
  final last = _path.last;
  return Offset(last[1], last[2]);
}

/// A box of the reference frame, on a screen of [size] that the frame covers.
Rect introCover(Size size, Rect box) {
  final k = math.max(size.width / _vw, size.height / _vh);
  final ox = (size.width - _vw * k) / 2, oy = (size.height - _vh * k) / 2;
  return Rect.fromLTWH(ox + box.left * k, oy + box.top * k, box.width * k, box.height * k);
}

/// How much of a pixel drawn at frame [drawnAt] shows when the drawing is
/// at frame [f] (thirtieths of a second): each stroke arrives with a
/// two-frame soft front.
double introRevealAlpha(double f, int drawnAt) => _clamp01((f - drawnAt) / 2 + 0.5);

/// The mark drawn stroke by stroke, as in the reference: every pixel appears
/// at the frame it appeared in the video. Only the pixels at the drawing
/// front change from one frame to the next. The result is uploaded as an
/// ordinary picture, which every phone's graphics engine draws the same way
/// (a GPU mask did not behave the same on every renderer).
@visibleForTesting
class StrokeReveal {
  StrokeReveal(this.width, this.height, Uint8List alpha, Uint8List drawnAt)
      : _alpha = alpha,
        _at = drawnAt,
        pixels = Uint8List(width * height * 4) {
    // The mark's pixels that the reference drew, in the order it drew them
    // (a counting sort by frame). The halo (255) arrives with the flare.
    final count = List<int>.filled(256, 0);
    var n = 0;
    for (var p = 0; p < width * height; p++) {
      if (alpha[p] > 0 && drawnAt[p] < 255) {
        count[drawnAt[p]]++;
        n++;
      }
    }
    final next = List<int>.filled(256, 0);
    for (var k = 1; k < 256; k++) {
      next[k] = next[k - 1] + count[k - 1];
    }
    final order = Int32List(n);
    for (var p = 0; p < width * height; p++) {
      if (alpha[p] > 0 && drawnAt[p] < 255) order[next[drawnAt[p]]++] = p;
    }
    _order = order;
  }

  /// From the decoded mark and its timing map (the same size).
  static Future<StrokeReveal?> fromImages(ui.Image mark, ui.Image timing) async {
    final m = await mark.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
    final r = await timing.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (m == null || r == null || mark.width != timing.width || mark.height != timing.height) return null;
    final mb = m.buffer.asUint8List(m.offsetInBytes, m.lengthInBytes);
    final rb = r.buffer.asUint8List(r.offsetInBytes, r.lengthInBytes);
    final n = mark.width * mark.height;
    final alpha = Uint8List(n), at = Uint8List(n);
    for (var p = 0; p < n; p++) {
      alpha[p] = mb[p * 4 + 3];
      at[p] = rb[p * 4];
    }
    return StrokeReveal(mark.width, mark.height, alpha, at);
  }

  final int width;
  final int height;
  final Uint8List _alpha;
  final Uint8List _at;
  late final Int32List _order;
  int _done = 0;

  /// The drawing so far: white, premultiplied RGBA.
  final Uint8List pixels;

  /// Pixels the reference drew (the halo excepted).
  int get strokePixels => _order.length;

  /// Moves the drawing on to frame [f]. True when a pixel changed.
  bool advance(double f) {
    var changed = false;
    while (_done < _order.length && _at[_order[_done]] <= f - 1) {
      final p = _order[_done++];
      _set(p, _alpha[p]);
      changed = true;
    }
    for (var j = _done; j < _order.length; j++) {
      final p = _order[j];
      final at = _at[p];
      if (at >= f + 1) break;
      _set(p, (_alpha[p] * introRevealAlpha(f, at)).round());
      changed = true;
    }
    return changed;
  }

  void _set(int p, int a) {
    final i = p * 4;
    pixels[i] = a;
    pixels[i + 1] = a;
    pixels[i + 2] = a;
    pixels[i + 3] = a;
  }
}

class _IntroImages {
  _IntroImages(this.all);
  final List<ui.Image> all;

  ui.Image get mark => all[0];
  ui.Image get reveal => all[1];
  ui.Image get glow => all[2];
  ui.Image get light => all[3];
  ui.Image get word => all[4];
  ui.Image get greek => all[5];
  ui.Image letter(int i) => all[6 + i];
  ui.Image soft(int i) => all[11 + i];

  static const _names = [
    'mark', 'reveal', 'glow', 'light', 'word', 'greek', //
    'l0', 'l1', 'l2', 'l3', 'l4', 'l0b', 'l1b', 'l2b', 'l3b', 'l4b',
  ];

  static Future<_IntroImages> load() async {
    Future<ui.Image> one(String name) async {
      final data = await rootBundle.load('assets/intro/$name.png');
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      final frame = await codec.getNextFrame();
      codec.dispose();
      return frame.image;
    }

    return _IntroImages(await Future.wait(_names.map(one)));
  }

  void dispose() {
    for (final i in all) {
      i.dispose();
    }
  }
}

/// The intro's pictures and its stroke order, ready to play.
class _Prepared {
  _Prepared(this.images, this.strokes);
  final _IntroImages images;
  final StrokeReveal? strokes;
}

Future<_Prepared> _prepare() async {
  final images = await _IntroImages.load();
  StrokeReveal? strokes;
  try {
    strokes = await StrokeReveal.fromImages(images.mark, images.reveal).timeout(const Duration(seconds: 3));
  } catch (e) {
    debugPrint('EIDOS intro: strokes appear at once ($e)');
  }
  return _Prepared(images, strokes);
}

Future<_Prepared>? _preloaded;

/// Starts loading the intro's pictures early (from main, while the data
/// opens). The intro takes them over; if it is switched off they are
/// released.
void preloadIntro() {
  _preloaded ??= _prepare();
}

Rect _src(ui.Image i) => Rect.fromLTWH(0, 0, i.width.toDouble(), i.height.toDouble());

/// Every intro picture (except the light wash) has this many transparent
/// pixels around it.
const int _pad = 4;

/// Draws [img] so that its content (inside the margin) fills [box], clipped
/// to [box]. Some renderers leave a faint line where a picture's rectangle
/// ends (the Android emulator does); here that edge lies outside the clip.
void _drawPicture(Canvas c, ui.Image img, Rect box, Paint paint) {
  final sx = box.width / (img.width - 2 * _pad), sy = box.height / (img.height - 2 * _pad);
  c.save();
  c.clipRect(box);
  c.drawImageRect(
    img,
    _src(img),
    Rect.fromLTRB(box.left - _pad * sx, box.top - _pad * sy, box.right + _pad * sx, box.bottom + _pad * sy),
    paint,
  );
  c.restore();
}

Paint _alpha(double a, {FilterQuality q = FilterQuality.medium}) => Paint()
  ..color = Color.fromRGBO(255, 255, 255, _clamp01(a))
  ..filterQuality = q;

/// Plays the intro over [child] (the whole app) when [enabled]. The app is
/// built underneath from the start, so the hand-off can find the header.
class IntroHost extends StatefulWidget {
  const IntroHost({super.key, required this.enabled, required this.child, this.reduceMotion, this.blocked});

  final bool enabled;
  final Widget child;

  /// Overrides the platform's reduce-motion setting (tests).
  final bool? reduceMotion;

  /// True when the header cannot be shown (the app is locked): the intro
  /// then fades instead of gliding.
  final bool Function()? blocked;

  @override
  State<IntroHost> createState() => _IntroHostState();
}

class _IntroHostState extends State<IntroHost> with SingleTickerProviderStateMixin {
  static const _appKey = ValueKey<String>('eidos-app');

  _IntroImages? _img;
  Ticker? _ticker;
  final ValueNotifier<int> _frame = ValueNotifier<int>(0);
  bool _gone = false;
  bool _platformReduce = false;
  bool _reduced = false;
  Color _tint = Colors.white;

  /// Seconds into the drawing; the drawing starts late with reduced motion.
  double _t = 0;
  double _start = 0;

  /// Ticker seconds when the hand-off began, and seconds since.
  double? _handoffAt;
  double _e = 0;

  /// Glide into the header (false: fade where it stands).
  bool _fly = false;
  Rect? _markTo, _wordTo;

  /// The stroke-by-stroke drawing and its latest uploaded picture.
  StrokeReveal? _rev;
  ui.Image? _revImg;
  bool _revBusy = false;
  bool _revDirty = false;
  double _revAt = -1;
  Timer? _watchdog;

  @override
  void initState() {
    super.initState();
    // Pictures loaded early are taken over here, once.
    final early = _preloaded;
    _preloaded = null;
    if (!widget.enabled) {
      _gone = true;
      introPhase.value = IntroPhase.done;
      introClock.value = kIntroIdle;
      early?.then((p) => p.images.dispose(), onError: (Object _) {});
      return;
    }
    introPhase.value = IntroPhase.playing;
    introClock.value = -1;
    introTime.value = 0;
    // However the phone behaves, the app is never kept waiting behind a
    // black screen: if the intro cannot start, it is skipped.
    _watchdog = Timer(const Duration(seconds: 6), () {
      if (_ticker == null && !_gone) {
        debugPrint('EIDOS intro skipped: its pictures took too long');
        _finish();
      }
    });
    (early ?? _prepare()).then((p) {
      _watchdog?.cancel();
      final img = p.images;
      if (!mounted || _gone) {
        img.dispose();
        return;
      }
      _rev = p.strokes;
      setState(() => _img = img);
      _reduced = widget.reduceMotion ?? _platformReduce;
      _start = _reduced ? IntroTimeline.handoff - 0.7 : 0;
      _ticker = createTicker(_tick)..start();
    }, onError: (Object e) {
      _watchdog?.cancel();
      debugPrint('EIDOS intro skipped: $e');
      _finish();
    });
  }

  void _tick(Duration elapsed) {
    final s = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    if (_handoffAt == null) {
      _t = math.min(_start + s, IntroTimeline.handoff);
      introTime.value = _t;
      _drawStrokes();
      if (_start + s >= IntroTimeline.handoff) _beginHandoff(s);
    }
    final at = _handoffAt;
    if (at != null) {
      _e = s - at;
      if (_fly) {
        introClock.value = _e;
        if (introPhase.value != IntroPhase.done && _e >= IntroGlide.end) {
          // Landed: the header's own mark takes over, and touches reach the
          // app while its entrance finishes.
          introPhase.value = IntroPhase.done;
          setState(() {});
        }
        if (_e >= IntroGlide.settle) {
          _finish();
          return;
        }
      } else if (_e >= _fadeFor) {
        _finish();
        return;
      }
    }
    _frame.value++;
  }

  double get _fadeFor => _reduced ? 0.3 : IntroGlide.fade;

  /// Advances the stroke-by-stroke drawing and uploads it when it changed;
  /// one upload at a time, always the newest drawing.
  void _drawStrokes() {
    final rev = _rev;
    if (rev == null) return;
    if (_t >= IntroTimeline.allStrokes) {
      // From here the finished mark is drawn directly.
      _rev = null;
      _revImg?.dispose();
      _revImg = null;
      return;
    }
    final f = _t * 30;
    if (f > 3 && rev.advance(f)) _revDirty = true;
    // At most one upload per frame of the reference (1/30 s).
    if (!_revDirty || _revBusy || _t - _revAt < 1 / 30) return;
    _revAt = _t;
    _revDirty = false;
    _revBusy = true;
    ui.decodeImageFromPixels(Uint8List.fromList(rev.pixels), rev.width, rev.height, ui.PixelFormat.rgba8888, (pic) {
      _revBusy = false;
      if (!mounted || _gone || _rev == null) {
        pic.dispose();
        return;
      }
      _revImg?.dispose();
      _revImg = pic;
      _frame.value++;
    });
  }

  void _beginHandoff(double s) {
    _handoffAt = s;
    _markTo = _target(headerMarkKey);
    _wordTo = _target(headerWordKey);
    final blocked = widget.blocked?.call() ?? false;
    _fly = !_reduced && !blocked && _markTo != null && _wordTo != null && _headerShowing();
    if (_fly) {
      introPhase.value = IntroPhase.handoff;
    } else {
      // Fade where it stands: the app (or the lock screen) shows at once,
      // and the header's own mark crossfades with the intro's.
      introPhase.value = IntroPhase.done;
      introClock.value = kIntroIdle;
    }
    if (mounted) setState(() {});
  }

  /// The header is on the first screen; a screen opened over it hides it.
  bool _headerShowing() {
    final c = headerMarkKey.currentContext;
    if (c == null) return false;
    return !(Navigator.maybeOf(c)?.canPop() ?? false);
  }

  /// Where [key]'s widget is, in the intro's own coordinates.
  Rect? _target(GlobalKey key) {
    final box = key.currentContext?.findRenderObject();
    final me = introCanvasKey.currentContext?.findRenderObject();
    if (box is! RenderBox || me is! RenderBox || !box.attached || !me.attached || !box.hasSize) return null;
    return me.globalToLocal(box.localToGlobal(Offset.zero)) & box.size;
  }

  void _finish() {
    _ticker?.stop();
    introPhase.value = IntroPhase.done;
    introClock.value = kIntroIdle;
    if (!mounted) return;
    setState(() => _gone = true);
    final img = _img, rev = _revImg;
    _img = null;
    _revImg = null;
    _rev = null;
    // After this frame: the canvas is gone before the images are released.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      img?.dispose();
      rev?.dispose();
    });
  }

  @override
  void dispose() {
    _watchdog?.cancel();
    _ticker?.dispose();
    _frame.dispose();
    _img?.dispose();
    _revImg?.dispose();
    if (introPhase.value != IntroPhase.done) {
      introPhase.value = IntroPhase.done;
      introClock.value = kIntroIdle;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _platformReduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _tint = Theme.of(context).colorScheme.onSurface;
    return Stack(fit: StackFit.expand, children: [
      KeyedSubtree(key: _appKey, child: widget.child),
      if (!_gone) Positioned.fill(child: _overlay()),
    ]);
  }

  Widget _overlay() {
    final settled = _handoffAt != null && (!_fly || introPhase.value == IntroPhase.done);
    Widget canvas = ExcludeSemantics(
      child: RepaintBoundary(
        key: introCanvasKey,
        child: CustomPaint(painter: _IntroPainter(this, repaint: _frame), size: Size.infinite),
      ),
    );
    // While the intro holds the screen it takes every touch; once the mark
    // has landed, touches go to the app while its entrance finishes.
    canvas = IgnorePointer(ignoring: settled, child: canvas);
    if (_handoffAt != null) return canvas;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Color(0x00000000),
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Color(0xFF000000),
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: canvas,
    );
  }

  // ------------------------------------------------------------- painting

  void _paint(Canvas canvas, Size size) {
    final img = _img;
    final full = Offset.zero & size;
    if (img == null) {
      if (!_gone) canvas.drawRect(full, Paint()..color = const Color(0xFF000000));
      return;
    }
    final handoff = _handoffAt != null;
    final stage = handoff ? 1 - _fadeCurve.transform(_clamp01(_e / _fadeFor)) : 1.0;
    if (stage > 0) {
      final group = stage < 1;
      if (group) canvas.saveLayer(full, Paint()..color = Color.fromRGBO(255, 255, 255, stage));
      canvas.drawRect(full, Paint()..color = const Color(0xFF000000));
      final k = math.max(size.width / _vw, size.height / _vh);
      canvas.save();
      canvas.translate((size.width - _vw * k) / 2, (size.height - _vh * k) / 2);
      canvas.scale(k);
      _paintStage(canvas, img, _t, withName: !(handoff && _fly));
      canvas.restore();
      if (group) canvas.restore();
    }
    if (handoff && _fly && introPhase.value != IntroPhase.done) _paintGlide(canvas, size, img);
  }

  void _paintStage(Canvas c, _IntroImages img, double t, {required bool withName}) {
    // A faint wash of light across the screen.
    final la = 0.1 * _io(_pr(t, IntroTimeline.light));
    if (la > 0.0005) {
      // light.png keeps its alpha ten times stronger, for precision.
      c.drawImageRect(img.light, _src(img.light), const Rect.fromLTWH(0, 0, _vw, _vh), _alpha(la));
    }
    if (withName) {
      // The picture, which rises to make room for the name.
      c.save();
      c.translate(kIntroMarkBox.left, kIntroMarkBox.top + _rise * (1 - _io(_pr(t, IntroTimeline.rise))));
      _paintMark(c, img, t);
      c.restore();
      _paintLetters(c, img, t);
    }
    // The rule opens from its centre.
    final r = _io(_pr(t, IntroTimeline.line));
    if (r > 0.001) {
      final w = 190 * r;
      final rect = Rect.fromLTWH(445 + 95 - w / 2, 1578, w, 3);
      c.drawRect(
        rect,
        Paint()
          ..shader = ui.Gradient.linear(
            rect.centerLeft,
            rect.centerRight,
            const [Color(0x00FFFFFF), Color(0x8CFFFFFF), Color(0x8CFFFFFF), Color(0x00FFFFFF)],
            const [0, 0.3, 0.7, 1],
          ),
      );
    }
    // The Greek word rises under it.
    final g = _pr(t, IntroTimeline.greek);
    if (g > 0) {
      _drawPicture(c, img.greek, Rect.fromLTWH(460, 1600 + 30 * (1 - _out(g)), 160, 100), _alpha(1 - (1 - g) * (1 - g)));
    }
  }

  void _paintMark(Canvas c, _IntroImages img, double t) {
    // The flare of light along every line, settling to a soft glow.
    final ga = t < IntroTimeline.glowUp.$1
        ? 0.0
        : t < IntroTimeline.glowDown.$1
            ? _out(_pr(t, IntroTimeline.glowUp))
            : 1 - 0.68 * _io(_pr(t, IntroTimeline.glowDown));
    if (ga > 0.001) _drawPicture(c, img.glow, _markLocal, _alpha(ga));
    // The crescent and the face, in the order they were drawn.
    final drawn = _revImg;
    if (t >= IntroTimeline.allStrokes) {
      _drawPicture(c, img.mark, _markLocal, _alpha(1));
    } else if (drawn != null) {
      _drawPicture(
        c,
        drawn,
        _markLocal,
        Paint()
          // The drawing is white either way the phone reads its pixels.
          ..colorFilter = const ColorFilter.mode(Color(0xFFFFFFFF), BlendMode.srcIn)
          ..filterQuality = FilterQuality.medium,
      );
    }
    // The point of light that draws them.
    final grow = math.pow(_pr(t, IntroTimeline.dot), 0.7).toDouble();
    final a = grow * (1 - _io(_pr(t, IntroTimeline.dotOut)));
    if (a > 0.001) {
      final p = introPathAt(t);
      final r = 75 * (0.6 + 0.4 * grow);
      Color w(double o) => Color.fromRGBO(255, 255, 255, o * a);
      c.drawCircle(
        p,
        r,
        Paint()
          ..shader = ui.Gradient.radial(
            p,
            r,
            [w(0.95), w(0.95), w(0.62), w(0.28), w(0.12), w(0.04), w(0)],
            const [0, 4 / 75, 9 / 75, 20 / 75, 40 / 75, 58 / 75, 1],
          ),
      );
    }
  }

  void _paintLetters(Canvas c, _IntroImages img, double t) {
    for (var i = 0; i < 5; i++) {
      final (at, len) = IntroTimeline.letters[i];
      final p = _pr(t, (at, at + len));
      if (p <= 0) continue;
      // Each letter rises out of soft focus.
      final v = 1 - (1 - p) * (1 - p), sharp = p * p * (3 - 2 * p), dy = 30 * (1 - _out(p));
      final (x, w) = _letterBoxes[i];
      final left = kIntroWordBox.left + x, top = kIntroWordBox.top + dy;
      final soft = v * (1 - sharp), crisp = v * sharp;
      if (soft > 0.002) _drawPicture(c, img.soft(i), Rect.fromLTWH(left - 12, top - 12, w + 24, 121), _alpha(soft));
      if (crisp > 0.002) _drawPicture(c, img.letter(i), Rect.fromLTWH(left, top, w, 97), _alpha(crisp));
    }
  }

  void _paintGlide(Canvas c, Size size, _IntroImages img) {
    // The header can move (a rotation); follow it.
    _markTo = _target(headerMarkKey) ?? _markTo;
    _wordTo = _target(headerWordKey) ?? _wordTo;
    final markTo = _markTo, wordTo = _wordTo;
    if (markTo == null || wordTo == null) return;
    final fade = _fadeCurve.transform(_clamp01(_e / IntroGlide.fade));
    final mark = _glide(introCover(size, kIntroMarkBox), markTo, _e - IntroGlide.markDelay);
    final word = _glide(introCover(size, kIntroWordBox), wordTo, _e - IntroGlide.wordDelay);
    // The settled glow leaves with the dark.
    final ga = 0.32 * (1 - fade);
    if (ga > 0.002) _drawPicture(c, img.glow, mark, _alpha(ga));
    // White on the intro's black, turning to the header's colour as the app
    // shows through.
    final tint = Paint()
      ..colorFilter = ColorFilter.mode(Color.lerp(const Color(0xFFFFFFFF), _tint, fade)!, BlendMode.srcIn)
      ..filterQuality = FilterQuality.medium;
    _drawPicture(c, img.mark, mark, tint);
    _drawPicture(c, img.word, word, tint);
  }

  static Rect _glide(Rect from, Rect to, double e) {
    final p = _clamp01(e / IntroGlide.duration);
    final px = _glideX.transform(p), py = _glideY.transform(p);
    final s = 1 + (to.width / from.width - 1) * py;
    return Rect.fromLTWH(
      from.left + (to.left - from.left) * px,
      from.top + (to.top - from.top) * py,
      from.width * s,
      from.height * s,
    );
  }
}

class _IntroPainter extends CustomPainter {
  _IntroPainter(this.host, {required Listenable repaint}) : super(repaint: repaint);
  final _IntroHostState host;

  @override
  void paint(Canvas canvas, Size size) => host._paint(canvas, size);

  @override
  bool shouldRepaint(_IntroPainter oldDelegate) => oldDelegate.host != host;
}

/// The app's entrance after the intro: a part fades in at [fadeAt] seconds
/// after the hand-off and settles from [rise] pixels lower. With no intro
/// running it is simply there. The widget tree never changes shape, so the
/// child keeps its state.
class IntroReveal extends StatelessWidget {
  const IntroReveal({super.key, required this.child, this.fadeAt = 0.8, this.fadeFor = 0.7, this.moveAt, this.moveFor = 1.0, this.rise = 12});

  /// Header actions.
  const IntroReveal.header({super.key, required this.child})
      : fadeAt = 0.95,
        fadeFor = 0.5,
        moveAt = null,
        moveFor = 0,
        rise = 0;

  /// The tab bar.
  const IntroReveal.nav({super.key, required this.child})
      : fadeAt = 0.85,
        fadeFor = 0.5,
        moveAt = 0.75,
        moveFor = 0.7,
        rise = 18;

  /// Row [i] of a page, a little after the one before.
  IntroReveal.row(int i, {super.key, required this.child})
      : fadeAt = 0.8 + math.min(i, 8) * 0.045,
        fadeFor = 0.7,
        moveAt = null,
        moveFor = 1.0,
        rise = 12;

  final Widget child;
  final double fadeAt, fadeFor, moveFor, rise;
  final double? moveAt;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
        valueListenable: introClock,
        child: child,
        builder: (c, s, child) {
          final o = Curves.ease.transform(_clamp01((s - fadeAt) / fadeFor));
          final m = moveFor <= 0 ? 1.0 : _settleCurve.transform(_clamp01((s - (moveAt ?? fadeAt)) / moveFor));
          return Opacity(opacity: o, child: Transform.translate(offset: Offset(0, rise * (1 - m)), child: child));
        },
      );
}

/// The header's mark and name: hidden while the intro's own are on screen,
/// shown the moment they land.
class HeaderBrand extends StatelessWidget {
  const HeaderBrand({super.key});

  @override
  Widget build(BuildContext context) {
    final ink = Theme.of(context).colorScheme.onSurface;
    return ValueListenableBuilder<IntroPhase>(
      valueListenable: introPhase,
      builder: (c, p, child) => Opacity(opacity: p == IntroPhase.done ? 1 : 0, child: child),
      child: Semantics(
        label: 'EIDOS',
        header: true,
        child: ExcludeSemantics(
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Image.asset(
              'assets/header/mark.png',
              key: headerMarkKey,
              width: kHeaderMarkSize.width,
              height: kHeaderMarkSize.height,
              color: ink,
              colorBlendMode: BlendMode.srcIn,
              filterQuality: FilterQuality.medium,
            ),
            const SizedBox(width: 11),
            Image.asset(
              'assets/header/word.png',
              key: headerWordKey,
              width: kHeaderWordSize.width,
              height: kHeaderWordSize.height,
              color: ink,
              colorBlendMode: BlendMode.srcIn,
              filterQuality: FilterQuality.medium,
            ),
          ]),
        ),
      ),
    );
  }
}
