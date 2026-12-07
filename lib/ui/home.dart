import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/record.dart';
import '../core/sync.dart';
import 'common.dart';
import 'intelligence.dart';
import 'intro.dart';
import 'library.dart';
import 'minimal.dart';
import 'plan.dart';
import 'shell.dart';
import 'theme.dart';
import 'vault.dart';

/// Home widgets, in their default order. The person can hide and reorder them.
const homeWidgets = <(String, String)>[
  ('priorities', "Today's priorities"),
  ('upcoming', 'Upcoming'),
  ('journal', 'Journal'),
  ('projects', 'Active projects'),
  ('recentVault', 'Recent in Vault'),
  ('recentRec', 'Recent recordings'),
  ('music', 'Music'),
  ('ai', 'Claude'),
];

List<String> homeOrder() {
  final all = homeWidgets.map((w) => w.$1).toList();
  final saved = svc.prefs.get('home_order').split(',').where(all.contains).toList();
  return [...saved, ...all.where((k) => !saved.contains(k))];
}

Set<String> homeHidden() => svc.prefs.get('home_hidden').split(',').where((x) => x.isNotEmpty).toSet();

List<Rec> prioritiesNow(List<Rec> open, DateTime endOfToday) {
  final l = open.where((r) => (taskDue(r) != null && !taskDue(r)!.isAfter(endOfToday)) || r.data['priority'] == 'high').toList()
    ..sort((a, b) => (taskDue(a) ?? DateTime(9999)).compareTo(taskDue(b) ?? DateTime(9999)));
  return l.take(5).toList();
}

class HomeBody extends StatefulWidget {
  const HomeBody({super.key});

  @override
  State<HomeBody> createState() => _HomeBodyState();
}

class _HomeBodyState extends State<HomeBody> {
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  String _greeting(String name) {
    final h = DateTime.now().hour;
    final who = name.isEmpty ? '' : ', $name';
    if (h < 4 || h >= 23) return 'Still up$who?';
    if (h < 12) return 'Good morning$who';
    if (h < 17) return 'Good afternoon$who';
    return 'Good evening$who';
  }

  Future<void> _today(BuildContext c) async {
    final key = dayKey(DateTime.now());
    final existing = svc.store.list(RecType.journal).where((r) => r.data['date'] == key);
    final r = existing.isNotEmpty ? existing.first : await svc.store.create(RecType.journal, newJournalData(key));
    if (c.mounted) await openRec(c, r);
  }

  Widget _widget(BuildContext c, String k) {
    final cs = Theme.of(c).colorScheme;
    final now = DateTime.now();
    final end = DateTime(now.year, now.month, now.day, 23, 59, 59);
    final open = svc.store.list(RecType.task).where((r) => r.data['done'] != true).toList();
    switch (k) {
      case 'priorities':
        final a = prioritiesNow(open, end);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          QuietHeader("Today's priorities", action: 'Plan', onAction: () => goTo(3, segment: 0)),
          if (a.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Text('Nothing urgent. A good day to make something.', style: TextStyle(color: cs.onSurfaceVariant)),
            ),
          for (final t in a) TaskTile(rec: t),
        ]);
      case 'upcoming':
        final shown = prioritiesNow(open, end).map((r) => r.id).toSet();
        final week = now.add(const Duration(days: 7));
        final a = open.where((r) => !shown.contains(r.id) && taskDue(r) != null && taskDue(r)!.isAfter(end) && taskDue(r)!.isBefore(week)).toList()
          ..sort((x, y) => taskDue(x)!.compareTo(taskDue(y)!));
        if (a.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const QuietHeader('Upcoming'),
          for (final t in a.take(4)) TaskTile(rec: t),
        ]);
      case 'journal':
        final todayKey = dayKey(now);
        final has = svc.store.list(RecType.journal).any((r) => r.data['date'] == todayKey && '${r.data['body'] ?? ''}'.trim().isNotEmpty);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const QuietHeader('Journal'),
          QuietTile(
            leading: const Icon(Icons.menu_book_outlined),
            title: has ? "Continue today's page" : "Write today's page",
            subtitle: has ? 'Pick up where you left off' : 'Nothing written yet today',
            onTap: () => _today(c),
          ),
        ]);
      case 'projects':
        final a = svc.store.list(RecType.project).where((p) => p.data['status'] == 'active').take(3).toList();
        if (a.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          QuietHeader('Active projects', action: 'All', onAction: () => goTo(3, segment: 4)),
          for (final p in a)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Panel(
                onTap: () => openRec(c, p),
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text(p.displayTitle, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
                    Text('${(progressOf(p) * 100).round()}%', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
                  ]),
                  const SizedBox(height: 10),
                  QuietProgress(value: progressOf(p)),
                ]),
              ),
            ),
        ]);
      case 'recentVault':
        final a = svc.store.alive.where((r) => const {RecType.note, RecType.doc, RecType.link}.contains(r.type)).toList()
          ..sort((x, y) => y.updatedAt.compareTo(x.updatedAt));
        if (a.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          QuietHeader('Recent in Vault', action: 'Vault', onAction: () => goTo(1, segment: 0)),
          for (final r in a.take(3)) RecTile(rec: r, leading: Icon(iconFor(r.type)), subtitle: '${RecType.label(r.type)} · ${metaLine(r)}'),
        ]);
      case 'recentRec':
        final a = [...svc.store.list(RecType.voice), ...svc.store.list(RecType.visual)]..sort((x, y) => y.createdAt.compareTo(x.createdAt));
        if (a.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const QuietHeader('Recent recordings'),
          for (final r in a.take(3)) RecTile(rec: r, leading: Icon(iconFor(r.type)), subtitle: '${RecType.label(r.type)} · ${fmtWhen(r.created)}'),
        ]);
      case 'music':
        final played = svc.store.list(RecType.track).where((t) => t.data['lastPlayed'] is num).toList()
          ..sort((x, y) => (y.data['lastPlayed'] as num).compareTo(x.data['lastPlayed'] as num));
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          QuietHeader('Music', action: 'SOUND', onAction: () => goTo(4)),
          QuietTile(
            leading: const Icon(Icons.album_outlined),
            title: played.isEmpty ? 'Open SOUND' : played.first.displayTitle,
            subtitle: played.isEmpty ? 'Your own library' : 'Last played${'${played.first.data['artist'] ?? ''}'.isEmpty ? '' : ' · ${played.first.data['artist']}'}',
            onTap: () => goTo(4),
          ),
        ]);
      case 'ai':
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          QuietHeader('Claude', action: 'Open', onAction: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => const IntelligencePage()))),
          ListenableBuilder(
            listenable: svc.organizer,
            builder: (c, _) => Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Text(svc.organizer.statusText, style: TextStyle(color: cs.onSurfaceVariant)),
            ),
          ),
        ]);
    }
    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([svc.store, svc.sync, svc.prefs]),
      builder: (c, _) {
        final cs = Theme.of(c).colorScheme;
        final name = '${svc.store.get(kIdentityId)?.data['name'] ?? ''}'.trim().split(' ').first;
        final now = DateTime.now();
        final hidden = homeHidden();
        final side = math.max(0.0, (MediaQuery.of(c).size.width - 760) / 2);
        final rows = <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
              child: Text(_greeting(name), style: Theme.of(c).textTheme.headlineMedium),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: Text(
                '${DateFormat('EEEE d MMMM').format(now)} · ${DateFormat.jm().format(now)}',
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 22, 12, 4),
              child: Row(children: [
                _Capture(key: const Key('capture-note'), icon: Icons.sticky_note_2_outlined, label: 'Note', onTap: () => newNote(c)),
                _Capture(key: const Key('capture-voice'), icon: Icons.mic_none_rounded, label: 'Voice', onTap: () => goTo(2, segment: 1)),
                _Capture(
                  key: const Key('capture-photo'),
                  icon: Icons.photo_outlined,
                  label: 'Photo',
                  onTap: () async {
                    final src = await pickImageSource(c);
                    if (src != null && c.mounted) await addVisual(c, src);
                  },
                ),
                _Capture(key: const Key('capture-task'), icon: Icons.add_task, label: 'Task', onTap: () => showTaskSheet(c)),
              ]),
            ),
            for (final k in homeOrder())
              if (!hidden.contains(k)) _widget(c, k),
            const SizedBox(height: 18),
            Center(
              child: TextButton(
                onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => const HomeCustomizePage())),
                child: const Text('Customize Home'),
              ),
            ),
          ];
        // Each row arrives a moment after the one above it when the intro
        // hands over; the edges soften as the list scrolls.
        return EdgeFade(
          child: ListView(
            padding: EdgeInsets.fromLTRB(side, 0, side, 40),
            children: [for (var i = 0; i < rows.length; i++) IntroReveal.row(i, child: rows[i])],
          ),
        );
      },
    );
  }
}

/// Quick capture: an icon in a thin grey ring with its word under it. No
/// fill and no box; the ring and icon light up while pressed.
class _Capture extends StatefulWidget {
  const _Capture({super.key, required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  State<_Capture> createState() => _CaptureState();
}

class _CaptureState extends State<_Capture> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ink = _down ? cs.primary : cs.onSurfaceVariant;
    return Expanded(
      child: Listener(
        onPointerDown: (_) => _set(true),
        onPointerUp: (_) => _set(false),
        onPointerCancel: (_) => _set(false),
        child: Pressable(
          scale: 0.94,
          label: widget.label,
          onTap: widget.onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(children: [
              AnimatedContainer(
                duration: kQuick,
                width: 48,
                height: 48,
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: ink.withValues(alpha: _down ? 0.9 : 0.45), width: 1.2)),
                child: Icon(widget.icon, size: 21, color: ink),
              ),
              const SizedBox(height: 8),
              Text(widget.label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: _down ? cs.primary : cs.onSurfaceVariant)),
            ]),
          ),
        ),
      ),
    );
  }
}

class HomeCustomizePage extends StatelessWidget {
  const HomeCustomizePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Customize Home')),
      body: ListenableBuilder(
        listenable: svc.prefs,
        builder: (c, _) {
          final order = homeOrder();
          final hidden = homeHidden();
          final labels = {for (final w in homeWidgets) w.$1: w.$2};
          Future<void> save(List<String> o, Set<String> h) async {
            await svc.prefs.set('home_order', o.join(','));
            await svc.prefs.set('home_hidden', h.join(','));
          }

          return ListView(padding: const EdgeInsets.only(bottom: 40), children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Text('Show only what helps. Order is top to bottom.', style: TextStyle(color: Theme.of(c).colorScheme.onSurfaceVariant)),
            ),
            for (var i = 0; i < order.length; i++)
              Padding(
                padding: const EdgeInsets.only(left: 20, right: 8),
                child: Row(children: [
                  Expanded(
                    child: DotToggle(
                      label: labels[order[i]] ?? order[i],
                      value: !hidden.contains(order[i]),
                      onChanged: (v) => save(order, v ? (hidden..remove(order[i])) : (hidden..add(order[i]))),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Move up',
                    icon: const Icon(Icons.keyboard_arrow_up),
                    onPressed: i == 0 ? null : () => save([...order]..insert(i - 1, order[i])..removeAt(i + 1), hidden),
                  ),
                  IconButton(
                    tooltip: 'Move down',
                    icon: const Icon(Icons.keyboard_arrow_down),
                    onPressed: i == order.length - 1 ? null : () => save([...order]..insert(i + 2, order[i])..removeAt(i), hidden),
                  ),
                ]),
              ),
          ]);
        },
      ),
    );
  }
}

/// Sync status in the header: a dot, and the words when there is room.
class SyncChip extends StatelessWidget {
  const SyncChip({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = svc.sync;
    final cs = Theme.of(context).colorScheme;
    final color = switch (s.phase) {
      SyncPhase.error => cs.error,
      SyncPhase.ready => s.pending > 0 ? cs.secondary : cs.primary,
      SyncPhase.syncing => cs.secondary,
      _ => cs.onSurfaceVariant.withValues(alpha: 0.6),
    };
    return LayoutBuilder(
      builder: (c, box) => Pressable(
        onTap: onTap,
        label: s.statusText,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            AnimatedContainer(duration: const Duration(milliseconds: 300), width: 6, height: 6, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
            if (box.maxWidth > 80) ...[
              const SizedBox(width: 6),
              Flexible(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 110),
                  child: Text(s.statusText, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
                ),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}
