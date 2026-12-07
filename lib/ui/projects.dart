import 'dart:async';

import 'package:flutter/material.dart';

import '../core/record.dart';
import 'common.dart';
import 'library.dart';
import 'minimal.dart';
import 'plan.dart';
import 'theme.dart';
import 'vault.dart';

const projectStatuses = ['idea', 'active', 'paused', 'done', 'archived'];

String statusLabel(String s) => switch (s) {
      'idea' => 'Idea',
      'active' => 'Active',
      'paused' => 'Paused',
      'done' => 'Done',
      'archived' => 'Archived',
      _ => s,
    };

int openTasksIn(String projectId) => svc.store.list(RecType.task).where((t) => t.project == projectId && t.data['done'] != true).length;

// ================================================================ Projects

class ProjectsBody extends StatelessWidget {
  const ProjectsBody({super.key});

  @override
  Widget build(BuildContext context) {
    return StoreBuilder(builder: (c) {
      final list = svc.store.list(RecType.project)
        ..sort((a, b) {
          final byStatus = _rank(a).compareTo(_rank(b));
          return byStatus != 0 ? byStatus : b.updatedAt.compareTo(a.updatedAt);
        });
      final cs = Theme.of(c).colorScheme;
      return ListView(padding: const EdgeInsets.only(bottom: 40), children: [
        ActionRow(children: [
          FilledButton.icon(
            onPressed: () async {
              final r = await svc.store.create(RecType.project, {
                'title': '',
                'status': 'active',
                'description': '',
                'goals': <String>[],
                'milestones': <Map<String, dynamic>>[],
                'inventory': <String>[],
                'notes': '',
                'resources': <String>[],
                'related': <String>[],
                'tags': <String>[],
              });
              if (c.mounted) await openRec(c, r);
            },
            icon: const Icon(Icons.add, size: 20),
            label: const Text('New project'),
          ),
        ]),
        for (final r in list)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
            child: Panel(
              onTap: () => openRec(c, r),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(r.displayTitle, style: Theme.of(c).textTheme.titleLarge)),
                  Text(statusLabel('${r.data['status'] ?? 'active'}'), style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
                ]),
                if ('${r.data['description'] ?? ''}'.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text('${r.data['description']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant)),
                ],
                if (((r.data['milestones'] as List?) ?? const []).isNotEmpty) ...[
                  const SizedBox(height: 12),
                  QuietProgress(value: progressOf(r)),
                ],
                const SizedBox(height: 8),
                Text(
                  [
                    '${(progressOf(r) * 100).round()}% of milestones',
                    '${openTasksIn(r.id)} open tasks',
                    if (nextMilestone(r) != null) 'Next: ${nextMilestone(r)!['text']}',
                  ].join(' · '),
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                ),
              ]),
            ),
          ),
      ]);
    });
  }

  static int _rank(Rec r) {
    final i = projectStatuses.indexOf('${r.data['status'] ?? 'active'}');
    // Active first, then ideas, paused, done, archived.
    return switch (i) { 1 => 0, 0 => 1, 2 => 2, 3 => 3, _ => 4 };
  }
}

class ProjectEditor extends StatefulWidget {
  const ProjectEditor({super.key, required this.id});
  final String id;

  @override
  State<ProjectEditor> createState() => _ProjectEditorState();
}

class _ProjectEditorState extends State<ProjectEditor> {
  late final TextEditingController _title;
  late final TextEditingController _desc;
  late final TextEditingController _notes;
  late final TextEditingController _tags;
  String _status = 'active';
  List<String> _goals = [];
  List<Map<String, dynamic>> _ms = [];
  List<String> _inventory = [];
  List<String> _resources = [];
  List<String> _related = [];
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    keepSaving(this, _saveNow);
    final r = svc.store.get(widget.id)!;
    final d = r.data;
    _title = TextEditingController(text: r.title);
    _desc = TextEditingController(text: '${d['description'] ?? ''}');
    _notes = TextEditingController(text: '${d['notes'] ?? ''}');
    _tags = TextEditingController(text: r.tags.join(', '));
    _status = '${d['status'] ?? 'active'}';
    List<String> strings(Object? v) => [
          for (final x in (v as List?) ?? const [])
            if (x is Map) '${x['title'] ?? x['url'] ?? ''}' else '$x',
        ];
    _goals = strings(d['goals']);
    _inventory = strings(d['inventory']);
    _resources = strings(d['resources']);
    _related = strings(d['related']);
    _ms = ((d['milestones'] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    touchRecent(widget.id);
  }

  Map<String, dynamic> _collect() => {
        ...?svc.store.get(widget.id)?.data,
        'title': _title.text,
        'description': _desc.text,
        'notes': _notes.text,
        'status': _status,
        'goals': _goals,
        'milestones': _ms,
        'inventory': _inventory,
        'resources': _resources,
        'related': _related,
        'tags': parseTags(_tags.text),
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

  void _now(VoidCallback f) {
    if (!mounted) return;
    setState(f);
    _changed();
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
    _title.dispose();
    _desc.dispose();
    _notes.dispose();
    _tags.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final done = _ms.where((m) => m['done'] == true).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Project'), actions: editorActions(context, widget.id)),
      body: SafeArea(
        top: false,
        child: ListView(padding: const EdgeInsets.fromLTRB(0, 4, 0, 48), children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextField(
                controller: _title,
                onChanged: (_) => _now(() {}),
                style: Theme.of(context).textTheme.headlineMedium,
                decoration: const InputDecoration(hintText: 'Project name', filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none),
              ),
              DotChoice<String>(
                options: projectStatuses,
                selected: _status,
                labelOf: statusLabel,
                onChanged: (v) => _now(() => _status = v ?? _status),
              ),
              const SizedBox(height: 12),
              TextField(controller: _desc, onChanged: (_) => _changed(), maxLines: null, minLines: 2, decoration: const InputDecoration(hintText: 'What it is')),
              const SizedBox(height: 14),
              QuietProgress(value: _ms.isEmpty ? 0 : done / _ms.length),
              const SizedBox(height: 6),
              Text(
                '${_ms.isEmpty ? 0 : (done * 100 / _ms.length).round()}% of milestones · ${openTasksIn(widget.id)} open tasks',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
              ),
            ]),
          ),
          _ListEditor(title: 'Goals', items: _goals, hint: 'Add a goal', onChanged: () => _now(() {})),
          const QuietHeader('Milestones'),
          for (var i = 0; i < _ms.length; i++)
            Row(children: [
              const SizedBox(width: 8),
              RoundCheck(
                value: _ms[i]['done'] == true,
                label: '${_ms[i]['text']}',
                onChanged: (v) => _now(() => _ms[i] = {..._ms[i], 'done': v}),
              ),
              Expanded(
                child: AnimatedDefaultTextStyle(
                  duration: kCalm,
                  style: TextStyle(
                    fontSize: 16,
                    color: _ms[i]['done'] == true ? cs.onSurfaceVariant : cs.onSurface,
                    decoration: _ms[i]['done'] == true ? TextDecoration.lineThrough : TextDecoration.none,
                  ),
                  child: Text('${_ms[i]['text']}'),
                ),
              ),
              IconButton(tooltip: 'Remove', icon: const Icon(Icons.close, size: 18), onPressed: () => _now(() => _ms.removeAt(i))),
              const SizedBox(width: 8),
            ]),
          _AddLine(hint: 'Add a milestone', onAdd: (t) => _now(() => _ms.add({'text': t, 'done': false}))),
          StoreBuilder(builder: (c) {
            final tasks = svc.store.list(RecType.task).where((t) => t.project == widget.id).toList()
              ..sort((a, b) => (a.data['done'] == true ? 1 : 0).compareTo(b.data['done'] == true ? 1 : 0));
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              QuietHeader('Tasks', action: 'Add', onAction: () => showTaskSheet(c, project: widget.id)),
              if (tasks.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                  child: Text('No tasks yet. Claude adds the ones it finds in your notes.', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13.5)),
                ),
              for (final t in tasks.take(30)) TaskTile(rec: t),
            ]);
          }),
          _ListEditor(title: 'Inventory', items: _inventory, hint: 'Add a component', onChanged: () => _now(() {})),
          _ListEditor(
            title: 'Resources',
            items: _resources,
            hint: 'Paste a link or write a note',
            onChanged: () => _now(() {}),
            onOpen: (s) => s.startsWith('http') ? openExternal(context, s) : null,
          ),
          const QuietHeader('Related projects'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: StoreBuilder(builder: (c) {
              final others = svc.store.list(RecType.project).where((p) => p.id != widget.id).toList();
              return Wrap(spacing: 18, children: [
                for (final p in others)
                  DotToggle(
                    label: p.displayTitle,
                    value: _related.contains(p.id),
                    onChanged: (v) => _now(() {
                      if (v) {
                        _related.add(p.id);
                      } else {
                        _related.remove(p.id);
                      }
                    }),
                  ),
              ]);
            }),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
            child: Column(children: [
              TextField(controller: _notes, onChanged: (_) => _changed(), maxLines: null, minLines: 3, decoration: const InputDecoration(hintText: 'Notes')),
              const SizedBox(height: 10),
              TextField(controller: _tags, onChanged: (_) => _changed(), decoration: const InputDecoration(hintText: 'Tags', prefixIcon: Icon(Icons.tag, size: 20))),
            ]),
          ),
          ConnectionsSection(id: widget.id),
        ]),
      ),
    );
  }
}

/// A titled list of short lines with add and remove.
class _ListEditor extends StatelessWidget {
  const _ListEditor({required this.title, required this.items, required this.hint, required this.onChanged, this.onOpen});
  final String title;
  final List<String> items;
  final String hint;
  final VoidCallback onChanged;
  final void Function(String s)? onOpen;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      QuietHeader(title),
      for (var i = 0; i < items.length; i++)
        Pressable(
          scale: 0.99,
          onTap: onOpen == null ? null : () => onOpen!(items[i]),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 8, 6),
            child: Row(children: [
              Container(width: 5, height: 5, decoration: BoxDecoration(color: cs.onSurfaceVariant, shape: BoxShape.circle)),
              const SizedBox(width: 14),
              Expanded(child: Text(items[i], style: const TextStyle(fontSize: 16, height: 1.35))),
              IconButton(
                tooltip: 'Remove',
                icon: const Icon(Icons.close, size: 18),
                onPressed: () {
                  items.removeAt(i);
                  onChanged();
                },
              ),
            ]),
          ),
        ),
      _AddLine(
        hint: hint,
        onAdd: (t) {
          items.add(t);
          onChanged();
        },
      ),
    ]);
  }
}

class _AddLine extends StatefulWidget {
  const _AddLine({required this.hint, required this.onAdd});
  final String hint;
  final ValueChanged<String> onAdd;

  @override
  State<_AddLine> createState() => _AddLineState();
}

class _AddLineState extends State<_AddLine> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _add() {
    final t = _c.text.trim();
    if (t.isEmpty) return;
    widget.onAdd(t);
    _c.clear();
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 12, 0),
        child: Row(children: [
          Expanded(child: TextField(controller: _c, onSubmitted: (_) => _add(), decoration: InputDecoration(hintText: widget.hint))),
          IconButton(tooltip: 'Add', icon: const Icon(Icons.add), onPressed: _add),
        ]),
      );
}

// ================================================================== Habits

int habitStreak(Rec r) {
  final days = ((r.data['days'] as List?) ?? const []).map((e) => '$e').toSet();
  var d = DateTime.now();
  if (!days.contains(dayKey(d))) d = d.subtract(const Duration(days: 1));
  var n = 0;
  while (days.contains(dayKey(d))) {
    n++;
    d = d.subtract(const Duration(days: 1));
  }
  return n;
}

Future<void> toggleHabit(Rec r, {DateTime? on}) async {
  final k = dayKey(on ?? DateTime.now());
  final days = ((r.data['days'] as List?) ?? const []).map((e) => '$e').toSet();
  if (!days.remove(k)) days.add(k);
  final sorted = days.toList()..sort();
  await svc.store.patch(r.id, {'days': sorted.length > 400 ? sorted.sublist(sorted.length - 400) : sorted}, reason: 'habit');
}

class HabitRow extends StatelessWidget {
  const HabitRow({super.key, required this.rec, this.showDays = true});
  final Rec rec;
  final bool showDays;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final days = ((rec.data['days'] as List?) ?? const []).map((e) => '$e').toSet();
    final today = DateTime.now();
    final last14 = [for (var i = 13; i >= 0; i--) dayKey(today.subtract(Duration(days: i)))];
    return Row(children: [
      const SizedBox(width: 8),
      RoundCheck(value: days.contains(dayKey(today)), label: 'Done today: ${rec.displayTitle}', onChanged: (_) => toggleHabit(rec)),
      Expanded(
        child: Pressable(
          scale: 0.99,
          onTap: () => showHabitSheet(context, rec: rec),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(rec.displayTitle, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w500)),
              const SizedBox(height: 2),
              Text('${habitStreak(rec)} day streak', style: TextStyle(fontSize: 13.5, color: cs.onSurfaceVariant)),
              if (showDays) ...[
                const SizedBox(height: 6),
                Row(children: [
                  for (final k in last14)
                    Container(
                      width: 8,
                      height: 8,
                      margin: const EdgeInsets.only(right: 5),
                      decoration: BoxDecoration(shape: BoxShape.circle, color: days.contains(k) ? cs.secondary : cs.surfaceContainerHighest),
                    ),
                ]),
              ],
            ]),
          ),
        ),
      ),
      const SizedBox(width: 16),
    ]);
  }
}

class HabitsBody extends StatelessWidget {
  const HabitsBody({super.key});

  @override
  Widget build(BuildContext context) {
    return StoreBuilder(builder: (c) {
      final list = svc.store.list(RecType.habit)..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      return ListView(padding: const EdgeInsets.only(bottom: 40), children: [
        ActionRow(children: [
          FilledButton.icon(onPressed: () => showHabitSheet(c), icon: const Icon(Icons.add, size: 20), label: const Text('New habit')),
        ]),
        if (list.isEmpty)
          const EmptyHint(icon: Icons.autorenew, title: 'No habits yet', text: 'Small things, done most days. EIDOS shows the last two weeks, not a score.'),
        for (final r in list) HabitRow(rec: r),
      ]);
    });
  }
}

Future<void> showHabitSheet(BuildContext c, {Rec? rec}) async {
  final ctl = TextEditingController(text: rec?.title ?? '');
  await showModalBottomSheet<void>(
    context: c,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(ctx).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(rec == null ? 'New habit' : 'Habit', style: Theme.of(ctx).textTheme.titleLarge),
        const SizedBox(height: 14),
        TextField(controller: ctl, autofocus: rec == null, decoration: const InputDecoration(hintText: 'Write one line, read 10 pages, practise…')),
        const SizedBox(height: 8),
        Text('Missing a day is fine. Nothing here is a target unless you make it one.', style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant, fontSize: 13.5)),
        const SizedBox(height: 14),
        Row(children: [
          if (rec != null)
            TextButton(
              onPressed: () async {
                Navigator.pop(ctx);
                await svc.store.delete(rec.id);
              },
              child: Text('Delete', style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
            ),
          const Spacer(),
          FilledButton(
            onPressed: () async {
              final t = ctl.text.trim();
              if (t.isEmpty) return;
              Navigator.pop(ctx);
              if (rec == null) {
                await svc.store.create(RecType.habit, {'title': t, 'days': <String>[]});
              } else {
                await svc.store.patch(rec.id, {'title': t});
              }
            },
            child: const Text('Save'),
          ),
        ]),
      ]),
    ),
  );
  // The controller is left to the garbage collector: the sheet may still be
  // animating closed when this returns.
}

// ================================================================== Today

class TodayBody extends StatelessWidget {
  const TodayBody({super.key});

  Future<void> _weekly(BuildContext c) async {
    final since = DateTime.now().subtract(const Duration(days: 7));
    final ms = since.millisecondsSinceEpoch;
    final tasks = svc.store.list(RecType.task);
    final done = tasks.where((t) => t.data['done'] == true && ((t.data['doneAt'] as num?) ?? 0) > ms).map((t) => '- ${t.displayTitle}').join('\n');
    final open = tasks.where((t) => t.data['done'] != true).take(20).map((t) {
      final d = taskDue(t);
      return '- ${t.displayTitle}${d == null ? '' : ' (due ${dayKey(d)})'}';
    }).join('\n');
    final projects = svc.store
        .list(RecType.project)
        .where((p) => p.data['status'] == 'active')
        .map((p) => '- ${p.displayTitle}: ${(progressOf(p) * 100).round()}% of milestones')
        .join('\n');
    final habits = svc.store.list(RecType.habit).map((h) {
      final n = ((h.data['days'] as List?) ?? const []).where((k) => (DateTime.tryParse('$k') ?? DateTime(2000)).isAfter(since)).length;
      return '- ${h.displayTitle}: $n of 7 days';
    }).join('\n');
    final pages = svc.store.list(RecType.journal).where((j) => (DateTime.tryParse('${j.data['date']}') ?? DateTime(2000)).isAfter(since)).length;
    await askClaudeAbout(
      c,
      title: 'Ask Claude about your week',
      hint: 'For example: what did I get done, and what should I keep for next week?',
      material: 'DONE THIS WEEK:\n$done\nOPEN:\n$open\nPROJECTS:\n$projects\nHABITS:\n$habits\nJOURNAL PAGES THIS WEEK: $pages',
      uses: [
        (
          'Save to Vault',
          (t) => svc.store.create(RecType.note, {
        'title': 'Weekly review · ${fmtDay(DateTime.now())}',
        'body': t,
        'tags': ['review'],
        'collection': 'Reviews',
            'pinned': false,
            'favorite': false,
          }),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return StoreBuilder(builder: (c) {
      final now = DateTime.now();
      final end = DateTime(now.year, now.month, now.day, 23, 59, 59);
      final open = svc.store.list(RecType.task).where((r) => r.data['done'] != true).toList()
        ..sort((a, b) => (taskDue(a) ?? DateTime(9999)).compareTo(taskDue(b) ?? DateTime(9999)));
      final overdue = open.where((r) => taskDue(r)?.isBefore(now) ?? false).toList();
      final today = open.where((r) => taskDue(r) != null && !taskDue(r)!.isBefore(now) && !taskDue(r)!.isAfter(end)).toList();
      final high = open.where((r) => r.data['priority'] == 'high' && !(taskDue(r) != null && !taskDue(r)!.isAfter(end))).toList();
      final habits = svc.store.list(RecType.habit)..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      return ListView(padding: const EdgeInsets.only(bottom: 40), children: [
        ActionRow(children: [
          FilledButton.icon(onPressed: () => showTaskSheet(c), icon: const Icon(Icons.add, size: 20), label: const Text('Task')),
          OutlinedButton(onPressed: () => _weekly(c), child: const Text('Ask about my week')),
        ]),
        if (overdue.isNotEmpty) ...[const QuietHeader('Overdue'), for (final r in overdue) TaskTile(rec: r)],
        if (today.isNotEmpty) ...[const QuietHeader('Today'), for (final r in today) TaskTile(rec: r)],
        if (high.isNotEmpty) ...[const QuietHeader('High priority'), for (final r in high) TaskTile(rec: r)],
        if (habits.isNotEmpty) ...[const QuietHeader('Habits today'), for (final h in habits) HabitRow(rec: h, showDays: false)],
        if (overdue.isEmpty && today.isEmpty && high.isEmpty && habits.isEmpty)
          const EmptyHint(icon: Icons.wb_twilight, title: 'A clear day', text: 'Nothing due. Add a task, or ask Claude about your week.'),
      ]);
    });
  }
}

// ================================================================ Calendar

class CalendarBody extends StatefulWidget {
  const CalendarBody({super.key});

  @override
  State<CalendarBody> createState() => _CalendarBodyState();
}

class _CalendarBodyState extends State<CalendarBody> {
  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  late String _sel = dayKey(DateTime.now());

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return StoreBuilder(builder: (c) {
      final tasks = svc.store.list(RecType.task);
      final byDay = <String, List<Rec>>{};
      for (final t in tasks) {
        final d = taskDue(t);
        if (d != null) byDay.putIfAbsent(dayKey(d), () => []).add(t);
      }
      final journal = {for (final j in svc.store.list(RecType.journal)) '${j.data['date']}': j};
      final first = DateTime(_month.year, _month.month, 1);
      final start = first.subtract(Duration(days: (first.weekday + 6) % 7));
      final todayKey = dayKey(DateTime.now());
      final selDate = DateTime.tryParse(_sel) ?? DateTime.now();
      final items = byDay[_sel] ?? const <Rec>[];
      return ListView(padding: const EdgeInsets.only(bottom: 40), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 8, 4),
          child: Row(children: [
            Expanded(child: Text(MaterialLocalizations.of(c).formatMonthYear(_month), style: Theme.of(c).textTheme.titleMedium)),
            IconButton(tooltip: 'Previous month', icon: const Icon(Icons.chevron_left), onPressed: () => setState(() => _month = DateTime(_month.year, _month.month - 1))),
            IconButton(tooltip: 'Next month', icon: const Icon(Icons.chevron_right), onPressed: () => setState(() => _month = DateTime(_month.year, _month.month + 1))),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(children: [
            Row(children: [
              for (final d in const ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
                Expanded(child: Center(child: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(d, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant))))),
            ]),
            for (var w = 0; w < 6; w++)
              Row(children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: _DayCell(
                      date: DateTime(start.year, start.month, start.day + w * 7 + i),
                      inMonth: DateTime(start.year, start.month, start.day + w * 7 + i).month == _month.month,
                      isToday: dayKey(DateTime(start.year, start.month, start.day + w * 7 + i)) == todayKey,
                      selected: dayKey(DateTime(start.year, start.month, start.day + w * 7 + i)) == _sel,
                      hasTask: byDay.containsKey(dayKey(DateTime(start.year, start.month, start.day + w * 7 + i))),
                      hasJournal: journal.containsKey(dayKey(DateTime(start.year, start.month, start.day + w * 7 + i))),
                      onTap: (k) => setState(() => _sel = k),
                    ),
                  ),
              ]),
          ]),
        ),
        QuietHeader(fmtDay(selDate), action: 'Add task', onAction: () => showTaskSheet(c, due: DateTime(selDate.year, selDate.month, selDate.day, 9))),
        for (final t in items) TaskTile(rec: t),
        if (journal[_sel] case final j?) RecTile(rec: j, leading: const Icon(Icons.menu_book_outlined), subtitle: 'Journal page'),
        if (items.isEmpty && journal[_sel] == null)
          Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: Text('Nothing on this day.', style: TextStyle(color: cs.onSurfaceVariant))),
      ]);
    });
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.date,
    required this.inMonth,
    required this.isToday,
    required this.selected,
    required this.hasTask,
    required this.hasJournal,
    required this.onTap,
  });

  final DateTime date;
  final bool inMonth;
  final bool isToday;
  final bool selected;
  final bool hasTask;
  final bool hasJournal;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Pressable(
      scale: 0.9,
      label: MaterialLocalizations.of(context).formatFullDate(date),
      selected: selected,
      onTap: () => onTap(dayKey(date)),
      child: AspectRatio(
        aspectRatio: 1,
        child: Stack(alignment: Alignment.center, children: [
          AnimatedOpacity(
            opacity: selected ? 1 : 0,
            duration: kCalm,
            curve: kEase,
            child: AnimatedScale(
              scale: selected ? 1 : 0.7,
              duration: kCalm,
              curve: kEase,
              child: FractionallySizedBox(
                widthFactor: 0.74,
                heightFactor: 0.74,
                child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: cs.onSurface, width: 1.4))),
              ),
            ),
          ),
          Text(
            '${date.day}',
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: isToday || selected ? FontWeight.w700 : FontWeight.w400,
              color: isToday ? cs.primary : (inMonth ? cs.onSurface : cs.onSurfaceVariant.withValues(alpha: 0.5)),
            ),
          ),
          if (hasTask || hasJournal)
            Positioned(
              bottom: 5,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (hasTask) Container(width: 4, height: 4, margin: const EdgeInsets.symmetric(horizontal: 1.5), decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle)),
                if (hasJournal) Container(width: 4, height: 4, margin: const EdgeInsets.symmetric(horizontal: 1.5), decoration: BoxDecoration(color: cs.secondary, shape: BoxShape.circle)),
              ]),
            ),
        ]),
      ),
    );
  }
}
