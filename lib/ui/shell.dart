import 'dart:async';

import 'package:flutter/material.dart';

import '../core/record.dart';
import 'common.dart';
import 'home.dart';
import 'intelligence.dart';
import 'library.dart';
import 'minimal.dart';
import 'plan.dart';
import 'projects.dart';
import 'settings.dart';
import 'studio.dart';
import 'theme.dart';
import 'vault.dart';

const shellItems = <NavItem>[
  NavItem('Home', Icons.home_outlined, Icons.home_rounded),
  NavItem('Vault', Icons.folder_outlined, Icons.folder_rounded),
  NavItem('Create', Icons.edit_outlined, Icons.edit_rounded),
  NavItem('Plan', Icons.calendar_today_outlined, Icons.calendar_today_rounded),
  NavItem('SOUND', Icons.album_outlined, Icons.album_rounded),
];

/// The current tab, so any screen can switch tabs (Home's shortcuts do).
final ValueNotifier<int> shellTab = ValueNotifier<int>(0);
final Map<String, ValueNotifier<int>> _segments = {};

/// The selected segment of a tab, by the tab's name.
ValueNotifier<int> segmentOf(String tab) => _segments.putIfAbsent(tab, () => ValueNotifier<int>(0));

void goTo(int tab, {int? segment}) {
  if (segment != null) segmentOf(shellItems[tab].label).value = segment;
  shellTab.value = tab;
}

/// Search, Intelligence and You: the same three actions on every tab.
List<Widget> shellActions(BuildContext c) => [
      IconButton(
        key: const Key('action-search'),
        tooltip: 'Search',
        icon: const Icon(Icons.search),
        onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => const SearchPage())),
      ),
      ListenableBuilder(
        listenable: svc.organizer,
        builder: (c, _) => IconButton(
          key: const Key('action-ai'),
          tooltip: 'Intelligence',
          onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => const IntelligencePage())),
          icon: Stack(clipBehavior: Clip.none, children: [
            const Icon(Icons.auto_awesome_outlined),
            Positioned(right: -2, top: -2, child: Dot(on: svc.organizer.busy, size: 6, color: Theme.of(c).colorScheme.secondary)),
          ]),
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(right: 12, left: 2),
        child: Pressable(
          key: const Key('action-you'),
          label: 'You',
          scale: 0.9,
          onTap: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => const ModulePage(title: 'You', body: YouBody()))),
          child: const ProfileAvatar(radius: 15),
        ),
      ),
    ];

/// One product on both platforms: the same quiet bar with a dot under the
/// current tab on Android and iPhone, a side rail on tablets and wide windows.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with SingleTickerProviderStateMixin {
  int _i = 0;
  final Set<int> _seen = {0};
  bool _wasBusy = false;
  late final AnimationController _fade = AnimationController(vsync: this, duration: kCalm, value: 1);
  AppLifecycleListener? _life;
  Timer? _beat;

  @override
  void initState() {
    super.initState();
    shellTab.value = 0;
    shellTab.addListener(_onTab);
    svc.sync.addListener(_onSync);
    _life = AppLifecycleListener(onStateChange: _onLife);
    _foreground();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await reconcileReminders();
      svc.sync.schedule();
      await finishInterruptedRecordings();
      final n = await recoverLostCapture();
      if (n > 0 && mounted) {
        toast(context, n == 1 ? 'Saved the picture you took before EIDOS was closed.' : 'Saved the $n pictures you took before EIDOS was closed.');
      }
    });
  }

  /// While EIDOS is on screen, a background task leaves records alone.
  void _foreground() {
    svc.markForeground();
    _beat ??= Timer.periodic(const Duration(minutes: 1), (_) => svc.markForeground());
  }

  Future<void> _onLife(AppLifecycleState state) async {
    switch (state) {
      case AppLifecycleState.resumed:
        _foreground();
        await svc.reloadIfChangedElsewhere();
        await reconcileReminders();
      case AppLifecycleState.inactive:
        await saveEverythingNow();
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        await saveEverythingNow();
        _beat?.cancel();
        _beat = null;
        await svc.markForeground(open: false);
    }
  }

  void _onSync() {
    if (_wasBusy && !svc.sync.busy) reconcileReminders();
    _wasBusy = svc.sync.busy;
  }

  void _onTab() {
    final i = shellTab.value;
    if (i == _i || !mounted) return;
    setState(() {
      _i = i;
      _seen.add(i);
    });
    _fade.forward(from: 0);
  }

  @override
  void dispose() {
    _life?.dispose();
    _beat?.cancel();
    shellTab.removeListener(_onTab);
    svc.sync.removeListener(_onSync);
    _fade.dispose();
    super.dispose();
  }

  Widget _page(int i) {
    switch (i) {
      case 0:
        return const HomeBody();
      case 1:
        return SegmentTab(
          title: 'Vault',
          labels: const ['All', 'Notes', 'Files', 'Links', 'Private'],
          builders: [
            (_) => const VaultAllBody(),
            (_) => const NotesBody(),
            (_) => const VaultAllBody(only: RecType.doc),
            (_) => const VaultAllBody(only: RecType.link),
            (_) => const VaultGate(embedded: true, child: PrivateBody()),
          ],
          dropWhenHidden: const {4},
        );
      case 2:
        return SegmentTab(
          title: 'Create',
          labels: const ['Journal', 'Voice', 'Visual', 'Creative'],
          builders: [(_) => const JournalBody(), (_) => const VoiceBody(), (_) => const VisualBody(), (_) => const CreativeBody()],
        );
      case 3:
        return SegmentTab(
          title: 'Plan',
          labels: const ['Today', 'Reminders', 'Tasks', 'Habits', 'Projects', 'Calendar'],
          builders: [
            (_) => const TodayBody(),
            (_) => const RemindersBody(),
            (_) => const PlannerBody(),
            (_) => const HabitsBody(),
            (_) => const ProjectsBody(),
            (_) => const CalendarBody(),
          ],
        );
      default:
        return Scaffold(
          appBar: AppBar(titleSpacing: 20, title: const Text('SOUND'), actions: shellActions(context)),
          body: const SoundBody(),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final stack = FadeTransition(
      opacity: CurvedAnimation(parent: _fade, curve: kEase),
      child: IndexedStack(
        index: _i,
        children: [for (var k = 0; k < shellItems.length; k++) _seen.contains(k) ? _page(k) : const SizedBox.shrink()],
      ),
    );
    final wide = MediaQuery.of(context).size.width >= 840;
    if (wide) {
      return Scaffold(
        body: SafeArea(
          child: Row(children: [
            MinimalRail(items: shellItems, index: _i, onTap: (i) => goTo(i), leading: const EidosMark(size: 28)),
            Expanded(child: stack),
          ]),
        ),
      );
    }
    return Scaffold(
      body: stack,
      bottomNavigationBar: MinimalNavBar(items: shellItems, index: _i, onTap: (i) => goTo(i)),
    );
  }
}

/// A tab with text segments. Segments are built on first visit; those in
/// [dropWhenHidden] (Private) are rebuilt, and re-verified, each time.
class SegmentTab extends StatefulWidget {
  const SegmentTab({super.key, required this.title, required this.labels, required this.builders, this.dropWhenHidden = const {}});
  final String title;
  final List<String> labels;
  final List<WidgetBuilder> builders;
  final Set<int> dropWhenHidden;

  @override
  State<SegmentTab> createState() => _SegmentTabState();
}

class _SegmentTabState extends State<SegmentTab> with SingleTickerProviderStateMixin {
  late final ValueNotifier<int> _sel = segmentOf(widget.title);
  late int _s = _sel.value.clamp(0, widget.labels.length - 1).toInt();
  late final Set<int> _seen = {_s};
  late final AnimationController _fade = AnimationController(vsync: this, duration: kCalm, value: 1);

  @override
  void initState() {
    super.initState();
    _sel.addListener(_onSel);
  }

  @override
  void dispose() {
    _sel.removeListener(_onSel);
    _fade.dispose();
    super.dispose();
  }

  void _onSel() {
    final v = _sel.value.clamp(0, widget.labels.length - 1).toInt();
    if (v == _s || !mounted) return;
    setState(() {
      if (widget.dropWhenHidden.contains(_s)) _seen.remove(_s);
      _s = v;
      _seen.add(v);
    });
    _fade.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final a = CurvedAnimation(parent: _fade, curve: kEase);
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        title: Text(widget.title),
        actions: shellActions(context),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(46),
          child: Align(
            alignment: Alignment.centerLeft,
            child: DotTabs(labels: widget.labels, selected: _s, onChanged: (v) => _sel.value = v, keyPrefix: 'seg-${widget.title}'),
          ),
        ),
      ),
      body: FadeTransition(
        opacity: a,
        child: SlideTransition(
          position: Tween<Offset>(begin: const Offset(0, 0.012), end: Offset.zero).animate(a),
          child: IndexedStack(
            index: _s,
            children: [
              for (var i = 0; i < widget.builders.length; i++) _seen.contains(i) ? widget.builders[i](context) : const SizedBox.shrink(),
            ],
          ),
        ),
      ),
    );
  }
}
