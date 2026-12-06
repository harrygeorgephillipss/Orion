import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../core/claude.dart';
import '../core/notify.dart';
import '../core/record.dart';
import 'common.dart';

/// Date and time picker that follows each platform's convention.
Future<DateTime?> pickDateTime(BuildContext c, DateTime initial, {bool withTime = true}) async {
  if (isCupertino(c)) {
    var value = initial;
    final ok = await showCupertinoModalPopup<bool>(
      context: c,
      builder: (ctx) => Container(
        height: 320,
        color: Theme.of(ctx).colorScheme.surface,
        child: SafeArea(
          top: false,
          child: Column(children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              CupertinoButton(child: const Text('Cancel'), onPressed: () => Navigator.pop(ctx, false)),
              CupertinoButton(child: const Text('Done'), onPressed: () => Navigator.pop(ctx, true)),
            ]),
            Expanded(
              child: CupertinoTheme(
                data: CupertinoThemeData(brightness: Theme.of(ctx).brightness),
                child: CupertinoDatePicker(
                  initialDateTime: initial,
                  mode: withTime ? CupertinoDatePickerMode.dateAndTime : CupertinoDatePickerMode.date,
                  onDateTimeChanged: (d) => value = d,
                ),
              ),
            ),
          ]),
        ),
      ),
    );
    return ok == true ? value : null;
  }
  final d = await showDatePicker(context: c, initialDate: initial, firstDate: DateTime(2020), lastDate: DateTime(2100));
  if (d == null) return null;
  if (!withTime || !c.mounted) return DateTime(d.year, d.month, d.day, 9);
  final t = await showTimePicker(context: c, initialTime: TimeOfDay.fromDateTime(initial));
  return DateTime(d.year, d.month, d.day, t?.hour ?? 9, t?.minute ?? 0);
}

DateTime? taskDue(Rec r) {
  final v = r.data['due'];
  return v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
}

/// Makes this device's scheduled reminders match the synced tasks, so a task
/// created on one phone also reminds on the other.
Future<void> reconcileReminders() async {
  final now = DateTime.now();
  for (final r in svc.store.list(RecType.task)) {
    final due = taskDue(r);
    if (r.data['remind'] == true && r.data['done'] != true && due != null && due.isAfter(now)) {
      await Notifier.schedule(r.id, r.displayTitle, 'Planned in EIDOS', due);
    } else {
      await Notifier.cancel(r.id);
    }
  }
  for (final r in svc.store.trash.where((r) => r.type == RecType.task)) {
    await Notifier.cancel(r.id);
  }
}

// =================================================================== Planner

class PlannerBody extends StatelessWidget {
  const PlannerBody({super.key});

  @override
  Widget build(BuildContext context) {
    return StoreBuilder(builder: (c) {
      final now = DateTime.now();
      final endToday = DateTime(now.year, now.month, now.day, 23, 59, 59);
      final all = svc.store.list(RecType.task);
      final open = all.where((r) => r.data['done'] != true).toList()
        ..sort((a, b) => (taskDue(a) ?? DateTime(9999)).compareTo(taskDue(b) ?? DateTime(9999)));
      final overdue = open.where((r) => taskDue(r) != null && taskDue(r)!.isBefore(now)).toList();
      final today = open.where((r) => taskDue(r) != null && !taskDue(r)!.isBefore(now) && !taskDue(r)!.isAfter(endToday)).toList();
      final later = open.where((r) => taskDue(r) != null && taskDue(r)!.isAfter(endToday)).toList();
      final anytime = open.where((r) => taskDue(r) == null).toList();
      final done = all.where((r) => r.data['done'] == true).toList()
        ..sort((a, b) => ((b.data['doneAt'] as num?) ?? 0).compareTo((a.data['doneAt'] as num?) ?? 0));

      Widget group(String title, List<Rec> items) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SectionTitle('$title · ${items.length}'),
            for (final r in items) TaskTile(rec: r),
          ]);

      return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
        ActionRow(children: [
          FilledButton.icon(onPressed: () => showTaskSheet(c), icon: const Icon(Icons.add_task), label: const Text('New task')),
        ]),
        if (all.isEmpty)
          const EmptyHint(icon: Icons.event_note_outlined, title: 'Nothing planned', text: 'Tasks with a time can remind you on every device.'),
        if (overdue.isNotEmpty) group('Overdue', overdue),
        if (today.isNotEmpty) group('Today', today),
        if (later.isNotEmpty) group('Upcoming', later),
        if (anytime.isNotEmpty) group('Anytime', anytime),
        if (done.isNotEmpty) group('Done', done.take(10).toList()),
      ]);
    });
  }
}

class TaskTile extends StatelessWidget {
  const TaskTile({super.key, required this.rec});
  final Rec rec;

  Future<void> _toggle() async {
    final done = rec.data['done'] != true;
    await svc.store.patch(rec.id, {'done': done, 'doneAt': done ? DateTime.now().millisecondsSinceEpoch : null});
    await reconcileReminders();
  }

  @override
  Widget build(BuildContext context) {
    final due = taskDue(rec);
    final done = rec.data['done'] == true;
    final cs = Theme.of(context).colorScheme;
    return ListTile(
      leading: Checkbox.adaptive(value: done, onChanged: (_) => _toggle()),
      title: Text(
        rec.displayTitle,
        style: done ? TextStyle(decoration: TextDecoration.lineThrough, color: cs.onSurfaceVariant) : null,
      ),
      subtitle: Text(
        [
          if (due != null) fmtWhen(due),
          if (rec.data['remind'] == true && !done) 'reminder on',
          if ('${rec.data['notes'] ?? ''}'.trim().isNotEmpty) '${rec.data['notes']}'.trim(),
        ].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: due != null && !done && due.isBefore(DateTime.now()) ? cs.error : cs.onSurfaceVariant),
      ),
      onTap: () => showTaskSheet(context, rec: rec),
    );
  }
}

Future<void> showTaskSheet(BuildContext c, {Rec? rec}) => showModalBottomSheet<void>(
      context: c,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _TaskSheet(rec: rec),
    );

class _TaskSheet extends StatefulWidget {
  const _TaskSheet({this.rec});
  final Rec? rec;

  @override
  State<_TaskSheet> createState() => _TaskSheetState();
}

class _TaskSheetState extends State<_TaskSheet> {
  late final TextEditingController _title = TextEditingController(text: widget.rec?.title ?? '');
  late final TextEditingController _notes = TextEditingController(text: '${widget.rec?.data['notes'] ?? ''}');
  DateTime? _due;
  bool _remind = false;

  @override
  void initState() {
    super.initState();
    final r = widget.rec;
    if (r != null) {
      _due = taskDue(r);
      _remind = r.data['remind'] == true;
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final t = _title.text.trim();
    if (t.isEmpty) {
      toast(context, 'Give the task a name.');
      return;
    }
    if (_remind && _due != null) {
      final ok = await Notifier.requestPermission();
      if (!ok && mounted) toast(context, 'Notifications are off for EIDOS, so the reminder may not show.');
    }
    final data = {
      ...?widget.rec?.data,
      'title': t,
      'notes': _notes.text.trim(),
      'due': _due?.millisecondsSinceEpoch,
      'remind': _remind && _due != null,
      'done': widget.rec?.data['done'] == true,
    };
    if (widget.rec == null) {
      await svc.store.create(RecType.task, data);
    } else {
      await svc.store.edit(widget.rec!.id, data);
    }
    await reconcileReminders();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.rec == null ? 'New task' : 'Task', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 14),
        TextField(controller: _title, autofocus: widget.rec == null, decoration: const InputDecoration(hintText: 'What needs doing?')),
        const SizedBox(height: 10),
        TextField(controller: _notes, maxLines: 3, minLines: 1, decoration: const InputDecoration(hintText: 'Notes')),
        const SizedBox(height: 10),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.schedule),
          title: Text(_due == null ? 'No date' : fmtWhen(_due!)),
          trailing: _due == null ? null : IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _due = null)),
          onTap: () async {
            final d = await pickDateTime(context, _due ?? DateTime.now().add(const Duration(hours: 1)));
            if (d != null) setState(() => _due = d);
          },
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: _remind,
          onChanged: _due == null ? null : (v) => setState(() => _remind = v),
          title: const Text('Remind me'),
          subtitle: Text(_due == null ? 'Pick a date first' : 'A notification at that time', style: TextStyle(color: cs.onSurfaceVariant)),
        ),
        const SizedBox(height: 10),
        Row(children: [
          if (widget.rec != null)
            TextButton(
              onPressed: () async {
                await svc.store.delete(widget.rec!.id);
                await Notifier.cancel(widget.rec!.id);
                if (context.mounted) Navigator.pop(context);
              },
              child: Text('Delete', style: TextStyle(color: cs.error)),
            ),
          const Spacer(),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ]),
      ]),
    );
  }
}

// =============================================================== Aspirations

double progressOf(Rec r) {
  final ms = (r.data['milestones'] as List?) ?? const [];
  if (ms.isEmpty) return 0;
  final done = ms.whereType<Map>().where((m) => m['done'] == true).length;
  return done / ms.length;
}

Map<String, dynamic>? nextMilestone(Rec r) {
  final ms = (r.data['milestones'] as List?) ?? const [];
  for (final m in ms.whereType<Map>()) {
    if (m['done'] != true) return m.cast<String, dynamic>();
  }
  return null;
}

class AspirationsBody extends StatelessWidget {
  const AspirationsBody({super.key});

  @override
  Widget build(BuildContext context) {
    return StoreBuilder(builder: (c) {
      final list = svc.store.list(RecType.aspiration);
      final cs = Theme.of(c).colorScheme;
      return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
        ActionRow(children: [
          FilledButton.icon(
            onPressed: () async {
              final r = await svc.store.create(RecType.aspiration, {'title': '', 'why': '', 'horizon': '', 'milestones': <Map<String, dynamic>>[]});
              if (c.mounted) await openRec(c, r);
            },
            icon: const Icon(Icons.flag_outlined),
            label: const Text('New aspiration'),
          ),
        ]),
        if (list.isEmpty)
          const EmptyHint(icon: Icons.flag_outlined, title: 'What are you reaching for?', text: 'A goal, the reason behind it, and the steps that get you there.'),
        for (final r in list)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
            child: Panel(
              onTap: () => openRec(c, r),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(r.displayTitle, style: Theme.of(c).textTheme.titleLarge),
                if ('${r.data['why'] ?? ''}'.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text('${r.data['why']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant)),
                ],
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(value: progressOf(r), minHeight: 6, color: cs.secondary, backgroundColor: cs.surfaceContainerHighest),
                ),
                const SizedBox(height: 8),
                Text(
                  [
                    '${(progressOf(r) * 100).round()}%',
                    if (nextMilestone(r) != null) 'Next: ${nextMilestone(r)!['text']}',
                    if ('${r.data['horizon'] ?? ''}'.isNotEmpty) 'by ${r.data['horizon']}',
                  ].join(' · '),
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                ),
              ]),
            ),
          ),
      ]);
    });
  }
}

class AspirationEditor extends StatefulWidget {
  const AspirationEditor({super.key, required this.id});
  final String id;

  @override
  State<AspirationEditor> createState() => _AspirationEditorState();
}

class _AspirationEditorState extends State<AspirationEditor> {
  late final TextEditingController _title;
  late final TextEditingController _why;
  final TextEditingController _newStep = TextEditingController();
  String _horizon = '';
  List<Map<String, dynamic>> _ms = [];
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    final r = svc.store.get(widget.id)!;
    _title = TextEditingController(text: r.title);
    _why = TextEditingController(text: '${r.data['why'] ?? ''}');
    _horizon = '${r.data['horizon'] ?? ''}';
    _ms = ((r.data['milestones'] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
  }

  Map<String, dynamic> _collect() => {
        ...?svc.store.get(widget.id)?.data,
        'title': _title.text,
        'why': _why.text,
        'horizon': _horizon,
        'milestones': _ms,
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

  @override
  void dispose() {
    _debounce?.cancel();
    final d = _collect();
    final id = widget.id;
    _save(d).then((_) => svc.store.discardIfEmpty(id));
    _title.dispose();
    _why.dispose();
    _newStep.dispose();
    super.dispose();
  }

  void _addStep(String text) {
    final t = text.trim();
    if (t.isEmpty) return;
    setState(() => _ms.add({'text': t, 'done': false}));
    _changed();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final done = _ms.where((m) => m['done'] == true).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Aspiration'), actions: editorActions(context, widget.id)),
      body: SafeArea(
        top: false,
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 40), children: [
          TextField(
            controller: _title,
            onChanged: (_) => _changed(),
            style: Theme.of(context).textTheme.headlineSmall,
            decoration: const InputDecoration(hintText: 'I want to…', filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none),
          ),
          TextField(controller: _why, onChanged: (_) => _changed(), maxLines: null, decoration: const InputDecoration(hintText: 'Why it matters to me')),
          const SizedBox(height: 10),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event_outlined),
            title: Text(_horizon.isEmpty ? 'No target date' : 'By $_horizon'),
            onTap: () async {
              final d = await pickDateTime(context, DateTime.tryParse(_horizon) ?? DateTime.now().add(const Duration(days: 90)), withTime: false);
              if (d != null) {
                setState(() => _horizon = dayKey(d));
                _changed();
              }
            },
          ),
          SectionTitle(
            'Milestones · $done of ${_ms.length}',
            trailing: TextButton.icon(
              onPressed: () {
                if (_title.text.trim().isEmpty) {
                  toast(context, 'Name the aspiration first.');
                  return;
                }
                showClaudeSheet(
                  context,
                  title: 'Suggested milestones',
                  run: () => svc.claude.ask(
                    system: Prompts.milestones,
                    turns: [ChatTurn('user', 'Aspiration: ${_title.text}\nWhy: ${_why.text}\nTarget: $_horizon')],
                    maxTokens: 400,
                  ),
                  useLabel: 'Add these milestones',
                  onUse: (t) {
                    for (final line in t.split('\n')) {
                      _addStep(line.replaceFirst(RegExp(r'^[\s\-\*\d\.\)]+'), ''));
                    }
                  },
                );
              },
              icon: const Icon(Icons.auto_awesome_outlined, size: 18),
              label: const Text('Ask Claude'),
            ),
          ),
          LinearProgressIndicator(value: _ms.isEmpty ? 0 : done / _ms.length, color: cs.secondary, backgroundColor: cs.surfaceContainerHighest),
          for (var i = 0; i < _ms.length; i++)
            CheckboxListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _ms[i]['done'] == true,
              title: Text('${_ms[i]['text']}'),
              secondary: IconButton(
                icon: const Icon(Icons.close),
                onPressed: () {
                  setState(() => _ms.removeAt(i));
                  _changed();
                },
              ),
              onChanged: (v) {
                setState(() => _ms[i] = {..._ms[i], 'done': v == true});
                _changed();
              },
            ),
          Row(children: [
            Expanded(child: TextField(controller: _newStep, decoration: const InputDecoration(hintText: 'Add a milestone'), onSubmitted: (v) {
              _addStep(v);
              _newStep.clear();
            })),
            const SizedBox(width: 8),
            IconButton.filled(
              onPressed: () {
                _addStep(_newStep.text);
                _newStep.clear();
              },
              icon: const Icon(Icons.add),
            ),
          ]),
        ]),
      ),
    );
  }
}
