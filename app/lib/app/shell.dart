import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/material.dart';

import '../design/motion.dart';
import '../design/tokens.dart';
import '../features/create/create_sheet.dart';
import 'swipe_tabs.dart';

/// Five primary sections with the central Create action above them. The tab
/// bar has no background or line of its own: the sections run underneath
/// and fade out above it.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.shell, required this.marks});
  final StatefulNavigationShell shell;
  final TabMarks marks;

  static const _items = [
    (label: 'Chats', icon: Icons.chat_bubble_outline_rounded, active: Icons.chat_bubble_rounded),
    (label: 'Stories', icon: Icons.data_usage_rounded, active: Icons.data_usage_rounded),
    (label: 'Discover', icon: Icons.explore_outlined, active: Icons.explore_rounded),
    (label: 'Circles', icon: Icons.group_work_outlined, active: Icons.group_work_rounded),
    (label: 'Profile', icon: Icons.person_outline_rounded, active: Icons.person_rounded),
  ];

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with SingleTickerProviderStateMixin {
  // The tab bar rises in once, when the sections first appear.
  late final AnimationController _rise = AnimationController(vsync: this, duration: const Duration(milliseconds: 780))..forward();

  @override
  void dispose() {
    _rise.dispose();
    super.dispose();
  }

  void _go(int i) {
    HapticFeedback.selectionClick();
    FocusManager.instance.primaryFocus?.unfocus();
    widget.shell.goBranch(i, initialLocation: i == widget.shell.currentIndex);
  }

  @override
  Widget build(BuildContext context) {
    const items = HomeShell._items;
    return Scaffold(
      extendBody: true,
      body: widget.shell,
      // At the end, where it covers no names or messages (lists end with room
      // to scroll their last row above it).
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
      floatingActionButton: Pressable(
        scale: 0.92,
        child: FloatingActionButton(
          tooltip: 'Create: message, Story, Note or Circle',
          onPressed: () => showCreateSheet(context),
          child: const Icon(Icons.add_rounded, size: 28),
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: SizedBox(
          height: EpSize.navHeight,
          child: ListenableBuilder(
            listenable: widget.marks,
            builder: (context, _) {
              final marked = widget.marks.swiping ?? widget.shell.currentIndex;
              return Row(
                children: [
                  for (var i = 0; i < items.length; i++)
                    Expanded(
                      child: AnimatedBuilder(
                        animation: _rise,
                        builder: (context, child) {
                          // Each a little after the one before.
                          final v = Interval(i * 50 / 780, (i * 50 + 560) / 780, curve: EpCurves.pop).transform(_rise.value);
                          return Opacity(
                            opacity: v.clamp(0.0, 1.0),
                            child: Transform.translate(
                              offset: Offset(0, 18 * (1 - v)),
                              child: Transform.scale(scale: 0.6 + 0.4 * v, child: child),
                            ),
                          );
                        },
                        child: _NavItem(
                          label: items[i].label,
                          icon: items[i].icon,
                          activeIcon: items[i].active,
                          selected: i == marked,
                          onTap: () => _go(i),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// A tab: its icon pops (a dip, an overshoot, a settle) when it is chosen.
class _NavItem extends StatefulWidget {
  const _NavItem({required this.label, required this.icon, required this.activeIcon, required this.selected, required this.onTap});
  final String label;
  final IconData icon;
  final IconData activeIcon;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> with SingleTickerProviderStateMixin {
  late final AnimationController _pop = AnimationController(vsync: this, duration: const Duration(milliseconds: 540), value: 1);

  @override
  void didUpdateWidget(_NavItem old) {
    super.didUpdateWidget(old);
    if (widget.selected && !old.selected) _pop.forward(from: 0);
  }

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  // Scale and lift over the pop: 1 → 0.78 → 1.22 → 0.96 → 1.
  static const _keys = [(0.0, 1.0, 0.0), (0.24, 0.78, 1.0), (0.58, 1.22, -3.0), (0.8, 0.96, 0.0), (1.0, 1.0, 0.0)];

  static (double, double) _at(double t) {
    for (var k = 1; k < _keys.length; k++) {
      final b = _keys[k];
      if (t <= b.$1) {
        final a = _keys[k - 1];
        final u = Curves.easeOut.transform(((t - a.$1) / (b.$1 - a.$1)).clamp(0.0, 1.0));
        return (a.$2 + (b.$2 - a.$2) * u, a.$3 + (b.$3 - a.$3) * u);
      }
    }
    return (1.0, 0.0);
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final color = widget.selected ? p.ink : p.secondary;
    return Semantics(
      container: true,
      button: true,
      selected: widget.selected,
      label: widget.label,
      child: Pressable(
        scale: 0.9,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: ExcludeSemantics(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedBuilder(
                  animation: _pop,
                  builder: (context, child) {
                    final (scale, lift) = _at(_pop.value);
                    return Transform.translate(
                      offset: Offset(0, lift),
                      child: Transform.scale(scale: scale, alignment: const Alignment(0, 0.24), child: child),
                    );
                  },
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 160),
                    child: Icon(widget.selected ? widget.activeIcon : widget.icon, key: ValueKey<bool>(widget.selected), color: color, size: 25),
                  ),
                ),
                const SizedBox(height: 3),
                AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 200),
                  style: EpType.meta.copyWith(color: color, fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w500),
                  child: Text(widget.label),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
