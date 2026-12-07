import 'package:flutter/material.dart';

import 'core/datakey.dart';
import 'core/services.dart';
import 'ui/common.dart';
import 'ui/intro.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

class EidosApp extends StatelessWidget {
  const EidosApp({super.key, required this.services, this.intro, this.reduceMotion});
  final Services services;

  /// Play the intro at start. By default it follows You › Appearance.
  final bool? intro;

  /// Overrides the phone's reduce-motion setting for the intro (tests).
  final bool? reduceMotion;

  @override
  Widget build(BuildContext context) {
    final playIntro = intro ?? services.prefs.get('intro', '1') == '1';
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: services.prefs.theme,
      builder: (c, mode, _) => MaterialApp(
        title: 'EIDOS',
        debugShowCheckedModeBanner: false,
        theme: EidosTheme.light(),
        darkTheme: EidosTheme.dark(),
        themeMode: mode,
        // The lock covers the whole navigator, including pushed screens; the
        // intro plays over everything once, when EIDOS starts.
        builder: (context, child) => IntroHost(
          enabled: playIntro,
          reduceMotion: reduceMotion,
          blocked: () => services.lock.locked,
          child: LockGate(child: child ?? const SizedBox.shrink()),
        ),
        home: const Shell(),
      ),
    );
  }
}

class LockGate extends StatelessWidget {
  const LockGate({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: svc.lock,
      builder: (c, _) => Stack(children: [
        child,
        if (svc.lock.locked) const Positioned.fill(child: LockScreen()),
      ]),
    );
  }
}

class LockScreen extends StatefulWidget {
  const LockScreen({super.key});

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  @override
  void initState() {
    super.initState();
    // Face ID or the fingerprint is asked for once the intro has finished.
    if (introPhase.value == IntroPhase.done) {
      WidgetsBinding.instance.addPostFrameCallback((_) => svc.lock.unlockApp());
    } else {
      introPhase.addListener(_afterIntro);
    }
  }

  void _afterIntro() {
    if (introPhase.value != IntroPhase.done) return;
    introPhase.removeListener(_afterIntro);
    if (mounted) svc.lock.unlockApp();
  }

  @override
  void dispose() {
    introPhase.removeListener(_afterIntro);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: SafeArea(
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const EidosMark(size: 64),
            const SizedBox(height: 20),
            Text('EIDOS is locked', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 6),
            Text('Your writing stays private until you unlock.', style: TextStyle(color: cs.onSurfaceVariant)),
            const SizedBox(height: 24),
            FilledButton(onPressed: () => svc.lock.unlockApp(), child: const Text('Unlock')),
          ]),
        ),
      ),
    );
  }
}

/// Shown only if start-up fails (for example, secure storage unavailable).
class BootFailure extends StatelessWidget {
  const BootFailure({super.key, required this.error});
  final String error;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: EidosTheme.dark(),
      home: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const EidosMark(size: 40),
              const SizedBox(height: 20),
              const Text('EIDOS could not start', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              SelectableText(error),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Shown when the phone has saved items but EIDOS cannot find the key that
/// opens them. Nothing is changed until the person decides.
class KeyRecoveryApp extends StatefulWidget {
  const KeyRecoveryApp({super.key, required this.items});
  final int items;

  @override
  State<KeyRecoveryApp> createState() => _KeyRecoveryAppState();
}

class _KeyRecoveryAppState extends State<KeyRecoveryApp> {
  bool _busy = false;
  String? _note;

  Future<void> _start({bool fresh = false}) async {
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      final s = await Services.boot(startFresh: fresh);
      runApp(EidosApp(services: s));
    } on KeyUnavailable {
      if (mounted) {
        setState(() {
          _busy = false;
          _note = 'Still not found. Restart the phone and try again, or start fresh.';
        });
      }
    } catch (e) {
      runApp(BootFailure(error: '$e'));
    }
  }

  Future<void> _confirmFresh(BuildContext c) async {
    final ok = await showDialog<bool>(
      context: c,
      builder: (d) => AlertDialog(
        title: const Text('Start fresh?'),
        content: Text(
          'New items will use a new key. The ${widget.items} locked items stay stored on this phone, unopened, '
          'in case their key comes back (for example by setting up EIDOS Cloud again with your passphrase).',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Start fresh')),
        ],
      ),
    );
    if (ok == true) await _start(fresh: true);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: EidosTheme.dark(),
      home: Builder(
        builder: (c) {
          final cs = Theme.of(c).colorScheme;
          return Scaffold(
            body: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const EidosMark(size: 40),
                  const SizedBox(height: 24),
                  const Text('Your items are here, but locked', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 12),
                  Text(
                    'EIDOS found ${widget.items} items on this phone but not the key that opens them. '
                    'Nothing has been changed or deleted.',
                    style: TextStyle(color: cs.onSurfaceVariant, height: 1.5),
                  ),
                  if (_note != null) ...[
                    const SizedBox(height: 12),
                    Text(_note!, style: TextStyle(color: cs.onSurface)),
                  ],
                  const Spacer(),
                  Row(children: [
                    TextButton(
                      onPressed: _busy ? null : () => _confirmFresh(c),
                      child: Text('Start fresh', style: TextStyle(color: cs.onSurfaceVariant)),
                    ),
                    const Spacer(),
                    FilledButton(onPressed: _busy ? null : () => _start(), child: const Text('Try again')),
                  ]),
                ]),
              ),
            ),
          );
        },
      ),
    );
  }
}
