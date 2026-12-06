import 'package:flutter/material.dart';

import 'core/services.dart';
import 'ui/common.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

class EidosApp extends StatelessWidget {
  const EidosApp({super.key, required this.services});
  final Services services;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: services.prefs.theme,
      builder: (c, mode, _) => MaterialApp(
        title: 'EIDOS',
        debugShowCheckedModeBanner: false,
        theme: EidosTheme.light(),
        darkTheme: EidosTheme.dark(),
        themeMode: mode,
        // The lock covers the whole navigator, including pushed screens.
        builder: (context, child) => LockGate(child: child ?? const SizedBox.shrink()),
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
    WidgetsBinding.instance.addPostFrameCallback((_) => svc.lock.unlockApp());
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
