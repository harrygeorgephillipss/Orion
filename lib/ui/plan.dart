import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../core/conflict.dart';
import '../core/notify.dart';
import '../core/record.dart';
import 'common.dart';
import 'minimal.dart';
import 'theme.dart';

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

const priorities = ['high', 'normal', 'low'];
const repeats = ['none', 'daily', 'weekly', 'monthly'];

String repeatLabel(String r) => switch (r) {
      'daily' => 'Every day',
      'weekly' => 'Every week',
      'monthly' => 'Every month',
      _ => 'Once',
    };

int _prioRank(Rec r) => switch (r.data['priority']) { 'high' => 0, 'low' => 2, _ => 1 };

/// Marks a task done or open. A repeating task gets its next occurrence,
/// created once (its id comes from the task and the next date).
Future<void> toggleTask(String id, bool done) async {
  final r = svc.store.get(id);
  if (r == null) return;
  await svc.store.patch(id, {'done': done, 'doneAt': done ? DateTime.now().millisecondsSinceEpoch : null});
  final rep = '${r.data['repeat'] ?? 'none'}';
  final due = taskDue(r);
  if (done && rep != 'none' && due != null) {
    final next = switch (rep) {
      'daily' => DateTime(due.year, due.month, due.day + 1, due.hour, due.minute),
      'weekly' => DateTime(due.year, due.month, due.day + 7, due.hour, due.minute),
      _ => DateTime(due.year, due.month + 1, due.day, due.hour, due.minute),
    };
    final nid = 'task-${fingerprintOf({'from': id, 'due': next.millisecondsSinceEpoch})}';
    if (svc.store.get(nid) == null) {
      final subs = [
        for (final s in (r.data['subtasks'] as List? ?? const []))
          if (s is Map) {...s.cast<String, dynamic>(), 'done': false},
      ];
      await svc.store.create(
        RecType.task,
        {...r.data, 'due': next.millisecondsSinceEpoch, 'done': false, 'doneAt': null, 'subtasks': subs},
        id: nid,
      );
    }
  }
  await reconcileReminders();
}

class PlannerBody extends StatelessWidget {
  const PlannerBody({super.key});

  @override
  Widget build(BuildContext context) {
    return StoreBuilder(builder: (c) {
      final now = DateTime.now();
      final all = svc.store.list(RecType.task);
      final open = all.where((r) => r.data['done'] != true).toList()
        ..sort((a, b) {
          final p = _prioRank(a).compareTo(_prioRank(b));
          return p != 0 ? p : (taskDue(a) ?? DateTime(9999)).compareTo(taskDue(b) ?? DateTime(9999));
        });
      final overdue = open.where((r) => taskDue(r)?.isBefore(now) ?? false).toList();
      final scheduled = open.where((r) => taskDue(r) != null && !taskDue(r)!.isBefore(now)).toList()
        ..sort((a, b) => taskDue(a)!.compareTo(taskDue(b)!));
      final anytime = open.where((r) => taskDue(r) == null).toList();
      final done = all.where((r) => r.data['done'] == true).toList()
        ..sort((a, b) => ((b.data['doneAt'] as num?) ?? 0).compareTo((a.data['doneAt'] as num?) ?? 0));

      List<Widget> group(String title, List<Rec> items) => [QuietHeader('$title · ${items.length}'), for (final r in items) TaskTile(rec: r)];

      return ListView(padding: const EdgeInsets.only(bottom: 40), children: [
        ActionRow(children: [
          FilledButton.icon(onPressed: () => showTaskSheet(c), icon: const Icon(Icons.add, size: 20), label: const Text('New task')),
        ]),
        if (all.isEmpty)
          const EmptyHint(icon: Icons.check_circle_outline, title: 'Nothing planned', text: 'Claude also finds tasks in your notes and voice notes.'),
        if (overdue.isNotEmpty) ...group('Overdue', overdue),
        if (scheduled.isNotEmpty) ...group('Scheduled', scheduled),
        if (anytime.isNotEmpty) ...group('Anytime', anytime),
        if (done.isNotEmpty) ...group('Done', done.take(15).toList()),
      ]);
    });
  }
}

class TaskTile extends StatelessWidget {
  const TaskTile({super.key, required this.rec});
  final Rec rec;

  @override
  Widget build(BuildContext context) {
    final due = taskDue(rec);
    final done = rec.data['done'] == true;
    final cs = Theme.of(context).colorScheme;
    final subs = (rec.data['subtasks'] as List?)?.whereType<Map>().toList() ?? const <Map>[];
    final late = due != null && !done && due.isBefore(DateTime.now());
    final pr = '${rec.data['priority'] ?? 'normal'}';
    final project = rec.project == null ? null : svc.store.get(rec.project!);
    final sub = [
      if (due != null) fmtWhen(due),
      if ('${rec.data['repeat'] ?? 'none'}' != 'none') repeatLabel('${rec.data['repeat']}').toLowerCase(),
      if (subs.isNotEmpty) '${subs.where((s) => s['done'] == true).length}/${subs.length} subtasks',
      if (project != null && !project.deleted) project.displayTitle,
      if (rec.data['remind'] == true && !done) 'reminder on',
    ].join(' · ');
    return Row(children: [
      const SizedBox(width: 8),
      RoundCheck(value: done, label: 'Done: ${rec.displayTitle}', onChanged: (v) => toggleTask(rec.id, v)),
      Expanded(
        child: Pressable(
          scale: 0.99,
          onTap: () => showTaskSheet(context, rec: rec),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 10, 20, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                if (pr != 'normal' && !done)
                  Container(
                    width: 6,
                    height: 6,
                    margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(shape: BoxShape.circle, color: pr == 'high' ? cs.error : cs.onSurfaceVariant),
                  ),
                Expanded(
                  child: AnimatedDefaultTextStyle(
                    duration: kCalm,
                    curve: kEase,
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w500,
                      color: done ? cs.onSurfaceVariant : cs.onSurface,
                      decoration: done ? TextDecoration.lineThrough : TextDecoration.none,
                    ),
                    child: Text(rec.displayTitle, maxLines: 2, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ]),
              if (sub.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: late ? cs.error : cs.onSurfaceVariant)),
                ),
            ]),
          ),
        ),
      ),
    ]);
  }
}

Future<void> showTaskSheet(BuildContext c, {Rec? rec, String? project, DateTime? due}) => showModalBottomSheet<void>(
      context: c,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _TaskSheet(rec: rec, project: project, due: due),
    );

class _TaskSheet extends StatefulWidget {
  const _TaskSheet({this.rec, this.project, this.due});
  final Rec? rec;
  final String? project;
  final DateTime? due;

  @override
  State<_TaskSheet> createState() => _TaskSheetState();
}

class _TaskSheetState extends State<_TaskSheet> {
  late final TextEditingController _title = TextEditingController(text: widget.rec?.title ?? '');
  late final TextEditingController _notes = TextEditingController(text: '${widget.rec?.data['notes'] ?? ''}');
  final TextEditingController _newSub = TextEditingController();
  DateTime? _due;
  bool _remind = false;
  String _priority = 'normal';
  String _repeat = 'none';
  String? _project;
  List<Map<String, dynamic>> _subs = [];

  @override
  void initState() {
    super.initState();
    final r = widget.rec;
    if (r != null) {
      _due = taskDue(r);
      _remind = r.data['remind'] == true;
      _priority = '${r.data['priority'] ?? 'normal'}';
      _repeat = '${r.data['repeat'] ?? 'none'}';
      _project = r.project;
      _subs = ((r.data['subtasks'] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    } else {
      _project = widget.project;
      _due = widget.due;
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    _newSub.dispose();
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
      'priority': _priority,
      'repeat': _due == null ? 'none' : _repeat,
      'project': _project,
      'subtasks': _subs,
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

  Future<void> _pickProject() async {
    final projects = svc.store.list(RecType.project).where((r) => r.data['status'] != 'archived').toList();
    final chosen = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => ListView(shrinkWrap: true, children: [
        QuietTile(title: 'No project', onTap: () => Navigator.pop(ctx, '')),
        for (final p in projects) QuietTile(title: p.displayTitle, onTap: () => Navigator.pop(ctx, p.id)),
      ]),
    );
    if (chosen != null && mounted) setState(() => _project = chosen.isEmpty ? null : chosen);
  }

  void _addSub() {
    final t = _newSub.text.trim();
    if (t.isEmpty) return;
    setState(() => _subs.add({'text': t, 'done': false}));
    _newSub.clear();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pr = _project == null ? null : svc.store.get(_project!);
    final src = widget.rec?.data['source'];
    final from = src is Map && src['by'] == 'claude' && src['from'] is String ? svc.store.get(src['from'] as String) : null;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.86),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
          Text(widget.rec == null ? 'New task' : 'Task', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 14),
          TextField(controller: _title, autofocus: widget.rec == null, decoration: const InputDecoration(hintText: 'What needs doing?')),
          const SizedBox(height: 10),
          TextField(controller: _notes, maxLines: 3, minLines: 1, decoration: const InputDecoration(hintText: 'Notes')),
          const SizedBox(height: 4),
          QuietTile(
            leading: const Icon(Icons.schedule),
            title: _due == null ? 'No date' : fmtWhen(_due!),
            subtitle: 'Due',
            trailing: _due == null ? null : IconButton(tooltip: 'Clear date', icon: const Icon(Icons.close, size: 18), onPressed: () => setState(() => _due = null)),
            onTap: () async {
              final d = await pickDateTime(context, _due ?? DateTime.now().add(const Duration(hours: 1)));
              if (d != null) setState(() => _due = d);
            },
          ),
          if (_due != null) ...[
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: _remind,
              onChanged: (v) => setState(() => _remind = v),
              title: const Text('Remind me'),
              subtitle: Text('A notification at that time, on each of your devices', style: TextStyle(color: cs.onSurfaceVariant)),
            ),
            Text('Repeat', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13.5)),
            DotChoice<String>(options: repeats, selected: _repeat, labelOf: repeatLabel, onChanged: (v) => setState(() => _repeat = v ?? 'none')),
          ],
          const SizedBox(height: 10),
          Text('Priority', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13.5)),
          DotChoice<String>(
            options: priorities,
            selected: _priority,
            labelOf: (p) => '${p[0].toUpperCase()}${p.substring(1)}',
            onChanged: (v) => setState(() => _priority = v ?? 'normal'),
          ),
          QuietTile(
            leading: const Icon(Icons.workspaces_outline),
            title: pr == null || pr.deleted ? 'No project' : pr.displayTitle,
            subtitle: 'Project',
            onTap: _pickProject,
          ),
          const SizedBox(height: 6),
          Text('Subtasks', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13.5)),
          for (var i = 0; i < _subs.length; i++)
            Row(children: [
              RoundCheck(
                value: _subs[i]['done'] == true,
                label: '${_subs[i]['text']}',
                onChanged: (v) {
                  if (mounted && i < _subs.length) setState(() => _subs[i] = {..._subs[i], 'done': v});
                },
              ),
              Expanded(child: Text('${_subs[i]['text']}')),
              IconButton(tooltip: 'Remove', icon: const Icon(Icons.close, size: 18), onPressed: () => setState(() => _subs.removeAt(i))),
            ]),
          Row(children: [
            Expanded(child: TextField(controller: _newSub, onSubmitted: (_) => _addSub(), decoration: const InputDecoration(hintText: 'Add a subtask'))),
            IconButton(tooltip: 'Add subtask', icon: const Icon(Icons.add), onPressed: _addSub),
          ]),
          if (from != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text('Suggested by Claude from "${from.displayTitle}".', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13.5)),
            ),
          const SizedBox(height: 14),
          Row(children: [
            if (widget.rec != null)
              TextButton(
                onPressed: () async {
                  if (!await confirm(context, 'Move this task to trash?', 'You can restore it from You › Recovery.')) return;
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
      ),
    );
  }
}

// ======================================================== project progress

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
