import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../design/async_view.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  Future<void> _act(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    }
  }

  Future<void> _updatePrivacy(Privacy next) => _act(() async {
        final state = AppScope.read(context);
        final saved = await state.repo.updatePrivacy(next);
        state.updateMe(state.me!.copyWith(privacy: saved));
      });

  Future<void> _showCodes(List<String> codes) => showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('New recovery codes'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Your old codes no longer work. Save these somewhere private.'),
            const SizedBox(height: EpSpace.m),
            SelectableText(codes.join('\n'), style: const TextStyle(fontFamily: 'monospace', fontSize: 15, height: 1.6)),
          ]),
          actions: [
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: codes.join('\n')));
                showToast(context, 'Copied');
              },
              child: const Text('Copy'),
            ),
            FilledButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Done')),
          ],
        ),
      );

  Future<void> _confirmDelete() async {
    final state = AppScope.read(context);
    final controller = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete your account?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('This permanently deletes your profile, Stories, Notes, Circle posts, passkeys and devices. '
              'Messages you sent are removed from the server. Your username stays unavailable for 30 days.'),
          const SizedBox(height: EpSpace.m),
          Text('Type @${state.me?.account.username ?? ''} to confirm.'),
          TextField(controller: controller, autocorrect: false),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: EpPalette.of(context).danger, foregroundColor: const Color(0xFFFFFFFF)),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _act(() async {
      await state.repo.deleteAccount(controller.text.trim().replaceFirst('@', ''));
      await state.signOut(message: 'Your account was deleted.');
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final state = AppScope.of(context);
    final me = state.me;
    final repo = state.repo;
    final privacy = me?.privacy ?? const Privacy();

    Widget header(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(EpSpace.l, EpSpace.xxl, EpSpace.l, EpSpace.s),
          child: Text(t, style: EpType.footnote.copyWith(color: p.secondary, fontWeight: FontWeight.w600)),
        );

    Widget choice(String title, String value, List<(String, String)> options, ValueChanged<String> onPick) => ListTile(
          title: Text(title),
          subtitle: Text(options.firstWhere((o) => o.$1 == value, orElse: () => options.first).$2, style: EpType.footnote.copyWith(color: p.secondary)),
          trailing: Icon(Icons.chevron_right_rounded, color: p.secondary),
          onTap: () => showModalBottomSheet<void>(
            context: context,
            builder: (sheetContext) => SafeArea(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final (id, label) in options)
                  ListTile(
                    title: Text(label),
                    trailing: id == value ? const Icon(Icons.check_rounded) : null,
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      onPick(id);
                    },
                  ),
              ]),
            ),
          ),
        );

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: EpSpace.huge),
        children: [
          header('PRIVACY'),
          choice('Profile visible to', privacy.profileVisibility, const [('public', 'Everyone'), ('connections', 'Connections only')],
              (v) => _updatePrivacy(privacy.copyWith(profileVisibility: v))),
          choice('Who can message you', privacy.dmPolicy, const [
            ('requests', 'Everyone — strangers go to requests'),
            ('connections', 'Connections only'),
            ('everyone', 'Everyone, straight to Chats'),
          ], (v) => _updatePrivacy(privacy.copyWith(dmPolicy: v))),
          choice('Connection requests from', privacy.connectionRequests, const [
            ('everyone', 'Everyone'),
            ('mutual_interests', 'People with shared interests'),
            ('nobody', 'Nobody'),
          ], (v) => _updatePrivacy(privacy.copyWith(connectionRequests: v))),
          SwitchListTile(
            title: const Text('Appear in search'),
            subtitle: Text('People can still find you by your exact Episto ID', style: EpType.footnote.copyWith(color: p.secondary)),
            value: privacy.searchable,
            onChanged: (v) => _updatePrivacy(privacy.copyWith(searchable: v)),
          ),
          SwitchListTile(
            title: const Text('Suggest me in Discover'),
            value: privacy.discoverable,
            onChanged: (v) => _updatePrivacy(privacy.copyWith(discoverable: v)),
          ),
          SwitchListTile(
            title: const Text('Show when I’m online'),
            subtitle: Text('Only your connections ever see it', style: EpType.footnote.copyWith(color: p.secondary)),
            value: privacy.showOnline,
            onChanged: (v) => _updatePrivacy(privacy.copyWith(showOnline: v)),
          ),
          SwitchListTile(
            title: const Text('Read receipts'),
            value: privacy.readReceipts,
            onChanged: (v) => _updatePrivacy(privacy.copyWith(readReceipts: v)),
          ),
          header('SECURITY'),
          Column(children: [
              AsyncView<List<PasskeyInfo>>(
                load: repo.passkeys,
                builder: (context, keys, reload) => ListTile(
                  leading: const Icon(Icons.vpn_key_outlined),
                  title: const Text('Passkeys'),
                  subtitle: Text(
                    keys.isEmpty ? 'None' : keys.map((k) => '${k.name}${k.synced ? ' (synced)' : ''}').join(', '),
                    style: EpType.footnote.copyWith(color: p.secondary),
                  ),
                  trailing: TextButton(
                    onPressed: () => _act(() async {
                      await repo.addPasskey();
                      if (mounted) showToast(context, 'Passkey added');
                      await reload();
                    }),
                    child: const Text('Add'),
                  ),
                ),
              ),
              AsyncView<List<DeviceInfo>>(
                load: repo.devices,
                builder: (context, devices, reload) => Column(children: [
                  for (final d in devices)
                    ListTile(
                      leading: Icon(d.current ? Icons.smartphone_rounded : Icons.devices_outlined),
                      title: Text(d.current ? '${d.name} (this phone)' : d.name),
                      subtitle: Text('Last active ${shortTime(d.lastSeenAt)}', style: EpType.footnote.copyWith(color: p.secondary)),
                      trailing: d.current
                          ? null
                          : TextButton(
                              onPressed: () => _act(() async {
                                await repo.revokeDevice(d.id);
                                await reload();
                              }),
                              child: Text('Sign out', style: TextStyle(color: p.danger)),
                            ),
                    ),
                ]),
              ),
              AsyncView<int>(
                load: repo.recoveryCodesRemaining,
                builder: (context, left, reload) => ListTile(
                  leading: const Icon(Icons.shield_outlined),
                  title: const Text('Recovery codes'),
                  subtitle: Text('$left unused', style: EpType.footnote.copyWith(color: p.secondary)),
                  trailing: TextButton(
                    onPressed: () => _act(() async {
                      final codes = await repo.regenerateRecoveryCodes();
                      await _showCodes(codes);
                      await reload();
                    }),
                    child: const Text('New codes'),
                  ),
                ),
              ),
          ]),
          ListTile(
            leading: Icon(repo.isDemo ? Icons.science_outlined : Icons.lock_open_rounded),
            title: const Text('Message encryption'),
            subtitle: Text(
              repo.isDemo
                  ? 'Demo mode — nothing is sent.'
                  : 'Not end-to-end encrypted yet. This development build uses a labelled development envelope; MLS encryption is the next milestone.',
              style: EpType.footnote.copyWith(color: p.secondary),
            ),
          ),
          header('APPEARANCE'),
          choice(
            'Theme',
            switch (state.themeMode) { ThemeMode.light => 'light', ThemeMode.system => 'system', ThemeMode.dark => 'dark' },
            const [('dark', 'Dark'), ('light', 'Light'), ('system', 'Match my phone')],
            (v) => state.setThemeMode(switch (v) { 'light' => ThemeMode.light, 'system' => ThemeMode.system, _ => ThemeMode.dark }),
          ),
          header('YOUR DATA'),
          ListTile(
            leading: const Icon(Icons.download_rounded),
            title: const Text('Export my data'),
            subtitle: Text('Copies a JSON export of everything the server holds about you', style: EpType.footnote.copyWith(color: p.secondary)),
            onTap: () => _act(() async {
              final json = await repo.exportData();
              await Clipboard.setData(ClipboardData(text: json));
              if (mounted) showToast(context, 'Export copied (${(json.length / 1024).toStringAsFixed(1)} KB)');
            }),
          ),
          ListTile(
            leading: Icon(Icons.delete_outline_rounded, color: p.danger),
            title: Text('Delete account', style: TextStyle(color: p.danger)),
            onTap: _confirmDelete,
          ),
          header('ACCOUNT'),
          if (!repo.isDemo)
            ListTile(
              leading: const Icon(Icons.dns_outlined),
              title: const Text('Server'),
              subtitle: Text(state.server, style: EpType.footnote.copyWith(color: p.secondary)),
            ),
          ListTile(
            leading: const Icon(Icons.logout_rounded),
            title: Text(repo.isDemo ? 'Leave demo mode' : 'Sign out'),
            onTap: () async {
              await state.signOut();
              if (context.mounted) context.go('/welcome');
            },
          ),
          const SizedBox(height: EpSpace.xl),
          Center(child: Text('EPISTO 0.1 · A quieter way to connect.', style: EpType.caption.copyWith(color: p.secondary))),
        ],
      ),
    );
  }
}
