import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'common.dart';
import 'home.dart';
import 'library.dart';
import 'plan.dart';
import 'settings.dart';
import 'studio.dart';

class _Dest {
  const _Dest(this.label, this.icon, this.selectedIcon, this.cupertinoIcon);
  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final IconData cupertinoIcon;
}

const _dests = <_Dest>[
  _Dest('Home', Icons.home_outlined, Icons.home, CupertinoIcons.house),
  _Dest('Library', Icons.auto_stories_outlined, Icons.auto_stories, CupertinoIcons.book),
  _Dest('Studio', Icons.graphic_eq, Icons.graphic_eq, CupertinoIcons.music_note_2),
  _Dest('Plan', Icons.event_note_outlined, Icons.event_note, CupertinoIcons.calendar),
  _Dest('You', Icons.person_outline, Icons.person, CupertinoIcons.person),
];

/// Navigation that follows each platform's convention while keeping one
/// product: Material navigation bar on Android, Cupertino tab bar on iPhone,
/// a side rail on tablets and wide windows.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _i = 0;
  final Set<int> _seen = {0};
  bool _wasBusy = false;

  @override
  void initState() {
    super.initState();
    svc.sync.addListener(_onSync);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      reconcileReminders();
      svc.sync.schedule();
    });
  }

  void _onSync() {
    if (_wasBusy && !svc.sync.busy) reconcileReminders();
    _wasBusy = svc.sync.busy;
  }

  @override
  void dispose() {
    svc.sync.removeListener(_onSync);
    super.dispose();
  }

  void _go(int i) => setState(() {
        _i = i;
        _seen.add(i);
      });

  Widget _page(int i) {
    switch (i) {
      case 0:
        return HomeBody(onTab: _go);
      case 1:
        return SegmentTab(
          title: 'Library',
          labels: const ['Notes', 'Journal', 'Visual', 'Vault'],
          builders: [
            (_) => const NotesBody(),
            (_) => const JournalBody(),
            (_) => const VisualBody(),
            (_) => const VaultGate(embedded: true, child: NotesBody(vault: true)),
          ],
          dropWhenHidden: const {3},
        );
      case 2:
        return SegmentTab(
          title: 'Studio',
          labels: const ['Creative', 'Voice', 'SOUND'],
          builders: [(_) => const CreativeBody(), (_) => const VoiceBody(), (_) => const SoundBody()],
        );
      case 3:
        return SegmentTab(
          title: 'Plan',
          labels: const ['Planner', 'Aspirations'],
          builders: [(_) => const PlannerBody(), (_) => const AspirationsBody()],
        );
      default:
        return Scaffold(appBar: AppBar(title: const Text('You')), body: const YouBody());
    }
  }

  @override
  Widget build(BuildContext context) {
    final body = IndexedStack(
      index: _i,
      children: [for (var k = 0; k < _dests.length; k++) _seen.contains(k) ? _page(k) : const SizedBox.shrink()],
    );
    final wide = MediaQuery.of(context).size.width >= 840;
    final cs = Theme.of(context).colorScheme;

    if (wide) {
      return Scaffold(
        body: SafeArea(
          child: Row(children: [
            NavigationRail(
              selectedIndex: _i,
              onDestinationSelected: _go,
              labelType: NavigationRailLabelType.all,
              leading: const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: EidosMark(size: 30)),
              destinations: [
                for (final d in _dests)
                  NavigationRailDestination(icon: Icon(d.icon), selectedIcon: Icon(d.selectedIcon), label: Text(d.label)),
              ],
            ),
            VerticalDivider(width: 1, color: cs.outline),
            Expanded(child: body),
          ]),
        ),
      );
    }

    if (isCupertino(context)) {
      return Scaffold(
        body: body,
        bottomNavigationBar: CupertinoTabBar(
          currentIndex: _i,
          onTap: _go,
          activeColor: cs.primary,
          inactiveColor: cs.onSurfaceVariant,
          backgroundColor: cs.surface.withValues(alpha: 0.94),
          border: Border(top: BorderSide(color: cs.outline, width: 0.5)),
          items: [for (final d in _dests) BottomNavigationBarItem(icon: Icon(d.cupertinoIcon), label: d.label)],
        ),
      );
    }

    return Scaffold(
      body: body,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _i,
        onDestinationSelected: _go,
        destinations: [
          for (final d in _dests) NavigationDestination(icon: Icon(d.icon), selectedIcon: Icon(d.selectedIcon), label: d.label),
        ],
      ),
    );
  }
}

/// A tab with a segmented control: segments are built on first visit;
/// those in [dropWhenHidden] (the Vault) are rebuilt, and re-verified, each time.
class SegmentTab extends StatefulWidget {
  const SegmentTab({super.key, required this.title, required this.labels, required this.builders, this.dropWhenHidden = const {}});
  final String title;
  final List<String> labels;
  final List<WidgetBuilder> builders;
  final Set<int> dropWhenHidden;

  @override
  State<SegmentTab> createState() => _SegmentTabState();
}

class _SegmentTabState extends State<SegmentTab> {
  int _s = 0;
  final Set<int> _seen = {0};

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: Align(
              alignment: Alignment.centerLeft,
              child: AdaptiveSegments<int>(
                values: [for (var i = 0; i < widget.labels.length; i++) i],
                labels: widget.labels,
                selected: _s,
                onChanged: (v) => setState(() {
                  if (widget.dropWhenHidden.contains(_s)) _seen.remove(_s);
                  _s = v;
                  _seen.add(v);
                }),
              ),
            ),
          ),
        ),
      ),
      body: IndexedStack(
        index: _s,
        children: [
          for (var i = 0; i < widget.builders.length; i++) _seen.contains(i) ? widget.builders[i](context) : const SizedBox.shrink(),
        ],
      ),
    );
  }
}
