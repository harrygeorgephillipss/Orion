import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/config.dart';
import '../../core/api_client.dart';
import '../../core/app_state.dart';
import '../../core/passkey_service.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';

String _explain(Object e) => e is ApiException ? e.message : PasskeyService.explain(e);

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  final _username = TextEditingController();
  final _name = TextEditingController();
  Timer? _debounce;
  String? _availability;
  bool _available = false;
  bool _busy = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _username.dispose();
    _name.dispose();
    super.dispose();
  }

  void _onUsername(String v) {
    _debounce?.cancel();
    setState(() {
      _availability = null;
      _available = false;
    });
    final state = AppScope.read(context);
    if (v.trim().length < 3 || !state.hasServer) return;
    _debounce = Timer(const Duration(milliseconds: 450), () async {
      try {
        final r = await state.checkUsername(v);
        if (!mounted || _username.text != v) return;
        setState(() {
          _available = r.available;
          _availability = r.available ? '@${v.trim().toLowerCase()} is available' : _reason(r.reason);
        });
      } catch (e) {
        if (mounted) setState(() => _availability = _explain(e));
      }
    });
  }

  String _reason(String? r) => switch (r) {
        'taken' => 'That username is taken',
        'held' => 'That username was recently used and is on hold',
        'reserved' => 'That username is reserved',
        'too_short' => 'Use at least 3 characters',
        'too_long' => 'Use 30 characters or fewer',
        'invalid_characters' => 'Start with a letter; use letters, numbers, _ and .',
        _ => 'That username is not available',
      };

  Future<bool> _ensureServer() async {
    final state = AppScope.read(context);
    if (state.hasServer) return true;
    await showServerDialog(context);
    return state.hasServer;
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) showToast(context, _explain(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _create() async {
    if (!await _ensureServer() || !mounted) return;
    final name = _name.text.trim().isEmpty ? _username.text.trim() : _name.text.trim();
    if (_username.text.trim().length < 3) {
      showToast(context, 'Choose a username first');
      return;
    }
    final state = AppScope.read(context);
    await _run(() => state.register(username: _username.text.trim(), displayName: name));
  }

  Future<void> _signIn() async {
    if (!await _ensureServer() || !mounted) return;
    final state = AppScope.read(context);
    await _run(state.signIn);
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final state = AppScope.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: EpSize.maxContentWidth),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(EpSpace.xxl, EpSpace.huge, EpSpace.xxl, EpSpace.xxl),
              children: [
                Row(children: [
                  const EpistoMark(size: 30),
                  const SizedBox(width: EpSpace.s + 2),
                  Text('EPISTO', style: EpType.name.copyWith(color: p.ink, letterSpacing: 3)),
                ]),
                const SizedBox(height: EpSpace.xxxl),
                Text(AppConfig.tagline, style: EpType.largeTitle.copyWith(color: p.ink)),
                const SizedBox(height: EpSpace.m),
                Text(
                  'No phone number, ever. Your passkey — fingerprint, face or screen lock — is how you sign in.',
                  style: EpType.callout.copyWith(color: p.secondary),
                ),
                if (state.problem != null) ...[
                  const SizedBox(height: EpSpace.l),
                  EpNotice(icon: Icons.info_outline_rounded, text: state.problem!),
                ],
                const SizedBox(height: EpSpace.xxl),
                _label(context, 'Username'),
                TextField(
                  controller: _username,
                  onChanged: _onUsername,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.next,
                  style: EpType.body.copyWith(color: p.ink, fontWeight: FontWeight.w500),
                  decoration: InputDecoration(
                    prefixText: '@',
                    prefixStyle: EpType.body.copyWith(color: p.secondary),
                    hintText: 'username',
                    suffixIcon: _available ? Icon(Icons.check_circle_outline_rounded, color: p.ink) : null,
                  ),
                ),
                if (_availability != null)
                  Padding(
                    padding: const EdgeInsets.only(top: EpSpace.s),
                    child: Text(_availability!, style: EpType.footnote.copyWith(color: _available ? p.ink : p.secondary)),
                  ),
                const SizedBox(height: EpSpace.l),
                _label(context, 'Display name'),
                TextField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  style: EpType.body.copyWith(color: p.ink, fontWeight: FontWeight.w500),
                  decoration: const InputDecoration(hintText: 'Your name'),
                ),
                const SizedBox(height: EpSpace.l),
                Container(
                  padding: const EdgeInsets.all(EpSpace.l),
                  decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(EpRadius.medium)),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.badge_outlined, color: p.ink, size: 22),
                      const SizedBox(width: EpSpace.m),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Your permanent Episto ID', style: EpType.name.copyWith(color: p.ink)),
                            const SizedBox(height: 4),
                            Text(
                              'Something like EPI-82K9-X7P4. It never changes, even when your username does. Share it freely — it is not a password.',
                              style: EpType.footnote.copyWith(color: p.secondary),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: EpSpace.xxl),
                FilledButton.icon(
                  onPressed: _busy ? null : _create,
                  icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.fingerprint_rounded),
                  label: const Text('Create account with a passkey'),
                ),
                const SizedBox(height: EpSpace.m),
                OutlinedButton(onPressed: _busy ? null : _signIn, child: const Text('I already have an account')),
                TextButton(onPressed: () => context.go('/welcome/recover'), child: Text('Lost your phone? Use a recovery code', style: EpType.footnote.copyWith(color: p.secondary))),
                const SizedBox(height: EpSpace.l),
                Divider(color: p.hairline),
                ListTile(
                  leading: const Icon(Icons.dns_outlined),
                  title: const Text('Server'),
                  subtitle: Text(state.hasServer ? state.server : 'Not set', style: EpType.footnote.copyWith(color: p.secondary)),
                  onTap: () => showServerDialog(context),
                ),
                ListTile(
                  leading: const Icon(Icons.science_outlined),
                  title: const Text('Explore with sample data'),
                  subtitle: Text('Demo mode, on this phone only', style: EpType.footnote.copyWith(color: p.secondary)),
                  onTap: _busy ? null : () => _run(state.enterDemo),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _label(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.only(bottom: EpSpace.s),
        child: Text(text, style: EpType.footnote.copyWith(color: EpPalette.of(context).secondary, fontWeight: FontWeight.w500)),
      );
}

Future<void> showServerDialog(BuildContext context) async {
  final state = AppScope.read(context);
  final controller = TextEditingController(text: state.server);
  String? error;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setLocal) => AlertDialog(
        title: const Text('Your EPISTO server'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Enter the address of the server you deployed (see docs/DEPLOYMENT.md).'),
            const SizedBox(height: EpSpace.m),
            TextField(
              controller: controller,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(hintText: 'https://episto.example.com', errorText: error),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              final e = await state.setServer(controller.text);
              if (e != null) {
                setLocal(() => error = e);
              } else if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop();
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
  // The controller is left to the garbage collector: disposing it here would
  // race the dialog's closing animation, which still reads it.
}

class RecoverScreen extends StatefulWidget {
  const RecoverScreen({super.key});

  @override
  State<RecoverScreen> createState() => _RecoverScreenState();
}

class _RecoverScreenState extends State<RecoverScreen> {
  final _username = TextEditingController();
  final _code = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _username.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) showToast(context, _explain(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final p = EpPalette.of(context);
    final finishing = state.status == AuthStatus.recovery;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: finishing
            ? null
            : IconButton(tooltip: 'Back', icon: const Icon(Icons.arrow_back_ios_new_rounded), onPressed: () => context.go('/welcome')),
        title: const Text('Account recovery'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(EpSpace.xxl),
          children: finishing
              ? [
                  Text('One more step', style: EpType.title.copyWith(color: p.ink)),
                  const SizedBox(height: EpSpace.m),
                  Text(
                    'Your recovery code worked. Create a new passkey on this phone to finish. '
                    'Your other devices were told that a recovery code was used.',
                    style: EpType.callout.copyWith(color: p.secondary),
                  ),
                  const SizedBox(height: EpSpace.xxl),
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _run(state.finishRecovery),
                    icon: const Icon(Icons.fingerprint_rounded),
                    label: const Text('Create a new passkey'),
                  ),
                  TextButton(onPressed: () => state.signOut(), child: const Text('Cancel recovery')),
                ]
              : [
                  Text(
                    'Enter your username and one of the recovery codes you saved when you created your account. Each code works once.',
                    style: EpType.callout.copyWith(color: p.secondary),
                  ),
                  const SizedBox(height: EpSpace.xxl),
                  TextField(controller: _username, autocorrect: false, decoration: const InputDecoration(prefixText: '@', hintText: 'username')),
                  const SizedBox(height: EpSpace.l),
                  TextField(
                    controller: _code,
                    autocorrect: false,
                    textCapitalization: TextCapitalization.characters,
                    style: const TextStyle(fontFamily: 'monospace', letterSpacing: 2),
                    decoration: const InputDecoration(hintText: 'XXXXX-XXXXX'),
                  ),
                  const SizedBox(height: EpSpace.xxl),
                  FilledButton(
                    onPressed: _busy || !state.hasServer
                        ? null
                        : () => _run(() => state.recover(username: _username.text, code: _code.text)),
                    child: const Text('Continue'),
                  ),
                  if (!state.hasServer)
                    Padding(
                      padding: const EdgeInsets.only(top: EpSpace.m),
                      child: Text('Set your server on the previous screen first.', style: EpType.footnote.copyWith(color: p.secondary)),
                    ),
                ],
        ),
      ),
    );
  }
}
