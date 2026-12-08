import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_state.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final p = EpPalette.of(context);
    final unreachable = state.status == AuthStatus.unreachable;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(EpSpace.xxxl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const EpistoMark(size: 72),
                const SizedBox(height: EpSpace.l),
                Text('EPISTO', style: EpType.headline.copyWith(color: p.ink, letterSpacing: 4)),
                const SizedBox(height: EpSpace.xxxl),
                if (!unreachable) const EpLoading(),
                if (unreachable) ...[
                  Text("Can't reach your server", style: EpType.headline.copyWith(color: p.ink)),
                  const SizedBox(height: EpSpace.s),
                  Text(state.problem ?? '', textAlign: TextAlign.center, style: EpType.callout.copyWith(color: p.secondary)),
                  const SizedBox(height: EpSpace.xl),
                  FilledButton(onPressed: state.retry, child: const Text('Try again')),
                  TextButton(onPressed: () => state.signOut(), child: const Text('Sign out and change server')),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
