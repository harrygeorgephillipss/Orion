import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/app_state.dart';
import '../../core/passkey_service.dart';
import '../../core/permissions.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import '../intro/intro_view.dart';

String _explain(Object e) {
  if (e is ApiException) return e.message;
  if (e is StateError) return e.message;
  return PasskeyService.explain(e);
}

/// When a phone can't make a passkey: asks whether to go on with a device key.
Future<bool> _offerDeviceKey(BuildContext context, Object error) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      scrollable: true,
      title: const Text('No passkey on this phone'),
      content: Text(
        '${PasskeyService.explain(error)}\n\n'
        'You can go on without one: EPISTO keeps a secret key for your account in this phone\'s secure storage instead. '
        'Save the recovery codes you\'ll see next: they are how you get back in on a new phone. '
        'You can add a passkey later in Settings.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Continue without')),
      ],
    ),
  );
  return ok ?? false;
}

/// The first screen: the animated intro, then the ways in.
class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  bool _busy = false;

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

  /// Opens the profile kept on this phone, or sets one up.
  Future<void> _getStarted() => _run(() async {
        final state = AppScope.read(context);
        if (await state.resumeOnPhone()) return;
        if (mounted) context.push('/welcome/setup');
      });

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final state = AppScope.of(context);
    final spinner = const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2));
    final Widget actions;
    if (!state.hasServer) {
      actions = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton(onPressed: _busy ? null : _getStarted, child: _busy ? spinner : const Text('Get started')),
          const SizedBox(height: 10),
          OutlinedButton(onPressed: _busy ? null : () => showServerDialog(context), child: const Text('I have an EPISTO server')),
          const SizedBox(height: 10),
          Text(
            'Without a server, EPISTO runs on this phone with sample people. Nothing is sent.',
            textAlign: TextAlign.center,
            style: EpType.footnote.copyWith(color: p.secondary),
          ),
        ],
      );
    } else {
      actions = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.icon(
            onPressed: _busy ? null : () => context.push('/welcome/create'),
            icon: const Icon(Icons.person_add_alt_1_rounded, size: 20),
            label: const Text('Create account'),
          ),
          const SizedBox(height: 10),
          OutlinedButton(onPressed: _busy ? null : () => _run(AppScope.read(context).signIn), child: _busy ? spinner : const Text('I already have an account')),
          TextButton(
            onPressed: () => context.push('/welcome/recover'),
            child: Text('Lost your phone? Use a recovery code', style: EpType.footnote.copyWith(color: p.secondary)),
          ),
          TextButton(
            onPressed: _busy ? null : _getStarted,
            child: Text('Use EPISTO on this phone only', style: EpType.footnote.copyWith(color: p.secondary)),
          ),
        ],
      );
    }
    return Scaffold(
      body: IntroView(
        actions: actions,
        notice: state.problem == null ? null : EpNotice(icon: Icons.info_outline_rounded, text: state.problem!),
      ),
    );
  }
}

/// The intro again, from Settings.
class IntroPreviewScreen extends StatelessWidget {
  const IntroPreviewScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final me = AppScope.of(context).me;
    return Scaffold(
      body: IntroView(
        username: me?.account.username,
        onClose: () => context.pop(),
        actions: FilledButton(onPressed: () => context.pop(), child: const Text('Done')),
      ),
    );
  }
}

/// Starting on this phone: a name and a username, kept only here.
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _name = TextEditingController();
  final _username = TextEditingController();
  bool _busy = false;
  String? _error;

  static final _valid = RegExp(r'^[a-z][a-z0-9._]{2,29}$');

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    super.dispose();
  }

  String get _cleanUsername => _username.text.trim().replaceFirst('@', '').toLowerCase();

  String? _check() {
    if (_name.text.trim().isEmpty) return 'Add your name';
    final u = _cleanUsername;
    if (u.length < 3) return 'Usernames have at least 3 characters';
    if (!_valid.hasMatch(u)) return 'Start with a letter; use letters, numbers, _ and .';
    return null;
  }

  Future<void> _continue() async {
    final problem = _check();
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final state = AppScope.read(context);
    try {
      // Android asks once; previews stay hidden unless turned on in Settings.
      await Permissions.request(AppPermission.notifications);
      await state.startOnPhone(displayName: _name.text.trim(), username: _cleanUsername);
    } catch (e) {
      if (mounted) setState(() => _error = _explain(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(tooltip: 'Back', icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 22), onPressed: () => context.pop()),
      ),
      // Continue stays in view, above the keyboard, on any size of phone.
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(EpSpace.xxl, EpSpace.s, EpSpace.xxl, EpSpace.l),
                children: [
                  Text('Make it yours', style: EpType.largeTitle.copyWith(color: p.ink)),
                  const SizedBox(height: EpSpace.s),
                  Text('No phone number. Just a name and a username.', style: EpType.callout.copyWith(color: p.secondary)),
                  const SizedBox(height: EpSpace.xxl),
                  _label(context, 'Your name'),
                  TextField(
                    controller: _name,
                    autofocus: true,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    onChanged: (_) => setState(() => _error = null),
                    style: EpType.body.copyWith(color: p.ink, fontWeight: FontWeight.w500),
                    decoration: const InputDecoration(hintText: 'Name'),
                  ),
                  const SizedBox(height: EpSpace.l),
                  _label(context, 'Username'),
                  TextField(
                    controller: _username,
                    autocorrect: false,
                    enableSuggestions: false,
                    textInputAction: TextInputAction.done,
                    onChanged: (_) => setState(() => _error = null),
                    onSubmitted: (_) => _continue(),
                    style: EpType.body.copyWith(color: p.ink, fontWeight: FontWeight.w500),
                    decoration: InputDecoration(prefixText: '@', prefixStyle: EpType.body.copyWith(color: p.secondary), hintText: 'username'),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: EpSpace.s),
                      child: Text(_error!, style: EpType.footnote.copyWith(color: p.danger)),
                    ),
                  const SizedBox(height: EpSpace.xl),
                  Container(
                    padding: const EdgeInsets.all(EpSpace.l),
                    decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(EpRadius.medium)),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.phone_android_rounded, color: p.ink, size: 22),
                        const SizedBox(width: EpSpace.m),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('On this phone only', style: EpType.name.copyWith(color: p.ink)),
                              const SizedBox(height: 4),
                              Text(
                                'Your chats, photos, voice messages and files are saved on this phone and stay when you close the app. '
                                'The people here are samples, so nothing is sent. Connect an EPISTO server later for a real account with a passkey.',
                                style: EpType.footnote.copyWith(color: p.secondary),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(EpSpace.xxl, EpSpace.s, EpSpace.xxl, EpSpace.l),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _busy ? null : _continue,
                  child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Continue'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Widget _label(BuildContext context, String text) => Padding(
      padding: const EdgeInsets.only(bottom: EpSpace.s),
      child: Text(text, style: EpType.footnote.copyWith(color: EpPalette.of(context).secondary, fontWeight: FontWeight.w500)),
    );

/// A new account on an EPISTO server, secured with a passkey.
class CreateAccountScreen extends StatefulWidget {
  const CreateAccountScreen({super.key});

  @override
  State<CreateAccountScreen> createState() => _CreateAccountScreenState();
}

class _CreateAccountScreenState extends State<CreateAccountScreen> {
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
    final username = _username.text.trim();
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await state.register(username: username, displayName: name);
    } catch (e) {
      if (!mounted) return;
      if (e is ApiException || e is StateError) {
        showToast(context, _explain(e));
      } else if (PasskeyService.isCancel(e)) {
        showToast(context, 'Passkey request cancelled. You can also create the account without one.');
      } else if (await _offerDeviceKey(context, e) && mounted) {
        await _withoutPasskey(username, name);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _withoutPasskey(String username, String name) async {
    final state = AppScope.read(context);
    try {
      await state.registerWithDeviceKey(username: username, displayName: name);
    } catch (e) {
      if (mounted) showToast(context, _explain(e));
    }
  }

  Future<void> _createWithoutPasskey() async {
    if (!await _ensureServer() || !mounted) return;
    final name = _name.text.trim().isEmpty ? _username.text.trim() : _name.text.trim();
    if (_username.text.trim().length < 3) {
      showToast(context, 'Choose a username first');
      return;
    }
    await _run(() => _withoutPasskey(_username.text.trim(), name));
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final state = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(tooltip: 'Back', icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 22), onPressed: () => context.pop()),
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: EpSize.maxContentWidth),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(EpSpace.xxl, EpSpace.s, EpSpace.xxl, EpSpace.xxl),
              children: [
                Text('Create your account', style: EpType.largeTitle.copyWith(color: p.ink)),
                const SizedBox(height: EpSpace.m),
                Text(
                  'No phone number, ever. A passkey — fingerprint, face or screen lock — signs you in. '
                  'Phones that can\'t make one keep a secret key in their secure storage instead.',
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
                  label: const Text('Create account'),
                ),
                TextButton(
                  onPressed: _busy ? null : _createWithoutPasskey,
                  child: Text('Create without a passkey', style: EpType.footnote.copyWith(color: p.secondary)),
                ),
                const SizedBox(height: EpSpace.l),
                Divider(color: p.hairline),
                ListTile(
                  leading: const Icon(Icons.dns_outlined),
                  title: const Text('Server'),
                  subtitle: Text(state.hasServer ? state.server : 'Not set', style: EpType.footnote.copyWith(color: p.secondary)),
                  onTap: () => showServerDialog(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showServerDialog(BuildContext context) async {
  final state = AppScope.read(context);
  final controller = TextEditingController(text: state.server);
  String? error;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setLocal) => AlertDialog(
        scrollable: true,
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

  Future<void> _finishWithPasskey() async {
    final state = AppScope.read(context);
    setState(() => _busy = true);
    try {
      await state.finishRecovery();
    } catch (e) {
      if (!mounted) return;
      if (e is ApiException || e is StateError || PasskeyService.isCancel(e)) {
        showToast(context, _explain(e));
      } else if (await _offerDeviceKey(context, e) && mounted) {
        try {
          await state.finishRecoveryWithDeviceKey();
        } catch (e2) {
          if (mounted) showToast(context, _explain(e2));
        }
      }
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
            : IconButton(
                tooltip: 'Back',
                icon: const Icon(Icons.arrow_back_ios_new_rounded),
                onPressed: () => context.canPop() ? context.pop() : context.go('/welcome'),
              ),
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
                    'Your recovery code worked. Create a new passkey on this phone to finish, or go on without one. '
                    'Your other devices were told that a recovery code was used.',
                    style: EpType.callout.copyWith(color: p.secondary),
                  ),
                  const SizedBox(height: EpSpace.xxl),
                  FilledButton.icon(
                    onPressed: _busy ? null : _finishWithPasskey,
                    icon: const Icon(Icons.fingerprint_rounded),
                    label: const Text('Create a new passkey'),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton(
                    onPressed: _busy ? null : () => _run(state.finishRecoveryWithDeviceKey),
                    child: const Text('Continue without a passkey'),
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
