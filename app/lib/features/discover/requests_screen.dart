import 'package:go_router/go_router.dart';
import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../design/async_view.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';

/// Incoming connection requests, with the interests you share.
class RequestsScreen extends StatelessWidget {
  const RequestsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final repo = AppScope.of(context).repo;
    return Scaffold(
      appBar: AppBar(title: const Text('Connection requests')),
      body: AsyncView<List<ConnectionRequest>>(
        load: repo.incomingRequests,
        builder: (context, requests, reload) {
          if (requests.isEmpty) {
            return const EpEmpty(icon: Icons.person_add_alt_1_rounded, title: 'No requests', message: 'When someone asks to connect, it shows up here.');
          }
          return ListView(
            children: [
              for (final r in requests)
                ListTile(
                  leading: EpAvatar(id: r.account.id, name: r.account.displayName, size: EpSize.avatarM),
                  title: Text(r.account.displayName),
                  subtitle: Text(
                    r.mutualInterests.isEmpty ? '@${r.account.username}' : '@${r.account.username} · shares ${r.mutualInterests.join(', ')}',
                    style: EpType.footnote.copyWith(color: p.secondary),
                  ),
                  onTap: () => context.push('/person/${r.account.id}'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Decline',
                        icon: Icon(Icons.close_rounded, color: p.secondary),
                        onPressed: () async {
                          try {
                            await repo.declineConnection(r.account.id);
                            await reload();
                          } catch (e) {
                            if (context.mounted) showToast(context, describeError(e));
                          }
                        },
                      ),
                      IconButton.filled(
                        tooltip: 'Accept',
                        style: IconButton.styleFrom(backgroundColor: p.ink, foregroundColor: p.ground),
                        icon: Icon(Icons.check_rounded, color: p.ground),
                        onPressed: () async {
                          try {
                            await repo.acceptConnection(r.account.id);
                            if (context.mounted) showToast(context, 'You are now connected with ${r.account.displayName}');
                            await reload();
                          } catch (e) {
                            if (context.mounted) showToast(context, describeError(e));
                          }
                        },
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
