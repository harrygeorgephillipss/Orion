import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../../design/async_view.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';

/// One Circle: channel tabs, posts, a composer and hearts. Permissions (who
/// may post announcements, who may moderate) are enforced by the server.
class CircleScreen extends StatefulWidget {
  const CircleScreen({super.key, required this.circleId});
  final String circleId;

  @override
  State<CircleScreen> createState() => _CircleScreenState();
}

class _CircleScreenState extends State<CircleScreen> {
  late Repository _repo;
  Circle? _circle;
  String? _channelId;
  List<CirclePost> _posts = [];
  final Set<String> _hearted = {};
  bool _loading = true;
  bool _loadingPosts = false;
  String? _error;
  final _composer = TextEditingController();

  @override
  void initState() {
    super.initState();
    _repo = AppScope.read(context).repo;
    _load();
  }

  @override
  void dispose() {
    _composer.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final c = await _repo.circle(widget.circleId);
      if (!mounted) return;
      setState(() {
        _circle = c;
        _loading = false;
        _error = null;
        _channelId ??= c.channels.isEmpty ? null : c.channels.firstWhere((ch) => ch.kind == 'discussion', orElse: () => c.channels.first).id;
      });
      await _loadPosts();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = describeError(e);
        });
      }
    }
  }

  Future<void> _loadPosts() async {
    final c = _circle;
    final ch = _channelId;
    if (c == null || ch == null || (!c.isMember && c.visibility == 'private')) return;
    setState(() => _loadingPosts = true);
    try {
      final posts = await _repo.posts(c.id, ch);
      if (!mounted) return;
      setState(() {
        _posts = posts;
        _hearted
          ..clear()
          ..addAll(posts.where((x) => x.reactions.any((r) => r.emoji == '♥' && r.mine)).map((x) => x.id));
      });
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    } finally {
      if (mounted) setState(() => _loadingPosts = false);
    }
  }

  Future<void> _join() async {
    try {
      final state = await _repo.joinCircle(widget.circleId);
      if (!mounted) return;
      showToast(context, state == 'pending' ? 'Request sent — a moderator will review it' : 'Welcome to ${_circle?.name ?? 'the Circle'}');
      await _load();
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    }
  }

  Future<void> _leave() async {
    try {
      await _repo.leaveCircle(widget.circleId);
      if (mounted) context.pop();
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    }
  }

  Future<void> _post() async {
    final text = _composer.text.trim();
    final c = _circle;
    final ch = _channelId;
    if (text.isEmpty || c == null || ch == null) return;
    try {
      final post = await _repo.createPost(c.id, ch, text);
      if (!mounted) return;
      _composer.clear();
      FocusScope.of(context).unfocus();
      setState(() => _posts.insert(0, post));
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    }
  }

  Future<void> _toggleHeart(CirclePost post) async {
    final on = !_hearted.contains(post.id);
    setState(() => on ? _hearted.add(post.id) : _hearted.remove(post.id));
    try {
      await _repo.setHeart(post.id, on);
    } catch (e) {
      if (!mounted) return;
      setState(() => on ? _hearted.remove(post.id) : _hearted.add(post.id));
      showToast(context, describeError(e));
    }
  }

  int _heartCount(CirclePost post) {
    final base = post.reactions.where((r) => r.emoji == '♥').fold<int>(0, (a, r) => a + r.count);
    final wasMine = post.reactions.any((r) => r.emoji == '♥' && r.mine);
    final isMine = _hearted.contains(post.id);
    return base + (isMine && !wasMine ? 1 : 0) - (!isMine && wasMine ? 1 : 0);
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final c = _circle;
    if (c == null) {
      return Scaffold(appBar: AppBar(), body: _loading ? const EpLoading() : EpError(message: _error ?? 'Circle not found', onRetry: _load));
    }
    final channel = c.channels.where((ch) => ch.id == _channelId).firstOrNull;
    final announcements = channel?.kind == 'announcements';
    final canPost = c.isMember && (!announcements || c.canModerate);
    return Scaffold(
      appBar: AppBar(
        title: Text(c.name),
        actions: [
          if (c.isMember && c.myRole != 'owner')
            PopupMenuButton<String>(
              tooltip: 'More',
              onSelected: (v) {
                if (v == 'leave') _leave();
              },
              itemBuilder: (context) => const [PopupMenuItem(value: 'leave', child: Text('Leave Circle'))],
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: RefreshIndicator(
              onRefresh: _loadPosts,
              child: ListView(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(EpSpace.xl, EpSpace.s, EpSpace.xl, EpSpace.m),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${c.visibility == 'private' ? 'Private' : 'Public'} · ${c.memberCount} members${c.myRole == null || c.myRole == 'member' ? '' : ' · You are ${c.myRole}'}',
                          style: EpType.footnote.copyWith(color: p.secondary),
                        ),
                        if (c.description.isNotEmpty) ...[
                          const SizedBox(height: EpSpace.s),
                          Text(c.description, style: EpType.callout.copyWith(color: p.ink)),
                        ],
                        if (!c.isMember) ...[
                          const SizedBox(height: EpSpace.l),
                          FilledButton(
                            onPressed: c.myState == 'pending' ? null : _join,
                            child: Text(c.myState == 'pending' ? 'Request sent' : (c.visibility == 'private' ? 'Ask to join' : 'Join Circle')),
                          ),
                        ],
                      ],
                    ),
                  ),
                  SizedBox(
                    height: 48,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: EpSpace.l, vertical: 7),
                      children: [
                        for (final ch in c.channels)
                          Padding(
                            padding: const EdgeInsets.only(right: EpSpace.s),
                            child: EpChip(
                              label: '# ${ch.name}',
                              selected: ch.id == _channelId,
                              onTap: () {
                                setState(() => _channelId = ch.id);
                                _loadPosts();
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (_loadingPosts && _posts.isEmpty) const Padding(padding: EdgeInsets.all(EpSpace.xxl), child: EpLoading()),
                  if (!_loadingPosts && _posts.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(EpSpace.xxl),
                      child: Text(
                        announcements ? 'No announcements yet.' : 'No posts yet. Start the conversation.',
                        textAlign: TextAlign.center,
                        style: EpType.callout.copyWith(color: p.secondary),
                      ),
                    ),
                  for (final post in _posts) _PostCard(post: post, hearted: _hearted.contains(post.id), hearts: _heartCount(post), onHeart: c.isMember ? () => _toggleHeart(post) : null),
                  const SizedBox(height: EpSpace.xl),
                ],
              ),
            ),
          ),
          if (canPost)
            Container(
              decoration: BoxDecoration(color: p.bar, border: Border(top: BorderSide(color: p.hairline))),
              padding: EdgeInsets.fromLTRB(EpSpace.m, EpSpace.s, EpSpace.s, EpSpace.s + MediaQuery.paddingOf(context).bottom),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _composer,
                    minLines: 1,
                    maxLines: 4,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(hintText: 'Post in #${channel?.name ?? ''}', isDense: true),
                  ),
                ),
                IconButton(tooltip: 'Post', onPressed: _post, icon: const Icon(Icons.send_rounded)),
              ]),
            )
          else if (c.isMember && announcements)
            Padding(
              padding: EdgeInsets.fromLTRB(EpSpace.l, EpSpace.m, EpSpace.l, EpSpace.m + MediaQuery.paddingOf(context).bottom),
              child: Text('Only moderators post announcements.', style: EpType.footnote.copyWith(color: p.secondary)),
            ),
        ],
      ),
    );
  }
}

class _PostCard extends StatelessWidget {
  const _PostCard({required this.post, required this.hearted, required this.hearts, required this.onHeart});
  final CirclePost post;
  final bool hearted;
  final int hearts;
  final VoidCallback? onHeart;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final author = post.author;
    return Container(
      margin: const EdgeInsets.fromLTRB(EpSpace.l, 0, EpSpace.l, EpSpace.m),
      padding: const EdgeInsets.all(EpSpace.m + 2),
      decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(EpRadius.large - 4)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            EpAvatar(id: author?.id ?? post.id, name: author?.displayName ?? 'Former member', size: EpSize.avatarS),
            const SizedBox(width: EpSpace.s + 2),
            Expanded(child: Text(author?.displayName ?? 'Former member', style: EpType.subhead.copyWith(color: p.ink, fontWeight: FontWeight.w600))),
            if (post.pinned) Padding(padding: const EdgeInsets.only(right: 6), child: Icon(Icons.push_pin_outlined, size: 15, color: p.secondary)),
            Text(shortTime(post.createdAt), style: EpType.caption.copyWith(color: p.secondary, fontWeight: FontWeight.w400)),
          ]),
          const SizedBox(height: EpSpace.s),
          Text(post.deleted ? 'Removed' : (post.body ?? ''), style: EpType.callout.copyWith(color: post.deleted ? p.secondary : p.ink)),
          const SizedBox(height: EpSpace.s),
          Row(children: [
            InkWell(
              onTap: onHeart,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(color: p.raised, borderRadius: BorderRadius.circular(14)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(hearted ? Icons.favorite_rounded : Icons.favorite_border_rounded, size: 15, color: p.ink),
                  if (hearts > 0) ...[const SizedBox(width: 5), Text('$hearts', style: EpType.caption.copyWith(color: p.ink))],
                ]),
              ),
            ),
            const SizedBox(width: EpSpace.m),
            if (post.replyCount > 0) Text('${post.replyCount} ${post.replyCount == 1 ? 'reply' : 'replies'}', style: EpType.footnote.copyWith(color: p.secondary)),
          ]),
        ],
      ),
    );
  }
}
