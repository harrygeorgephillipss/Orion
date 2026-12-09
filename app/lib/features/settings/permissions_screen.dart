import 'package:flutter/material.dart';

import '../../core/permissions.dart';
import '../../design/tokens.dart';

/// What EPISTO may use, what for, and a way to change each.
class PermissionsScreen extends StatefulWidget {
  const PermissionsScreen({super.key});

  @override
  State<PermissionsScreen> createState() => _PermissionsScreenState();
}

class _PermissionsScreenState extends State<PermissionsScreen> with WidgetsBindingObserver {
  final Map<AppPermission, Access> _status = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Coming back from the phone's Settings: show what changed there.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final next = <AppPermission, Access>{};
    for (final p in AppPermission.values) {
      next[p] = await Permissions.status(p);
    }
    if (mounted) setState(() => _status.addAll(next));
  }

  Future<void> _allow(AppPermission p) async {
    await Permissions.ensure(context, p);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final pal = EpPalette.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Permissions')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: EpSpace.huge),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(EpSpace.l, EpSpace.s, EpSpace.l, EpSpace.l),
            child: Text(
              'EPISTO asks only at the moment it needs something. Photos, videos and documents are chosen in Android’s own pickers, '
              'which need no permission at all.',
              style: EpType.callout.copyWith(color: pal.secondary),
            ),
          ),
          for (final p in AppPermission.values) _Row(permission: p, access: _status[p], onAllow: () => _allow(p)),
          Padding(
            padding: const EdgeInsets.fromLTRB(EpSpace.l, EpSpace.xl, EpSpace.l, 0),
            child: Text(
              'Never asked for: your contacts, location, phone calls, SMS, or your photo library and files as a whole.',
              style: EpType.footnote.copyWith(color: pal.secondary),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(EpSpace.s, EpSpace.m, EpSpace.s, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: Permissions.openSettings,
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: const Text('Open EPISTO in phone Settings'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.permission, required this.access, required this.onAllow});
  final AppPermission permission;
  final Access? access;
  final VoidCallback onAllow;

  @override
  Widget build(BuildContext context) {
    final pal = EpPalette.of(context);
    final Widget trailing = switch (access) {
      Access.allowed => Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.check_circle_rounded, size: 18, color: pal.ink),
          const SizedBox(width: 6),
          Text('Allowed', style: EpType.footnote.copyWith(color: pal.ink, fontWeight: FontWeight.w600)),
        ]),
      Access.blocked => TextButton(onPressed: onAllow, child: const Text('Turn on')),
      Access.ask => FilledButton(
          onPressed: onAllow,
          style: FilledButton.styleFrom(minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: 16)),
          child: const Text('Allow'),
        ),
      null => const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
    };
    final state = switch (access) {
      Access.allowed => 'Allowed',
      Access.blocked => 'Off · turn it on in the phone’s Settings',
      Access.ask => 'Not asked yet',
      null => '',
    };
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: EpSpace.l, vertical: 6),
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(color: pal.surface, shape: BoxShape.circle),
        child: Icon(permission.icon, color: pal.ink, size: 22),
      ),
      title: Text(permission.title, style: EpType.name.copyWith(color: pal.ink)),
      subtitle: Text('${permission.why}${state.isEmpty || access == Access.allowed ? '' : '\n$state'}', style: EpType.footnote.copyWith(color: pal.secondary)),
      isThreeLine: access != Access.allowed,
      trailing: trailing,
    );
  }
}
