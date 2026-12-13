import 'dart:typed_data';

import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/lock/app_lock.dart';
import '../../core/permissions.dart';
import '../../design/async_view.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'story_style.dart';

/// Create a text or photo Story, choose who sees it and how long it lasts.
/// The server enforces both: audience on every read, expiry by deletion.
class CreateStoryScreen extends StatefulWidget {
  const CreateStoryScreen({super.key});

  @override
  State<CreateStoryScreen> createState() => _CreateStoryScreenState();
}

class _CreateStoryScreenState extends State<CreateStoryScreen> {
  final _text = TextEditingController();
  final _caption = TextEditingController();
  String _background = 'ink';
  String _font = 'serif';
  String _audience = 'connections';
  int _hours = 24;
  Uint8List? _photo;
  String? _mime;
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    _caption.dispose();
    super.dispose();
  }

  static String? _sniff(Uint8List b) {
    if (b.length > 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) return 'image/jpeg';
    if (b.length > 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) return 'image/png';
    if (b.length > 12 && String.fromCharCodes(b.sublist(0, 4)) == 'RIFF' && String.fromCharCodes(b.sublist(8, 12)) == 'WEBP') return 'image/webp';
    return null;
  }

  Future<void> _pick(ImageSource source) async {
    if (source == ImageSource.camera && !await Permissions.ensure(context, AppPermission.camera)) return;
    try {
      final file = await awayFromEpisto(() => ImagePicker().pickImage(source: source, maxWidth: 2160, maxHeight: 2160, imageQuality: 85));
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final mime = _sniff(bytes);
      if (mime == null) {
        if (mounted) showToast(context, 'Use a JPEG, PNG or WebP photo');
        return;
      }
      setState(() {
        _photo = bytes;
        _mime = mime;
      });
    } catch (e) {
      if (mounted) showToast(context, 'Could not open that photo: $e');
    }
  }

  Future<void> _share() async {
    final repo = AppScope.read(context).repo;
    if (_photo == null && _text.text.trim().isEmpty) {
      showToast(context, 'Write something or pick a photo');
      return;
    }
    setState(() => _busy = true);
    try {
      if (_photo != null) {
        await repo.createPhotoStory(bytes: _photo!, mime: _mime!, caption: _caption.text, audience: _audience, durationHours: _hours);
      } else {
        await repo.createTextStory(text: _text.text.trim(), background: _background, font: _font, audience: _audience, durationHours: _hours);
      }
      if (mounted) {
        showToast(context, 'Shared to your Story');
        context.pop();
      }
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final fg = StoryStyle.text(_background);
    return Scaffold(
      appBar: AppBar(
        title: const Text('New Story'),
        actions: [
          TextButton(onPressed: _busy ? null : _share, child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Share')),
          const SizedBox(width: EpSpace.s),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(EpSpace.l),
        children: [
          AspectRatio(
            aspectRatio: 9 / 14,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(EpRadius.large),
              child: _photo != null
                  ? Stack(fit: StackFit.expand, children: [
                      Image.memory(_photo!, fit: BoxFit.cover),
                      Positioned(
                        right: EpSpace.s,
                        top: EpSpace.s,
                        child: IconButton.filled(
                          tooltip: 'Remove photo',
                          style: IconButton.styleFrom(backgroundColor: const Color(0x99000000), foregroundColor: const Color(0xFFFFFFFF)),
                          onPressed: () => setState(() => _photo = null),
                          icon: const Icon(Icons.close_rounded, color: Color(0xFFFFFFFF)),
                        ),
                      ),
                    ])
                  : Container(
                      color: StoryStyle.background(_background),
                      padding: const EdgeInsets.all(EpSpace.xxl),
                      alignment: Alignment.center,
                      child: TextField(
                        controller: _text,
                        maxLength: 500,
                        maxLines: null,
                        textAlign: TextAlign.center,
                        textCapitalization: TextCapitalization.sentences,
                        style: StoryStyle.font(_font, 26, fg),
                        cursorColor: fg,
                        decoration: InputDecoration(
                          hintText: 'Type something',
                          hintStyle: StoryStyle.font(_font, 26, fg.withValues(alpha: 0.5)),
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          counterText: '',
                        ),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: EpSpace.l),
          if (_photo == null) ...[
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(onPressed: () => _pick(ImageSource.gallery), icon: const Icon(Icons.photo_library_outlined), label: const Text('Gallery')),
              ),
              const SizedBox(width: EpSpace.m),
              Expanded(
                child: OutlinedButton.icon(onPressed: () => _pick(ImageSource.camera), icon: const Icon(Icons.photo_camera_outlined), label: const Text('Camera')),
              ),
            ]),
            const SizedBox(height: EpSpace.l),
            _label(context, 'Background'),
            Wrap(spacing: EpSpace.s, children: [
              for (final b in StoryStyle.backgrounds)
                Semantics(
                  container: true,
                  button: true,
                  selected: _background == b,
                  label: b,
                  child: InkResponse(
                    onTap: () => setState(() => _background = b),
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: StoryStyle.background(b),
                        shape: BoxShape.circle,
                        border: Border.all(color: _background == b ? p.ink : p.border, width: _background == b ? 3 : 1),
                      ),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: EpSpace.l),
            _label(context, 'Font'),
            Wrap(spacing: EpSpace.s, children: [
              for (final (id, label) in const [('serif', 'Serif'), ('sans', 'Sans'), ('mono', 'Mono')])
                EpChip(label: label, selected: _font == id, onTap: () => setState(() => _font = id)),
            ]),
          ] else ...[
            TextField(controller: _caption, maxLength: 300, decoration: const InputDecoration(hintText: 'Add a caption')),
          ],
          const SizedBox(height: EpSpace.l),
          _label(context, 'Who can see it'),
          Wrap(spacing: EpSpace.s, runSpacing: EpSpace.s, children: [
            for (final (id, label) in const [('connections', 'Connections'), ('close_friends', 'Close Friends'), ('everyone', 'Everyone')])
              EpChip(label: label, selected: _audience == id, onTap: () => setState(() => _audience = id)),
          ]),
          const SizedBox(height: EpSpace.l),
          _label(context, 'Disappears after'),
          Wrap(spacing: EpSpace.s, children: [
            for (final h in const [6, 12, 24, 48]) EpChip(label: '$h hours', selected: _hours == h, onTap: () => setState(() => _hours = h)),
          ]),
          const SizedBox(height: EpSpace.xl),
          Text(
            'When it expires, it disappears for everyone else. It stays in your private Story archive, which only you can see.',
            style: EpType.footnote.copyWith(color: p.secondary),
          ),
          const SizedBox(height: EpSpace.huge),
        ],
      ),
    );
  }

  Widget _label(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.only(bottom: EpSpace.s),
        child: Text(text, style: EpType.footnote.copyWith(color: EpPalette.of(context).secondary, fontWeight: FontWeight.w500)),
      );
}
