// Reusable EPISTO building blocks: the mark, avatars with presence, pills,
// section headers, empty and error states, and honest status banners.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'motion.dart';
import 'tokens.dart';

/// The EPISTO mark: two concentric arcs left open at one point, with a dot
/// in the gap — two voices and the point where they connect.
class EpistoMark extends StatelessWidget {
  const EpistoMark({super.key, this.size = 48, this.outer, this.inner, this.semanticLabel = 'EPISTO'});
  final double size;
  final Color? outer;
  final Color? inner;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return Semantics(
      label: semanticLabel,
      image: true,
      child: CustomPaint(size: Size.square(size), painter: _MarkPainter(outer ?? p.ink, inner ?? p.secondary)),
    );
  }
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.outer, this.inner);
  final Color outer;
  final Color inner;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 48;
    final c = Offset(24 * s, 24 * s);
    const start = math.pi / 3; // 60°
    const sweep = math.pi * 11 / 6; // 330°, leaving a gap at the lower right
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3.4 * s;
    canvas.drawArc(Rect.fromCircle(center: c, radius: 17 * s), start, sweep, false, stroke..color = outer);
    canvas.drawArc(Rect.fromCircle(center: c, radius: 9 * s), start, sweep, false, stroke..color = inner);
    canvas.drawCircle(Offset(39.3 * s, 39.3 * s), 2.8 * s, Paint()..color = outer);
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.outer != outer || old.inner != inner;
}

enum Presence { online, offline, hidden }

/// Initials avatar (or a supplied image) with an optional presence dot.
class EpAvatar extends StatelessWidget {
  const EpAvatar({
    super.key,
    required this.id,
    required this.name,
    this.size = EpSize.avatarL,
    this.presence = Presence.hidden,
    this.image,
    this.ring = false,
    this.ringSeen = false,
  });

  final String id;
  final String name;
  final double size;
  final Presence presence;
  final ImageProvider? image;
  final bool ring;
  final bool ringSeen;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final b = Theme.of(context).brightness;
    final initial = name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase();
    Widget face = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: EpAvatarTones.forId(id, b),
        image: image == null ? null : DecorationImage(image: image!, fit: BoxFit.cover),
      ),
      alignment: Alignment.center,
      child: image == null
          ? Text(initial, style: TextStyle(fontSize: size * 0.36, fontWeight: FontWeight.w600, color: p.ink))
          : null,
    );
    if (ring) {
      face = Container(
        padding: EdgeInsets.all(size * 0.05),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: ringSeen ? p.border : p.ink, width: size * 0.045),
        ),
        child: face,
      );
    }
    if (presence == Presence.hidden) return Semantics(label: name, child: ExcludeSemantics(child: face));
    final dot = size * 0.28;
    return Semantics(
      label: '$name, ${presence == Presence.online ? 'online' : 'offline'}',
      child: ExcludeSemantics(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            face,
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                width: dot,
                height: dot,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: presence == Presence.online ? p.online : p.offline,
                  border: Border.all(color: p.ground, width: math.max(2, dot * 0.2)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Rounded selectable chip used for filters and interests.
class EpChip extends StatelessWidget {
  const EpChip({super.key, required this.label, required this.selected, this.onTap, this.outlined = false});
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      child: Pressable(
        enabled: onTap != null,
        child: AnimatedContainer(
        // The chosen one fills in smoothly.
        duration: const Duration(milliseconds: 220),
        curve: EpCurves.ease,
        decoration: ShapeDecoration(
          color: selected ? p.ink : (outlined ? p.ground : p.surface),
          shape: StadiumBorder(side: outlined && !selected ? BorderSide(color: p.border) : BorderSide.none),
        ),
        child: Material(
        type: MaterialType.transparency,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 34),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            // widthFactor 1: as wide as the words, even where there is room
            // to fill (a Wrap would otherwise stretch every chip to full width).
            child: Center(
              widthFactor: 1,
              child: AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 220),
                style: EpType.footnote.copyWith(fontWeight: FontWeight.w600, color: selected ? p.ground : p.ink),
                child: Text(label),
              ),
            ),
          ),
        ),
        ),
        ),
      ),
    );
  }
}

/// Circular icon button with a 48px target.
class EpIconButton extends StatelessWidget {
  const EpIconButton({super.key, required this.icon, required this.label, this.onPressed, this.filled = false, this.color});
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool filled;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    // The label is the button's name for screen readers (not only a tooltip).
    return Semantics(
      container: true,
      label: label,
      button: true,
      enabled: onPressed != null,
      onTap: onPressed,
      excludeSemantics: true,
      child: Pressable(
        scale: 0.88,
        enabled: onPressed != null,
        child: IconButton(
        tooltip: label,
        onPressed: onPressed,
        style: IconButton.styleFrom(
          backgroundColor: filled ? p.surface : null,
          minimumSize: const Size(EpSize.touch, EpSize.touch),
        ),
        icon: Icon(icon, color: color ?? p.ink, size: 23),
        ),
      ),
    );
  }
}

class EpSectionHeader extends StatelessWidget {
  const EpSectionHeader(this.title, {super.key, this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(EpSpace.xl, EpSpace.xl, EpSpace.l, EpSpace.s),
      child: Row(
        children: [
          Expanded(child: Text(title, style: EpType.headline.copyWith(color: EpPalette.of(context).ink))),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Calm empty state with an optional action.
class EpEmpty extends StatelessWidget {
  const EpEmpty({super.key, required this.icon, required this.title, this.message, this.action, this.onAction});
  final IconData icon;
  final String title;
  final String? message;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(EpSpace.xxxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: p.secondary),
            const SizedBox(height: EpSpace.l),
            Text(title, textAlign: TextAlign.center, style: EpType.headline.copyWith(color: p.ink)),
            if (message != null) ...[
              const SizedBox(height: EpSpace.s),
              Text(message!, textAlign: TextAlign.center, style: EpType.callout.copyWith(color: p.secondary)),
            ],
            if (action != null && onAction != null) ...[
              const SizedBox(height: EpSpace.xl),
              FilledButton(onPressed: onAction, child: Text(action!)),
            ],
          ],
        ),
      ),
    );
  }
}

/// Small honest status line, e.g. "Not end-to-end encrypted yet".
class EpNotice extends StatelessWidget {
  const EpNotice({super.key, required this.icon, required this.text, this.onTap});
  final IconData icon;
  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return Material(
      color: p.surface,
      borderRadius: BorderRadius.circular(EpRadius.small),
      child: InkWell(
        borderRadius: BorderRadius.circular(EpRadius.small),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: EpSpace.m, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: p.secondary),
              const SizedBox(width: 6),
              Flexible(child: Text(text, textAlign: TextAlign.center, style: EpType.caption.copyWith(color: p.secondary, fontWeight: FontWeight.w400))),
            ],
          ),
        ),
      ),
    );
  }
}

/// A slim banner shown while EPISTO runs on this phone with sample people.
class LocalBanner extends StatelessWidget {
  const LocalBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return Container(
      width: double.infinity,
      color: p.raised,
      padding: const EdgeInsets.symmetric(horizontal: EpSpace.l, vertical: 4),
      child: Text(
        'On this phone · sample people · nothing is sent',
        textAlign: TextAlign.center,
        style: EpType.caption.copyWith(color: p.tertiary),
      ),
    );
  }
}

class EpLoading extends StatelessWidget {
  const EpLoading({super.key});
  @override
  Widget build(BuildContext context) => const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)));
}

class EpError extends StatelessWidget {
  const EpError({super.key, required this.message, this.onRetry});
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => EpEmpty(
        icon: Icons.wifi_off_rounded,
        title: 'Something went wrong',
        message: message,
        action: onRetry == null ? null : 'Try again',
        onAction: onRetry,
      );
}

OverlayEntry? _toast;

/// A short message in a pill near the bottom of the screen: it pops in,
/// stays a moment and fades away. A new one replaces the one before.
void showToast(BuildContext context, String message) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  final old = _toast;
  if (old != null && old.mounted) old.remove();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (context) => _Toast(
      message: message,
      onDone: () {
        if (_toast == entry) _toast = null;
        if (entry.mounted) entry.remove();
      },
    ),
  );
  _toast = entry;
  overlay.insert(entry);
}

class _Toast extends StatefulWidget {
  const _Toast({required this.message, required this.onDone});
  final String message;
  final VoidCallback onDone;

  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> with SingleTickerProviderStateMixin {
  // In (0.3 s), a moment to read (2.4 s), out (0.23 s).
  static const _ms = 2930.0;
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2930));

  @override
  void initState() {
    super.initState();
    _c.forward().whenCompleteOrCancel(() {
      if (mounted) widget.onDone();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final mq = MediaQuery.of(context);
    return Positioned(
      left: EpSpace.xxl,
      right: EpSpace.xxl,
      bottom: math.max(mq.viewInsets.bottom, mq.padding.bottom) + 110,
      child: IgnorePointer(
        child: Center(
          child: AnimatedBuilder(
            animation: _c,
            builder: (context, child) {
              final t = _c.value * _ms;
              var o = 1.0;
              var dy = 0.0;
              var sc = 1.0;
              if (t < 300) {
                final u = EpCurves.ease.transform(t / 300);
                o = u;
                dy = 10 * (1 - u);
                sc = 0.96 + 0.04 * u;
              } else if (t > 2700) {
                final u = Curves.easeIn.transform(((t - 2700) / 230).clamp(0.0, 1.0));
                o = 1 - u;
                dy = 6 * u;
              }
              return Opacity(
                opacity: o.clamp(0.0, 1.0),
                child: Transform.translate(offset: Offset(0, dy), child: Transform.scale(scale: sc, child: child)),
              );
            },
            child: Semantics(
              liveRegion: true,
              child: Material(
                color: p.ink,
                shape: const StadiumBorder(),
                elevation: 0,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  child: Text(
                    widget.message,
                    textAlign: TextAlign.center,
                    style: EpType.subhead.copyWith(color: p.ground, fontWeight: FontWeight.w500),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Short relative time for lists: 9:41, Yesterday, Mon, 12/3.
String shortTime(DateTime t, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(t.year, t.month, t.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return clockTime(t);
  if (diff == 1) return 'Yesterday';
  if (diff < 7) return const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][t.weekday - 1];
  return '${t.day}/${t.month}/${t.year % 100}';
}

String clockTime(DateTime t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}';

String dayLabel(DateTime t, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final diff = DateTime(n.year, n.month, n.day).difference(DateTime(t.year, t.month, t.day)).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${t.day} ${months[t.month - 1]}';
}
