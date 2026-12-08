import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../design/async_view.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';

/// Start a direct chat with a connection, or pick several to form a group.
class NewChatScreen extends StatefulWidget {
  const NewChatScreen({super.key});

  @override
  State<NewChatScreen> createState() => _NewChatScreenState();
}

class _NewChatScreenState extends State<NewChatScreen> {
  bool _group = false;
  final Set<String> _picked = {};
  final _title = TextEditingController();
  String _query = '';
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _openDirect(PublicAccount a) async {
    setState(() => _busy = true);
    try {
      final c = await AppScope.read(context).repo.openDirect(a.id);
      if (mounted) context.pushReplacement('/chat/${c.id}');
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createGroup() async {
    final title = _title.text.trim();
    if (title.isEmpty || _picked.isEmpty) {
      showToast(context, 'Name the group and pick at least one person');
      return;
    }
    setState(() => _busy = true);
    try {
      final c = await AppScope.read(context).repo.createGroup(title, _picked.toList());
      if (mounted) context.pushReplacement('/chat/${c.id}');
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final repo = AppScope.of(context).repo;
    return Scaffold(
      appBar: AppBar(
        title: Text(_group ? 'New group' : 'New message'),
        actions: [
          if (_group)
            TextButton(onPressed: _busy ? null : _createGroup, child: const Text('Create'))
          else
            TextButton(onPressed: () => setState(() => _group = true), child: const Text('New group')),
        ],
      ),
      body: AsyncView<List<PublicAccount>>(
        load: repo.connections,
        builder: (context, people, reload) {
          final q = _query.toLowerCase();
          final list = people.where((a) => q.isEmpty || a.displayName.toLowerCase().contains(q) || a.username.contains(q)).toList();
          return ListView(
            children: [
              if (_group)
                Padding(
                  padding: const EdgeInsets.fromLTRB(EpSpace.l, EpSpace.s, EpSpace.l, EpSpace.s),
                  child: TextField(controller: _title, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(hintText: 'Group name')),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(EpSpace.l, EpSpace.s, EpSpace.l, EpSpace.s),
                child: TextField(
                  onChanged: (v) => setState(() => _query = v.trim()),
                  decoration: InputDecoration(hintText: 'Search your connections', prefixIcon: Icon(Icons.search_rounded, color: p.secondary), isDense: true),
                ),
              ),
              if (people.isEmpty)
                EpEmpty(
                  icon: Icons.person_add_alt_1_rounded,
                  title: 'No connections yet',
                  message: 'You can message people you are connected with. Find people who share your interests in Discover.',
                  action: 'Open Discover',
                  onAction: () => context.go('/discover'),
                ),
              for (final a in list)
                ListTile(
                  leading: EpAvatar(id: a.id, name: a.displayName, size: EpSize.avatarM),
                  title: Text(a.displayName),
                  subtitle: Text('@${a.username}', style: EpType.footnote.copyWith(color: p.secondary)),
                  trailing: _group
                      ? Checkbox(
                          value: _picked.contains(a.id),
                          onChanged: (v) => setState(() => v == true ? _picked.add(a.id) : _picked.remove(a.id)),
                        )
                      : null,
                  onTap: _busy
                      ? null
                      : () {
                          if (_group) {
                            setState(() => _picked.contains(a.id) ? _picked.remove(a.id) : _picked.add(a.id));
                          } else {
                            _openDirect(a);
                          }
                        },
                ),
            ],
          );
        },
      ),
    );
  }
}
