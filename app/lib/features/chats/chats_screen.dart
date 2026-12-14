import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/realtime.dart';
import '../../core/wallpaper.dart';
import '../../design/async_view.dart';
import '../../design/motion.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import '../notes/notes.dart';

class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key});

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  List<Conversation> _all = [];
  List<Conversation> _requests = [];
  List<NoteItem> _notes = [];
  Map<String, bool> _presence = {};
  String _filter = 'all';
  String _query = '';
  bool _loading = true;
  String? _error;
  StreamSubscription<RealtimeEvent>? _sub;
  Timer? _debounce;

  late final WallpaperSettings _wall = AppScope.read(context).wallpaper;

  void _wallChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _wall.addListener(_wallChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final repo = AppScope.read(context).repo;
      _sub = repo.events.listen((e) {
        const refreshOn = {'message.new', 'message.deleted', 'conversation.new', 'conversation.updated', 'conversation.request_accepted', 'conversation.members_added', 'conversation.member_removed', 'link.ready'};
        if (refreshOn.contains(e.event)) _scheduleRefresh();
        if (e.event == 'message.new') _ackDelivered(e.data);
      });
      _load();
    });
  }

  @override
  void dispose() {
    _wall.removeListener(_wallChanged);
    _sub?.cancel();
    _debounce?.cancel();
    super.dispose();
  }

  void _scheduleRefresh() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _load);
  }

  /// Tell senders their message reached this device.
  void _ackDelivered(Json m) {
    final convId = jStr(m['conversationId']);
    final seq = jInt(m['seq']);
    if (convId.isEmpty || jStr(m['senderId']) == AppScope.read(context).repo.myId) return;
    AppScope.read(context).repo.receipts(convId, delivered: seq).catchError((_) {});
  }

  Future<void> _load() async {
    final repo = AppScope.read(context).repo;
    try {
      final results = await Future.wait([repo.conversations('inbox'), repo.conversations('requests'), repo.noteTray()]);
      final all = results[0] as List<Conversation>;
      final reqs = results[1] as List<Conversation>;
      final notes = results[2] as List<NoteItem>;
      final ids = <String>{
        for (final c in all)
          if (!c.isGroup && c.peer(repo.myId) != null) c.peer(repo.myId)!.account.id,
        for (final n in notes)
          if (!n.isMe) n.owner.id,
      };
      Map<String, bool> presence = {};
      try {
        presence = await repo.presence(ids.toList());
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _all = all;
        _requests = reqs;
        _notes = notes;
        _presence = presence;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = describeError(e);
      });
    }
  }

  List<Conversation> get _visible {
    final myId = AppScope.read(context).repo.myId;
    var list = switch (_filter) {
      'unread' => _all.where((c) => c.unread > 0).toList(),
      'groups' => _all.where((c) => c.isGroup).toList(),
      'requests' => _requests,
      _ => _all,
    };
    if (_query.isNotEmpty) {
      final q = _query.toLowerCase();
      list = list.where((c) => c.displayTitle(myId).toLowerCase().contains(q) || (c.preview ?? '').toLowerCase().contains(q)).toList();
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final state = AppScope.of(context);
    final myId = state.repo.myId;
    final visible = _loading ? const <Conversation>[] : _visible;
    // See-through: the sections' background, and the chat wallpaper when
    // there is one, are drawn behind all five.
    return Scaffold(
      backgroundColor: const Color(0x00000000),
      body: SafeArea(
        bottom: false,
        child: EpTabBody(
          child: RefreshIndicator(
          onRefresh: _load,
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: EpLargeTitle('Chats', actions: [
                  _LinkDot(state: state),
                  EpIconButton(icon: Icons.call_outlined, label: 'Calls', onPressed: () => context.push('/calls')),
                  EpIconButton(icon: Icons.edit_outlined, label: 'New message', onPressed: () => context.push('/new-chat')),
                ]),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(EpSpace.l, EpSpace.xs, EpSpace.l, EpSpace.m),
                  child: ListenableBuilder(
                    listenable: state.wallpaper,
                    builder: (context, _) => TextField(
                      onChanged: (v) => setState(() => _query = v.trim()),
                      decoration: InputDecoration(
                        hintText: 'Search',
                        prefixIcon: Icon(Icons.search_rounded, color: p.secondary),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(vertical: 10),
                        // Over a wallpaper, the box lets it show through a little.
                        fillColor: state.wallpaper.on ? p.surface.withValues(alpha: 0.7) : null,
                      ),
                    ),
                  ),
                ),
              ),
              SliverToBoxAdapter(child: NotesTray(notes: _notes, presence: _presence, onChanged: _load)),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 48,
                  child: EdgeFade(
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: EpSpace.l, vertical: 6),
                      children: [
                        for (final (id, label) in [('all', 'All'), ('unread', 'Unread'), ('groups', 'Groups'), ('requests', _requests.isEmpty ? 'Requests' : 'Requests ${_requests.length}')])
                          Padding(
                            padding: const EdgeInsets.only(right: EpSpace.s),
                            child: EpChip(label: label, selected: _filter == id, onTap: () => setState(() => _filter = id)),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_loading) const SliverFillRemaining(hasScrollBody: false, child: EpLoading()),
              if (!_loading && _error != null) SliverFillRemaining(hasScrollBody: false, child: EpError(message: _error!, onRetry: _load)),
              if (!_loading && _error == null && visible.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: EpEmpty(
                    icon: Icons.chat_bubble_outline_rounded,
                    title: _filter == 'requests' ? 'No message requests' : 'No chats yet',
                    message: _filter == 'requests'
                        ? 'Messages from people you are not connected with wait here until you accept.'
                        : 'Connect with people in Discover, then start a conversation.',
                    action: _filter == 'requests' ? null : 'Start a conversation',
                    onAction: () => context.push('/new-chat'),
                  ),
                ),
              if (!_loading && _error == null)
                SliverList.builder(
                  itemCount: visible.length,
                  itemBuilder: (context, i) => _ChatRow(
                    conversation: visible[i],
                    myId: myId,
                    overWallpaper: _wall.on,
                    presence: _presenceFor(visible[i], myId),
                    onTap: () async {
                      await context.push('/chat/${visible[i].id}');
                      _load();
                    },
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 120)),
            ],
          ),
        ),
        ),
      ),
    );
  }

  Presence _presenceFor(Conversation c, String myId) {
    if (c.isGroup) return Presence.hidden;
    final id = c.peer(myId)?.account.id;
    final v = id == null ? null : _presence[id];
    if (v == null) return Presence.hidden;
    return v ? Presence.online : Presence.offline;
  }
}

/// Small indicator that appears only when the live connection is down.
class _LinkDot extends StatelessWidget {
  const _LinkDot({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return ValueListenableBuilder<LinkState>(
      valueListenable: state.repo.linkState,
      builder: (context, link, _) {
        if (link == LinkState.online) return const SizedBox.shrink();
        return Tooltip(
          message: link == LinkState.connecting ? 'Connecting…' : 'Offline — messages will send when you reconnect',
          child: Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Text(link == LinkState.connecting ? 'Connecting…' : 'Offline', style: EpType.caption.copyWith(color: p.secondary)),
          ),
        );
      },
    );
  }
}

class _ChatRow extends StatelessWidget {
  const _ChatRow({required this.conversation, required this.myId, required this.presence, required this.onTap, this.overWallpaper = false});
  final Conversation conversation;
  final String myId;

  /// Over a wallpaper, the quieter text is a little brighter so it reads.
  final bool overWallpaper;
  final Presence presence;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final c = conversation;
    final title = c.displayTitle(myId);
    final unread = c.unread > 0;
    final when = c.lastMessageAt ?? c.createdAt;
    final preview = c.isRequest ? 'Message request — tap to read' : (c.preview ?? (c.lastSeq == 0 ? 'Say hello' : 'New message'));
    final quiet = overWallpaper ? p.tertiary : p.secondary;
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: 74,
        child: Row(
          children: [
            const SizedBox(width: EpSpace.l),
            EpAvatar(id: c.isGroup ? c.id : (c.peer(myId)?.account.id ?? c.id), name: title, size: EpSize.avatarL, presence: presence),
            const SizedBox(width: EpSpace.m),
            Expanded(
              child: Container(
                height: 74,
                padding: const EdgeInsets.only(right: EpSpace.l),
                decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.hairline))),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(children: [
                      Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: EpType.name.copyWith(color: p.ink))),
                      const SizedBox(width: EpSpace.s),
                      Text(
                        shortTime(when),
                        style: EpType.footnote.copyWith(color: unread ? p.ink : quiet, fontWeight: unread ? FontWeight.w600 : FontWeight.w400),
                      ),
                    ]),
                    const SizedBox(height: 3),
                    Row(children: [
                      Expanded(
                        child: Text(preview, maxLines: 1, overflow: TextOverflow.ellipsis, style: EpType.callout.copyWith(color: quiet)),
                      ),
                      if (c.isMuted) Padding(padding: const EdgeInsets.only(left: 6), child: Icon(Icons.notifications_off_outlined, size: 15, color: p.offline)),
                      if (unread)
                        Container(
                          margin: const EdgeInsets.only(left: 8),
                          constraints: const BoxConstraints(minWidth: 22),
                          height: 22,
                          padding: const EdgeInsets.symmetric(horizontal: 7),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: p.ink, borderRadius: BorderRadius.circular(11)),
                          child: Text('${c.unread}', style: EpType.caption.copyWith(color: p.ground, fontWeight: FontWeight.w700)),
                        ),
                    ]),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
