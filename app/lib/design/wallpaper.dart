import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/app_state.dart';
import 'tokens.dart';

/// The chat wallpaper chosen in Settings, full size: behind Chats and
/// behind every conversation. Nothing at all when there is none.
class ChatWallpaper extends StatelessWidget {
  const ChatWallpaper({super.key, this.underTabBar = false});

  /// Behind Chats: the wallpaper darkens (or, in light mode, lightens)
  /// towards the tab bar, so that its names stay easy to read.
  final bool underTabBar;

  @override
  Widget build(BuildContext context) {
    final w = AppScope.read(context).wallpaper;
    return ListenableBuilder(
      listenable: w,
      builder: (context, _) {
        if (!w.on) return const SizedBox.shrink();
        final view = WallpaperView(id: w.id, photo: w.photo, dim: w.dim, soft: w.soft);
        if (!underTabBar) return view;
        final ground = EpPalette.of(context).ground;
        return Stack(
          fit: StackFit.expand,
          children: [
            view,
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: MediaQuery.paddingOf(context).bottom + 72,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [ground.withValues(alpha: 0), ground.withValues(alpha: 0.7)],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// One wallpaper: EPISTO's own (painted, in a dark and a light version) or
/// a photo (cropped to fill; soft focus blurs it once, not on every frame).
class WallpaperView extends StatefulWidget {
  const WallpaperView({super.key, required this.id, this.photo, this.dim = 0, this.soft = false});
  final String id;
  final String? photo;
  final double dim;
  final bool soft;

  @override
  State<WallpaperView> createState() => _WallpaperViewState();
}

class _WallpaperViewState extends State<WallpaperView> {
  ui.Image? _noise;
  String? _noiseKey;
  ui.Image? _softPhoto;
  String? _softKey;

  @override
  void dispose() {
    _softPhoto?.dispose();
    super.dispose();
  }

  /// The fine grain over the gradients (it also keeps them from banding).
  void _grain(bool light) {
    final o = _grainOf(widget.id, light);
    final key = o == null ? null : '${light ? 'b' : 'w'}$o';
    if (key == _noiseKey) return;
    _noiseKey = key;
    _noise = key == null ? null : _Grain.cached[key];
    if (key != null && _noise == null) {
      _Grain.get(white: !light, alpha: o!).then((img) {
        if (mounted && _noiseKey == key) setState(() => _noise = img);
      }, onError: (Object _) {});
    }
  }

  /// A blurred copy of the photo, made once at a small size.
  void _blurred() {
    final path = widget.photo;
    final key = widget.soft && widget.id == 'photo' && path != null ? path : null;
    if (key == _softKey) return;
    _softKey = key;
    final old = _softPhoto;
    _softPhoto = null;
    old?.dispose();
    if (key == null) return;
    _Soft.make(key).then((img) {
      if (!mounted || _softKey != key) {
        img?.dispose();
        return;
      }
      setState(() => _softPhoto = img);
    }, onError: (Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final light = Theme.of(context).brightness == Brightness.light;
    _grain(light);
    _blurred();
    final Widget art;
    if (widget.id == 'photo') {
      final path = widget.photo;
      if (path == null) {
        art = const SizedBox.expand();
      } else if (widget.soft) {
        art = _softPhoto == null
            ? const SizedBox.expand()
            : RawImage(image: _softPhoto, fit: BoxFit.cover, width: double.infinity, height: double.infinity, filterQuality: FilterQuality.medium);
      } else {
        art = Image.file(
          File(path),
          fit: BoxFit.cover,
          width: double.infinity,
          height: double.infinity,
          gaplessPlayback: true,
          errorBuilder: (context, error, stack) => const SizedBox.expand(),
        );
      }
    } else {
      art = CustomPaint(painter: _WallPainter(widget.id, light, _noise), child: const SizedBox.expand());
    }
    return RepaintBoundary(
      child: ColoredBox(
        color: p.ground,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ClipRect(child: art),
            // Dimmed towards the background (darker in dark mode, lighter in light).
            if (widget.dim > 0) ColoredBox(color: p.ground.withValues(alpha: widget.dim.clamp(0.0, 1.0))),
          ],
        ),
      ),
    );
  }
}

double? _grainOf(String id, bool light) => switch (id) {
      'graphite' => light ? 0.06 : 0.08,
      'dusk' || 'moss' => light ? 0.05 : 0.07,
      'tide' => light ? 0.05 : 0.06,
      _ => null,
    };

class _WallPainter extends CustomPainter {
  _WallPainter(this.id, this.light, this.grain);
  final String id;
  final bool light;
  final ui.Image? grain;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Offset.zero & size;
    if (r.isEmpty) return;
    switch (id) {
      case 'graphite':
        if (light) {
          _linear(canvas, r, 160, const [Color(0xFFFFFFFF), Color(0xFFDCDCE2)], const [0, 0.8]);
        } else {
          _linear(canvas, r, 160, const [Color(0xFF2B2B30), Color(0xFF0B0B0C)], const [0, 0.75]);
        }
      case 'dusk':
        if (light) {
          _linear(canvas, r, 180, const [Color(0xFFDFE4EA), Color(0xFFEADFD6), Color(0xFFF3E8DC)], const [0, 0.6, 1]);
        } else {
          _linear(canvas, r, 180, const [Color(0xFF2E3A44), Color(0xFF5D5560), Color(0xFF7A6252), Color(0xFFB49E88)], const [0, 0.45, 0.78, 1]);
        }
      case 'tide':
        if (light) {
          _linear(canvas, r, 180, const [Color(0xFFEFF4F7), Color(0xFFDDE7EC)], const [0, 1]);
        } else {
          _linear(canvas, r, 180, const [Color(0xFF14222B), Color(0xFF0A1218)], const [0, 1]);
        }
        _glow(canvas, r, const Offset(0.85, 0), 1.2, 0.8, light ? const Color(0xFFC3D6E1) : const Color(0xFF3D5A6B));
      case 'moss':
        if (light) {
          _linear(canvas, r, 170, const [Color(0xFFF2F5F1), Color(0xFFE1E8E0)], const [0, 1]);
        } else {
          _linear(canvas, r, 170, const [Color(0xFF1D2620), Color(0xFF0C100D)], const [0, 1]);
        }
        _glow(canvas, r, const Offset(0, 1), 1.1, 0.7, light ? const Color(0xFFD2DED2) : const Color(0xFF4D6152));
      case 'dots':
        canvas.drawRect(r, Paint()..color = light ? const Color(0xFFFAFAFA) : const Color(0xFF09090A));
        final points = <Offset>[
          for (var y = 9.0; y < size.height + 9; y += 18)
            for (var x = 9.0; x < size.width + 9; x += 18) Offset(x, y),
        ];
        canvas.drawPoints(
          ui.PointMode.points,
          points,
          Paint()
            ..color = light ? const Color(0x2B000000) : const Color(0x2BFFFFFF)
            ..strokeWidth = 2.6
            ..strokeCap = StrokeCap.round,
        );
      case 'lines':
        canvas.drawRect(r, Paint()..color = light ? const Color(0xFFFBFBFB) : const Color(0xFF0A0A0B));
        final paint = Paint()
          ..color = light ? const Color(0x11000000) : const Color(0x0EFFFFFF)
          ..strokeWidth = 1;
        // Diagonal hairlines 14 px apart.
        const step = 14 * math.sqrt2;
        for (var c = 0.0; c < size.width + size.height; c += step) {
          canvas.drawLine(Offset(c, 0), Offset(c - size.height, size.height), paint);
        }
    }
    final g = grain;
    if (g != null) {
      canvas.drawRect(r, Paint()..shader = ui.ImageShader(g, ui.TileMode.repeated, ui.TileMode.repeated, Matrix4.identity().storage));
    }
  }

  /// A CSS-style linear gradient at [deg] degrees (0 points up, 90 right).
  static void _linear(Canvas canvas, Rect r, double deg, List<Color> colors, List<double> stops) {
    final a = deg * math.pi / 180;
    final dir = Offset(math.sin(a), -math.cos(a));
    final half = (r.width * math.sin(a).abs() + r.height * math.cos(a).abs()) / 2;
    canvas.drawRect(r, Paint()..shader = ui.Gradient.linear(r.center - dir * half, r.center + dir * half, colors, stops));
  }

  /// A soft elliptical glow of [color] centred at [at] (fractions of the
  /// size), [rx] and [ry] wide and tall (fractions too), gone at 62%.
  static void _glow(Canvas canvas, Rect r, Offset at, double rx, double ry, Color color) {
    final c = Offset(r.width * at.dx, r.height * at.dy);
    final radius = math.max(1.0, r.width * rx);
    final sy = (r.height * ry) / radius;
    final m = Float64List.fromList([1, 0, 0, 0, 0, sy, 0, 0, 0, 0, 1, 0, 0, c.dy * (1 - sy), 0, 1]);
    canvas.drawRect(
      r,
      Paint()..shader = ui.Gradient.radial(c, radius, [color, color.withValues(alpha: 0)], const [0, 0.62], ui.TileMode.clamp, m),
    );
  }

  @override
  bool shouldRepaint(_WallPainter old) => old.id != id || old.light != light || old.grain != grain;
}

/// Grain tiles: 128 px squares of random specks, white (dark wallpapers) or
/// black (light ones), made once each.
abstract final class _Grain {
  static final Map<String, ui.Image> cached = {};
  static final Map<String, Future<ui.Image>> _making = {};

  static Future<ui.Image> get({required bool white, required double alpha}) {
    final key = '${white ? 'w' : 'b'}$alpha';
    final have = cached[key];
    if (have != null) return Future.value(have);
    return _making[key] ??= _make(white, alpha).then((img) {
      cached[key] = img;
      _making.remove(key);
      return img;
    });
  }

  static Future<ui.Image> _make(bool white, double alpha) {
    const n = 128;
    final rnd = math.Random(7);
    final px = Uint8List(n * n * 4);
    for (var i = 0; i < n * n; i++) {
      final a = (rnd.nextDouble() * alpha * 255).round();
      // Premultiplied: white specks carry their alpha in every channel.
      final v = white ? a : 0;
      px[i * 4] = v;
      px[i * 4 + 1] = v;
      px[i * 4 + 2] = v;
      px[i * 4 + 3] = a;
    }
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(px, n, n, ui.PixelFormat.rgba8888, done.complete);
    return done.future;
  }
}

/// Soft focus for a photo wallpaper: decoded small, blurred once.
abstract final class _Soft {
  static Future<ui.Image?> make(String path) async {
    final bytes = await File(path).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 360);
    final frame = await codec.getNextFrame();
    final src = frame.image;
    codec.dispose();
    final w = src.width;
    final h = src.height;
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec);
    canvas.saveLayer(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6, tileMode: ui.TileMode.clamp));
    canvas.drawImage(src, Offset.zero, Paint());
    canvas.restore();
    final picture = rec.endRecording();
    final out = await picture.toImage(w, h);
    picture.dispose();
    src.dispose();
    return out;
  }
}
