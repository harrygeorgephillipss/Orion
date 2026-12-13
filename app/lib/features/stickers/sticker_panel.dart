import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/lock/app_lock.dart';
import '../../core/models.dart';
import '../../core/permissions.dart';
import '../../core/repository.dart';
import '../../core/sticker_pack.dart';
import '../../design/async_view.dart';
import '../../design/tokens.dart';
import '../../design/sheet.dart';
import '../../design/widgets.dart';
import 'sticker_art.dart';
import 'sticker_editor.dart';

/// The sticker tray under a chat's message box: your own stickers (and the
/// way to make one), and EPISTO's. A tap sends; a long press on one of
/// yours deletes it.
class StickerPanel extends StatefulWidget {
  const StickerPanel({super.key, required this.repo, required this.onSendMine, required this.onSendPack, this.height = 290});
  final Repository repo;
  final ValueChanged<Sticker> onSendMine;
  final ValueChanged<String> onSendPack;
  final double height;

  @override
  State<StickerPanel> createState() => _StickerPanelState();
}

class _StickerPanelState extends State<StickerPanel> {
  // The tab last used, while EPISTO runs.
  static int _lastTab = 0;
  int _tab = _lastTab;
  List<Sticker>? _mine;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await widget.repo.stickers();
      if (mounted) setState(() => _mine = list);
    } catch (_) {
      if (mounted) setState(() => _mine = const []);
    }
  }

  void _show(int tab) {
    _lastTab = tab;
    setState(() => _tab = tab);
  }

  Future<void> _make() async {
    final source = await showEpSheet<ImageSource>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const ListTile(title: Text('Make a sticker from a photo')),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Take a photo'),
            onTap: () => Navigator.of(sheetContext).pop(ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Choose a photo'),
            onTap: () => Navigator.of(sheetContext).pop(ImageSource.gallery),
          ),
        ]),
      ),
    );
    if (source == null || !mounted) return;
    if (source == ImageSource.camera && !await Permissions.ensure(context, AppPermission.camera)) return;
    final XFile? photo;
    try {
      photo = await awayFromEpisto(() => ImagePicker().pickImage(source: source, requestFullMetadata: false));
    } on PlatformException catch (e) {
      if (mounted) showToast(context, e.code.contains('denied') ? 'EPISTO isn’t allowed to use that. Check Settings → Permissions.' : 'Could not open the photo.');
      return;
    }
    if (photo == null || !mounted) return;
    final png = await StickerEditorScreen.open(context, photo.path);
    if (png == null || !mounted) return;
    try {
      await widget.repo.addSticker(png);
      await _load();
      _show(0);
      if (mounted) showToast(context, 'Sticker saved. Tap it to send.');
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    }
  }

  Future<void> _delete(Sticker s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: const Text('Delete this sticker?'),
        content: const Text('It leaves your stickers. Where you already sent it, it stays in the chat.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await widget.repo.deleteSticker(s.id);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return Container(
      height: widget.height,
      decoration: BoxDecoration(color: p.bar, border: Border(top: BorderSide(color: p.hairline))),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(EpSpace.m, EpSpace.s, EpSpace.m, EpSpace.xs),
            child: Row(children: [
              _Tab(label: 'Mine', selected: _tab == 0, onTap: () => _show(0)),
              const SizedBox(width: EpSpace.s),
              _Tab(label: 'EPISTO', selected: _tab == 1, onTap: () => _show(1)),
            ]),
          ),
          Expanded(child: _tab == 0 ? _mineGrid(p) : _packGrid()),
        ],
      ),
    );
  }

  Widget _makeTile(EpPalette p) => Semantics(
        container: true,
        button: true,
        label: 'Make a sticker',
        excludeSemantics: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(EpRadius.medium),
          onTap: _make,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(EpRadius.medium),
              border: Border.all(color: p.border, width: 1.4),
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.add_rounded, color: p.ink),
              const SizedBox(height: 2),
              Text('Make', style: EpType.caption.copyWith(color: p.ink)),
            ]),
          ),
        ),
      );

  Widget _mineGrid(EpPalette p) {
    final mine = _mine;
    if (mine == null) return const EpLoading();
    final media = widget.repo.media;
    const padding = EdgeInsets.fromLTRB(EpSpace.m, EpSpace.xs, EpSpace.m, EpSpace.m);
    if (mine.isEmpty) {
      return LayoutBuilder(builder: (context, box) {
        final tile = (box.maxWidth - padding.horizontal - 3 * 6) / 4;
        return Padding(
          padding: padding,
          child: Align(
            alignment: Alignment.topLeft,
            child: Row(children: [
              SizedBox.square(dimension: tile, child: _makeTile(p)),
              const SizedBox(width: EpSpace.m),
              Expanded(
                child: Text('Make stickers from your photos. They’re kept on this phone.', style: EpType.footnote.copyWith(color: p.secondary)),
              ),
            ]),
          ),
        );
      });
    }
    return GridView.builder(
      padding: padding,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 4, mainAxisSpacing: 6, crossAxisSpacing: 6),
      itemCount: mine.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) return _makeTile(p);
        final s = mine[i - 1];
        return Semantics(
          container: true,
          button: true,
          label: 'Send your sticker $i',
          hint: 'Long press to delete',
          excludeSemantics: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(EpRadius.medium),
            onTap: () => widget.onSendMine(s),
            onLongPress: () => _delete(s),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: media == null
                  ? const SizedBox.shrink()
                  : Image.file(
                      media.fileOf(s.file),
                      fit: BoxFit.contain,
                      cacheWidth: 256,
                      gaplessPlayback: true,
                      errorBuilder: (context, error, stack) => Icon(Icons.broken_image_outlined, color: p.secondary),
                    ),
            ),
          ),
        );
      },
    );
  }

  Widget _packGrid() {
    final names = stickerPack.keys.toList();
    return LayoutBuilder(builder: (context, box) {
      final cell = (box.maxWidth - 2 * EpSpace.m - 3 * 6) / 4;
      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(EpSpace.m, EpSpace.xs, EpSpace.m, EpSpace.m),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 4, mainAxisSpacing: 6, crossAxisSpacing: 6),
        itemCount: names.length,
        itemBuilder: (context, i) => Semantics(
          container: true,
          button: true,
          label: 'Send ${stickerPack[names[i]]} sticker',
          excludeSemantics: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(EpRadius.medium),
            onTap: () => widget.onSendPack(names[i]),
            child: Center(child: EpistoSticker(name: names[i], size: cell * 0.86)),
          ),
        ),
      );
    });
  }
}

class _Tab extends StatelessWidget {
  const _Tab({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: '$label stickers',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(EpRadius.pill),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(color: selected ? p.ink : p.surface, borderRadius: BorderRadius.circular(EpRadius.pill)),
          child: Text(label, style: EpType.caption.copyWith(color: selected ? p.ground : p.ink, fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }
}
