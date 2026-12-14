import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/app_state.dart';
import '../../core/lock/app_lock.dart';
import '../../core/wallpaper.dart';
import '../../design/motion.dart';
import '../../design/tokens.dart';
import '../../design/wallpaper.dart';
import '../../design/widgets.dart';

/// Settings → Chat wallpaper: EPISTO's own, or a photo from this phone,
/// with a live preview, a dimmer and soft focus for photos.
class WallpaperScreen extends StatefulWidget {
  const WallpaperScreen({super.key});

  @override
  State<WallpaperScreen> createState() => _WallpaperScreenState();
}

class _WallpaperScreenState extends State<WallpaperScreen> {
  bool _busy = false;

  WallpaperSettings get _w => AppScope.read(context).wallpaper;

  Future<void> _photo({bool another = false}) async {
    final w = _w;
    if (!another && w.photo != null && w.id != 'photo') {
      await w.choose('photo');
      return;
    }
    final XFile? picked;
    try {
      picked = await awayFromEpisto(() => ImagePicker().pickImage(source: ImageSource.gallery, requestFullMetadata: false));
    } on PlatformException {
      if (mounted) showToast(context, 'Could not open your photos.');
      return;
    }
    if (picked == null || !mounted) return;
    setState(() => _busy = true);
    var ok = false;
    try {
      ok = await w.usePhoto(await picked.readAsBytes());
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) showToast(context, 'Couldn’t read that photo. Try a JPEG or PNG.');
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final w = _w;
    return Scaffold(
      appBar: AppBar(title: const Text('Chat wallpaper')),
      body: ListenableBuilder(
        listenable: w,
        builder: (context, _) => ListView(
          padding: EdgeInsets.fromLTRB(EpSpace.l, EpSpace.s, EpSpace.l, EpSpace.xxxl + MediaQuery.paddingOf(context).bottom),
          children: [
            _Preview(settings: w),
            const SizedBox(height: EpSpace.xl),
            Text('Behind Chats and every conversation, on this phone only.', style: EpType.footnote.copyWith(color: p.secondary)),
            const SizedBox(height: EpSpace.l),
            GridView.count(
              crossAxisCount: 4,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: EpSpace.m,
              crossAxisSpacing: EpSpace.m,
              childAspectRatio: 0.62,
              children: [
                _Swatch(
                  label: 'None',
                  selected: !w.on,
                  onTap: () => w.choose('none'),
                  child: ColoredBox(color: p.ground, child: Center(child: Icon(Icons.block_rounded, color: p.secondary, size: 22))),
                ),
                for (final id in WallpaperSettings.presets)
                  _Swatch(
                    label: WallpaperSettings.nameOf(id),
                    selected: w.on && w.id == id,
                    onTap: () => w.choose(id),
                    child: WallpaperView(id: id),
                  ),
                _Swatch(
                  label: 'Your photo',
                  selected: w.on && w.id == 'photo',
                  onTap: _busy ? null : () => _photo(),
                  child: w.photo == null
                      ? ColoredBox(
                          color: p.surface,
                          child: Center(
                            child: _busy
                                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                : Icon(Icons.add_photo_alternate_outlined, color: p.secondary, size: 22),
                          ),
                        )
                      : WallpaperView(id: 'photo', photo: w.photo),
                ),
              ],
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 280),
              curve: EpCurves.ease,
              alignment: Alignment.topCenter,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (w.on) ...[
                    const SizedBox(height: EpSpace.xl),
                    Row(children: [
                      Expanded(child: Text('Dim the wallpaper', style: EpType.body.copyWith(color: p.ink))),
                      Text('${(w.dim * 100).round()}%', style: EpType.callout.copyWith(color: p.secondary)),
                    ]),
                    Slider(
                      value: w.dim.clamp(0.0, 0.8),
                      max: 0.8,
                      divisions: 16,
                      label: '${(w.dim * 100).round()}%',
                      onChanged: (v) => w.setDim(v, save: false),
                      onChangeEnd: (v) => w.setDim(v),
                    ),
                  ],
                  if (w.on && w.id == 'photo') ...[
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Soft focus'),
                      subtitle: Text('Blurs the photo so messages stand out', style: EpType.footnote.copyWith(color: p.secondary)),
                      value: w.soft,
                      onChanged: (v) => w.setSoft(v),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: _busy ? null : () => _photo(another: true),
                        icon: const Icon(Icons.photo_library_outlined),
                        label: const Text('Choose another photo'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One wallpaper to choose: a small tile with its name underneath.
class _Swatch extends StatelessWidget {
  const _Swatch({required this.label, required this.selected, required this.onTap, required this.child});
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onTap!();
              },
        child: Pressable(
          scale: 0.95,
          child: Column(
            children: [
              Expanded(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: EpCurves.ease,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(EpRadius.medium + 3),
                    border: Border.all(color: selected ? p.ink : p.hairline, width: 2),
                  ),
                  child: ClipRRect(borderRadius: BorderRadius.circular(EpRadius.medium - 2), child: SizedBox.expand(child: child)),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: EpType.caption.copyWith(color: selected ? p.ink : p.secondary, fontWeight: selected ? FontWeight.w600 : FontWeight.w500),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// How chats look with the wallpaper: two messages and the message box.
class _Preview extends StatelessWidget {
  const _Preview({required this.settings});
  final WallpaperSettings settings;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final w = settings;
    Widget bubble(String text, bool mine) => Align(
          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            constraints: const BoxConstraints(maxWidth: 220),
            decoration: BoxDecoration(
              color: mine ? p.bubbleOut : p.bubbleIn,
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(18),
                topRight: const Radius.circular(18),
                bottomLeft: Radius.circular(mine ? 18 : 5),
                bottomRight: Radius.circular(mine ? 5 : 18),
              ),
            ),
            child: Text(text, style: EpType.callout.copyWith(color: mine ? p.onBubbleOut : p.ink)),
          ),
        );
    return ExcludeSemantics(
      child: Container(
        height: 300,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: p.ground,
          borderRadius: BorderRadius.circular(EpRadius.large + 4),
          border: Border.all(color: p.hairline),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 320),
              child: w.on
                  ? WallpaperView(key: ValueKey('${w.id}-${w.photo}-${w.soft}'), id: w.id, photo: w.photo, dim: w.dim, soft: w.soft)
                  : const SizedBox.expand(key: ValueKey('none')),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
              child: Column(
                children: [
                  Row(children: [
                    EpAvatar(id: 'wallpaper-preview', name: 'Meera Pillai', size: 30),
                    const SizedBox(width: 8),
                    Text('Meera Pillai', style: EpType.footnote.copyWith(color: p.ink, fontWeight: FontWeight.w600)),
                  ]),
                  const Spacer(),
                  bubble('Is it raining there too?', false),
                  bubble('Pouring. Perfect reading weather.', true),
                  const SizedBox(height: 12),
                  Container(
                    height: 40,
                    decoration: BoxDecoration(
                      color: (w.on ? p.bar.withValues(alpha: 0.62) : p.ground),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: p.border),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    alignment: Alignment.centerLeft,
                    child: Text('Message', style: EpType.callout.copyWith(color: p.secondary)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
