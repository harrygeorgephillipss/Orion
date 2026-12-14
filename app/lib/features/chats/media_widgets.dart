import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../../core/lock/app_lock.dart';
import '../../core/models.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';

/// A photo or video picked for sending, with the choices made before it goes.
class MediaDraft {
  const MediaDraft({
    required this.path,
    required this.kind,
    this.full = false,
    this.viewOnce = false,
    this.caption = '',
    this.width,
    this.height,
    this.durationMs,
  });

  final String path;
  final String kind; // photo | video
  final bool full;
  final bool viewOnce;
  final String caption;
  final int? width;
  final int? height;
  final int? durationMs;
}

const _popCurve = Cubic(0.32, 0.72, 0, 1);

// ── Attach menu ─────────────────────────────────────────────────────────────

/// The small menu above the + button: camera, video, library, document.
/// Returns 'photo', 'video', 'gallery' or 'file'.
Future<String?> showAttachMenu(BuildContext context, {required Rect anchor}) {
  return showGeneralDialog<String>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: const Color(0x26000000),
    transitionDuration: const Duration(milliseconds: 280),
    pageBuilder: (dialogContext, animation, secondary) => _AttachMenu(anchor: anchor, animation: animation),
    transitionBuilder: (dialogContext, animation, secondary, child) => child,
  );
}

class _AttachMenu extends StatelessWidget {
  const _AttachMenu({required this.anchor, required this.animation});
  final Rect anchor;
  final Animation<double> animation;

  static const _items = [
    ('photo', Icons.photo_camera_outlined, 'Take a photo'),
    ('video', Icons.videocam_outlined, 'Record a video'),
    ('gallery', Icons.photo_library_outlined, 'Photos and videos'),
    ('file', Icons.insert_drive_file_outlined, 'Document'),
  ];

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final screen = MediaQuery.sizeOf(context);
    return Stack(
      children: [
        Positioned(
          left: math.max(8, anchor.left),
          bottom: screen.height - anchor.top + 10,
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, child) {
              final t = _popCurve.transform(animation.value);
              return Opacity(
                opacity: animation.value.clamp(0.0, 1.0),
                child: Transform.scale(scale: 0.86 + 0.14 * t, alignment: Alignment.bottomLeft, child: child),
              );
            },
            // As wide as its widest row: the menu has no width of its own.
            child: IntrinsicWidth(
              child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                boxShadow: const [BoxShadow(color: Color(0x4D000000), blurRadius: 44, offset: Offset(0, 14))],
              ),
              child: Material(
              color: p.raised,
              borderRadius: BorderRadius.circular(18),
              clipBehavior: Clip.antiAlias,
              elevation: 0,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < _items.length; i++)
                      AnimatedBuilder(
                        animation: animation,
                        builder: (context, child) {
                          final x = Interval(0.12 * i, (0.12 * i + 0.6).clamp(0.0, 1.0), curve: _popCurve).transform(animation.value);
                          return Opacity(opacity: x, child: Transform.translate(offset: Offset(0, 8 * (1 - x)), child: child));
                        },
                        child: InkWell(
                          onTap: () => Navigator.of(context).pop(_items[i].$1),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 7, 22, 7),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(color: p.ground.withValues(alpha: 0.6), shape: BoxShape.circle),
                                  child: Icon(_items[i].$2, size: 20, color: p.ink),
                                ),
                                const SizedBox(width: 12),
                                Text(_items[i].$3, style: EpType.callout.copyWith(color: p.ink, fontWeight: FontWeight.w500)),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            ),
            ),
          ),
        ),
      ],
    );
  }
}

// ── Before sending a photo or video ─────────────────────────────────────────

/// Full-screen preview of a picked photo or video: caption, full quality
/// (photos) and view once, then send.
class MediaSendScreen extends StatefulWidget {
  const MediaSendScreen({super.key, required this.path, required this.kind, required this.recipient});
  final String path;
  final String kind;
  final String recipient;

  static Future<MediaDraft?> open(BuildContext context, {required String path, required String kind, required String recipient}) {
    return Navigator.of(context).push<MediaDraft>(PageRouteBuilder<MediaDraft>(
      opaque: true,
      transitionDuration: const Duration(milliseconds: 300),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (context, a, b) => MediaSendScreen(path: path, kind: kind, recipient: recipient),
      transitionsBuilder: (context, animation, secondary, child) {
        final t = _popCurve.transform(animation.value);
        return Opacity(opacity: animation.value, child: Transform.scale(scale: 0.96 + 0.04 * t, child: child));
      },
    ));
  }

  @override
  State<MediaSendScreen> createState() => _MediaSendScreenState();
}

class _MediaSendScreenState extends State<MediaSendScreen> {
  final _caption = TextEditingController();
  bool _full = false;
  bool _once = false;
  VideoPlayerController? _video;
  bool _videoReady = false;
  bool _videoFailed = false;
  String? _hint;
  Timer? _hintTimer;

  bool get _isVideo => widget.kind == 'video';

  @override
  void initState() {
    super.initState();
    if (_isVideo) {
      final c = VideoPlayerController.file(File(widget.path));
      _video = c;
      c.initialize().then((_) {
        if (!mounted) return;
        c.setLooping(true);
        setState(() => _videoReady = true);
        c.play();
      }).catchError((Object _) {
        if (mounted) setState(() => _videoFailed = true);
      });
    }
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    _caption.dispose();
    _video?.dispose();
    super.dispose();
  }

  void _say(String text) {
    _hintTimer?.cancel();
    setState(() => _hint = text);
    _hintTimer = Timer(const Duration(milliseconds: 2200), () {
      if (mounted) setState(() => _hint = null);
    });
  }

  void _send() {
    int? w, h, ms;
    final v = _video?.value;
    if (v != null && v.isInitialized) {
      w = v.size.width.round();
      h = v.size.height.round();
      ms = v.duration.inMilliseconds;
    }
    HapticFeedback.lightImpact();
    Navigator.of(context).pop(MediaDraft(
      path: widget.path,
      kind: widget.kind,
      full: !_isVideo && _full,
      viewOnce: _once,
      caption: _once ? '' : _caption.text.trim(),
      width: w,
      height: h,
      durationMs: ms,
    ));
  }

  @override
  Widget build(BuildContext context) {
    const white = Color(0xFFFFFFFF);
    final pad = MediaQuery.paddingOf(context);
    final Widget preview;
    if (!_isVideo) {
      preview = InteractiveViewer(
        maxScale: 4,
        child: Center(
          child: Image.file(
            File(widget.path),
            fit: BoxFit.contain,
            errorBuilder: (context, e, s) => const _Unavailable(text: 'This photo can’t be shown, but it can still be sent.'),
          ),
        ),
      );
    } else if (_videoFailed) {
      preview = const _Unavailable(text: 'This video can’t be previewed, but it can still be sent.');
    } else if (!_videoReady) {
      preview = const Center(child: CircularProgressIndicator(strokeWidth: 2, color: white));
    } else {
      final c = _video!;
      preview = GestureDetector(
        onTap: () => setState(() => c.value.isPlaying ? c.pause() : c.play()),
        child: Center(
          child: AspectRatio(
            aspectRatio: c.value.aspectRatio,
            child: Stack(
              fit: StackFit.expand,
              children: [
                VideoPlayer(c),
                ValueListenableBuilder<VideoPlayerValue>(
                  valueListenable: c,
                  builder: (context, v, _) => AnimatedOpacity(
                    opacity: v.isPlaying ? 0 : 1,
                    duration: const Duration(milliseconds: 180),
                    child: const Center(child: _PlayDisc(size: 64)),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      resizeToAvoidBottomInset: true,
      body: Stack(
        children: [
          Positioned.fill(child: preview),
          Positioned(
            top: pad.top + 4,
            left: 4,
            right: 8,
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded, color: white),
                  style: IconButton.styleFrom(backgroundColor: const Color(0x66000000)),
                ),
                const Spacer(),
                if (!_isVideo)
                  _Pill(
                    label: _full ? 'Full quality' : 'Standard',
                    selected: _full,
                    onTap: () {
                      setState(() => _full = !_full);
                      _say(_full ? 'Full quality: sent exactly as taken' : 'Standard: smaller, without location details');
                    },
                  ),
              ],
            ),
          ),
          if (_hint != null)
            Positioned(
              top: pad.top + 60,
              left: 0,
              right: 0,
              child: Center(child: _Toast(text: _hint!)),
            ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: EdgeInsets.fromLTRB(10, 10, 10, 10 + pad.bottom),
              decoration: const BoxDecoration(
                gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Color(0xCC000000), Color(0x00000000)]),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Semantics(
                        container: true,
                        button: true,
                        toggled: _once,
                        label: 'View once',
                        child: InkResponse(
                          onTap: () {
                            setState(() => _once = !_once);
                            _say(_once ? 'View once: it can be opened one time, then it’s gone' : 'Kept in the chat');
                          },
                          radius: 26,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: _once ? white : const Color(0x33FFFFFF),
                            ),
                            child: Center(child: ViewOnceIcon(size: 24, color: _once ? const Color(0xFF000000) : white)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: AnimatedOpacity(
                          opacity: _once ? 0.4 : 1,
                          duration: const Duration(milliseconds: 200),
                          child: TextField(
                            controller: _caption,
                            enabled: !_once,
                            minLines: 1,
                            maxLines: 4,
                            textCapitalization: TextCapitalization.sentences,
                            style: EpType.body.copyWith(color: white),
                            cursorColor: white,
                            decoration: InputDecoration(
                              hintText: _once ? 'No caption with view once' : 'Add a caption',
                              hintStyle: EpType.body.copyWith(color: const Color(0x99FFFFFF)),
                              filled: true,
                              fillColor: const Color(0x33FFFFFF),
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                              disabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Semantics(
                        container: true,
                        button: true,
                        label: 'Send',
                        child: InkResponse(
                          onTap: _send,
                          radius: 26,
                          child: Container(
                            width: 44,
                            height: 44,
                            decoration: const BoxDecoration(color: white, shape: BoxShape.circle),
                            child: const Icon(Icons.arrow_upward_rounded, color: Color(0xFF000000), size: 24),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text('To ${widget.recipient}', style: EpType.caption.copyWith(color: const Color(0xB3FFFFFF), fontWeight: FontWeight.w400)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Unavailable extends StatelessWidget {
  const _Unavailable({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(text, textAlign: TextAlign.center, style: EpType.callout.copyWith(color: const Color(0xB3FFFFFF))),
        ),
      );
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const white = Color(0xFFFFFFFF);
    return Semantics(
      container: true,
      button: true,
      toggled: selected,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? white : const Color(0x66000000),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: selected ? white : const Color(0x80FFFFFF)),
          ),
          child: Text(label, style: EpType.footnote.copyWith(color: selected ? const Color(0xFF000000) : white, fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }
}

class _Toast extends StatelessWidget {
  const _Toast({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 220),
        builder: (context, t, child) => Opacity(opacity: t, child: Transform.translate(offset: Offset(0, -6 * (1 - t)), child: child)),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(color: const Color(0xCC1C1C1E), borderRadius: BorderRadius.circular(999)),
          child: Text(text, style: EpType.footnote.copyWith(color: const Color(0xFFFFFFFF))),
        ),
      );
}

/// The view-once mark: a dashed circle with a 1.
class ViewOnceIcon extends StatelessWidget {
  const ViewOnceIcon({super.key, this.size = 20, required this.color, this.opened = false});
  final double size;
  final Color color;
  final bool opened;

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _OncePainter(color, opened));
}

class _OncePainter extends CustomPainter {
  _OncePainter(this.color, this.opened);
  final Color color;
  final bool opened;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    canvas.scale(s);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;
    const r = 8.6;
    const dashes = 11;
    for (var i = 0; i < dashes; i++) {
      final a = i * 2 * math.pi / dashes;
      canvas.drawArc(Rect.fromCircle(center: const Offset(12, 12), radius: r), a, 2 * math.pi / dashes * 0.55, false, paint);
    }
    if (opened) {
      canvas.drawLine(const Offset(8.5, 12.2), const Offset(11, 14.6), paint);
      canvas.drawLine(const Offset(11, 14.6), const Offset(15.6, 9.6), paint);
    } else {
      final path = Path()
        ..moveTo(10.3, 9.8)
        ..lineTo(12.5, 8.2)
        ..lineTo(12.5, 15.8);
      canvas.drawPath(path, paint..strokeJoin = StrokeJoin.round);
    }
  }

  @override
  bool shouldRepaint(_OncePainter old) => old.color != color || old.opened != opened;
}

class _PlayDisc extends StatelessWidget {
  const _PlayDisc({this.size = 52});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: const BoxDecoration(color: Color(0xD9FFFFFF), shape: BoxShape.circle),
        child: Icon(Icons.play_arrow_rounded, size: size * 0.62, color: const Color(0xFF000000)),
      );
}

// ── Progress while a file is saved ──────────────────────────────────────────

/// A thin ring that fills as an attachment is prepared and saved.
class UploadRing extends StatelessWidget {
  const UploadRing({super.key, required this.progress, this.size = 46, this.dark = true});
  final ValueListenable<double> progress;
  final double size;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return Semantics(
      label: 'Saving',
      child: ValueListenableBuilder<double>(
        valueListenable: progress,
        builder: (context, v, _) => TweenAnimationBuilder<double>(
          tween: Tween(end: v.clamp(0.0, 1.0)),
          duration: const Duration(milliseconds: 380),
          curve: Curves.easeOutCubic,
          builder: (context, x, _) => CustomPaint(
            size: Size.square(size),
            painter: _UploadPainter(
              x,
              dark ? const Color(0x73000000) : p.surface,
              dark ? const Color(0xFFFFFFFF) : p.ink,
            ),
          ),
        ),
      ),
    );
  }
}

class _UploadPainter extends CustomPainter {
  _UploadPainter(this.value, this.fill, this.ink);
  final double value;
  final Color fill;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    canvas.drawCircle(c, r, Paint()..color = fill);
    final ring = Rect.fromCircle(center: c, radius: r - 6);
    canvas.drawArc(ring, 0, math.pi * 2, false, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = ink.withValues(alpha: 0.25));
    canvas.drawArc(ring, -math.pi / 2, math.pi * 2 * math.max(0.02, value), false, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..color = ink);
    // A small square in the middle, like a stop button, while it works.
    final sq = r * 0.32;
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: c, width: sq, height: sq), const Radius.circular(2)), Paint()..color = ink);
  }

  @override
  bool shouldRepaint(_UploadPainter old) => old.value != value || old.ink != ink;
}

// ── Voice messages ──────────────────────────────────────────────────────────

/// Plays voice messages in a chat, one at a time.
class VoicePlayback extends ChangeNotifier {
  VoicePlayback() {
    _subs.add(_player.positionStream.listen((p) {
      position = p;
      notifyListeners();
    }));
    _subs.add(_player.playerStateStream.listen((s) {
      if (s.processingState == ProcessingState.completed) {
        current = null;
        playing = false;
        position = Duration.zero;
        unawaited(_player.pause());
        unawaited(_player.seek(Duration.zero));
      } else {
        playing = s.playing;
      }
      notifyListeners();
    }));
  }

  final AudioPlayer _player = AudioPlayer();
  final List<StreamSubscription<Object?>> _subs = [];

  String? current;
  bool playing = false;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  double speed = 1;

  bool isCurrent(String id) => current == id;

  Future<void> toggle(String id, File file, {int? durationMs}) async {
    try {
      if (current == id) {
        if (playing) {
          await _player.pause();
        } else {
          unawaited(_player.play());
        }
        return;
      }
      current = id;
      position = Duration.zero;
      duration = Duration(milliseconds: durationMs ?? 0);
      notifyListeners();
      final d = await _player.setFilePath(file.path);
      if (d != null) duration = d;
      await _player.setSpeed(speed);
      unawaited(_player.play());
    } catch (e) {
      current = null;
      playing = false;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> seekTo(String id, double fraction) async {
    if (current != id || duration == Duration.zero) return;
    await _player.seek(Duration(milliseconds: (duration.inMilliseconds * fraction.clamp(0.0, 1.0)).round()));
  }

  Future<void> cycleSpeed() async {
    speed = speed == 1 ? 1.5 : (speed == 1.5 ? 2 : 1);
    await _player.setSpeed(speed);
    notifyListeners();
  }

  Future<void> stop() async {
    current = null;
    playing = false;
    await _player.stop();
    notifyListeners();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    super.dispose();
  }
}

/// Bars for a voice message's levels, filled up to [progress].
class Waveform extends StatelessWidget {
  const Waveform({super.key, required this.levels, required this.progress, required this.color, required this.dim, this.height = 30});
  final List<double> levels;
  final double progress;
  final Color color;
  final Color dim;
  final double height;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size(double.infinity, height),
        painter: _WavePainter(levels.isEmpty ? List.filled(32, 0.3) : levels, progress, color, dim),
      );
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.levels, this.progress, this.color, this.dim);
  final List<double> levels;
  final double progress;
  final Color color;
  final Color dim;

  @override
  void paint(Canvas canvas, Size size) {
    const bar = 3.0;
    const gap = 2.0;
    final count = math.max(1, ((size.width + gap) / (bar + gap)).floor());
    final on = Paint()..color = color;
    final off = Paint()..color = dim;
    for (var i = 0; i < count; i++) {
      final level = levels[(i * levels.length / count).floor().clamp(0, levels.length - 1)];
      final h = math.max(3.0, size.height * (0.12 + 0.88 * level.clamp(0.0, 1.0)));
      final x = i * (bar + gap);
      final r = RRect.fromRectAndRadius(Rect.fromLTWH(x, (size.height - h) / 2, bar, h), const Radius.circular(1.5));
      canvas.drawRRect(r, (i + 0.5) / count <= progress ? on : off);
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.progress != progress || old.levels != levels || old.color != color;
}

/// Averages [samples] into [bars] levels between 0 and 1.
List<double> squashLevels(List<double> samples, {int bars = 40}) {
  if (samples.isEmpty) return const [];
  if (samples.length <= bars) return List.of(samples);
  final out = <double>[];
  for (var i = 0; i < bars; i++) {
    final a = (i * samples.length / bars).floor();
    final b = math.max(a + 1, ((i + 1) * samples.length / bars).floor());
    var sum = 0.0;
    for (var j = a; j < b; j++) {
      sum += samples[j];
    }
    out.add(sum / (b - a));
  }
  final peak = out.reduce(math.max);
  return peak <= 0 ? out : [for (final v in out) (v / peak).clamp(0.0, 1.0)];
}

// ── Viewing, saving and sharing ─────────────────────────────────────────────

/// Saves a copy where the person chooses (Downloads, Pictures…).
Future<bool> saveCopy(File file, String name) async {
  final bytes = await file.readAsBytes();
  final out = await awayFromEpisto(() => FilePicker.platform.saveFile(dialogTitle: 'Save to phone', fileName: name, bytes: bytes));
  return out != null;
}

/// Opens the phone's share sheet (send to another app, or open with one).
Future<void> shareFile(File file, Attachment a) async {
  await awayFromEpisto(() => SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: a.mime, name: a.name)])));
}

/// Full screen photo or video. Drag down to close. View-once media cannot
/// be saved or shared, and is deleted when closed.
class MediaViewerScreen extends StatefulWidget {
  const MediaViewerScreen({super.key, required this.file, required this.attachment, required this.title, required this.subtitle, required this.heroTag});
  final File file;
  final Attachment attachment;
  final String title;
  final String subtitle;
  final String? heroTag;

  static Future<void> open(BuildContext context, {required File file, required Attachment attachment, required String title, required String subtitle, String? heroTag}) {
    return Navigator.of(context).push<void>(PageRouteBuilder<void>(
      opaque: false,
      barrierColor: null,
      transitionDuration: const Duration(milliseconds: 280),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (context, a, b) => MediaViewerScreen(file: file, attachment: attachment, title: title, subtitle: subtitle, heroTag: heroTag),
      transitionsBuilder: (context, animation, secondary, child) => FadeTransition(opacity: animation, child: child),
    ));
  }

  @override
  State<MediaViewerScreen> createState() => _MediaViewerScreenState();
}

class _MediaViewerScreenState extends State<MediaViewerScreen> {
  final _zoom = TransformationController();
  VideoPlayerController? _video;
  bool _ready = false;
  bool _failed = false;
  bool _chrome = true;
  double _drag = 0;

  bool get _isVideo => widget.attachment.kind == 'video';

  @override
  void initState() {
    super.initState();
    if (_isVideo) {
      final c = VideoPlayerController.file(widget.file);
      _video = c;
      c.initialize().then((_) {
        if (!mounted) return;
        setState(() => _ready = true);
        c.play();
      }).catchError((Object _) {
        if (mounted) setState(() => _failed = true);
      });
    }
  }

  @override
  void dispose() {
    _zoom.dispose();
    _video?.dispose();
    super.dispose();
  }

  bool get _zoomed => _zoom.value.getMaxScaleOnAxis() > 1.01;

  Future<void> _save() async {
    try {
      final ok = await saveCopy(widget.file, widget.attachment.name);
      if (mounted && ok) showToast(context, 'Saved');
    } catch (e) {
      if (mounted) showToast(context, 'Could not save: $e');
    }
  }

  Future<void> _share() async {
    try {
      await shareFile(widget.file, widget.attachment);
    } catch (e) {
      if (mounted) showToast(context, 'Could not share: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    const white = Color(0xFFFFFFFF);
    final pad = MediaQuery.paddingOf(context);
    final fade = (1 - _drag.abs() / 300).clamp(0.0, 1.0);
    final once = widget.attachment.viewOnce;

    Widget content;
    if (!_isVideo) {
      Widget img = Image.file(
        widget.file,
        fit: BoxFit.contain,
        errorBuilder: (context, e, s) => const _Unavailable(text: 'This photo is no longer on this phone.'),
      );
      if (widget.heroTag != null) img = Hero(tag: widget.heroTag!, child: img);
      content = InteractiveViewer(transformationController: _zoom, maxScale: 5, child: Center(child: img));
    } else if (_failed) {
      content = const _Unavailable(text: 'This video can’t be played on this phone.');
    } else if (!_ready) {
      content = const Center(child: CircularProgressIndicator(strokeWidth: 2, color: white));
    } else {
      final c = _video!;
      content = Center(child: AspectRatio(aspectRatio: c.value.aspectRatio, child: VideoPlayer(c)));
    }

    return Scaffold(
      backgroundColor: Color.fromRGBO(0, 0, 0, fade),
      body: GestureDetector(
        onTap: () => setState(() => _chrome = !_chrome),
        onVerticalDragUpdate: (d) {
          if (_zoomed) return;
          setState(() => _drag += d.delta.dy);
        },
        onVerticalDragEnd: (d) {
          if (_zoomed) return;
          if (_drag.abs() > 110 || (d.primaryVelocity ?? 0).abs() > 900) {
            Navigator.of(context).pop();
          } else {
            setState(() => _drag = 0);
          }
        },
        child: Stack(
          children: [
            Positioned.fill(child: Transform.translate(offset: Offset(0, _drag), child: content)),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !_chrome,
                child: AnimatedOpacity(
                  opacity: _chrome ? fade : 0,
                  duration: const Duration(milliseconds: 180),
                  child: Container(
                    padding: EdgeInsets.fromLTRB(4, pad.top + 4, 8, 12),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x99000000), Color(0x00000000)]),
                    ),
                    child: Row(
                      children: [
                        IconButton(tooltip: 'Back', onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.arrow_back_ios_new_rounded, color: white, size: 22)),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: EpType.name.copyWith(color: white)),
                              Text(widget.subtitle, maxLines: 1, style: EpType.caption.copyWith(color: const Color(0xB3FFFFFF), fontWeight: FontWeight.w400)),
                            ],
                          ),
                        ),
                        if (once)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(color: const Color(0x33FFFFFF), borderRadius: BorderRadius.circular(999)),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              const ViewOnceIcon(size: 16, color: white),
                              const SizedBox(width: 6),
                              Text('View once', style: EpType.caption.copyWith(color: white)),
                            ]),
                          )
                        else ...[
                          IconButton(tooltip: 'Share', onPressed: _share, icon: const Icon(Icons.ios_share_rounded, color: white)),
                          IconButton(tooltip: 'Save to phone', onPressed: _save, icon: const Icon(Icons.download_rounded, color: white)),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (_isVideo && _ready)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(
                  ignoring: !_chrome,
                  child: AnimatedOpacity(
                    opacity: _chrome ? fade : 0,
                    duration: const Duration(milliseconds: 180),
                    child: _VideoControls(controller: _video!, bottom: pad.bottom),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _VideoControls extends StatelessWidget {
  const _VideoControls({required this.controller, required this.bottom});
  final VideoPlayerController controller;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    const white = Color(0xFFFFFFFF);
    return Container(
      padding: EdgeInsets.fromLTRB(8, 24, 16, 12 + bottom),
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Color(0x99000000), Color(0x00000000)]),
      ),
      child: ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: controller,
        builder: (context, v, _) => Row(
          children: [
            IconButton(
              tooltip: v.isPlaying ? 'Pause' : 'Play',
              onPressed: () => v.isPlaying ? controller.pause() : controller.play(),
              icon: Icon(v.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: white, size: 30),
            ),
            Text(formatDuration(v.position), style: EpType.caption.copyWith(color: white, fontFeatures: const [FontFeature.tabularFigures()])),
            const SizedBox(width: 10),
            Expanded(
              child: VideoProgressIndicator(
                controller,
                allowScrubbing: true,
                padding: const EdgeInsets.symmetric(vertical: 10),
                colors: const VideoProgressColors(playedColor: white, bufferedColor: Color(0x55FFFFFF), backgroundColor: Color(0x33FFFFFF)),
              ),
            ),
            const SizedBox(width: 10),
            Text(formatDuration(v.duration), style: EpType.caption.copyWith(color: white, fontFeatures: const [FontFeature.tabularFigures()])),
          ],
        ),
      ),
    );
  }
}

/// A paused first frame of a video, for its bubble. Falls back to a plain
/// dark tile when the phone can't decode it.
class VideoThumb extends StatefulWidget {
  const VideoThumb({super.key, required this.file});
  final File file;

  @override
  State<VideoThumb> createState() => _VideoThumbState();
}

class _VideoThumbState extends State<VideoThumb> {
  VideoPlayerController? _c;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    final c = VideoPlayerController.file(widget.file, videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true));
    _c = c;
    c.initialize().then((_) async {
      await c.setVolume(0);
      await c.seekTo(Duration.zero);
      if (mounted) setState(() => _ready = true);
    }).catchError((Object _) {});
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    return DecoratedBox(
      decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF2C2C2E), Color(0xFF111113)])),
      child: !_ready || c == null
          ? const SizedBox.expand()
          : FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(width: c.value.size.width, height: c.value.size.height, child: VideoPlayer(c)),
            ),
    );
  }
}
