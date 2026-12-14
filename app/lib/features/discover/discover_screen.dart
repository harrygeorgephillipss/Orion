import 'dart:async';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../design/async_view.dart';
import '../../design/motion.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';

/// Interest-based discovery. Suggestions come only from interests people
/// chose and mutual connections, and every suggestion says why it is shown.
class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({super.key});

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  String? _interest;
  String _query = '';
  Timer? _debounce;
  ({List<Person> people, List<Circle> circles})? _results;
  bool _searching = false;
  Key _key = UniqueKey();
  final Map<String, String> _relationships = {};

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _onQuery(String v) {
    _debounce?.cancel();
    setState(() => _query = v.trim());
    if (_query.length < 2) {
      setState(() => _results = null);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      setState(() => _searching = true);
      try {
        final r = await AppScope.read(context).repo.search(_query);
        if (mounted && v.trim() == _query) setState(() => _results = r);
      } catch (e) {
        if (mounted) showToast(context, describeError(e));
      } finally {
        if (mounted) setState(() => _searching = false);
      }
    });
  }

  Future<void> _connect(Person person) async {
    HapticFeedback.selectionClick();
    try {
      final status = await AppScope.read(context).repo.connect(person.account.id);
      if (mounted) setState(() => _relationships[person.account.id] = status);
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    }
  }

  Future<void> _shareInvite() async {
    try {
      final inv = await AppScope.read(context).repo.invite();
      await Clipboard.setData(ClipboardData(text: 'Find me on EPISTO: ${inv.url} (Episto ID ${inv.epistoId})'));
      if (mounted) showToast(context, 'Invitation link copied — it contains only your username and Episto ID');
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final state = AppScope.of(context);
    final repo = state.repo;
    final myInterests = state.me?.interests ?? const <String>[];
    return Scaffold(
      backgroundColor: const Color(0x00000000),
      body: SafeArea(
        bottom: false,
        child: EpTabBody(
          child: ListView(
          padding: const EdgeInsets.only(bottom: 120),
          children: [
            EpLargeTitle(
              'Discover',
              padding: const EdgeInsets.fromLTRB(EpSpace.xl, EpSpace.l, EpSpace.s, EpSpace.s),
              actions: [
                EpIconButton(icon: Icons.person_add_alt_1_rounded, label: 'Connection requests', onPressed: () => context.push('/requests')),
                EpIconButton(icon: Icons.share_rounded, label: 'Copy my invitation link', onPressed: _shareInvite),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: EpSpace.l, vertical: EpSpace.s),
              child: TextField(
                onChanged: _onQuery,
                autocorrect: false,
                decoration: InputDecoration(
                  hintText: 'Search @username or Episto ID',
                  prefixIcon: Icon(Icons.search_rounded, color: p.secondary),
                  suffixIcon: _searching ? const Padding(padding: EdgeInsets.all(14), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))) : null,
                ),
              ),
            ),
            if (_results != null) ..._buildResults(context, _results!) else ...[
              SizedBox(
                height: 50,
                child: EdgeFade(
                  child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: EpSpace.l, vertical: 8),
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: EpSpace.s),
                      child: EpChip(label: 'For you', selected: _interest == null, onTap: () => setState(() {
                        _interest = null;
                        _key = UniqueKey();
                      })),
                    ),
                    for (final i in myInterests)
                      Padding(
                        padding: const EdgeInsets.only(right: EpSpace.s),
                        child: EpChip(label: i, selected: _interest == i, onTap: () => setState(() {
                          _interest = i;
                          _key = UniqueKey();
                        })),
                      ),
                  ],
                  ),
                ),
              ),
              if (myInterests.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(EpSpace.l),
                  child: EpNotice(
                    icon: Icons.local_offer_outlined,
                    text: 'Add interests to your profile to get suggestions. Tap to choose.',
                    onTap: () => context.push('/edit-profile'),
                  ),
                ),
              EpSectionHeader(_interest == null ? 'People who share your interests' : 'People into $_interest'),
              AsyncView<List<Person>>(
                key: ValueKey('people-$_key'),
                load: () => repo.suggestions(interest: _interest),
                builder: (context, people, reload) => people.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(horizontal: EpSpace.xl, vertical: EpSpace.s),
                        child: Text('No suggestions yet. As more people join with your interests, they will appear here.', style: EpType.callout.copyWith(color: p.secondary)),
                      )
                    : Column(children: [
                        for (final person in people)
                          _PersonCard(
                            person: person,
                            relationship: _relationships[person.account.id] ?? person.relationship,
                            onConnect: () => _connect(person),
                            onDismiss: () async {
                              await repo.dismiss(person.account.id);
                              await reload();
                            },
                          ),
                      ]),
              ),
              const EpSectionHeader('Circles for you'),
              AsyncView<List<Circle>>(
                key: ValueKey('circles-$_key'),
                load: () => repo.suggestedCircles(interest: _interest),
                builder: (context, circles, reload) => circles.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(horizontal: EpSpace.xl, vertical: EpSpace.s),
                        child: Text('No public Circles match yet — you could start one.', style: EpType.callout.copyWith(color: p.secondary)),
                      )
                    : Column(children: [for (final c in circles) _CircleTile(circle: c)]),
              ),
            ],
          ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildResults(BuildContext context, ({List<Person> people, List<Circle> circles}) r) {
    final p = EpPalette.of(context);
    if (r.people.isEmpty && r.circles.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.all(EpSpace.xxl),
          child: Text('No one found for “$_query”.', textAlign: TextAlign.center, style: EpType.callout.copyWith(color: p.secondary)),
        ),
      ];
    }
    return [
      if (r.people.isNotEmpty) const EpSectionHeader('People'),
      for (final person in r.people)
        _PersonCard(person: person, relationship: _relationships[person.account.id] ?? person.relationship, onConnect: () => _connect(person)),
      if (r.circles.isNotEmpty) const EpSectionHeader('Circles'),
      for (final c in r.circles) _CircleTile(circle: c),
    ];
  }
}

class _PersonCard extends StatelessWidget {
  const _PersonCard({required this.person, required this.relationship, required this.onConnect, this.onDismiss});
  final Person person;
  final String relationship;
  final VoidCallback onConnect;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final a = person.account;
    final (label, enabled) = switch (relationship) {
      'connected' => ('Connected', false),
      'request_sent' => ('Requested', false),
      'request_received' => ('Accept', true),
      'self' => ('You', false),
      _ => ('Connect', true),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: EpSpace.l, vertical: 5),
      child: Material(
        color: p.surface,
        borderRadius: BorderRadius.circular(EpRadius.large - 4),
        child: InkWell(
          borderRadius: BorderRadius.circular(EpRadius.large - 4),
          onTap: () => context.push('/person/${a.id}'),
          child: Padding(
            padding: const EdgeInsets.all(EpSpace.m),
            child: Row(
              children: [
                EpAvatar(id: a.id, name: a.displayName, size: 46),
                const SizedBox(width: EpSpace.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(a.displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: EpType.name.copyWith(color: p.ink)),
                      Text('@${a.username}', style: EpType.footnote.copyWith(color: p.secondary)),
                      if (person.reasons.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(person.reasons.join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis, style: EpType.footnote.copyWith(color: p.tertiary)),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: EpSpace.s),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      height: 36,
                      child: FilledButton(
                        onPressed: enabled ? onConnect : null,
                        style: FilledButton.styleFrom(minimumSize: const Size(88, 36), padding: const EdgeInsets.symmetric(horizontal: 14), textStyle: EpType.footnote.copyWith(fontWeight: FontWeight.w600)),
                        child: Text(label),
                      ),
                    ),
                    if (onDismiss != null && enabled)
                      TextButton(
                        onPressed: onDismiss,
                        style: TextButton.styleFrom(foregroundColor: p.secondary, minimumSize: const Size(48, 32), padding: EdgeInsets.zero),
                        child: Text('Hide', style: EpType.caption.copyWith(color: p.secondary)),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CircleTile extends StatelessWidget {
  const _CircleTile({required this.circle});
  final Circle circle;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return ListTile(
      leading: Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(color: p.ink, borderRadius: BorderRadius.circular(EpRadius.medium)),
        alignment: Alignment.center,
        child: Text(circle.name.isEmpty ? '?' : circle.name.characters.first.toUpperCase(), style: EpType.headline.copyWith(color: p.ground)),
      ),
      title: Text(circle.name, style: EpType.name.copyWith(color: p.ink)),
      subtitle: Text(
        [
          '${circle.memberCount} members',
          ...circle.reasons,
        ].join(' · '),
        style: EpType.footnote.copyWith(color: p.secondary),
      ),
      trailing: Icon(Icons.chevron_right_rounded, color: p.secondary),
      onTap: () => context.push('/circle/${circle.id}'),
    );
  }
}
