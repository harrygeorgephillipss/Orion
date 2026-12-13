import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/material.dart';

import '../design/tokens.dart';
import '../features/create/create_sheet.dart';

/// Five primary sections with the central Create action above them.
class HomeShell extends StatelessWidget {
  const HomeShell({super.key, required this.shell});
  final StatefulNavigationShell shell;

  static const _items = [
    (label: 'Chats', icon: Icons.chat_bubble_outline_rounded, active: Icons.chat_bubble_rounded),
    (label: 'Stories', icon: Icons.data_usage_rounded, active: Icons.data_usage_rounded),
    (label: 'Discover', icon: Icons.explore_outlined, active: Icons.explore_rounded),
    (label: 'Circles', icon: Icons.group_work_outlined, active: Icons.group_work_rounded),
    (label: 'Profile', icon: Icons.person_outline_rounded, active: Icons.person_rounded),
  ];

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return Scaffold(
      body: shell,
      // At the end, where it covers no names or messages (lists end with room
      // to scroll their last row above it).
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
      floatingActionButton: FloatingActionButton(
        tooltip: 'Create: message, Story, Note or Circle',
        onPressed: () => showCreateSheet(context),
        child: const Icon(Icons.add_rounded, size: 28),
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(color: p.bar, border: Border(top: BorderSide(color: p.hairline))),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: EpSize.navHeight,
            child: Row(
              children: [
                for (var i = 0; i < _items.length; i++)
                  Expanded(
                    child: _NavItem(
                      label: _items[i].label,
                      icon: i == shell.currentIndex ? _items[i].active : _items[i].icon,
                      selected: i == shell.currentIndex,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        shell.goBranch(i, initialLocation: i == shell.currentIndex);
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({required this.label, required this.icon, required this.selected, required this.onTap});
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final color = selected ? p.ink : p.secondary;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: label,
      child: InkResponse(
        onTap: onTap,
        radius: 36,
        child: ExcludeSemantics(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: color, size: 25),
              const SizedBox(height: 3),
              Text(label, style: EpType.meta.copyWith(color: color, fontWeight: selected ? FontWeight.w600 : FontWeight.w500)),
            ],
          ),
        ),
      ),
    );
  }
}
