import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/record.dart';
import 'common.dart';
import 'home.dart';
import 'intelligence.dart';
import 'intro.dart';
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

/// The app's frame on both platforms: one quiet header (the mark and name,
/// sync status, Search, Intelligence and You), the five tabs side by side
/// and a tab bar whose dot slides with the page. Swipe sideways anywhere to
/// move between tabs: the page follows your finger, settles softly on the
/// next tab, and the two crossfade as they pass. Tablets and wide windows
/// get a side rail.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  final PageController _pages = PageController();
  final ValueNotifier<double> _pos = ValueNotifier<double>(0);
  bool _wasBusy = false;
  AppLifecycleListener? _life;
  Timer? _beat;

  @override
  void initState() {
    super.initState();
    shellTab.value = 0;
    shellTab.addListener(_onTab);
    _pages.addListener(_onScroll);
    svc.sync.addListener(_onSync);
    _life = AppLifecycleListener(onStateChange: _onLife);
    _foreground();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Start-up housekeeping waits for the intro, so the drawing stays
      // smooth on any phone.
      await _introDone();
      if (!mounted) return;
      await reconcileReminders();
      svc.sync.schedule();
      await finishInterruptedRecordings();
      final n = await recoverLostCapture();
      if (n > 0 && mounted) {
        toast(context, n == 1 ? 'Saved the picture you took before EIDOS was closed.' : 'Saved the $n pictures you took before EIDOS was closed.');
      }
    });
  }

  static Future<void> _introDone() {
    if (introPhase.value == IntroPhase.done) return Future<void>.value();
    final done = Completer<void>();
    void check() {
      if (introPhase.value != IntroPhase.done) return;
      introPhase.removeListener(check);
      if (!done.isCompleted) done.complete();
    }

    introPhase.addListener(check);
    return done.future;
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

  void _onScroll() {
    if (_pages.hasClients && _pages.position.haveDimensions) _pos.value = _pages.page ?? _pos.value;
  }

  /// A tab chosen in code (the tab bar, Home's shortcuts): glide there.
  /// Swipes set the tab as they pass the halfway point, and need nothing.
  void _onTab() {
    final i = shellTab.value;
    if (!_pages.hasClients || !_pages.position.haveDimensions) return;
    final at = _pages.page ?? 0;
    if (at.round() == i) {
      if ((at - i).abs() > 0.001 && !_pages.position.isScrollingNotifier.value) {
        _pages.animateToPage(i, duration: kCalm, curve: kEase);
      }
      return;
    }
    final far = (at - i).abs();
    _pages.animateToPage(
      i,
      duration: Duration(milliseconds: (360 + 80 * math.min(3.0, far - 1)).round()),
      curve: Curves.easeInOutCubic,
    );
  }

  @override
  void dispose() {
    _life?.dispose();
    _beat?.cancel();
    shellTab.removeListener(_onTab);
    _pages.removeListener(_onScroll);
    svc.sync.removeListener(_onSync);
    _pages.dispose();
    _pos.dispose();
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
        return const EdgeFade(child: SoundBody());
    }
  }

  Widget _swiper(BuildContext context) => PageView(
        controller: _pages,
        // Soft settle: a little slower and smoother than the default.
        physics: _SoftPages(parent: ScrollConfiguration.of(context).getScrollPhysics(context)),
        // Builds the neighbouring tabs ahead, so the first swipe is smooth.
        allowImplicitScrolling: true,
        onPageChanged: (i) => shellTab.value = i,
        children: [
          for (var i = 0; i < shellItems.length; i++)
            _Crossfade(
              index: i,
              position: _pos,
              child: _KeepAlive(child: Semantics(container: true, label: shellItems[i].label, explicitChildNodes: true, child: _page(i))),
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final bg = theme.scaffoldBackgroundColor;
    final wide = MediaQuery.sizeOf(context).width >= 840;
    final body = Column(children: [
      const _Header(),
      Expanded(child: _swiper(context)),
    ]);
    final Widget scaffold = wide
        ? Scaffold(
            body: SafeArea(
              child: Row(children: [
                ValueListenableBuilder<double>(
                  valueListenable: _pos,
                  builder: (c, p, _) => MinimalRail(items: shellItems, index: p.round(), onTap: (i) => goTo(i)),
                ),
                Expanded(child: body),
              ]),
            ),
          )
        : Scaffold(
            body: SafeArea(bottom: false, child: body),
            bottomNavigationBar: IntroReveal.nav(child: MinimalNavBar(items: shellItems, position: _pos, onTap: (i) => goTo(i))),
          );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: bg,
        systemNavigationBarDividerColor: bg,
      ),
      // Back from another tab returns to Home before it leaves the app.
      child: ValueListenableBuilder<int>(
        valueListenable: shellTab,
        child: scaffold,
        builder: (c, tab, child) => PopScope(
          canPop: tab == 0,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) goTo(0);
          },
          child: child!,
        ),
      ),
    );
  }
}

/// The header shared by every tab. The mark and name are where the intro
/// lands; the actions arrive just after.
class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 58,
      child: Row(children: [
        const SizedBox(width: 18),
        const HeaderBrand(),
        // Takes what is left, so small phones never overflow: the status
        // text shortens, then only its dot remains.
        Expanded(
          child: IntroReveal.header(
            child: Align(
              alignment: Alignment.centerRight,
              child: SyncChip(onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SyncPage()))),
            ),
          ),
        ),
        IntroReveal.header(child: Row(mainAxisSize: MainAxisSize.min, children: shellActions(context))),
      ]),
    );
  }
}

/// Neighbouring tabs crossfade and settle back slightly as they slide.
class _Crossfade extends StatelessWidget {
  const _Crossfade({required this.index, required this.position, required this.child});
  final int index;
  final ValueListenable<double> position;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
        valueListenable: position,
        child: child,
        builder: (c, p, child) {
          final d = math.min(1.0, (p - index).abs());
          return Opacity(opacity: 1 - d, child: Transform.scale(scale: 1 - 0.06 * d, child: child));
        },
      );
}

/// Keeps a tab alive once visited, so its scroll position and state stay.
class _KeepAlive extends StatefulWidget {
  const _KeepAlive({required this.child});
  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// Page physics with a softer spring: the page eases onto the next tab
/// instead of snapping.
class _SoftPages extends ScrollPhysics {
  const _SoftPages({super.parent});

  @override
  _SoftPages applyTo(ScrollPhysics? ancestor) => _SoftPages(parent: buildParent(ancestor));

  @override
  SpringDescription get spring => const SpringDescription(mass: 0.6, stiffness: 120, damping: 20);
}

/// A tab with text segments under the header. Segments are built on first
/// visit; those in [dropWhenHidden] (Private) are rebuilt, and re-verified,
/// each time.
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
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.only(top: 2, bottom: 4),
        child: Align(
          alignment: Alignment.centerLeft,
          child: DotTabs(labels: widget.labels, selected: _s, onChanged: (v) => _sel.value = v, keyPrefix: 'seg-${widget.title}'),
        ),
      ),
      Expanded(
        child: FadeTransition(
          opacity: a,
          child: SlideTransition(
            position: Tween<Offset>(begin: const Offset(0, 0.012), end: Offset.zero).animate(a),
            child: IndexedStack(
              index: _s,
              sizing: StackFit.expand,
              children: [
                for (var i = 0; i < widget.builders.length; i++)
                  _seen.contains(i) ? EdgeFade(child: widget.builders[i](context)) : const SizedBox.shrink(),
              ],
            ),
          ),
        ),
      ),
    ]);
  }
}
