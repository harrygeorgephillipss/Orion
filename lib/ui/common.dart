import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../core/claude.dart';
import '../core/media.dart';
import '../core/record.dart';
import '../core/services.dart';
import 'library.dart';
import 'minimal.dart';
import 'plan.dart';
import 'projects.dart';
import 'settings.dart';
import 'studio.dart';
import 'vault.dart';

Services get svc => Services.I;

// ------------------------------------------------ saving before the app closes

final Map<Object, Future<void> Function()> _openEditors = {};

/// An open editor registers how to save itself at once. When the app is
/// left (home button, app switcher, screen off) everything open is saved,
/// so closing EIDOS from Recents never loses the last words typed.
void keepSaving(Object editor, Future<void> Function() saveNow) => _openEditors[editor] = saveNow;

void stopSaving(Object editor) => _openEditors.remove(editor);

Future<void> saveEverythingNow() async {
  for (final save in List.of(_openEditors.values)) {
    try {
      await save();
    } catch (e) {
      debugPrint('EIDOS: save on close failed: $e');
    }
  }
}

// ------------------------------------- pictures taken while Android closed EIDOS

const _kPendingCapture = 'pending_capture';

/// Remembers what a camera or library pick is for, in case Android stops
/// EIDOS while the camera is open (phones short on memory do).
Future<void> notePendingCapture({required bool video, String? owner}) =>
    svc.prefs.set(_kPendingCapture, jsonEncode({'video': video, if (owner != null) 'owner': owner}));

Future<void> clearPendingCapture() => svc.prefs.set(_kPendingCapture, '');

/// After such a restart, saves the photo or video the camera returned.
/// Returns how many were saved.
Future<int> recoverLostCapture() async {
  if (!Platform.isAndroid) return 0;
  final raw = svc.prefs.get(_kPendingCapture, '');
  LostDataResponse lost;
  try {
    lost = await ImagePicker().retrieveLostData();
  } catch (_) {
    return 0;
  }
  if (lost.isEmpty) {
    if (raw.isNotEmpty) await clearPendingCapture();
    return 0;
  }
  Map<String, dynamic> ctx = {};
  try {
    if (raw.isNotEmpty) ctx = (jsonDecode(raw) as Map).cast<String, dynamic>();
  } catch (_) {}
  final owner = ctx['owner'] is String && svc.store.get(ctx['owner'] as String) != null ? ctx['owner'] as String : null;
  final files = lost.files ?? (lost.file == null ? const <XFile>[] : [lost.file!]);
  var saved = 0;
  for (final x in files) {
    try {
      final name = await Media.adopt(x.path);
      final video = lost.type == RetrieveType.video || Media.isVideo(name);
      await svc.store.create(
        RecType.visual,
        {'caption': '', 'kind': video ? 'video' : 'photo', 'ext': Media.extOf(name), 'date': dayKey(DateTime.now()), if (owner != null) 'attachedTo': owner},
        media: name,
      );
      saved++;
    } catch (e) {
      debugPrint('EIDOS: could not keep a recovered capture: $e');
    }
  }
  await clearPendingCapture();
  return saved;
}

bool isCupertino(BuildContext c) {
  final p = Theme.of(c).platform;
  return p == TargetPlatform.iOS || p == TargetPlatform.macOS;
}

String fmtDay(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  if (diff == -1) return 'Tomorrow';
  return DateFormat(d.year == now.year ? 'EEE d MMM' : 'd MMM yyyy').format(d);
}

String fmtWhen(DateTime d) => '${fmtDay(d)} · ${DateFormat.jm().format(d)}';

String fmtDuration(int ms) {
  final s = (ms / 1000).round();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

String dayKey(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

void toast(BuildContext c, String msg) {
  ScaffoldMessenger.maybeOf(c)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));
}

/// The EIDOS mark: Harry's line drawing of a face turned upward inside a
/// crescent, the same artwork as the app icon. Tinted to the theme's ink; a
/// bolder cut is used at small sizes so the lines stay visible.
class EidosMark extends StatelessWidget {
  const EidosMark({super.key, this.size = 28, this.color});
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => Image.asset(
        size < 48 ? 'assets/brand/eidos-mark-small.png' : 'assets/brand/eidos-mark.png',
        width: size,
        height: size,
        color: color ?? Theme.of(context).colorScheme.onSurface,
        colorBlendMode: BlendMode.srcIn,
        filterQuality: FilterQuality.medium,
        semanticLabel: 'EIDOS',
      );
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(18), this.onTap});
  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final box = DecoratedBox(
      decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(22)),
      child: Padding(padding: padding, child: child),
    );
    return onTap == null ? box : Pressable(scale: 0.985, onTap: onTap, child: box);
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 12, 6),
        child: Row(children: [
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ),
          if (trailing != null) trailing!,
        ]),
      );
}

class EmptyHint extends StatelessWidget {
  const EmptyHint({super.key, required this.icon, required this.title, required this.text, this.action});
  final IconData icon;
  final String title;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 48),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 30, color: cs.onSurfaceVariant.withValues(alpha: 0.6)),
        const SizedBox(height: 14),
        Text(title, style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
        const SizedBox(height: 6),
        Text(text, style: TextStyle(color: cs.onSurfaceVariant), textAlign: TextAlign.center),
        if (action != null) ...[const SizedBox(height: 18), action!],
      ]),
    );
  }
}

/// A row at the top of each module with its primary action(s).
class ActionRow extends StatelessWidget {
  const ActionRow({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Wrap(spacing: 10, runSpacing: 10, children: children),
      );
}

class RecTile extends StatelessWidget {
  const RecTile({super.key, required this.rec, this.subtitle, this.leading, this.trailing, this.onTap});
  final Rec rec;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return QuietTile(
      leading: leading,
      title: rec.displayTitle,
      subtitle: [
        if (rec.isConflictCopy) 'Conflict copy',
        if (rec.favorite) '★',
        subtitle ?? fmtDay(rec.updated),
        if (rec.dirty && svc.sync.keyReady) 'not synced yet',
      ].join(' · '),
      subtitleColor: rec.isConflictCopy ? cs.secondary : null,
      trailing: trailing,
      onTap: onTap ?? () => openRec(context, rec),
    );
  }
}

/// Item metadata line: collection, tags and date.
String metaLine(Rec r) => [
      if (r.collection.isNotEmpty) r.collection,
      if (r.tags.isNotEmpty) r.tags.take(3).map((t) => '#$t').join(' '),
      fmtDay(r.updated),
    ].join(' · ');

Widget _dialogAction(BuildContext c, String label, VoidCallback onPressed, {bool destructive = false, bool primary = false}) {
  if (isCupertino(c)) {
    return CupertinoDialogAction(
      isDestructiveAction: destructive,
      isDefaultAction: primary,
      onPressed: onPressed,
      child: Text(label),
    );
  }
  return TextButton(
    onPressed: onPressed,
    child: Text(label, style: destructive ? TextStyle(color: Theme.of(c).colorScheme.error) : null),
  );
}

Future<bool> confirm(BuildContext c, String title, String body, {String yes = 'Delete', bool destructive = true}) async {
  final r = await showAdaptiveDialog<bool>(
    context: c,
    builder: (ctx) => AlertDialog.adaptive(
      title: Text(title),
      content: Text(body),
      actions: [
        _dialogAction(ctx, 'Cancel', () => Navigator.pop(ctx, false)),
        _dialogAction(ctx, yes, () => Navigator.pop(ctx, true), destructive: destructive, primary: !destructive),
      ],
    ),
  );
  return r ?? false;
}

Future<String?> askText(BuildContext c, String title, {String initial = '', String hint = '', bool obscure = false}) async {
  final ctl = TextEditingController(text: initial);
  final r = await showAdaptiveDialog<String>(
    context: c,
    builder: (ctx) => AlertDialog.adaptive(
      title: Text(title),
      content: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Material(
          color: Colors.transparent,
          child: TextField(controller: ctl, autofocus: true, obscureText: obscure, decoration: InputDecoration(hintText: hint)),
        ),
      ),
      actions: [
        _dialogAction(ctx, 'Cancel', () => Navigator.pop(ctx)),
        _dialogAction(ctx, 'Save', () => Navigator.pop(ctx, ctl.text), primary: true),
      ],
    ),
  );
  return r;
}

/// Shows a long-running Claude request with a result sheet.
Future<void> showClaudeSheet(
  BuildContext c, {
  required String title,
  required Future<String> Function() run,
  String? useLabel,
  void Function(String text)? onUse,
}) {
  return showModalBottomSheet<void>(
    context: c,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => _ClaudeSheet(title: title, run: run, useLabel: useLabel, onUse: onUse),
  );
}

class _ClaudeSheet extends StatefulWidget {
  const _ClaudeSheet({required this.title, required this.run, this.useLabel, this.onUse});
  final String title;
  final Future<String> Function() run;
  final String? useLabel;
  final void Function(String text)? onUse;

  @override
  State<_ClaudeSheet> createState() => _ClaudeSheetState();
}

class _ClaudeSheetState extends State<_ClaudeSheet> {
  String? text;
  String? error;

  @override
  void initState() {
    super.initState();
    widget.run().then((t) {
      if (mounted) setState(() => text = t);
    }).catchError((Object e) {
      if (mounted) setState(() => error = '$e');
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.75),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 14),
          if (text == null && error == null)
            const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator.adaptive())),
          if (error != null) Text(error!, style: TextStyle(color: cs.error)),
          if (text != null) Flexible(child: SingleChildScrollView(child: SelectableText(text!, style: const TextStyle(fontSize: 16, height: 1.5)))),
          if (text != null && widget.onUse != null) ...[
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () {
                widget.onUse!(text!);
                Navigator.pop(context);
              },
              child: Text(widget.useLabel ?? 'Use this'),
            ),
          ],
        ]),
      ),
    );
  }
}

/// Ask Claude about something, in your own words. No preset instruction:
/// you write what you want; Claude gets your words and the material.
Future<void> askClaudeAbout(
  BuildContext c, {
  required String title,
  required String material,
  String hint = 'What would you like Claude to do with this?',
  List<(String, void Function(String text))> uses = const [],
}) =>
    showModalBottomSheet<void>(
      context: c,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _AskAboutSheet(title: title, material: material, hint: hint, uses: uses),
    );

class _AskAboutSheet extends StatefulWidget {
  const _AskAboutSheet({required this.title, required this.material, required this.hint, required this.uses});
  final String title;
  final String material;
  final String hint;
  final List<(String, void Function(String text))> uses;

  @override
  State<_AskAboutSheet> createState() => _AskAboutSheetState();
}

class _AskAboutSheetState extends State<_AskAboutSheet> {
  final _q = TextEditingController();
  String? _answer;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    final q = _q.text.trim();
    if (q.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _answer = null;
      _error = null;
    });
    try {
      final a = await svc.claude.ask(system: Prompts.base, turns: [ChatTurn('user', '$q\n\n---\n${widget.material}')]);
      if (mounted) setState(() => _answer = a);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
          Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          TextField(
            controller: _q,
            autofocus: true,
            minLines: 1,
            maxLines: 4,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _go(),
            decoration: InputDecoration(hintText: widget.hint),
          ),
          const SizedBox(height: 10),
          Align(alignment: Alignment.centerRight, child: FilledButton(onPressed: _busy ? null : _go, child: const Text('Ask'))),
          if (_busy) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator.adaptive())),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: TextStyle(color: cs.error))),
          if (_answer != null) ...[
            const SizedBox(height: 12),
            Panel(child: SelectableText(_answer!, style: const TextStyle(fontSize: 16, height: 1.5))),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: _answer!));
                  toast(context, 'Copied.');
                },
                child: const Text('Copy'),
              ),
              for (final (label, use) in widget.uses)
                FilledButton(
                  onPressed: () {
                    use(_answer!);
                    Navigator.pop(context);
                  },
                  child: Text(label),
                ),
            ]),
          ],
        ]),
      ),
    );
  }
}

/// The person's own photo if they added one, otherwise their initial.
class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({super.key, this.radius = 15});
  final double radius;

  static final Set<String> _fetching = {};

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: svc.store,
        builder: (c, _) {
          final cs = Theme.of(c).colorScheme;
          final id = svc.store.get(kIdentityId);
          final name = '${id?.data['name'] ?? ''}'.trim();
          final photoId = id?.data['photo'];
          final v = photoId is String ? svc.store.get(photoId) : null;
          if (v != null && !v.deleted) {
            final f = v.media == null ? null : Media.file(v.media!);
            if (f != null && f.existsSync()) return CircleAvatar(radius: radius, backgroundImage: FileImage(f));
            if (v.remoteMedia != null && _fetching.add(v.id)) svc.sync.fetchMedia(v);
          }
          return CircleAvatar(
            radius: radius,
            backgroundColor: cs.primary.withValues(alpha: 0.18),
            child: Text(
              name.isEmpty ? '·' : name.characters.first.toUpperCase(),
              style: TextStyle(fontSize: radius * 0.9, color: cs.primary, fontWeight: FontWeight.w700),
            ),
          );
        },
      );
}

/// Take a new picture or choose one you already have.
Future<ImageSource?> pickImageSource(BuildContext c) => showModalBottomSheet<ImageSource>(
      context: c,
      useSafeArea: true,
      builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
        QuietTile(leading: const Icon(Icons.photo_library_outlined), title: 'Choose a picture', onTap: () => Navigator.pop(ctx, ImageSource.gallery)),
        QuietTile(leading: const Icon(Icons.photo_camera_outlined), title: 'Take a photo', onTap: () => Navigator.pop(ctx, ImageSource.camera)),
        const SizedBox(height: 12),
      ]),
    );

/// Opens the right screen for any record. Used by lists, search and Home.
Future<void> openRec(BuildContext c, Rec r) async {
  Widget page;
  switch (r.type) {
    case RecType.note:
      page = NoteEditor(id: r.id);
    case RecType.vault:
      page = VaultGate(child: NoteEditor(id: r.id));
    case RecType.wellbeing:
      page = const VaultGate(child: WellbeingPage());
    case RecType.journal:
      page = JournalEditor(id: r.id);
    case RecType.visual:
      page = VisualViewer(id: r.id);
    case RecType.voice:
      page = VoiceEditor(id: r.id);
    case RecType.track:
      page = const ModulePage(title: 'SOUND', body: SoundBody());
    case RecType.playlist:
      page = PlaylistPage(id: r.id);
    case RecType.task:
      return showTaskSheet(c, rec: r);
    case RecType.habit:
      return showHabitSheet(c, rec: r);
    case RecType.project:
      page = ProjectEditor(id: r.id);
    case RecType.aspiration:
      final p = svc.store.get('project-${r.id}');
      page = p == null ? HistoryPage(id: r.id) : ProjectEditor(id: p.id);
    case RecType.doc:
      page = DocViewer(id: r.id);
    case RecType.link:
      page = LinkEditor(id: r.id);
    case RecType.creation:
      page = CreationEditor(id: r.id);
    case RecType.chat:
      page = AskPage(chatId: r.id);
    case RecType.identity:
      page = const IdentityPage();
    default:
      page = HistoryPage(id: r.id);
  }
  await Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => page));
}

/// A standalone screen for a module body (when opened from Home or search).
class ModulePage extends StatelessWidget {
  const ModulePage({super.key, required this.title, required this.body, this.actions});
  final String title;
  final Widget body;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title), actions: actions),
        body: SafeArea(top: false, child: body),
      );
}

/// Rebuilds when the store changes.
class StoreBuilder extends StatelessWidget {
  const StoreBuilder({super.key, required this.builder});
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: svc.store, builder: (c, _) => builder(c));
}

/// Standard editor app bar actions: history and delete.
List<Widget> editorActions(BuildContext c, String id, {VoidCallback? beforeDelete}) => [
      IconButton(
        tooltip: 'Version history',
        icon: Icon(isCupertino(c) ? CupertinoIcons.clock : Icons.history),
        onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => HistoryPage(id: id))),
      ),
      IconButton(
        tooltip: 'Move to trash',
        icon: Icon(isCupertino(c) ? CupertinoIcons.delete : Icons.delete_outline),
        onPressed: () async {
          if (!await confirm(c, 'Move to trash?', 'You can restore it from You › Recovery.')) return;
          beforeDelete?.call();
          await svc.store.delete(id);
          if (c.mounted) Navigator.of(c).pop();
        },
      ),
    ];
