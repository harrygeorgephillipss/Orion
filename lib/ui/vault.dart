import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../core/media.dart';
import '../core/record.dart';
import 'common.dart';
import 'library.dart';
import 'minimal.dart';
import 'settings.dart';

// ============================================================ shared helpers

/// Opens a web address in the browser or the app that owns it.
Future<void> openExternal(BuildContext c, String url) async {
  final u = Uri.tryParse(url.trim());
  if (u == null || !(u.scheme == 'https' || u.scheme == 'http')) {
    toast(c, 'That is not a web address.');
    return;
  }
  try {
    final ok = await launchUrl(u, mode: LaunchMode.externalApplication);
    if (!ok && c.mounted) toast(c, 'Could not open the link.');
  } catch (_) {
    if (c.mounted) toast(c, 'Could not open the link.');
  }
}

/// Remembers what was opened, for "Recently opened" (this device only).
void touchRecent(String id) {
  final ids = svc.prefs.get('recent').split(',').where((x) => x.isNotEmpty && x != id).toList()..insert(0, id);
  svc.prefs.set('recent', ids.take(20).join(','), notify: false);
}

List<Rec> recentRecs({Set<String>? types}) => [
      for (final id in svc.prefs.get('recent').split(','))
        if (svc.store.get(id) case final r? when !r.deleted && (types == null || types.contains(r.type))) r,
    ];

/// Marks a record as open in an editor, so Claude does not reorganize it
/// underneath the person, and records it as recently opened.
void editorOpened(String id) {
  svc.organizer.openIds.add(id);
  touchRecent(id);
}

void editorClosed(String id) => svc.organizer.openIds.remove(id);

String fmtSize(int bytes) {
  if (bytes < 1024) return '$bytes bytes';
  if (bytes < 1048576) return '${(bytes / 1024).round()} KB';
  return '${(bytes / 1048576).toStringAsFixed(1)} MB';
}

// ============================================================ metadata fields

/// Tags, collection and project for any Vault item.
class MetaController {
  MetaController(Rec r)
      : tags = TextEditingController(text: r.tags.join(', ')),
        collection = TextEditingController(text: r.collection),
        project = r.project;

  final TextEditingController tags;
  final TextEditingController collection;
  String? project;

  Map<String, dynamic> collect() => {
        'tags': parseTags(tags.text),
        'collection': collection.text.trim(),
        'project': project,
      };

  void dispose() {
    tags.dispose();
    collection.dispose();
  }
}

class MetaFields extends StatefulWidget {
  const MetaFields({super.key, required this.controller, required this.onChanged, this.showCollection = true});
  final MetaController controller;
  final VoidCallback onChanged;
  final bool showCollection;

  @override
  State<MetaFields> createState() => _MetaFieldsState();
}

class _MetaFieldsState extends State<MetaFields> {
  Future<void> _pickProject() async {
    final projects = svc.store.list(RecType.project).where((r) => r.data['status'] != 'archived').toList();
    final chosen = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => ListView(shrinkWrap: true, children: [
        QuietTile(title: 'No project', onTap: () => Navigator.pop(ctx, '')),
        for (final pr in projects) QuietTile(title: pr.displayTitle, subtitle: '${pr.data['status'] ?? ''}', onTap: () => Navigator.pop(ctx, pr.id)),
      ]),
    );
    if (chosen == null) return;
    setState(() => widget.controller.project = chosen.isEmpty ? null : chosen);
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final pr = c.project == null ? null : svc.store.get(c.project!);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 12),
      TextField(controller: c.tags, onChanged: (_) => widget.onChanged(), decoration: const InputDecoration(hintText: 'Tags, separated by commas', prefixIcon: Icon(Icons.tag, size: 20))),
      if (widget.showCollection) ...[
        const SizedBox(height: 10),
        TextField(
          controller: c.collection,
          onChanged: (_) => widget.onChanged(),
          decoration: const InputDecoration(hintText: 'Collection (Poetry, School, Ideas…)', prefixIcon: Icon(Icons.folder_outlined, size: 20)),
        ),
      ],
      const SizedBox(height: 4),
      QuietTile(
        dense: true,
        leading: const Icon(Icons.workspaces_outline),
        title: pr == null || pr.deleted ? 'No project' : pr.displayTitle,
        subtitle: 'Project',
        onTap: _pickProject,
      ),
    ]);
  }
}

// ============================================================ knowledge links

/// What an item is connected to: its project, items it links, items linking
/// to it, where a task came from, and items sharing a tag.
List<(Rec, String)> connectionsOf(Rec r) {
  final out = <(Rec, String)>[];
  final seen = <String>{r.id};
  void add(Rec? x, String why) {
    if (x == null || x.deleted || seen.contains(x.id) || RecType.restricted.contains(x.type)) return;
    seen.add(x.id);
    out.add((x, why));
  }

  if (r.project != null) add(svc.store.get(r.project!), 'project');
  for (final id in r.links) {
    add(svc.store.get(id), 'linked');
  }
  final alive = svc.store.alive.toList();
  if (r.type == RecType.project) {
    for (final x in alive.where((x) => x.project == r.id)) {
      add(x, 'in this project');
    }
  }
  for (final x in alive.where((x) => x.links.contains(r.id))) {
    add(x, 'links here');
  }
  final src = r.data['source'];
  if (src is Map && src['from'] is String) add(svc.store.get(src['from'] as String), 'came from');
  final tags = r.tags.toSet();
  if (tags.isNotEmpty) {
    for (final x in alive.where((x) => x.tags.any(tags.contains)).take(30)) {
      add(x, 'shared tag');
    }
  }
  return out.take(24).toList();
}

class ConnectionsSection extends StatelessWidget {
  const ConnectionsSection({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context) {
    return StoreBuilder(builder: (c) {
      final r = svc.store.get(id);
      if (r == null) return const SizedBox.shrink();
      final links = connectionsOf(r);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        QuietHeader(
          'Connections',
          action: 'Link',
          onAction: () async {
            final x = await pickItem(c, 'Link to…');
            if (x == null || x.id == id) return;
            final cur = svc.store.get(id);
            if (cur == null) return;
            await svc.store.patch(id, {'links': <String>{...cur.links, x.id}.toList()}, reason: 'link');
          },
        ),
        if (links.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              'Nothing connected yet. Claude links related items as it organizes, or link one yourself.',
              style: TextStyle(color: Theme.of(c).colorScheme.onSurfaceVariant, fontSize: 13.5),
            ),
          ),
        for (final (x, why) in links) RecTile(rec: x, leading: Icon(iconFor(x.type)), subtitle: '${RecType.label(x.type)} · $why'),
      ]);
    });
  }
}

IconData iconFor(String type) => switch (type) {
      RecType.note => Icons.notes,
      RecType.doc => Icons.insert_drive_file_outlined,
      RecType.link => Icons.link,
      RecType.vault => Icons.lock_outline,
      RecType.journal => Icons.menu_book_outlined,
      RecType.voice => Icons.mic_none_outlined,
      RecType.visual => Icons.photo_outlined,
      RecType.task => Icons.check_circle_outline,
      RecType.habit => Icons.autorenew,
      RecType.project => Icons.workspaces_outline,
      RecType.creation => Icons.draw_outlined,
      RecType.track => Icons.music_note_outlined,
      RecType.playlist => Icons.queue_music,
      RecType.chat => Icons.auto_awesome_outlined,
      _ => Icons.circle_outlined,
    };

/// A searchable picker over everything a person can link.
Future<Rec?> pickItem(BuildContext c, String title, {Set<String>? types}) => showModalBottomSheet<Rec>(
      context: c,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _Picker(title: title, types: types),
    );

class _Picker extends StatefulWidget {
  const _Picker({required this.title, this.types});
  final String title;
  final Set<String>? types;

  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  final _q = TextEditingController();

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _q.text.trim();
    var items = q.isEmpty
        ? (svc.store.alive.where((r) => !RecType.restricted.contains(r.type) && r.type != RecType.chat).toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)))
        : svc.store.search(q).map((h) => h.rec).toList();
    if (widget.types != null) items = items.where((r) => widget.types!.contains(r.type)).toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: TextField(controller: _q, autofocus: true, onChanged: (_) => setState(() {}), decoration: InputDecoration(hintText: widget.title)),
          ),
          Expanded(
            child: ListView(children: [
              for (final r in items.take(60))
                QuietTile(
                  leading: Icon(iconFor(r.type)),
                  title: r.displayTitle,
                  subtitle: RecType.label(r.type),
                  onTap: () => Navigator.pop(context, r),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

// ============================================================ Vault lists

const vaultTypes = {RecType.note, RecType.doc, RecType.link, RecType.voice, RecType.visual};

Future<void> newNote(BuildContext c) async {
  final r = await svc.store.create(RecType.note, {'title': '', 'body': '', 'tags': <String>[], 'collection': '', 'pinned': false, 'favorite': false});
  if (c.mounted) await openRec(c, r);
}

Future<void> newLink(BuildContext c) async {
  final r = await svc.store.create(RecType.link, {'title': '', 'url': '', 'notes': '', 'tags': <String>[], 'collection': '', 'favorite': false});
  if (c.mounted) await openRec(c, r);
}

/// Imports any files into the Vault. The original file is copied unchanged.
Future<void> addDocs(BuildContext c) async {
  try {
    final res = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (res == null) return;
    Rec? last;
    for (final f in res.files) {
      final path = f.path;
      if (path == null) continue;
      final name = await Media.adopt(path);
      last = await svc.store.create(
        RecType.doc,
        {
          'title': p.basenameWithoutExtension(f.name),
          'fileName': f.name,
          'size': f.size,
          'ext': Media.extOf(name),
          'notes': '',
          'tags': <String>[],
          'collection': '',
          'favorite': false,
          'pinned': false,
        },
        media: name,
      );
    }
    if (last != null && c.mounted) {
      toast(c, 'Saved to your Vault. The original is kept as it is.');
      await openRec(c, last);
    }
  } catch (_) {
    if (c.mounted) toast(c, 'Could not import those files.');
  }
}

Widget _pill(bool primary, VoidCallback onPressed, String label) =>
    primary ? FilledButton(onPressed: onPressed, child: Text(label)) : OutlinedButton(onPressed: onPressed, child: Text(label));

class VaultAllBody extends StatefulWidget {
  const VaultAllBody({super.key, this.only});

  /// When set, lists one type (Files or Links) instead of everything.
  final String? only;

  @override
  State<VaultAllBody> createState() => _VaultAllBodyState();
}

class _VaultAllBodyState extends State<VaultAllBody> {
  bool _fav = false;
  String? _coll;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([svc.store, svc.prefs]),
      builder: (c, _) {
        final types = widget.only == null ? vaultTypes : {widget.only!};
        var list = svc.store.alive.where((r) => types.contains(r.type)).toList();
        final cols = list.map((r) => r.collection).where((x) => x.isNotEmpty).toSet().toList()..sort();
        if (_fav) list = list.where((r) => r.favorite).toList();
        if (_coll != null) list = list.where((r) => r.collection == _coll).toList();
        list.sort((a, b) {
          final pa = a.data['pinned'] == true ? 1 : 0;
          final pb = b.data['pinned'] == true ? 1 : 0;
          return pa != pb ? pb - pa : b.updatedAt.compareTo(a.updatedAt);
        });
        final recent = widget.only == null && !_fav && _coll == null && list.length > 6 ? recentRecs(types: types).take(4).toList() : const <Rec>[];
        return ListView(padding: const EdgeInsets.only(bottom: 40), children: [
          ActionRow(children: [
            if (widget.only == null || widget.only == RecType.note)
              FilledButton.icon(onPressed: () => newNote(c), icon: const Icon(Icons.add, size: 20), label: const Text('Note')),
            if (widget.only == null || widget.only == RecType.doc) _pill(widget.only != null, () => addDocs(c), 'Add files'),
            if (widget.only == null || widget.only == RecType.link) _pill(widget.only != null, () => newLink(c), 'Save a link'),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
            child: Wrap(spacing: 18, children: [
              DotToggle(label: 'Favorites', value: _fav, onChanged: (v) => setState(() => _fav = v)),
              for (final col in cols) DotChip(label: col, on: _coll == col, onTap: () => setState(() => _coll = _coll == col ? null : col)),
            ]),
          ),
          if (recent.isNotEmpty) ...[
            const QuietHeader('Recently opened'),
            for (final r in recent) RecTile(rec: r, leading: Icon(iconFor(r.type)), subtitle: '${RecType.label(r.type)} · ${metaLine(r)}'),
            const QuietHeader('Everything'),
          ],
          if (list.isEmpty)
            EmptyHint(
              icon: iconFor(widget.only ?? RecType.note),
              title: widget.only == RecType.doc ? 'No files yet' : (widget.only == RecType.link ? 'No links yet' : 'Your Vault is empty'),
              text: 'Notes, files, links, recordings and photos, kept in one place and organized by Claude.',
            ),
          for (final r in list)
            RecTile(
              rec: r,
              leading: Icon(r.data['pinned'] == true ? Icons.push_pin_outlined : iconFor(r.type)),
              subtitle: '${widget.only == null ? '${RecType.label(r.type)} · ' : ''}${metaLine(r)}',
            ),
        ]);
      },
    );
  }
}

/// Private: biometric-locked notes, plus the restricted Wellbeing page.
class PrivateBody extends StatelessWidget {
  const PrivateBody({super.key});

  @override
  Widget build(BuildContext context) {
    return StoreBuilder(builder: (c) {
      final list = svc.store.list(RecType.vault);
      final cs = Theme.of(c).colorScheme;
      return ListView(padding: const EdgeInsets.only(bottom: 40), children: [
        ActionRow(children: [
          FilledButton.icon(
            onPressed: () async {
              final r = await svc.store.create(RecType.vault, {'title': '', 'body': '', 'tags': <String>[], 'pinned': false});
              if (c.mounted) await Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => NoteEditor(id: r.id)));
            },
            icon: const Icon(Icons.lock_outline, size: 20),
            label: const Text('Private note'),
          ),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
          child: Text(
            'Opens only after Face ID, Touch ID, fingerprint or your passcode. Never searched, never organized, never sent to Claude.',
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13.5),
          ),
        ),
        QuietTile(
          leading: const Icon(Icons.favorite_border),
          title: 'Wellbeing',
          subtitle: 'Restricted notes, used in a conversation only when you switch them on',
          onTap: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => const WellbeingPage())),
        ),
        const QuietHeader('Private notes'),
        if (list.isEmpty) const EmptyHint(icon: Icons.lock_outline, title: 'Nothing private yet', text: 'Keep what should stay private here.'),
        for (final r in list)
          RecTile(
            rec: r,
            leading: const Icon(Icons.lock_outline),
            onTap: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => NoteEditor(id: r.id))),
          ),
      ]);
    });
  }
}

// ============================================================ File viewer

class DocViewer extends StatefulWidget {
  const DocViewer({super.key, required this.id});
  final String id;

  @override
  State<DocViewer> createState() => _DocViewerState();
}

class _DocViewerState extends State<DocViewer> {
  late final TextEditingController _title;
  late final TextEditingController _notes;
  late final MetaController _meta;
  Timer? _debounce;
  File? _file;
  String? _text;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    keepSaving(this, _saveNow);
    final r = svc.store.get(widget.id)!;
    _title = TextEditingController(text: r.title);
    _notes = TextEditingController(text: '${r.data['notes'] ?? ''}');
    _meta = MetaController(r);
    editorOpened(widget.id);
    _load(r);
  }

  Future<void> _load(Rec r) async {
    File? f;
    String? text;
    try {
      f = await svc.sync.fetchMedia(r);
      final ext = '${r.data['ext'] ?? ''}'.toLowerCase();
      if (f != null && const {'txt', 'md', 'csv', 'json'}.contains(ext) && await f.length() < 300000) {
        text = await f.readAsString();
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
        _file = f;
        _text = text;
        _loading = false;
      });
    }
  }

  Map<String, dynamic> _collect() => {
        ...?svc.store.get(widget.id)?.data,
        'title': _title.text,
        'notes': _notes.text,
        ..._meta.collect(),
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
    _save(_collect());
    editorClosed(widget.id);
    _title.dispose();
    _notes.dispose();
    _meta.dispose();
    super.dispose();
  }

  Future<void> _export() async {
    final f = _file;
    final r = svc.store.get(widget.id);
    if (f == null || r == null) return;
    try {
      final out = await FilePicker.platform.saveFile(
        dialogTitle: 'Save a copy',
        fileName: '${r.data['fileName'] ?? '${r.displayTitle}.${r.data['ext'] ?? 'bin'}'}',
        bytes: await f.readAsBytes(),
      );
      if (out != null && mounted) toast(context, 'Saved a copy.');
    } catch (_) {
      if (mounted) toast(context, 'Could not save a copy.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = svc.store.get(widget.id);
    final cs = Theme.of(context).colorScheme;
    final ext = '${r?.data['ext'] ?? ''}'.toLowerCase();
    final isImage = const {'png', 'jpg', 'jpeg', 'gif', 'webp', 'heic'}.contains(ext);
    return Scaffold(
      appBar: AppBar(title: const Text('File'), actions: [
        IconButton(
          tooltip: 'Favorite',
          icon: Icon(r?.favorite == true ? Icons.star_rounded : Icons.star_outline_rounded),
          onPressed: () => svc.store.patch(widget.id, {'favorite': r?.favorite != true}, reason: 'favorite'),
        ),
        ...editorActions(context, widget.id),
      ]),
      body: SafeArea(
        top: false,
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 40), children: [
          TextField(
            controller: _title,
            onChanged: (_) => _changed(),
            style: Theme.of(context).textTheme.headlineSmall,
            decoration: const InputDecoration(hintText: 'Title', filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none),
          ),
          Text(
            [
              '${r?.data['fileName'] ?? ''}',
              if (r?.data['size'] is num) fmtSize((r!.data['size'] as num).toInt()),
              'original kept unchanged',
            ].where((x) => x.isNotEmpty).join(' · '),
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13.5),
          ),
          const SizedBox(height: 14),
          if (_loading) const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator.adaptive())),
          if (!_loading && _file == null)
            Text('This file is not on this device yet. It downloads when sync is on.', style: TextStyle(color: cs.onSurfaceVariant)),
          if (_file != null && isImage) ClipRRect(borderRadius: BorderRadius.circular(16), child: Image.file(_file!, fit: BoxFit.contain)),
          if (_text != null)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(16)),
              child: SelectableText(_text!.length > 20000 ? '${_text!.substring(0, 20000)}…' : _text!, style: const TextStyle(height: 1.5)),
            ),
          if (_file != null) ...[
            const SizedBox(height: 12),
            Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(onPressed: _export, icon: const Icon(Icons.ios_share, size: 18), label: const Text('Save a copy'))),
          ],
          const SizedBox(height: 16),
          TextField(controller: _notes, onChanged: (_) => _changed(), maxLines: null, minLines: 2, decoration: const InputDecoration(hintText: 'What is this, and why did you keep it?')),
          MetaFields(controller: _meta, onChanged: _changed),
          if (r?.data['org'] is Map && '${(r!.data['org'] as Map)['summary'] ?? ''}'.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text('Claude: ${(r.data['org'] as Map)['summary']}', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13.5)),
            ),
          ConnectionsSection(id: widget.id),
        ]),
      ),
    );
  }
}

// ============================================================ Link editor

class LinkEditor extends StatefulWidget {
  const LinkEditor({super.key, required this.id});
  final String id;

  @override
  State<LinkEditor> createState() => _LinkEditorState();
}

class _LinkEditorState extends State<LinkEditor> {
  late final TextEditingController _url;
  late final TextEditingController _title;
  late final TextEditingController _notes;
  late final MetaController _meta;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    keepSaving(this, _saveNow);
    final r = svc.store.get(widget.id)!;
    _url = TextEditingController(text: '${r.data['url'] ?? ''}');
    _title = TextEditingController(text: r.title);
    _notes = TextEditingController(text: '${r.data['notes'] ?? ''}');
    _meta = MetaController(r);
    editorOpened(widget.id);
  }

  Map<String, dynamic> _collect() => {
        ...?svc.store.get(widget.id)?.data,
        'url': _url.text.trim(),
        'title': _title.text,
        'notes': _notes.text,
        ..._meta.collect(),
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
    editorClosed(id);
    _url.dispose();
    _title.dispose();
    _notes.dispose();
    _meta.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = svc.store.get(widget.id);
    return Scaffold(
      appBar: AppBar(title: const Text('Link'), actions: [
        IconButton(
          tooltip: 'Favorite',
          icon: Icon(r?.favorite == true ? Icons.star_rounded : Icons.star_outline_rounded),
          onPressed: () => svc.store.patch(widget.id, {'favorite': r?.favorite != true}, reason: 'favorite'),
        ),
        ...editorActions(context, widget.id),
      ]),
      body: SafeArea(
        top: false,
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 40), children: [
          TextField(
            controller: _url,
            autofocus: _url.text.isEmpty,
            keyboardType: TextInputType.url,
            onChanged: (_) => _changed(),
            decoration: const InputDecoration(hintText: 'https://'),
          ),
          const SizedBox(height: 10),
          TextField(controller: _title, onChanged: (_) => _changed(), decoration: const InputDecoration(hintText: 'Title')),
          const SizedBox(height: 10),
          TextField(controller: _notes, onChanged: (_) => _changed(), maxLines: null, minLines: 2, decoration: const InputDecoration(hintText: 'Why it matters')),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(onPressed: () => openExternal(context, _url.text), icon: const Icon(Icons.open_in_new, size: 18), label: const Text('Open link')),
          ),
          MetaFields(controller: _meta, onChanged: _changed),
          ConnectionsSection(id: widget.id),
        ]),
      ),
    );
  }
}
