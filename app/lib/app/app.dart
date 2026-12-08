import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_state.dart';
import '../design/theme.dart';
import '../design/tokens.dart';
import '../design/widgets.dart';
import 'router.dart';

class EpistoApp extends StatefulWidget {
  const EpistoApp({super.key, required this.state});
  final AppState state;

  @override
  State<EpistoApp> createState() => _EpistoAppState();
}

class _EpistoAppState extends State<EpistoApp> with WidgetsBindingObserver {
  late final GoRouter _router = buildRouter(widget.state);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _router.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) widget.state.onResume();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: widget.state,
      child: ListenableBuilder(
        listenable: widget.state,
        builder: (context, _) => MaterialApp.router(
          title: 'EPISTO',
          debugShowCheckedModeBanner: false,
          theme: EpTheme.light(),
          darkTheme: EpTheme.dark(),
          themeMode: widget.state.themeMode,
          routerConfig: _router,
          builder: (context, child) => _Frame(demo: widget.state.isDemo, child: child ?? const SizedBox.shrink()),
        ),
      ),
    );
  }
}

/// Adds the demo-mode banner above every screen while sample data is shown.
class _Frame extends StatelessWidget {
  const _Frame({required this.demo, required this.child});
  final bool demo;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!demo) return child;
    final p = EpPalette.of(context);
    return Column(
      children: [
        Container(color: p.raised, child: const SafeArea(bottom: false, child: DemoBanner())),
        Expanded(child: MediaQuery.removePadding(context: context, removeTop: true, child: child)),
      ],
    );
  }
}
