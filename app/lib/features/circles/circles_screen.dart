import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../design/async_view.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';

class CirclesScreen extends StatefulWidget {
  const CirclesScreen({super.key});

  @override
  State<CirclesScreen> createState() => _CirclesScreenState();
}

class _CirclesScreenState extends State<CirclesScreen> {
  Key _key = UniqueKey();

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final repo = AppScope.of(context).repo;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 120),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(EpSpace.xl, EpSpace.l, EpSpace.s, EpSpace.s),
              child: Row(children: [
                Expanded(child: Text('Circles', style: EpType.largeTitle.copyWith(color: p.ink))),
                EpIconButton(
                  icon: Icons.add_circle_outline_rounded,
                  label: 'New Circle',
                  onPressed: () async {
                    await context.push('/circle-new');
                    setState(() => _key = UniqueKey());
                  },
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: EpSpace.xl),
              child: Text('Communities with channels, announcements and events — different from a group chat.', style: EpType.footnote.copyWith(color: p.secondary)),
            ),
            const EpSectionHeader('Your Circles'),
            AsyncView<List<Circle>>(
              key: ValueKey('mine-$_key'),
              load: repo.myCircles,
              builder: (context, circles, reload) => circles.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(horizontal: EpSpace.xl),
                      child: Text('You have not joined a Circle yet.', style: EpType.callout.copyWith(color: p.secondary)),
                    )
                  : Column(children: [for (final c in circles) CircleTile(circle: c, onReturn: () => setState(() => _key = UniqueKey()))]),
            ),
            const EpSectionHeader('Suggested for you'),
            AsyncView<List<Circle>>(
              key: ValueKey('suggested-$_key'),
              load: repo.suggestedCircles,
              builder: (context, circles, reload) => circles.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(horizontal: EpSpace.xl),
                      child: Text('Add interests to your profile to see public Circles that match.', style: EpType.callout.copyWith(color: p.secondary)),
                    )
                  : Column(children: [for (final c in circles) CircleTile(circle: c, onReturn: () => setState(() => _key = UniqueKey()))]),
            ),
          ],
        ),
      ),
    );
  }
}

class CircleTile extends StatelessWidget {
  const CircleTile({super.key, required this.circle, this.onReturn});
  final Circle circle;
  final VoidCallback? onReturn;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final meta = [
      circle.visibility == 'private' ? 'Private' : 'Public',
      '${circle.memberCount} ${circle.memberCount == 1 ? 'member' : 'members'}',
      if (circle.myRole != null && circle.myRole != 'member') _roleLabel(circle.myRole!),
      ...circle.reasons,
    ].join(' · ');
    return ListTile(
      minVerticalPadding: EpSpace.m,
      leading: Container(
        width: 50,
        height: 50,
        decoration: BoxDecoration(color: p.ink, borderRadius: BorderRadius.circular(EpRadius.medium)),
        alignment: Alignment.center,
        child: Text(circle.name.isEmpty ? '?' : circle.name.characters.first.toUpperCase(), style: EpType.title.copyWith(color: p.ground)),
      ),
      title: Text(circle.name, style: EpType.name.copyWith(color: p.ink)),
      subtitle: Text(meta, maxLines: 2, overflow: TextOverflow.ellipsis, style: EpType.footnote.copyWith(color: p.secondary)),
      trailing: Icon(Icons.chevron_right_rounded, color: p.secondary),
      onTap: () async {
        await context.push('/circle/${circle.id}');
        onReturn?.call();
      },
    );
  }
}

String _roleLabel(String role) => switch (role) {
      'owner' => 'Owner',
      'admin' => 'Admin',
      'moderator' => 'Moderator',
      _ => 'Member',
    };

class CreateCircleScreen extends StatefulWidget {
  const CreateCircleScreen({super.key});

  @override
  State<CreateCircleScreen> createState() => _CreateCircleScreenState();
}

class _CreateCircleScreenState extends State<CreateCircleScreen> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  String _visibility = 'public';
  final Set<String> _interests = {};
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_name.text.trim().length < 2) {
      showToast(context, 'Give your Circle a name');
      return;
    }
    setState(() => _busy = true);
    try {
      final c = await AppScope.read(context).repo.createCircle(
            name: _name.text.trim(),
            description: _description.text.trim(),
            visibility: _visibility,
            interests: _interests.toList(),
          );
      if (mounted) context.pushReplacement('/circle/${c.id}');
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
        title: const Text('New Circle'),
        actions: [TextButton(onPressed: _busy ? null : _create, child: const Text('Create')), const SizedBox(width: EpSpace.s)],
      ),
      body: ListView(
        padding: const EdgeInsets.all(EpSpace.l),
        children: [
          TextField(controller: _name, maxLength: 60, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(hintText: 'Circle name')),
          TextField(controller: _description, maxLength: 1000, maxLines: 4, minLines: 2, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(hintText: 'What is it about?')),
          const SizedBox(height: EpSpace.s),
          Text('Membership', style: EpType.footnote.copyWith(color: p.secondary, fontWeight: FontWeight.w500)),
          const SizedBox(height: EpSpace.s),
          Wrap(spacing: EpSpace.s, children: [
            EpChip(label: 'Public — anyone can join', selected: _visibility == 'public', onTap: () => setState(() => _visibility = 'public')),
            EpChip(label: 'Private — approval or invite', selected: _visibility == 'private', onTap: () => setState(() => _visibility = 'private')),
          ]),
          const SizedBox(height: EpSpace.l),
          Text('Interests (up to 5) — helps the right people find it', style: EpType.footnote.copyWith(color: p.secondary, fontWeight: FontWeight.w500)),
          const SizedBox(height: EpSpace.s),
          AsyncView<List<String>>(
            load: repo.interestCatalog,
            builder: (context, catalog, reload) => Wrap(
              spacing: EpSpace.s,
              runSpacing: EpSpace.s,
              children: [
                for (final i in catalog)
                  EpChip(
                    label: i,
                    outlined: true,
                    selected: _interests.contains(i),
                    onTap: () => setState(() {
                      if (_interests.contains(i)) {
                        _interests.remove(i);
                      } else if (_interests.length < 5) {
                        _interests.add(i);
                      }
                    }),
                  ),
              ],
            ),
          ),
          const SizedBox(height: EpSpace.xl),
          Text(
            'Your Circle starts with #announcements (moderators post) and #general (everyone talks). Circle posts are not end-to-end encrypted.',
            style: EpType.footnote.copyWith(color: p.secondary),
          ),
        ],
      ),
    );
  }
}
