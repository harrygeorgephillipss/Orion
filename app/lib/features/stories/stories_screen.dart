import 'package:go_router/go_router.dart';
import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../design/async_view.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'story_style.dart';

class StoriesScreen extends StatefulWidget {
  const StoriesScreen({super.key});

  @override
  State<StoriesScreen> createState() => _StoriesScreenState();
}

class _StoriesScreenState extends State<StoriesScreen> {
  Key _reloadKey = UniqueKey();

  void _refresh() => setState(() => _reloadKey = UniqueKey());

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final repo = AppScope.of(context).repo;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: AsyncView<List<StoryGroup>>(
          key: _reloadKey,
          load: repo.storyFeed,
          builder: (context, groups, reload) {
            final hasMine = groups.any((g) => g.isMe);
            return RefreshIndicator(
              onRefresh: reload,
              child: CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(EpSpace.xl, EpSpace.l, EpSpace.s, EpSpace.m),
                      child: Row(children: [
                        Expanded(child: Text('Stories', style: EpType.largeTitle.copyWith(color: p.ink))),
                        EpIconButton(
                          icon: Icons.add_circle_outline_rounded,
                          label: 'New Story',
                          onPressed: () async {
                            await context.push('/story-new');
                            _refresh();
                          },
                        ),
                      ]),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: EpSpace.l),
                    sliver: SliverGrid.count(
                      crossAxisCount: 2,
                      mainAxisSpacing: EpSpace.m,
                      crossAxisSpacing: EpSpace.m,
                      childAspectRatio: 0.62,
                      children: [
                        if (!hasMine)
                          _AddCard(onTap: () async {
                            await context.push('/story-new');
                            _refresh();
                          }),
                        for (var i = 0; i < groups.length; i++)
                          _StoryCard(
                            group: groups[i],
                            onTap: () async {
                              await context.push('/story-view/$i', extra: groups);
                              _refresh();
                            },
                          ),
                      ],
                    ),
                  ),
                  if (groups.isEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(EpSpace.xxl),
                        child: Text(
                          'Stories from your connections and people you follow appear here for 24 hours (or the time they choose).',
                          textAlign: TextAlign.center,
                          style: EpType.callout.copyWith(color: p.secondary),
                        ),
                      ),
                    ),
                  const SliverToBoxAdapter(child: SizedBox(height: 120)),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _AddCard extends StatelessWidget {
  const _AddCard({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return Material(
      color: p.surface,
      borderRadius: BorderRadius.circular(EpRadius.large),
      child: InkWell(
        borderRadius: BorderRadius.circular(EpRadius.large),
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(color: p.ink, shape: BoxShape.circle),
              child: Icon(Icons.add_rounded, color: p.ground, size: 28),
            ),
            const SizedBox(height: EpSpace.m),
            Text('Add to your Story', style: EpType.name.copyWith(color: p.ink)),
          ],
        ),
      ),
    );
  }
}

class _StoryCard extends StatelessWidget {
  const _StoryCard({required this.group, required this.onTap});
  final StoryGroup group;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final repo = AppScope.of(context).repo;
    final s = group.stories.last;
    final name = group.isMe ? 'Your Story' : group.owner.displayName;
    Widget preview;
    final image = s.kind == 'photo' && s.mediaId != null ? repo.mediaImage(s.mediaId!) : null;
    if (image != null) {
      preview = Image(
        image: ResizeImage(image, width: 360, policy: ResizeImagePolicy.fit),
        fit: BoxFit.cover,
        errorBuilder: (context, error, stack) => Container(color: p.raised),
      );
    } else {
      final bg = StoryStyle.background(s.background);
      preview = Container(
        color: bg,
        padding: const EdgeInsets.all(EpSpace.m),
        alignment: Alignment.center,
        child: Text(
          s.text ?? '',
          maxLines: 6,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: StoryStyle.font(s.font, 17, StoryStyle.text(s.background)),
        ),
      );
    }
    return Semantics(
      button: true,
      label: '$name, ${group.stories.length} ${group.stories.length == 1 ? 'story' : 'stories'}${group.hasUnseen ? ', new' : ''}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(EpRadius.large),
        child: ExcludeSemantics(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(EpRadius.large),
            child: Stack(
              fit: StackFit.expand,
              children: [
                preview,
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [const Color(0x00000000), const Color(0x00000000), const Color(0xCC000000)],
                    ),
                  ),
                ),
                Positioned(
                  left: EpSpace.m,
                  top: EpSpace.m,
                  child: EpAvatar(id: group.owner.id, name: group.owner.displayName, size: 38, ring: true, ringSeen: !group.hasUnseen),
                ),
                if (group.closeFriends)
                  Positioned(
                    right: EpSpace.m,
                    top: EpSpace.m,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(color: const Color(0xCC000000), borderRadius: BorderRadius.circular(10)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.star_rounded, size: 12, color: Color(0xFFFFFFFF)),
                        const SizedBox(width: 3),
                        Text('Close Friends', style: EpType.meta.copyWith(color: const Color(0xFFFFFFFF))),
                      ]),
                    ),
                  ),
                Positioned(
                  left: EpSpace.m,
                  right: EpSpace.m,
                  bottom: EpSpace.m,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: EpType.name.copyWith(color: const Color(0xFFFFFFFF))),
                      Text(shortTime(s.createdAt), style: EpType.caption.copyWith(color: const Color(0xFFC7C7CC), fontWeight: FontWeight.w400)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
