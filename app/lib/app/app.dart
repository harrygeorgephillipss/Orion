import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/lock/app_lock.dart';
import '../design/theme.dart';
import '../design/tokens.dart';
import '../design/widgets.dart';
import '../features/lock/lock_screen.dart';
import 'router.dart';

class EpistoApp extends StatefulWidget {
  const EpistoApp({super.key, required this.state});
  final AppState state;

  @override
  State<EpistoApp> createState() => _EpistoAppState();
}

class _EpistoAppState extends State<EpistoApp> with WidgetsBindingObserver {
  late final GoRouter _router = buildRouter(widget.state);
  late final _back = _LockAwareBackButtonDispatcher(widget.state.lock);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.state.openRequest.addListener(_openRequested);
  }

  @override
  void dispose() {
    widget.state.openRequest.removeListener(_openRequested);
    WidgetsBinding.instance.removeObserver(this);
    _router.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    widget.state.setForeground(state == AppLifecycleState.resumed);
    switch (state) {
      case AppLifecycleState.resumed:
        widget.state.lock.appReturned();
        widget.state.onResume();
      // Reached only on the way out (coming back passes through hidden and
      // inactive, never paused), so a return can't count as leaving.
      case AppLifecycleState.paused:
        widget.state.lock.appLeft();
      case AppLifecycleState.hidden:
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  /// A tapped notification opens its chat.
  void _openRequested() {
    final id = widget.state.openRequest.value;
    if (id == null || widget.state.status != AuthStatus.signedIn) return;
    widget.state.openRequest.value = null;
    if (widget.state.openConversationId == id) return;
    // After the current frame, so a redirect that is under way finishes first.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.state.status == AuthStatus.signedIn) _router.push('/chat/$id');
    });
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
          routeInformationProvider: _router.routeInformationProvider,
          routeInformationParser: _router.routeInformationParser,
          routerDelegate: _router.routerDelegate,
          backButtonDispatcher: _back,
          builder: (context, child) => LockGate(
            state: widget.state,
            child: _Frame(local: widget.state.isLocal, child: child ?? const SizedBox.shrink()),
          ),
        ),
      ),
    );
  }
}

/// While EPISTO is locked, the Back button leaves EPISTO (as on the phone's
/// own lock screen) instead of moving through the screens underneath.
class _LockAwareBackButtonDispatcher extends RootBackButtonDispatcher {
  _LockAwareBackButtonDispatcher(this.lock);
  final AppLock lock;

  @override
  Future<bool> didPopRoute() {
    if (lock.locked) {
      SystemNavigator.pop();
      return SynchronousFuture(true);
    }
    return super.didPopRoute();
  }
}

/// Adds the on-phone banner above every screen while the people are samples.
class _Frame extends StatelessWidget {
  const _Frame({required this.local, required this.child});
  final bool local;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!local) return child;
    final p = EpPalette.of(context);
    return Column(
      children: [
        // A Material, so the banner's text gets the app's text style (above
        // the screens there is no Scaffold to give it one).
        Material(color: p.raised, child: const SafeArea(bottom: false, child: LocalBanner())),
        Expanded(child: MediaQuery.removePadding(context: context, removeTop: true, child: child)),
      ],
    );
  }
}
