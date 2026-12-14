import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../../design/async_view.dart';
import '../../design/motion.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'story_style.dart';

/// Full-screen Story viewer: tap right/left to move, hold to pause, swipe
/// sideways for the next or previous person, pull down to close (the Story
/// follows the finger, shrinking over the screen it came from). Viewing,
/// reactions, poll votes and replies go to the server.
class StoryViewerScreen extends StatefulWidget {
  const StoryViewerScreen({super.key, required this.groups, required this.startIndex});
  final List<StoryGroup>? groups;
  final int startIndex;

  @override
  State<StoryViewerScreen> createState() => _StoryViewerScreenState();
}

class _StoryViewerScreenState extends State<StoryViewerScreen> with TickerProviderStateMixin {
  late final AnimationController _progress = AnimationController(vsync: this, duration: EpMotion.storySegment)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) _next();
    });

  /// How far the Story is pulled down.
  late final AnimationController _pull = AnimationController.unbounded(vsync: this);

  /// How far it is pushed sideways (towards the next or previous person).
  late final AnimationController _side = AnimationController.unbounded(vsync: this);
  bool _closing = false;
  List<StoryGroup> _groups = [];
  int _g = 0;
  int _s = 0;
  final Map<String, Story> _updated = {};
  final Set<String> _liked = {};
  final _reply = TextEditingController();
  final _replyFocus = FocusNode();
  bool _loading = true;

  Repository get _repo => AppScope.read(context).repo;

  @override
  void initState() {
    super.initState();
    _replyFocus.addListener(() {
      if (_replyFocus.hasFocus) {
        _progress.stop();
      } else {
        _progress.forward();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _init());
  }

  Future<void> _init() async {
    var groups = widget.groups;
    if (groups == null) {
      try {
        groups = await _repo.storyFeed();
      } catch (_) {
        groups = const [];
      }
    }
    if (!mounted) return;
    setState(() {
      _groups = groups!;
      _g = widget.startIndex.clamp(0, _groups.isEmpty ? 0 : _groups.length - 1).toInt();
      _s = _firstUnseen(_g);
      _loading = false;
    });
    _show();
  }

  int _firstUnseen(int g) {
    if (_groups.isEmpty) return 0;
    final i = _groups[g].stories.indexWhere((s) => !s.viewed);
    return i < 0 ? 0 : i;
  }

  @override
  void dispose() {
    _pull.dispose();
    _side.dispose();
    _progress.dispose();
    _reply.dispose();
    _replyFocus.dispose();
    super.dispose();
  }

  Story get _story {
    final s = _groups[_g].stories[_s];
    return _updated[s.id] ?? s;
  }

  void _show() {
    if (_groups.isEmpty) return;
    final s = _story;
    if (!_groups[_g].isMe) _repo.markStoryViewed(s.id).catchError((_) {});
    _progress
      ..reset()
      ..forward();
  }

  void _next() {
    if (_groups.isEmpty) return;
    if (_s + 1 < _groups[_g].stories.length) {
      setState(() => _s++);
    } else if (_g + 1 < _groups.length) {
      setState(() {
        _g++;
        _s = _firstUnseen(_g);
      });
    } else {
      _close();
      return;
    }
    _show();
  }

  void _prev() {
    if (_s > 0) {
      setState(() => _s--);
    } else if (_g > 0) {
      setState(() {
        _g--;
        _s = 0;
      });
    }
    _show();
  }

  void _close() {
    if (mounted && context.canPop()) context.pop();
  }

  Future<void> _vote(int option) async {
    final s = _story;
    try {
      final updated = await _repo.votePoll(s.id, option);
      if (updated != null && mounted) setState(() => _updated[s.id] = updated);
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    }
  }

  Future<void> _like() async {
    final s = _story;
    HapticFeedback.lightImpact();
    setState(() => _liked.add(s.id));
    try {
      await _repo.reactStory(s.id, '♥');
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    }
  }

  Future<void> _sendReply() async {
    final text = _reply.text.trim();
    if (text.isEmpty) return;
    final s = _story;
    _replyFocus.unfocus();
    try {
      final convId = await _repo.storyReply(s.id);
      await _repo.send(convId, MessageBody(kind: 'text', text: text, storyId: s.id, replyPreview: 'Story: ${s.text ?? s.caption ?? 'photo'}'), newClientMsgId());
      _reply.clear();
      if (mounted) showToast(context, 'Reply sent privately');
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    }
  }

  Future<void> _viewers() async {
    _progress.stop();
    final s = _story;
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SizedBox(
        height: 420,
        child: AsyncView<List<StoryViewer>>(
          load: () => _repo.storyViewers(s.id),
          builder: (context, viewers, reload) {
            final p = EpPalette.of(context);
            if (viewers.isEmpty) return const EpEmpty(icon: Icons.visibility_outlined, title: 'No views yet');
            return ListView(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(EpSpace.xl, 0, EpSpace.xl, EpSpace.s),
                child: Text('${viewers.length} ${viewers.length == 1 ? 'view' : 'views'}', style: EpType.headline.copyWith(color: p.ink)),
              ),
              for (final v in viewers)
                ListTile(
                  leading: EpAvatar(id: v.account.id, name: v.account.displayName, size: EpSize.avatarM),
                  title: Text(v.account.displayName),
                  subtitle: Text(shortTime(v.viewedAt), style: EpType.footnote.copyWith(color: p.secondary)),
                  trailing: v.reaction == null ? null : Icon(Icons.favorite_rounded, color: p.ink, size: 18),
                ),
            ]);
          },
        ),
      ),
    );
    if (mounted) _progress.forward();
  }

  Future<void> _delete() async {
    final s = _story;
    try {
      await _repo.deleteStory(s.id);
      if (mounted) _close();
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    }
  }

  void _pause() => _progress.stop();

  void _resume() {
    if (!_closing && !_replyFocus.hasFocus && mounted) _progress.forward();
  }

  void _pullUpdate(DragUpdateDetails d) {
    if (_closing) return;
    _pause();
    _pull.value = math.max(0, _pull.value + (d.primaryDelta ?? 0));
  }

  void _pullEnd(DragEndDetails d) {
    if (_closing) return;
    final v = d.velocity.pixelsPerSecond.dy / 1000;
    if ((_pull.value > 110 || v > 0.45) && !(v < -0.2)) {
      _closing = true;
      // It keeps going down while the screen underneath comes back.
      final h = MediaQuery.sizeOf(context).height;
      _pull.animateTo(_pull.value + h * 0.25, duration: const Duration(milliseconds: 260), curve: const Cubic(0.4, 0, 1, 1));
      _close();
    } else {
      _pull.animateTo(0, duration: const Duration(milliseconds: 400), curve: EpCurves.spring).whenCompleteOrCancel(_resume);
    }
  }

  void _sideUpdate(DragUpdateDetails d) {
    if (_closing) return;
    _pause();
    _side.value += d.primaryDelta ?? 0;
  }

  void _sideEnd(DragEndDetails d) {
    if (_closing) return;
    final v = d.velocity.pixelsPerSecond.dx / 1000;
    final x = _side.value;
    final w = MediaQuery.sizeOf(context).width;
    final go = (x.abs() > 70 || v.abs() > 0.4) && (v == 0 ? x : v).sign == x.sign && x != 0;
    if (go && x < 0 && _g + 1 < _groups.length) {
      _toGroup(_g + 1, from: w * 0.35);
    } else if (go && x > 0 && _g > 0) {
      _toGroup(_g - 1, from: -w * 0.35);
    } else if (go && x < 0) {
      // Past the last person: done.
      _closing = true;
      _close();
    } else {
      _side.animateTo(0, duration: const Duration(milliseconds: 400), curve: EpCurves.spring).whenCompleteOrCancel(_resume);
    }
  }

  /// The next (or previous) person's Stories slide in from that side.
  void _toGroup(int g, {required double from}) {
    setState(() {
      _g = g;
      _s = _firstUnseen(g);
    });
    _side.value = from;
    _side.animateTo(0, duration: const Duration(milliseconds: 340), curve: EpCurves.ease);
    _show();
  }

  @override
  Widget build(BuildContext context) {
    const white = Color(0xFFFFFFFF);
    if (_loading) return const Scaffold(backgroundColor: Color(0xFF000000), body: EpLoading());
    if (_groups.isEmpty) {
      return Scaffold(
        backgroundColor: const Color(0xFF000000),
        appBar: AppBar(backgroundColor: const Color(0xFF000000)),
        body: const EpEmpty(icon: Icons.data_usage_rounded, title: 'No Stories right now'),
      );
    }
    final group = _groups[_g];
    final s = _story;
    final mine = group.isMe;
    final width = MediaQuery.sizeOf(context).width;

    final story = Scaffold(
      backgroundColor: const Color(0xFF000000),
      resizeToAvoidBottomInset: true,
      body: GestureDetector(
        onLongPressStart: (_) => _pause(),
        onLongPressEnd: (_) => _resume(),
        onVerticalDragStart: (_) => _pause(),
        onVerticalDragUpdate: _pullUpdate,
        onVerticalDragEnd: _pullEnd,
        onVerticalDragCancel: () => _pullEnd(DragEndDetails()),
        onHorizontalDragStart: (_) => _pause(),
        onHorizontalDragUpdate: _sideUpdate,
        onHorizontalDragEnd: _sideEnd,
        onHorizontalDragCancel: () => _sideEnd(DragEndDetails()),
        onTapUp: (d) {
          if (d.globalPosition.dx < width * 0.33) {
            _prev();
          } else {
            _next();
          }
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            _StoryContent(story: s, repo: _repo),
            if (s.poll != null)
              Center(
                child: _PollCard(poll: s.poll!, onVote: _vote),
              ),
            // Top: progress, owner, close.
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xB3000000), Color(0x00000000)]),
                ),
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(EpSpace.m, EpSpace.s, EpSpace.xs, EpSpace.xxl),
                    child: Column(
                      children: [
                        Row(children: [
                          for (var i = 0; i < group.stories.length; i++)
                            Expanded(
                              child: Container(
                                height: 3,
                                margin: const EdgeInsets.symmetric(horizontal: 2),
                                decoration: BoxDecoration(color: white.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(2)),
                                child: i < _s
                                    ? Container(color: white)
                                    : i == _s
                                        ? AnimatedBuilder(
                                            animation: _progress,
                                            builder: (context, _) => FractionallySizedBox(
                                              alignment: Alignment.centerLeft,
                                              widthFactor: _progress.value,
                                              child: Container(decoration: BoxDecoration(color: white, borderRadius: BorderRadius.circular(2))),
                                            ),
                                          )
                                        : null,
                              ),
                            ),
                        ]),
                        const SizedBox(height: EpSpace.m),
                        Row(children: [
                          EpAvatar(id: group.owner.id, name: group.owner.displayName, size: 36),
                          const SizedBox(width: EpSpace.s + 2),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${mine ? 'Your Story' : group.owner.displayName}  ·  ${shortTime(s.createdAt)}',
                                  style: EpType.subhead.copyWith(color: white, fontWeight: FontWeight.w600),
                                ),
                                if (s.audience == 'close_friends')
                                  Text('Close Friends', style: EpType.caption.copyWith(color: white.withValues(alpha: 0.85))),
                              ],
                            ),
                          ),
                          if (mine)
                            IconButton(
                              tooltip: 'Delete Story',
                              onPressed: _delete,
                              icon: const Icon(Icons.delete_outline_rounded, color: white),
                            ),
                          IconButton(tooltip: 'Close', onPressed: _close, icon: const Icon(Icons.close_rounded, color: white)),
                        ]),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // Bottom: reply or viewers, over a dark fade so they read on light Stories.
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Color(0xB3000000), Color(0x00000000)]),
                ),
                child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(EpSpace.m, EpSpace.xxl, EpSpace.m, EpSpace.m),
                  child: mine
                      ? Center(
                          child: TextButton.icon(
                            onPressed: _viewers,
                            style: TextButton.styleFrom(foregroundColor: white),
                            icon: const Icon(Icons.visibility_outlined),
                            label: Text(s.viewCount == null ? 'Viewers' : '${s.viewCount} views'),
                          ),
                        )
                      : Row(children: [
                          Expanded(
                            child: LayoutBuilder(builder: (context, box) => TextField(
                              controller: _reply,
                              focusNode: _replyFocus,
                              enabled: s.allowReplies,
                              onSubmitted: (_) => _sendReply(),
                              textInputAction: TextInputAction.send,
                              style: EpType.body.copyWith(color: white),
                              decoration: InputDecoration(
                                hintText: s.allowReplies ? replyHint(context, group.owner.displayName, box.maxWidth - 36) : 'Replies are off',
                                hintStyle: EpType.body.copyWith(color: white.withValues(alpha: 0.7)),
                                filled: true,
                                fillColor: const Color(0x55000000),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide(color: white.withValues(alpha: 0.6))),
                                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: const BorderSide(color: white)),
                                disabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide(color: white.withValues(alpha: 0.3))),
                              ),
                            )),
                          ),
                          IconButton(
                            tooltip: 'React with a heart',
                            onPressed: _like,
                            icon: Icon(
                              _liked.contains(s.id) || s.myReaction != null ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                              color: white,
                              size: 28,
                            ),
                          ),
                          IconButton(tooltip: 'Send reply', onPressed: _sendReply, icon: const Icon(Icons.send_rounded, color: white)),
                        ]),
                ),
              ),
              ),
            ),
          ],
        ),
      ),
    );
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnimatedBuilder(
      animation: Listenable.merge([_pull, _side]),
      builder: (context, child) {
        final size = MediaQuery.sizeOf(context);
        final y = math.max(0.0, _pull.value);
        final x = _side.value;
        final scale = 1.0 - math.min(0.22, y / size.height * 0.45);
        final radius = math.min(32.0, y / 5);
        // Pulled down, the screen it came from shows behind it, dimmed less
        // the further it goes.
        final behind = y > 0 ? (dark ? 0.59 : 0.22) * (1.0 - math.min(1.0, y / (size.height * 0.55))) : 1.0;
        return ColoredBox(
          color: Color.fromRGBO(0, 0, 0, behind),
          child: Opacity(
            opacity: (1.0 - math.min(0.6, x.abs() / (size.width * 1.6))).clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(x * 0.6, y * 0.85),
              child: Transform.scale(
                scale: scale,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(radius),
                  clipBehavior: radius > 0.5 ? Clip.antiAlias : Clip.none,
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
      child: story,
    );
  }
}

/// "Reply privately to Anaya" where it fits, "Reply to Anaya" where it would be
/// cut short (a narrow phone, or large text).
String replyHint(BuildContext context, String displayName, double room) {
  final first = displayName.split(' ').first;
  final long = 'Reply privately to $first';
  final painter = TextPainter(
    text: TextSpan(text: long, style: EpType.body),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final fits = painter.width <= room;
  painter.dispose();
  return fits ? long : 'Reply to $first';
}

class _StoryContent extends StatelessWidget {
  const _StoryContent({required this.story, required this.repo});
  final Story story;
  final Repository repo;

  @override
  Widget build(BuildContext context) {
    final image = story.kind != 'text' && story.mediaId != null ? repo.mediaImage(story.mediaId!) : null;
    if (image != null) {
      return Stack(fit: StackFit.expand, children: [
        Image(
          image: image,
          fit: BoxFit.cover,
          loadingBuilder: (context, child, progress) => progress == null ? child : const EpLoading(),
          errorBuilder: (context, error, stack) => const Center(
            child: Text('This photo could not be loaded', style: TextStyle(color: Color(0xFFFFFFFF))),
          ),
        ),
        if (story.caption != null)
          Positioned(
            left: EpSpace.xxl,
            right: EpSpace.xxl,
            bottom: 140,
            child: Text(
              story.caption!,
              textAlign: TextAlign.center,
              style: EpType.title.copyWith(color: const Color(0xFFFFFFFF), shadows: const [Shadow(color: Color(0x99000000), blurRadius: 12)]),
            ),
          ),
      ]);
    }
    final bg = StoryStyle.background(story.background);
    return Container(
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: EpSpace.huge, vertical: 140),
      alignment: Alignment.center,
      child: Text(
        story.poll != null ? '' : (story.text ?? ''),
        textAlign: TextAlign.center,
        style: StoryStyle.font(story.font, 30, StoryStyle.text(story.background)),
      ),
    );
  }
}

class _PollCard extends StatelessWidget {
  const _PollCard({required this.poll, required this.onVote});
  final StoryPoll poll;
  final ValueChanged<int> onVote;

  @override
  Widget build(BuildContext context) {
    final voted = poll.myVote != null;
    final total = (poll.counts ?? const <int>[]).fold<int>(0, (a, b) => a + b);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: EpSpace.huge),
      padding: const EdgeInsets.all(EpSpace.xl),
      decoration: BoxDecoration(color: const Color(0xFFFFFFFF), borderRadius: BorderRadius.circular(EpRadius.large + 2)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(poll.question, textAlign: TextAlign.center, style: EpType.headline.copyWith(color: const Color(0xFF000000))),
          const SizedBox(height: EpSpace.m),
          for (var i = 0; i < poll.options.length; i++)
            Padding(
              padding: const EdgeInsets.only(top: EpSpace.s),
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: TextButton(
                  onPressed: voted ? null : () => onVote(i),
                  style: TextButton.styleFrom(
                    backgroundColor: poll.myVote == i ? const Color(0xFF000000) : const Color(0xFFF2F2F4),
                    foregroundColor: poll.myVote == i ? const Color(0xFFFFFFFF) : const Color(0xFF000000),
                    disabledForegroundColor: poll.myVote == i ? const Color(0xFFFFFFFF) : const Color(0xFF000000),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(EpRadius.medium)),
                  ),
                  child: Text(
                    voted && total > 0 ? '${poll.options[i]} · ${((poll.counts![i] / total) * 100).round()}%' : poll.options[i],
                    style: EpType.name,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
