import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../design/async_view.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';

/// Call history from the server, plus an honest note about what calling
/// needs before it can work in the app.
class CallsScreen extends StatelessWidget {
  const CallsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final repo = AppScope.of(context).repo;
    return Scaffold(
      appBar: AppBar(title: const Text('Calls')),
      body: AsyncView<List<CallRecord>>(
        load: repo.callHistory,
        builder: (context, calls, reload) => ListView(
          children: [
            Padding(
              padding: const EdgeInsets.all(EpSpace.l),
              child: Container(
                padding: const EdgeInsets.all(EpSpace.l),
                decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(EpRadius.medium)),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(Icons.info_outline_rounded, color: p.ink, size: 20),
                  const SizedBox(width: EpSpace.m),
                  Expanded(
                    child: Text(
                      'EPISTO CONNECT voice and video calls are built on the server (ringing, history, secure call tokens). '
                      'The app’s calling client and a LiveKit media server come next, so calls can’t connect from this build yet.',
                      style: EpType.footnote.copyWith(color: p.tertiary),
                    ),
                  ),
                ]),
              ),
            ),
            if (calls.isEmpty)
              const EpEmpty(icon: Icons.call_outlined, title: 'No calls yet')
            else
              for (final c in calls)
                ListTile(
                  leading: Icon(
                    c.missed ? Icons.call_missed_rounded : (c.initiatorId == repo.myId ? Icons.call_made_rounded : Icons.call_received_rounded),
                    color: c.missed ? p.danger : p.secondary,
                  ),
                  title: Text(c.kind == 'video' ? 'Video call' : 'Voice call', style: TextStyle(color: c.missed ? p.danger : p.ink)),
                  subtitle: Text(c.missed ? 'Missed · ${shortTime(c.createdAt)}' : shortTime(c.createdAt), style: EpType.footnote.copyWith(color: p.secondary)),
                ),
          ],
        ),
      ),
    );
  }
}
