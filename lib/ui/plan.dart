import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../core/conflict.dart';
import '../core/notify.dart';
import '../core/reminders.dart' as rem;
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

DateTime? taskDue(Rec r) => rem.dueOf(r);

/// Makes this device's scheduled reminders match the stored ones, so a
/// reminder survives the app being closed, the phone restarting, and sync.
Future<void> reconcileReminders() => rem.reconcileReminders(svc.store);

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
  // A repeating reminder is repeated by the phone; done stops it.
  if (done && rep != 'none' && due != null && r.data['kind'] != 'reminder') {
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

// ================================================================= Reminders

String _repeatShort(String r) => switch (r) {
      'daily' => 'Every day',
      'weekly' => 'Every week',
      'monthly' => 'Every month',
      _ => 'Once',
    };

/// Reminders: what EIDOS will ring for, soonest first. Each one is stored
/// like any other item, and the phone rings it at its time whether or not
/// EIDOS is open.
class RemindersBody extends StatefulWidget {
  const RemindersBody({super.key});

  @override
  State<RemindersBody> createState() => _RemindersBodyState();
}

class _RemindersBodyState extends State<RemindersBody> with WidgetsBindingObserver {
  bool _notifications = true;
  bool _exact = true;
  bool _battery = true;
  String _maker = '';

  static const _makersWithAutostart = ['vivo', 'iqoo', 'oppo', 'realme', 'xiaomi', 'redmi', 'poco', 'oneplus', 'huawei', 'honor'];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final n = await Notifier.notificationsAllowed();
    final e = await Notifier.canExact();
    final b = await Notifier.batteryUnrestricted();
    final m = await Notifier.manufacturer();
    if (mounted) {
      setState(() {
        _notifications = n;
        _exact = e;
        _battery = b;
        _maker = m;
      });
    }
  }

  bool get _hasAutostart => _makersWithAutostart.any(_maker.contains);

  Widget _reliability(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    final vivo = _maker.contains('vivo') || _maker.contains('iqoo');
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Keep reminders on time', style: Theme.of(c).textTheme.titleSmall),
        const SizedBox(height: 4),
        Text(
          vivo
              ? 'vivo phones stop apps that are cleared from Recents, and their reminders with them. Allow these once:'
              : 'Your phone can pause EIDOS in the background. Allow these once:',
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13.5, height: 1.45),
        ),
        const SizedBox(height: 10),
        Wrap(spacing: 22, runSpacing: 8, children: [
          if (!_notifications)
            QuietAction(
              key: const Key('allow-notifications'),
              icon: Icons.notifications_none_rounded,
              label: 'Notifications',
              onTap: () async {
                await Notifier.requestPermission();
                await _check();
              },
            ),
          if (!_exact)
            QuietAction(
              icon: Icons.alarm_rounded,
              label: 'Exact times',
              onTap: () async {
                await Notifier.requestPermission();
                await _check();
              },
            ),
          if (!_battery)
            QuietAction(
              key: const Key('allow-background'),
              icon: Icons.battery_saver_outlined,
              label: 'Background',
              onTap: () async {
                await Notifier.askBatteryUnrestricted();
              },
            ),
          if (_hasAutostart)
            QuietAction(
              icon: Icons.restart_alt_rounded,
              label: 'Auto-start',
              onTap: () async {
                final maker = await Notifier.openAutostart();
                if (!maker && c.mounted) toast(c, 'In App info, open Battery and choose "Allow background activity" or "No restrictions".');
              },
            ),
        ]),
        if (vivo) ...[
          const SizedBox(height: 10),
          Text(
            'Also lock EIDOS in Recents (pull its card down until a lock shows), so "clear all" leaves it alone.',
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5, height: 1.45),
          ),
        ],
        if (_notifications && _exact && _battery)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () async {
                await svc.prefs.set('reminders_help_done', '1');
                if (mounted) setState(() {});
              },
              child: Text('Done', style: TextStyle(color: cs.onSurface)),
            ),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: svc.store,
      builder: (c, _) {
        final now = DateTime.now();
        final upcoming = rem.upcomingReminders(svc.store, now: now);
        final missed = svc.store
            .list(RecType.task)
            .where((r) => rem.wantsReminder(r) && rem.nextOccurrence(rem.dueOf(r)!, '${r.data['repeat'] ?? 'none'}', now) == null)
            .toList()
          ..sort((a, b) => rem.dueOf(b)!.compareTo(rem.dueOf(a)!));
        final dismissed = svc.prefs.get('reminders_help_done', '0') == '1';
        final needsHelp = Platform.isAndroid && (!_notifications || !_exact || !_battery || (_hasAutostart && !dismissed));
        return ListView(padding: const EdgeInsets.only(bottom: 120), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: QuietAction(
                key: const Key('remind-me'),
                icon: Icons.add_alarm_outlined,
                label: 'Remind me',
                onTap: () => showReminderSheet(c),
              ),
            ),
          ),
          if (needsHelp && (upcoming.isNotEmpty || !_notifications || !_battery)) _reliability(c),
          if (upcoming.isEmpty && missed.isEmpty)
            const EmptyHint(
              icon: Icons.notifications_none_rounded,
              title: 'No reminders yet',
              text: 'Tap Remind me. Each reminder is saved, and your phone rings it at its time even when EIDOS is closed.',
            ),
          if (upcoming.isNotEmpty) const QuietHeader('Coming up'),
          for (final (r, at) in upcoming) _ReminderTile(rec: r, at: at),
          if (missed.isNotEmpty) const QuietHeader('Earlier'),
          for (final r in missed) _ReminderTile(rec: r, at: rem.dueOf(r)!, past: true),
        ]);
      },
    );
  }
}

class _ReminderTile extends StatelessWidget {
  const _ReminderTile({required this.rec, required this.at, this.past = false});
  final Rec rec;
  final DateTime at;
  final bool past;

  @override
  Widget build(BuildContext context) {
    final repeat = '${rec.data['repeat'] ?? 'none'}';
    return QuietTile(
      key: Key('reminder-${rec.id}'),
      title: rec.displayTitle,
      subtitle: '${fmtWhen(at)}${repeat == 'none' ? '' : ' · ${_repeatShort(repeat)}'}',
      leading: RoundCheck(
        value: false,
        label: 'Done',
        onChanged: (_) async {
          await toggleTask(rec.id, true);
          if (context.mounted) toast(context, past || repeat == 'none' ? 'Done.' : 'Done. This reminder won\'t ring again.');
        },
      ),
      onTap: () => showReminderSheet(context, rec: rec),
    );
  }
}

Future<void> showReminderSheet(BuildContext c, {Rec? rec}) => showModalBottomSheet<void>(
      context: c,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _ReminderSheet(rec: rec),
    );

class _ReminderSheet extends StatefulWidget {
  const _ReminderSheet({this.rec});
  final Rec? rec;

  @override
  State<_ReminderSheet> createState() => _ReminderSheetState();
}

class _ReminderSheetState extends State<_ReminderSheet> {
  late final TextEditingController _what = TextEditingController(text: widget.rec?.title ?? '');
  DateTime? _when;
  String _repeat = 'none';

  @override
  void initState() {
    super.initState();
    final r = widget.rec;
    if (r != null) {
      _when = rem.dueOf(r);
      _repeat = '${r.data['repeat'] ?? 'none'}';
    }
  }

  @override
  void dispose() {
    _what.dispose();
    super.dispose();
  }

  DateTime _at(int dayOffset, int hour, [int minute = 0]) {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day + dayOffset, hour, minute);
  }

  List<(String, DateTime)> get _quick {
    final n = DateTime.now();
    final inHour = DateTime(n.year, n.month, n.day, n.hour, n.minute).add(const Duration(hours: 1));
    final evening = n.hour < 19 ? _at(0, 19) : _at(1, 19);
    return [('In 1 hour', inHour), (n.hour < 19 ? 'This evening' : 'Tomorrow evening', evening), ('Tomorrow morning', _at(1, 9))];
  }

  Future<void> _save() async {
    final what = _what.text.trim();
    if (what.isEmpty) {
      toast(context, 'What should EIDOS remind you about?');
      return;
    }
    final when = _when;
    if (when == null) {
      toast(context, 'Pick a time.');
      return;
    }
    if (_repeat == 'none' && !when.isAfter(DateTime.now())) {
      toast(context, 'That time has passed. Pick a later one.');
      return;
    }
    if (!svc.testMode) await Notifier.requestPermission();
    final data = {
      ...?widget.rec?.data,
      'title': what,
      'due': when.millisecondsSinceEpoch,
      'remind': true,
      'repeat': _repeat,
      'kind': 'reminder',
      'done': false,
      'priority': widget.rec?.data['priority'] ?? 'normal',
      'subtasks': widget.rec?.data['subtasks'] ?? <Map<String, dynamic>>[],
      'notes': widget.rec?.data['notes'] ?? '',
    };
    final Rec r = widget.rec == null ? await svc.store.create(RecType.task, data) : await svc.store.edit(widget.rec!.id, data);
    await reconcileReminders();
    final held = (await Notifier.pendingIds()).contains(Notifier.idFor(r.id));
    if (!mounted) return;
    Navigator.pop(context);
    if (!held && Notifier.ready) {
      toast(context, 'Saved. Notifications are off for EIDOS, so it may not ring. Allow them in Plan › Reminders.');
    } else {
      final next = rem.nextOccurrence(when, _repeat, DateTime.now()) ?? when;
      toast(context, 'I\'ll remind you ${fmtWhen(next)}.');
    }
  }

  Future<void> _delete() async {
    final r = widget.rec;
    if (r == null) return;
    await svc.store.delete(r.id);
    await Notifier.cancel(r.id);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(
            key: const Key('reminder-what'),
            controller: _what,
            autofocus: widget.rec == null,
            textCapitalization: TextCapitalization.sentences,
            style: const TextStyle(fontSize: 18),
            decoration: const InputDecoration(hintText: 'Remind me to…', border: InputBorder.none),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 18, runSpacing: 2, children: [
            for (final (label, at) in _quick)
              DotChip(label: label, on: _when != null && _when!.isAtSameMomentAs(at), onTap: () => setState(() => _when = at)),
            DotChip(
              key: const Key('reminder-pick'),
              label: 'Pick a time',
              on: _when != null && !_quick.any((q) => q.$2.isAtSameMomentAs(_when!)),
              onTap: () async {
                final picked = await pickDateTime(context, _when ?? _at(0, DateTime.now().hour + 1));
                if (picked != null && mounted) setState(() => _when = picked);
              },
            ),
          ]),
          const SizedBox(height: 6),
          Text(
            _when == null ? 'No time yet' : fmtWhen(_when!),
            key: const Key('reminder-when'),
            style: TextStyle(color: _when == null ? cs.onSurfaceVariant : cs.onSurface, fontSize: 15),
          ),
          const SizedBox(height: 16),
          DotChoice<String>(
            options: repeats,
            selected: _repeat,
            labelOf: _repeatShort,
            onChanged: (v) => setState(() => _repeat = v ?? 'none'),
          ),
          const SizedBox(height: 22),
          Row(children: [
            if (widget.rec != null)
              TextButton(onPressed: _delete, child: Text('Delete', style: TextStyle(color: cs.onSurfaceVariant))),
            const Spacer(),
            FilledButton(key: const Key('reminder-save'), onPressed: _save, child: const Text('Save')),
          ]),
        ]),
      ),
    );
  }
}
