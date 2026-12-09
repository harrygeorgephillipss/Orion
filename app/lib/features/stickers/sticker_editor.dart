import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/local/media_store.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'sticker_art.dart';

/// Draws a sticker made from a photo: the photo, framed by [zoom] and
/// [offset] (a fraction of the side, from the centre), cut to [shape], with
/// an optional white outline and caption. The editor's preview and the
/// saved image both come from here, so what you see is what is saved.
class PhotoStickerPainter extends CustomPainter {
  const PhotoStickerPainter({
    required this.image,
    required this.zoom,
    required this.offset,
    required this.shape,
    required this.outline,
    required this.caption,
  });

  final ui.Image image;
  final double zoom;
  final Offset offset;
  final StickerShape shape;
  final bool outline;
  final String caption;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final w = outline ? side * 0.045 : 0.0;
    final pad = w + side * 0.02;
    final area = Rect.fromLTWH(pad, pad, side - 2 * pad, side - 2 * pad);
    final path = stickerShapePath(shape, area);
    if (outline) {
      canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0x26000000)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 2 + side * 0.006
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
    }
    canvas.save();
    canvas.clipPath(path);
    final iw = image.width.toDouble();
    final ih = image.height.toDouble();
    final cover = math.max(side / iw, side / ih) * zoom;
    final dst = Rect.fromCenter(
      center: Offset(side / 2 + offset.dx * side, side / 2 + offset.dy * side),
      width: iw * cover,
      height: ih * cover,
    );
    canvas.drawImageRect(image, Rect.fromLTWH(0, 0, iw, ih), dst, Paint()..filterQuality = FilterQuality.medium);
    canvas.restore();

    final text = caption.trim();
    if (text.isNotEmpty) {
      final fontSize = side * 0.11;
      TextPainter layout(Paint paint) => TextPainter(
            text: TextSpan(
              text: text,
              style: TextStyle(fontFamily: EpType.family, fontSize: fontSize, fontWeight: FontWeight.w700, height: 1.05, foreground: paint),
            ),
            textAlign: TextAlign.center,
            textDirection: TextDirection.ltr,
            maxLines: 2,
            ellipsis: '…',
          )..layout(maxWidth: area.width * (shape == StickerShape.circle ? 0.78 : 0.86));
      final edge = layout(Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = fontSize * 0.18
        ..strokeJoin = StrokeJoin.round
        ..color = const Color(0xFF000000));
      final fill = layout(Paint()..color = const Color(0xFFFFFFFF));
      final bottom = switch (shape) {
        StickerShape.heart => area.top + area.height * 0.62,
        StickerShape.circle => area.bottom - area.height * 0.12,
        _ => area.bottom - area.height * 0.07,
      };
      final at = Offset((side - fill.width) / 2, bottom - fill.height);
      edge.paint(canvas, at);
      fill.paint(canvas, at);
      edge.dispose();
      fill.dispose();
    }
  }

  @override
  bool shouldRepaint(PhotoStickerPainter old) =>
      old.image != image || old.zoom != zoom || old.offset != offset || old.shape != shape || old.outline != outline || old.caption != caption;
}

/// Light and dark squares, to show where a sticker is see-through.
class _Checks extends CustomPainter {
  const _Checks(this.a, this.b);
  final Color a;
  final Color b;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = a);
    final paint = Paint()..color = b;
    const cell = 14.0;
    for (var y = 0; y * cell < size.height; y++) {
      for (var x = (y % 2); x * cell < size.width; x += 2) {
        canvas.drawRect(Rect.fromLTWH(x * cell, y * cell, cell, cell), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Checks old) => old.a != a || old.b != b;
}

/// Makes a sticker from a photo: frame it with your fingers, pick a shape,
/// an outline and a few words. Returns the sticker as a 512 × 512 PNG.
class StickerEditorScreen extends StatefulWidget {
  const StickerEditorScreen({super.key, required this.path});
  final String path;

  static Future<Uint8List?> open(BuildContext context, String path) =>
      Navigator.of(context).push<Uint8List>(MaterialPageRoute(builder: (_) => StickerEditorScreen(path: path)));

  @override
  State<StickerEditorScreen> createState() => _StickerEditorScreenState();
}

class _StickerEditorScreenState extends State<StickerEditorScreen> {
  ui.Image? _image;
  String? _error;
  double _zoom = 1;
  Offset _offset = Offset.zero; // in preview pixels, from the centre
  double _side = 1;
  StickerShape _shape = StickerShape.circle;
  bool _outline = true;
  final _caption = TextEditingController();
  bool _saving = false;

  double _startZoom = 1;
  Offset _startOffset = Offset.zero;
  Offset _startFocal = Offset.zero;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void dispose() {
    _image?.dispose();
    _caption.dispose();
    super.dispose();
  }

  /// Opens the photo at no more than 1600 pixels on its longest side (the
  /// phone's own decoder, which also turns it the right way up).
  Future<void> _decode() async {
    try {
      final bytes = await File(widget.path).readAsBytes();
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final codec = await ui.instantiateImageCodecWithSize(buffer, getTargetSize: (w, h) {
        final longest = math.max(w, h);
        if (longest <= 1600) return const ui.TargetImageSize();
        return ui.TargetImageSize(width: math.max(1, (w * 1600 / longest).round()));
      });
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() => _image = frame.image);
    } catch (e) {
      if (mounted) setState(() => _error = 'This photo can’t be opened here.');
    }
  }

  /// Keeps the photo covering the whole square at any zoom.
  Offset _clamp(Offset o, double zoom) {
    final img = _image;
    if (img == null) return Offset.zero;
    final cover = math.max(_side / img.width, _side / img.height) * zoom;
    final maxX = math.max(0.0, (img.width * cover - _side) / 2);
    final maxY = math.max(0.0, (img.height * cover - _side) / 2);
    return Offset(o.dx.clamp(-maxX, maxX), o.dy.clamp(-maxY, maxY));
  }

  void _onScaleStart(ScaleStartDetails d) {
    _startZoom = _zoom;
    _startOffset = _offset;
    _startFocal = d.localFocalPoint;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    final zoom = (_startZoom * d.scale).clamp(1.0, 6.0);
    final centre = Offset(_side / 2, _side / 2);
    // The point under the fingers stays under the fingers.
    final next = d.localFocalPoint - centre - (_startFocal - centre - _startOffset) * (zoom / _startZoom);
    setState(() {
      _zoom = zoom;
      _offset = _clamp(next, zoom);
    });
  }

  PhotoStickerPainter _painter(ui.Image image) => PhotoStickerPainter(
        image: image,
        zoom: _zoom,
        offset: Offset(_offset.dx / _side, _offset.dy / _side),
        shape: _shape,
        outline: _outline,
        caption: _caption.text,
      );

  Future<void> _save() async {
    final image = _image;
    if (image == null || _saving) return;
    setState(() => _saving = true);
    try {
      const side = MediaStore.stickerSide;
      final recorder = ui.PictureRecorder();
      _painter(image).paint(Canvas(recorder), Size.square(side.toDouble()));
      final picture = recorder.endRecording();
      final out = await picture.toImage(side, side);
      picture.dispose();
      final data = await out.toByteData(format: ui.ImageByteFormat.png);
      out.dispose();
      if (data == null) throw StateError('The sticker could not be drawn.');
      if (mounted) Navigator.of(context).pop(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showToast(context, 'Could not make the sticker. Try again.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final image = _image;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Make a sticker'),
        actions: [
          TextButton(onPressed: image == null || _saving ? null : _save, child: Text(_saving ? 'Saving…' : 'Save')),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        top: false,
        child: _error != null
            ? EpEmpty(icon: Icons.broken_image_outlined, title: 'Can’t open this photo', message: _error!)
            : Column(
                children: [
                  Expanded(
                    flex: 3,
                    child: LayoutBuilder(builder: (context, box) {
                      final side = math.max(1.0, math.min(math.min(box.maxWidth - 48, box.maxHeight - 24), 340.0));
                      if ((side - _side).abs() > 0.5) {
                        // Keep the framing when the space changes (the keyboard opens).
                        final scale = side / _side;
                        _offset = _offset * scale;
                        _side = side;
                      }
                      return Center(
                        child: image == null
                            ? const EpLoading()
                            : Semantics(
                                label: 'Sticker preview. Pinch to zoom, drag to move the photo, double-tap to start again.',
                                child: GestureDetector(
                                  onScaleStart: _onScaleStart,
                                  onScaleUpdate: _onScaleUpdate,
                                  onDoubleTap: () => setState(() {
                                    _zoom = 1;
                                    _offset = Offset.zero;
                                  }),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(EpRadius.medium),
                                    child: SizedBox.square(
                                      dimension: side,
                                      child: CustomPaint(
                                        painter: _Checks(p.surface, p.raised),
                                        foregroundPainter: _painter(image),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                      );
                    }),
                  ),
                  Flexible(
                    flex: 2,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(EpSpace.l, 0, EpSpace.l, EpSpace.l),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text('Pinch and drag to frame it', textAlign: TextAlign.center, style: EpType.caption.copyWith(color: p.secondary)),
                          const SizedBox(height: EpSpace.m),
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 0,
                            runSpacing: 6,
                            children: [
                              for (final (shape, label, icon) in const [
                                (StickerShape.circle, 'Circle', Icons.circle_outlined),
                                (StickerShape.rounded, 'Rounded', Icons.crop_square_rounded),
                                (StickerShape.heart, 'Heart', Icons.favorite_border_rounded),
                              ])
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 4),
                                  child: ChoiceChip(
                                    avatar: Icon(icon, size: 18),
                                    label: Text(label),
                                    selected: _shape == shape,
                                    showCheckmark: false,
                                    onSelected: (_) => setState(() => _shape = shape),
                                  ),
                                ),
                            ],
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('White outline'),
                            value: _outline,
                            onChanged: (v) => setState(() => _outline = v),
                          ),
                          TextField(
                            controller: _caption,
                            maxLength: 24,
                            textCapitalization: TextCapitalization.sentences,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(hintText: 'Add words (optional)', counterText: ''),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
