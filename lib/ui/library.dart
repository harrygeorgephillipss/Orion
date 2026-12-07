import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

import '../core/media.dart';
import '../core/record.dart';
import 'common.dart';
import 'minimal.dart';
import 'vault.dart';

Map<String, dynamic> newJournalData(String day) => {
      'date': day,
      'mood': '',
      'prompt': '',
      'body': '',
      'tags': <String>[],
      'milestone': false,
      'listening': '',
      'reflections': <Map<String, dynamic>>[],
    };

List<String> parseTags(String s) =>
    s.split(RegExp(r'[,\s]+')).map((t) => t.trim().replaceFirst('#', '')).where((t) => t.isNotEmpty).toSet().toList();

// ===================================================================== Notes

class NotesBody extends StatelessWidget {
  const NotesBody({super.key, this.vault = false});
  final bool vault;

  @override
  Widget build(BuildContext context) {
    final type = vault ? RecType.vault : RecType.note;
    return StoreBuilder(builder: (c) {
      final list = svc.store.list(type)
        ..sort((a, b) {
          final pa = a.data['pinned'] == true ? 1 : 0;
          final pb = b.data['pinned'] == true ? 1 : 0;
          return pa != pb ? pb - pa : b.updatedAt.compareTo(a.updatedAt);
        });
      return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
        ActionRow(children: [
          FilledButton.icon(
            onPressed: () async {
              final r = await svc.store.create(type, {'title': '', 'body': '', 'tags': <String>[], 'collection': '', 'pinned': false, 'favorite': false});
              if (c.mounted) await openRec(c, r);
            },
            icon: const Icon(Icons.add),
            label: Text(vault ? 'New vault note' : 'New note'),
          ),
        ]),
        if (vault)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: Text(
              'Vault notes open only after Face ID, Touch ID, fingerprint or your passcode, and never appear in search.',
              style: TextStyle(color: Theme.of(c).colorScheme.onSurfaceVariant),
            ),
          ),
        if (list.isEmpty)
          EmptyHint(
            icon: vault ? Icons.lock_outline : Icons.sticky_note_2_outlined,
            title: vault ? 'Your Vault is empty' : 'No notes yet',
            text: vault ? 'Keep what should stay private here.' : 'Ideas, lists, lines you overheard. Everything lands here.',
          ),
        for (final r in list)
          RecTile(
            rec: r,
            leading: Icon(r.data['pinned'] == true ? Icons.push_pin : (vault ? Icons.lock_outline : Icons.notes)),
            subtitle: metaLine(r),
          ),
      ]);
    });
  }
}

class NoteEditor extends StatefulWidget {
  const NoteEditor({super.key, required this.id});
  final String id;

  @override
  State<NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<NoteEditor> {
  late final TextEditingController _title;
  late final TextEditingController _body;
  late final MetaController _meta;
  bool _pinned = false;
  bool _favorite = false;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    keepSaving(this, _saveNow);
    final r = svc.store.get(widget.id)!;
    _title = TextEditingController(text: r.title);
    _body = TextEditingController(text: r.body);
    _meta = MetaController(r);
    _pinned = r.data['pinned'] == true;
    _favorite = r.favorite;
    if (r.type == RecType.vault) {
      svc.organizer.openIds.add(widget.id);
    } else {
      editorOpened(widget.id);
    }
  }

  Map<String, dynamic> _collect() {
    final cur = svc.store.get(widget.id);
    final vault = cur?.type == RecType.vault;
    return {
      ...?cur?.data,
      'title': _title.text,
      'body': _body.text,
      if (vault) 'tags': parseTags(_meta.tags.text) else ..._meta.collect(),
      'pinned': _pinned,
      if (!vault) 'favorite': _favorite,
    };
  }

  Future<void> _save(Map<String, dynamic> data) async {
    final cur = svc.store.get(widget.id);
    if (cur == null || cur.deleted) return;
    await svc.store.edit(widget.id, data);
  }

  void _changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 900), () => _save(_collect()));
  }

  /// Saves at once (the app is leaving the screen or being closed).
  Future<void> _saveNow() async {
    _debounce?.cancel();
    await _save(_collect());
  }

  @override
  void dispose() {
    stopSaving(this);
    _debounce?.cancel();
    final data = _collect();
    final id = widget.id;
    _save(data).then((_) => svc.store.discardIfEmpty(id));
    editorClosed(id);
    _title.dispose();
    _body.dispose();
    _meta.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rec = svc.store.get(widget.id);
    final vault = rec?.type == RecType.vault;
    return Scaffold(
      appBar: AppBar(
        title: Text(vault ? 'Vault note' : 'Note'),
        actions: [
          if (!vault)
            IconButton(
              tooltip: _favorite ? 'Remove from favorites' : 'Favorite',
              icon: Icon(_favorite ? Icons.star_rounded : Icons.star_outline_rounded),
              onPressed: () {
                setState(() => _favorite = !_favorite);
                _changed();
              },
            ),
          IconButton(
            tooltip: _pinned ? 'Unpin' : 'Pin',
            icon: Icon(_pinned ? Icons.push_pin : Icons.push_pin_outlined),
            onPressed: () {
              setState(() => _pinned = !_pinned);
              _changed();
            },
          ),
          ...editorActions(context, widget.id),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 40), children: [
          TextField(
            controller: _title,
            onChanged: (_) => _changed(),
            style: Theme.of(context).textTheme.headlineSmall,
            decoration: const InputDecoration(hintText: 'Title', filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none),
          ),
          TextField(
            controller: _body,
            onChanged: (_) => _changed(),
            maxLines: null,
            minLines: 12,
            keyboardType: TextInputType.multiline,
            style: const TextStyle(fontSize: 17, height: 1.55),
            decoration: const InputDecoration(hintText: 'Start anywhere.', filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none),
          ),
          if (!vault) ...[const SizedBox(height: 8), NotePictures(noteId: widget.id)],
          if (vault) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _meta.tags,
              onChanged: (_) => _changed(),
              decoration: const InputDecoration(hintText: 'Tags, separated by commas', prefixIcon: Icon(Icons.tag, size: 20)),
            ),
          ] else ...[
            MetaFields(controller: _meta, onChanged: _changed),
            if (rec?.data['org'] is Map && '${(rec!.data['org'] as Map)['summary'] ?? ''}'.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  'Claude: ${(rec.data['org'] as Map)['summary']}',
                  style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13.5),
                ),
              ),
            ConnectionsSection(id: widget.id),
          ],
        ]),
      ),
    );
  }
}

/// Asks for biometrics / passcode before showing Vault content.
class VaultGate extends StatefulWidget {
  const VaultGate({super.key, required this.child, this.embedded = false});
  final Widget child;
  final bool embedded;

  @override
  State<VaultGate> createState() => _VaultGateState();
}

class _VaultGateState extends State<VaultGate> {
  bool _open = false;
  bool _checking = true;
  bool _supported = true;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    setState(() => _checking = true);
    _supported = await svc.lock.deviceSupported();
    final ok = _supported && await svc.lock.openVault();
    if (mounted) {
      setState(() {
        _open = ok;
        _checking = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_open && svc.lock.vaultOpen) {
      svc.lock.touchVault();
      return widget.child;
    }
    final body = Center(
      child: _checking
          ? const CircularProgressIndicator.adaptive()
          : EmptyHint(
              icon: Icons.lock_outline,
              title: 'Vault is locked',
              text: _supported
                  ? 'Verify it is you to open the Vault.'
                  : 'Set a screen lock (passcode, fingerprint or face) on this device to use the Vault.',
              action: _supported ? FilledButton(onPressed: _check, child: const Text('Unlock')) : null,
            ),
    );
    if (widget.embedded) return body;
    return Scaffold(appBar: AppBar(title: const Text('Vault')), body: body);
  }
}

// =================================================================== Journal

const _moods = <String>['Heavy', 'Low', 'Okay', 'Good', 'Bright'];


class JournalBody extends StatelessWidget {
  const JournalBody({super.key});

  Future<void> _today(BuildContext c) async {
    final key = dayKey(DateTime.now());
    final existing = svc.store.list(RecType.journal).where((r) => r.data['date'] == key);
    final r = existing.isNotEmpty
        ? existing.first
        : await svc.store.create(RecType.journal, newJournalData(key));
    if (c.mounted) await openRec(c, r);
  }

  @override
  Widget build(BuildContext context) {
    return StoreBuilder(builder: (c) {
      final list = svc.store.list(RecType.journal)
        ..sort((a, b) => '${b.data['date']}'.compareTo('${a.data['date']}'));
      return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
        ActionRow(children: [
          FilledButton.icon(onPressed: () => _today(c), icon: const Icon(Icons.edit_outlined), label: const Text("Today's page")),
        ]),
        if (list.isEmpty)
          const EmptyHint(icon: Icons.menu_book_outlined, title: 'Your journal starts tonight', text: 'One page a day, or one line. Both count.'),
        for (final r in list)
          RecTile(
            rec: r,
            leading: const Icon(Icons.menu_book_outlined),
            subtitle: [
              _dateLabel(r),
              if (r.data['milestone'] == true) 'Milestone',
              if ('${r.data['mood'] ?? ''}'.isNotEmpty) '${r.data['mood']}',
            ].join(' · '),
          ),
      ]);
    });
  }

  static String _dateLabel(Rec r) {
    final d = DateTime.tryParse('${r.data['date']}');
    return d == null ? fmtDay(r.created) : fmtDay(d);
  }
}

class JournalEditor extends StatefulWidget {
  const JournalEditor({super.key, required this.id});
  final String id;

  @override
  State<JournalEditor> createState() => _JournalEditorState();
}

class _JournalEditorState extends State<JournalEditor> {
  late final TextEditingController _body;
  late final TextEditingController _tags;
  late final TextEditingController _listening;
  String _mood = '';
  String _prompt = '';
  bool _milestone = false;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    keepSaving(this, _saveNow);
    final r = svc.store.get(widget.id)!;
    _body = TextEditingController(text: r.body);
    _tags = TextEditingController(text: r.tags.join(', '));
    _listening = TextEditingController(text: '${r.data['listening'] ?? ''}');
    _mood = '${r.data['mood'] ?? ''}';
    _prompt = '${r.data['prompt'] ?? ''}';
    _milestone = r.data['milestone'] == true;
    svc.organizer.openIds.add(widget.id);
  }

  Map<String, dynamic> _collect() => {
        ...?svc.store.get(widget.id)?.data,
        'body': _body.text,
        'mood': _mood,
        'prompt': _prompt,
        'milestone': _milestone,
        'tags': parseTags(_tags.text),
        'listening': _listening.text.trim(),
      };

  Future<void> _save(Map<String, dynamic> d) async {
    final cur = svc.store.get(widget.id);
    if (cur == null || cur.deleted) return;
    await svc.store.edit(widget.id, d);
  }

  void _changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 900), () => _save(_collect()));
  }

  /// Saves at once (the app is leaving the screen or being closed).
  Future<void> _saveNow() async {
    _debounce?.cancel();
    await _save(_collect());
  }

  @override
  void dispose() {
    stopSaving(this);
    _debounce?.cancel();
    final d = _collect();
    final id = widget.id;
    _save(d).then((_) => svc.store.discardIfEmpty(id));
    svc.organizer.openIds.remove(id);
    _body.dispose();
    _tags.dispose();
    _listening.dispose();
    super.dispose();
  }

  Future<void> _keepReflection(String text) async {
    await _save(_collect());
    final cur = svc.store.get(widget.id);
    if (cur == null) return;
    final list = [
      ...((cur.data['reflections'] as List?) ?? const []).whereType<Map>(),
      {'at': DateTime.now().millisecondsSinceEpoch, 'text': text},
    ];
    await svc.store.patch(widget.id, {'reflections': list}, reason: 'reflection');
    if (mounted) toast(context, 'Kept beside your entry. Your words are unchanged.');
  }

  @override
  Widget build(BuildContext context) {
    final r = svc.store.get(widget.id);
    final d = DateTime.tryParse('${r?.data['date']}') ?? DateTime.now();
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(fmtDay(d)), actions: editorActions(context, widget.id)),
      body: SafeArea(
        top: false,
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 40), children: [
          if (svc.organizer.trackMood) ...[
            Text('How was today?', style: TextStyle(color: cs.onSurfaceVariant)),
            DotChoice<String>(
              options: _moods,
              selected: _mood.isEmpty ? null : _mood,
              allowNone: true,
              onChanged: (v) {
                setState(() => _mood = v ?? '');
                _changed();
              },
            ),
            const SizedBox(height: 14),
          ],
          TextField(
            controller: _body,
            onChanged: (_) => _changed(),
            maxLines: null,
            minLines: 14,
            keyboardType: TextInputType.multiline,
            style: const TextStyle(fontSize: 17, height: 1.6),
            decoration: const InputDecoration(hintText: 'Dear diary…', filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () {
                if (_body.text.trim().isEmpty) {
                  toast(context, 'Write a little first.');
                  return;
                }
                askClaudeAbout(
                  context,
                  title: 'Ask Claude about this page',
                  material: _body.text,
                  uses: [('Keep beside my entry (your words stay unchanged)', _keepReflection)],
                );
              },
              icon: const Icon(Icons.auto_awesome_outlined, size: 18),
              label: const Text('Ask Claude'),
            ),
          ),
          StoreBuilder(builder: (c) {
            final refl = ((svc.store.get(widget.id)?.data['reflections'] as List?) ?? const []).whereType<Map>().toList();
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final x in refl)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Panel(
                    child: Text(
                      'Claude · ${fmtDay(DateTime.fromMillisecondsSinceEpoch(((x['at'] as num?) ?? 0).toInt()))}\n${x['text']}',
                      style: const TextStyle(height: 1.5),
                    ),
                  ),
                ),
            ]);
          }),
          const SizedBox(height: 18),
          DotToggle(
            label: 'Personal milestone',
            value: _milestone,
            onChanged: (v) {
              setState(() => _milestone = v);
              _changed();
            },
          ),
          const SizedBox(height: 8),
          TextField(controller: _tags, onChanged: (_) => _changed(), decoration: const InputDecoration(hintText: 'Tags', prefixIcon: Icon(Icons.tag, size: 20))),
          const SizedBox(height: 10),
          TextField(
            controller: _listening,
            onChanged: (_) => _changed(),
            decoration: const InputDecoration(hintText: 'Listening to', prefixIcon: Icon(Icons.music_note_outlined, size: 20)),
          ),
        ]),
      ),
    );
  }
}

// ============================================================== Visual Diary

/// Captures or picks a photo/video into the Visual Diary and opens it.
Future<void> addVisual(BuildContext c, ImageSource src, {bool video = false}) async {
  try {
    final picker = ImagePicker();
    await notePendingCapture(video: video);
    final XFile? x = video
        ? await picker.pickVideo(source: src, maxDuration: const Duration(minutes: 5))
        : await picker.pickImage(source: src, imageQuality: 88, maxWidth: 2400);
    await clearPendingCapture();
    if (x == null) return;
    final name = await Media.adopt(x.path);
    final r = await svc.store.create(
      RecType.visual,
      {'caption': '', 'kind': video ? 'video' : 'photo', 'ext': Media.extOf(name), 'date': dayKey(DateTime.now())},
      media: name,
    );
    if (c.mounted) await openRec(c, r);
  } catch (e) {
    if (c.mounted) toast(c, 'Could not open the ${src == ImageSource.camera ? 'camera' : 'library'}. Check EIDOS permissions in Settings.');
  }
}

/// Picks or takes one picture and stores it as a hidden Visual record that
/// belongs to [owner] (a note, or the identity's profile photo).
Future<Rec?> addPicture(BuildContext c, {required String owner, ImageSource? source}) async {
  final src = source ?? await pickImageSource(c);
  if (src == null) return null;
  try {
    await notePendingCapture(video: false, owner: owner);
    final x = await ImagePicker().pickImage(source: src, imageQuality: 88, maxWidth: 2400);
    await clearPendingCapture();
    if (x == null) return null;
    final name = await Media.adopt(x.path);
    return await svc.store.create(
      RecType.visual,
      {'caption': '', 'kind': 'photo', 'ext': Media.extOf(name), 'date': dayKey(DateTime.now()), 'attachedTo': owner},
      media: name,
    );
  } catch (_) {
    if (c.mounted) toast(c, 'Could not add the picture. Check EIDOS permissions in Settings.');
    return null;
  }
}

/// The pictures in a note, with "Add picture" (choose one or take one).
class NotePictures extends StatelessWidget {
  const NotePictures({super.key, required this.noteId});
  final String noteId;

  Future<void> _add(BuildContext c) async {
    final v = await addPicture(c, owner: noteId);
    final n = svc.store.get(noteId);
    if (v == null || n == null) return;
    await svc.store.patch(noteId, {'images': [...((n.data['images'] as List?) ?? const []).map((e) => '$e'), v.id]}, reason: 'attach');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return StoreBuilder(builder: (c) {
      final ids = ((svc.store.get(noteId)?.data['images'] as List?) ?? const []).map((e) => '$e');
      final pics = [for (final id in ids) if (svc.store.get(id) case final v? when !v.deleted) v];
      return SizedBox(
        height: 92,
        child: ListView(scrollDirection: Axis.horizontal, children: [
          for (final v in pics) Padding(padding: const EdgeInsets.only(right: 8), child: SizedBox(width: 92, child: _Thumb(rec: v))),
          Pressable(
            label: 'Add picture',
            onTap: () => _add(c),
            child: Container(
              width: 92,
              decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(10)),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.add_photo_alternate_outlined, color: cs.primary),
                const SizedBox(height: 6),
                Text('Picture', style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
              ]),
            ),
          ),
        ]),
      );
    });
  }
}

class VisualBody extends StatelessWidget {
  const VisualBody({super.key});

  @override
  Widget build(BuildContext context) {
    return StoreBuilder(builder: (c) {
      final list = svc.store.list(RecType.visual).where((r) => r.data['attachedTo'] == null).toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      final w = MediaQuery.of(c).size.width;
      final cols = w > 900 ? 5 : (w > 600 ? 4 : 3);
      return CustomScrollView(slivers: [
        SliverToBoxAdapter(
          child: ActionRow(children: [
            FilledButton.icon(onPressed: () => addVisual(c, ImageSource.gallery), icon: const Icon(Icons.photo_library_outlined), label: const Text('Choose a picture')),
            OutlinedButton.icon(onPressed: () => addVisual(c, ImageSource.camera), icon: const Icon(Icons.photo_camera_outlined), label: const Text('Take a photo')),
            OutlinedButton.icon(onPressed: () => addVisual(c, ImageSource.camera, video: true), icon: const Icon(Icons.videocam_outlined), label: const Text('Video')),
          ]),
        ),
        if (list.isEmpty)
          const SliverToBoxAdapter(
            child: EmptyHint(icon: Icons.photo_outlined, title: 'A diary you can see', text: 'Photos and short videos, each with a line about the moment.'),
          ),
        SliverPadding(
          padding: const EdgeInsets.all(12),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, mainAxisSpacing: 6, crossAxisSpacing: 6),
            delegate: SliverChildBuilderDelegate((ctx, i) => _Thumb(rec: list[i]), childCount: list.length),
          ),
        ),
      ]);
    });
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.rec});
  final Rec rec;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final local = rec.media != null && Media.file(rec.media!).existsSync();
    final video = rec.data['kind'] == 'video';
    Widget inner;
    if (local && !video) {
      inner = Image.file(Media.file(rec.media!), fit: BoxFit.cover, cacheWidth: 360);
    } else {
      inner = Container(
        color: cs.surfaceContainerHighest,
        child: Icon(local ? Icons.play_circle_outline : Icons.cloud_download_outlined, color: cs.onSurfaceVariant, size: 32),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Pressable(scale: 0.96, label: rec.displayTitle, onTap: () => openRec(context, rec), child: SizedBox.expand(child: inner)),
    );
  }
}

class VisualViewer extends StatefulWidget {
  const VisualViewer({super.key, required this.id});
  final String id;

  @override
  State<VisualViewer> createState() => _VisualViewerState();
}

class _VisualViewerState extends State<VisualViewer> {
  late final TextEditingController _caption;
  late Future<File?> _file;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    keepSaving(this, _saveNow);
    final r = svc.store.get(widget.id)!;
    _caption = TextEditingController(text: '${r.data['caption'] ?? ''}');
    _file = svc.sync.fetchMedia(r);
  }

  void _changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 900), _save);
  }

  Future<void> _save() async {
    final cur = svc.store.get(widget.id);
    if (cur == null || cur.deleted) return;
    await svc.store.patch(widget.id, {'caption': _caption.text});
  }

  /// Saves at once (the app is leaving the screen or being closed).
  Future<void> _saveNow() async {
    _debounce?.cancel();
    await _save();
  }

  @override
  void dispose() {
    stopSaving(this);
    _debounce?.cancel();
    _save();
    _caption.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = svc.store.get(widget.id);
    final video = r?.data['kind'] == 'video';
    return Scaffold(
      appBar: AppBar(title: Text(r == null ? '' : fmtDay(r.created)), actions: editorActions(context, widget.id)),
      body: SafeArea(
        top: false,
        child: ListView(children: [
          FutureBuilder<File?>(
            future: _file,
            builder: (c, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const SizedBox(height: 280, child: Center(child: CircularProgressIndicator.adaptive()));
              }
              final f = snap.data;
              if (f == null) {
                return const SizedBox(
                  height: 220,
                  child: EmptyHint(icon: Icons.cloud_off_outlined, title: 'Not on this device', text: 'Sign in to EIDOS Cloud to bring it here.'),
                );
              }
              if (video) return _VideoView(file: f);
              return InteractiveViewer(maxScale: 5, child: Image.file(f, fit: BoxFit.contain));
            },
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: TextField(
              controller: _caption,
              onChanged: (_) => _changed(),
              maxLines: null,
              decoration: const InputDecoration(hintText: 'A line about this moment'),
            ),
          ),
        ]),
      ),
    );
  }
}

class _VideoView extends StatefulWidget {
  const _VideoView({required this.file});
  final File file;

  @override
  State<_VideoView> createState() => _VideoViewState();
}

class _VideoViewState extends State<_VideoView> {
  late final VideoPlayerController _c;
  bool _ready = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _c = VideoPlayerController.file(widget.file);
    _c.initialize().then((_) {
      if (mounted) setState(() => _ready = true);
    }).catchError((Object _) {
      if (mounted) setState(() => _failed = true);
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return const SizedBox(height: 220, child: EmptyHint(icon: Icons.error_outline, title: 'Cannot play this video here', text: 'The format may not be supported on this device.'));
    }
    if (!_ready) return const SizedBox(height: 280, child: Center(child: CircularProgressIndicator.adaptive()));
    return AspectRatio(
      aspectRatio: _c.value.aspectRatio == 0 ? 16 / 9 : _c.value.aspectRatio,
      child: Stack(alignment: Alignment.center, children: [
        VideoPlayer(_c),
        ValueListenableBuilder<VideoPlayerValue>(
          valueListenable: _c,
          builder: (c, v, _) => IconButton.filledTonal(
            iconSize: 36,
            onPressed: () => v.isPlaying ? _c.pause() : _c.play(),
            icon: Icon(v.isPlaying ? (isCupertino(c) ? CupertinoIcons.pause_fill : Icons.pause) : (isCupertino(c) ? CupertinoIcons.play_fill : Icons.play_arrow)),
          ),
        ),
      ]),
    );
  }
}
