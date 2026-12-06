import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/record.dart';
import '../core/services.dart';
import 'library.dart';
import 'plan.dart';
import 'settings.dart';
import 'studio.dart';

Services get svc => Services.I;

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

/// The EIDOS mark: a ring (the whole) with a single vertical stroke (the form
/// within) and a point above it.
class EidosMark extends StatelessWidget {
  const EidosMark({super.key, this.size = 28, this.color});
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.square(size),
        painter: _MarkPainter(color ?? Theme.of(context).colorScheme.onSurface, Theme.of(context).colorScheme.primary),
      );
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.ink, this.signal);
  final Color ink;
  final Color signal;

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width;
    final stroke = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.075
      ..strokeCap = StrokeCap.round;
    final c = Offset(w / 2, w / 2);
    canvas.drawCircle(c, w * 0.42, stroke);
    canvas.drawLine(Offset(w / 2, w * 0.36), Offset(w / 2, w * 0.74), stroke);
    canvas.drawCircle(Offset(w / 2, w * 0.24), w * 0.065, Paint()..color = signal);
  }

  @override
  bool shouldRepaint(covariant _MarkPainter old) => old.ink != ink || old.signal != signal;
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(18), this.onTap});
  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: cs.outline)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 22, 12, 8),
        child: Row(children: [
          Expanded(child: Text(text, style: Theme.of(context).textTheme.titleMedium)),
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
        Icon(icon, size: 40, color: cs.onSurfaceVariant),
        const SizedBox(height: 14),
        Text(title, style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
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
    return ListTile(
      leading: leading,
      title: Text(rec.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          if (rec.isConflictCopy) 'Conflict copy',
          subtitle ?? fmtDay(rec.updated),
          if (rec.dirty && svc.sync.keyReady) 'not synced yet',
        ].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: rec.isConflictCopy ? cs.secondary : cs.onSurfaceVariant),
      ),
      trailing: trailing,
      onTap: onTap ?? () => openRec(context, rec),
    );
  }
}

class AdaptiveSegments<T extends Object> extends StatelessWidget {
  const AdaptiveSegments({super.key, required this.values, required this.labels, required this.selected, required this.onChanged});
  final List<T> values;
  final List<String> labels;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    if (isCupertino(context)) {
      return CupertinoSlidingSegmentedControl<T>(
        groupValue: selected,
        children: {
          for (var i = 0; i < values.length; i++)
            values[i]: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6), child: Text(labels[i])),
        },
        onValueChanged: (v) {
          if (v != null) onChanged(v);
        },
      );
    }
    return SegmentedButton<T>(
      showSelectedIcon: false,
      segments: [for (var i = 0; i < values.length; i++) ButtonSegment<T>(value: values[i], label: Text(labels[i]))],
      selected: {selected},
      onSelectionChanged: (s) => onChanged(s.first),
    );
  }
}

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

/// Opens the right screen for any record. Used by lists, search and Home.
Future<void> openRec(BuildContext c, Rec r) async {
  Widget page;
  switch (r.type) {
    case RecType.note:
      page = NoteEditor(id: r.id);
      break;
    case RecType.vault:
      page = VaultGate(child: NoteEditor(id: r.id));
      break;
    case RecType.journal:
      page = JournalEditor(id: r.id);
      break;
    case RecType.visual:
      page = VisualViewer(id: r.id);
      break;
    case RecType.voice:
      page = const ModulePage(title: 'Voice Studio', body: VoiceBody());
      break;
    case RecType.track:
      page = const ModulePage(title: 'SOUND', body: SoundBody());
      break;
    case RecType.task:
      page = const ModulePage(title: 'Planner', body: PlannerBody());
      break;
    case RecType.aspiration:
      page = AspirationEditor(id: r.id);
      break;
    case RecType.creation:
      page = CreationEditor(id: r.id);
      break;
    case RecType.chat:
      page = AskPage(chatId: r.id);
      break;
    case RecType.identity:
      page = const IdentityPage();
      break;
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
