import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../core/record.dart';
import '../core/sync.dart';
import 'common.dart';
import 'library.dart';
import 'plan.dart';
import 'settings.dart';
import 'studio.dart';

class Module {
  const Module(this.label, this.icon, this.cupertinoIcon, this.type, this.builder);
  final String label;
  final IconData icon;
  final IconData cupertinoIcon;
  final String? type;
  final WidgetBuilder builder;
}

/// All thirteen EIDOS modules, reachable from Home on both platforms.
final modules = <Module>[
  Module('Journal', Icons.menu_book_outlined, CupertinoIcons.book, RecType.journal, (_) => const ModulePage(title: 'Journal', body: JournalBody())),
  Module('Notes', Icons.sticky_note_2_outlined, CupertinoIcons.doc_text, RecType.note, (_) => const ModulePage(title: 'Notes', body: NotesBody())),
  Module('Vault', Icons.lock_outline, CupertinoIcons.lock, null, (_) => const VaultGate(child: ModulePage(title: 'Vault', body: NotesBody(vault: true)))),
  Module('Voice Studio', Icons.mic_none_outlined, CupertinoIcons.mic, RecType.voice, (_) => const ModulePage(title: 'Voice Studio', body: VoiceBody())),
  Module('Visual Diary', Icons.photo_outlined, CupertinoIcons.photo, RecType.visual, (_) => const ModulePage(title: 'Visual Diary', body: VisualBody())),
  Module('Planner', Icons.event_note_outlined, CupertinoIcons.calendar, RecType.task, (_) => const ModulePage(title: 'Planner', body: PlannerBody())),
  Module('Aspirations', Icons.flag_outlined, CupertinoIcons.flag, RecType.aspiration, (_) => const ModulePage(title: 'Aspirations', body: AspirationsBody())),
  Module('Creative Studio', Icons.draw_outlined, CupertinoIcons.pencil, RecType.creation, (_) => const ModulePage(title: 'Creative Studio', body: CreativeBody())),
  Module('SOUND', Icons.album_outlined, CupertinoIcons.music_note_2, RecType.track, (_) => const ModulePage(title: 'SOUND', body: SoundBody())),
  Module('Ask Claude', Icons.auto_awesome_outlined, CupertinoIcons.lightbulb, RecType.chat, (_) => const AskPage()),
  Module('Identity', Icons.person_outline, CupertinoIcons.person, null, (_) => const IdentityPage()),
  Module('Cloud sync', Icons.cloud_outlined, CupertinoIcons.cloud, null, (_) => const SyncPage()),
  Module('Search', Icons.search, CupertinoIcons.search, null, (_) => const SearchPage()),
];

class HomeBody extends StatelessWidget {
  const HomeBody({super.key, required this.onTab});
  final ValueChanged<int> onTab;

  String _greeting(String name) {
    final h = DateTime.now().hour;
    final who = name.isEmpty ? '' : ', $name';
    if (h < 4 || h >= 23) return 'Still up$who?';
    if (h < 12) return 'Good morning$who';
    if (h < 17) return 'Good afternoon$who';
    return 'Good evening$who';
  }

  void _go(BuildContext c, WidgetBuilder b) => Navigator.of(c).push(MaterialPageRoute<void>(builder: b));

  Future<void> _today(BuildContext c) async {
    final key = dayKey(DateTime.now());
    final existing = svc.store.list(RecType.journal).where((r) => r.data['date'] == key);
    final r = existing.isNotEmpty
        ? existing.first
        : await svc.store.create(RecType.journal, {'date': key, 'mood': '', 'prompt': '', 'body': ''});
    if (c.mounted) await openRec(c, r);
  }

  @override
  Widget build(BuildContext context) {
    final ios = isCupertino(context);
    return ListenableBuilder(
      listenable: Listenable.merge([svc.store, svc.sync]),
      builder: (c, _) {
        final cs = Theme.of(c).colorScheme;
        final name = '${svc.store.get(kIdentityId)?.data['name'] ?? ''}'.trim().split(' ').first;
        final now = DateTime.now();
        final todayKey = dayKey(now);
        final journalToday = svc.store.list(RecType.journal).any((r) => r.data['date'] == todayKey);
        final endToday = DateTime(now.year, now.month, now.day, 23, 59, 59);
        final dueToday = svc.store
            .list(RecType.task)
            .where((r) => r.data['done'] != true && taskDue(r) != null && !taskDue(r)!.isAfter(endToday))
            .take(3)
            .toList();
        final asp = svc.store.list(RecType.aspiration).where((r) => nextMilestone(r) != null).toList();
        final width = MediaQuery.of(c).size.width;
        final cols = width >= 1000 ? 5 : (width >= 600 ? 4 : 3);

        return SafeArea(
          bottom: false,
          child: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
              child: Row(children: [
                const EidosMark(size: 26),
                const SizedBox(width: 10),
                Text('EIDOS', style: Theme.of(c).textTheme.titleMedium?.copyWith(letterSpacing: 4)),
                const Spacer(),
                _SyncChip(onTap: () => _go(c, (_) => const SyncPage())),
                IconButton(
                  key: const Key('home-search'),
                  tooltip: 'Search',
                  icon: Icon(ios ? CupertinoIcons.search : Icons.search),
                  onPressed: () => _go(c, (_) => const SearchPage()),
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
              child: Text(_greeting(name), style: Theme.of(c).textTheme.headlineMedium),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: Text(DateFormat('EEEE d MMMM').format(now), style: TextStyle(color: cs.onSurfaceVariant)),
            ),
            const SectionTitle('Today'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Panel(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(children: [
                  ListTile(
                    leading: Icon(ios ? CupertinoIcons.book : Icons.menu_book_outlined, color: cs.primary),
                    title: Text(journalToday ? "Continue today's page" : "Write today's page"),
                    subtitle: Text(journalPrompts[now.day % journalPrompts.length], maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () => _today(c),
                  ),
                  const Divider(height: 1, indent: 16, endIndent: 16),
                  if (dueToday.isEmpty)
                    ListTile(
                      leading: const Icon(Icons.check_circle_outline),
                      title: const Text('Nothing due today'),
                      onTap: () => showTaskSheet(c),
                      trailing: const Icon(Icons.add),
                    ),
                  for (final t in dueToday) TaskTile(rec: t),
                  if (asp.isNotEmpty) ...[
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    ListTile(
                      leading: Icon(Icons.flag_outlined, color: cs.secondary),
                      title: Text('Next for ${asp.first.displayTitle}'),
                      subtitle: Text('${nextMilestone(asp.first)!['text']}'),
                      onTap: () => openRec(c, asp.first),
                    ),
                  ],
                ]),
              ),
            ),
            const SectionTitle('Capture'),
            ActionRow(children: [
              OutlinedButton.icon(
                onPressed: () async {
                  final r = await svc.store.create(RecType.note, {'title': '', 'body': '', 'tags': <String>[], 'pinned': false});
                  if (c.mounted) await openRec(c, r);
                },
                icon: const Icon(Icons.sticky_note_2_outlined),
                label: const Text('Note'),
              ),
              OutlinedButton.icon(
                onPressed: () => _go(c, (_) => const ModulePage(title: 'Voice Studio', body: VoiceBody())),
                icon: const Icon(Icons.mic_none_outlined),
                label: const Text('Voice'),
              ),
              OutlinedButton.icon(
                onPressed: () => addVisual(c, ImageSource.camera),
                icon: const Icon(Icons.photo_camera_outlined),
                label: const Text('Photo'),
              ),
              OutlinedButton.icon(onPressed: () => showTaskSheet(c), icon: const Icon(Icons.add_task), label: const Text('Task')),
            ]),
            const SectionTitle('Modules'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: GridView.count(
                crossAxisCount: cols,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 1.05,
                children: [
                  for (final m in modules)
                    _ModuleTile(
                      key: Key('module-${m.label}'),
                      module: m,
                      count: m.type == null ? null : svc.store.list(m.type!).length,
                      onTap: () => _go(c, m.builder),
                    ),
                ],
              ),
            ),
          ]),
        );
      },
    );
  }
}

class _ModuleTile extends StatelessWidget {
  const _ModuleTile({super.key, required this.module, required this.onTap, this.count});
  final Module module;
  final int? count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Panel(
      onTap: onTap,
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(isCupertino(context) ? module.cupertinoIcon : module.icon, color: cs.primary),
        const Spacer(),
        Text(module.label, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
        if (count != null && count! > 0) Text('$count', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
      ]),
    );
  }
}

class _SyncChip extends StatelessWidget {
  const _SyncChip({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = svc.sync;
    final cs = Theme.of(context).colorScheme;
    final color = switch (s.phase) {
      SyncPhase.error => cs.error,
      SyncPhase.ready => s.pending > 0 ? cs.secondary : cs.primary,
      SyncPhase.syncing => cs.primary,
      _ => cs.onSurfaceVariant,
    };
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text(s.statusText, style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
        ]),
      ),
    );
  }
}
