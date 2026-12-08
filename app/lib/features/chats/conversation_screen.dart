import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/realtime.dart';
import '../../core/repository.dart';
import '../../design/async_view.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';

enum _Tick { pending, sent, delivered, read, failed }

class ConversationScreen extends StatefulWidget {
  const ConversationScreen({super.key, required this.conversationId});
  final String conversationId;

  @override
  State<ConversationScreen> createState() => _ConversationScreenState();
}

class _ConversationScreenState extends State<ConversationScreen> {
  late Repository _repo;
  Conversation? _conv;
  final List<ChatMessage> _messages = [];
  bool _loading = true;
  String? _error;
  bool _hasMore = true;
  bool _loadingMore = false;
  String? _typingFrom;
  Timer? _typingClear;
  DateTime _lastTypingSent = DateTime.fromMillisecondsSinceEpoch(0);
  int _lastReadSent = 0;
  int _pendingCounter = 0;
  ChatMessage? _replyTo;
  bool? _peerOnline;
  final _text = TextEditingController();
  final _scroll = ScrollController();
  StreamSubscription<RealtimeEvent>? _sub;

  static const _pendingBase = 1 << 50;

  @override
  void initState() {
    super.initState();
    _repo = AppScope.read(context).repo;
    _sub = _repo.events.listen(_onEvent);
    _scroll.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _typingClear?.cancel();
    if (_text.text.isNotEmpty) _repo.typing(widget.conversationId, false);
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String get _myId => _repo.myId;

  Future<void> _load() async {
    try {
      final conv = await _repo.conversation(widget.conversationId);
      final msgs = await _repo.messages(widget.conversationId, before: conv.lastSeq + 1);
      bool? online;
      if (!conv.isGroup) {
        final peer = conv.peer(_myId);
        if (peer != null) {
          try {
            online = (await _repo.presence([peer.account.id]))[peer.account.id];
          } catch (_) {}
        }
      }
      if (!mounted) return;
      setState(() {
        _conv = conv;
        _messages
          ..clear()
          ..addAll(msgs);
        _hasMore = msgs.length >= 50;
        _peerOnline = online;
        _loading = false;
        _error = null;
      });
      _markRead();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = describeError(e);
      });
    }
  }

  Future<void> _reloadConversation() async {
    try {
      final conv = await _repo.conversation(widget.conversationId);
      if (mounted) setState(() => _conv = conv);
    } catch (_) {}
  }

  void _onScroll() {
    if (!_scroll.hasClients || _loadingMore || !_hasMore) return;
    if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400) _loadOlder();
  }

  Future<void> _loadOlder() async {
    final real = _messages.where((m) => m.seq < _pendingBase);
    if (real.isEmpty) return;
    _loadingMore = true;
    try {
      final first = real.map((m) => m.seq).reduce(math.min);
      final older = await _repo.messages(widget.conversationId, before: first);
      if (!mounted) return;
      setState(() {
        _messages.insertAll(0, older.where((o) => !_messages.any((m) => m.id == o.id)));
        _hasMore = older.length >= 50;
      });
    } catch (_) {
      // Leave the list as is; scrolling up again retries.
    } finally {
      _loadingMore = false;
    }
  }

  void _onEvent(RealtimeEvent e) {
    final d = e.data;
    if (e.event == 'link.ready') {
      _resendFailed();
      _load();
      return;
    }
    if (jStr(d['conversationId']) != widget.conversationId) return;
    switch (e.event) {
      case 'message.new': {
        final m = ChatMessage.fromJson(d);
        if (_messages.any((x) => x.id == m.id)) return;
        setState(() {
          _messages.removeWhere((x) => x.clientMsgId == m.clientMsgId && x.senderId == m.senderId);
          _messages.add(m);
          if (m.senderId == _typingFrom) _typingFrom = null;
          _conv = _conv?.copyWith(lastSeq: math.max(_conv!.lastSeq, m.seq));
        });
        if (m.senderId != _myId) {
          HapticFeedback.lightImpact();
          _markRead();
        }
      }
      case 'message.deleted': {
        final id = jStr(d['messageId']);
        setState(() {
          for (var i = 0; i < _messages.length; i++) {
            if (_messages[i].id == id) {
              _messages[i] = _messages[i].copyWith(deleted: true, body: const MessageBody(kind: 'deleted', text: 'This message was deleted'));
            }
          }
        });
      }
      case 'receipt': {
        final who = jStr(d['accountId']);
        final c = _conv;
        if (c == null) return;
        setState(() {
          _conv = c.copyWith(
            members: c.members
                .map((m) => m.account.id == who ? m.copyWith(deliveredSeq: jIntN(d['deliveredSeq']), readSeq: jIntN(d['readSeq'])) : m)
                .toList(),
          );
        });
      }
      case 'typing': {
        final who = jStr(d['accountId']);
        if (who == _myId) return;
        _typingClear?.cancel();
        setState(() => _typingFrom = jBool(d['typing']) ? who : null);
        if (_typingFrom != null) {
          _typingClear = Timer(const Duration(seconds: 6), () {
            if (mounted) setState(() => _typingFrom = null);
          });
        }
      }
      case 'conversation.updated':
      case 'conversation.request_accepted':
      case 'conversation.members_added':
      case 'conversation.member_removed': {
        _reloadConversation();
      }
      default:
        break;
    }
  }

  void _markRead() {
    final c = _conv;
    if (c == null || c.isRequest) return;
    final real = _messages.where((m) => m.seq < _pendingBase);
    if (real.isEmpty) return;
    final top = real.map((m) => m.seq).reduce(math.max);
    if (top <= _lastReadSent) return;
    _lastReadSent = top;
    _repo.receipts(widget.conversationId, delivered: top, read: top).catchError((_) {});
  }

  void _onChanged(String v) {
    setState(() {});
    final now = DateTime.now();
    if (v.trim().isEmpty) {
      _repo.typing(widget.conversationId, false);
      _lastTypingSent = DateTime.fromMillisecondsSinceEpoch(0);
    } else if (now.difference(_lastTypingSent) > const Duration(seconds: 3)) {
      _lastTypingSent = now;
      _repo.typing(widget.conversationId, true);
    }
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    final reply = _replyTo;
    final body = MessageBody(
      kind: 'text',
      text: text,
      replyToId: reply?.id,
      replyPreview: reply == null ? null : _clip(reply.body.text, 80),
    );
    final clientMsgId = newClientMsgId();
    final pending = ChatMessage(
      id: 'pending-$clientMsgId',
      conversationId: widget.conversationId,
      seq: _pendingBase + _pendingCounter++,
      senderId: _myId,
      clientMsgId: clientMsgId,
      kind: 'application',
      scheme: 'dev-plain-v0',
      body: body,
      createdAt: DateTime.now(),
      deleted: false,
      sendState: SendState.pending,
    );
    setState(() {
      _messages.add(pending);
      _text.clear();
      _replyTo = null;
    });
    _repo.typing(widget.conversationId, false);
    _lastTypingSent = DateTime.fromMillisecondsSinceEpoch(0);
    await _deliver(pending);
  }

  Future<void> _deliver(ChatMessage pending) async {
    try {
      final saved = await _repo.send(widget.conversationId, pending.body, pending.clientMsgId);
      if (!mounted) return;
      setState(() {
        _messages.removeWhere((m) => m.clientMsgId == pending.clientMsgId && m.senderId == _myId);
        if (!_messages.any((m) => m.id == saved.id)) _messages.add(saved);
        _conv = _conv?.copyWith(lastSeq: math.max(_conv!.lastSeq, saved.seq));
      });
      _lastReadSent = math.max(_lastReadSent, saved.seq);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        final i = _messages.indexWhere((m) => m.clientMsgId == pending.clientMsgId);
        if (i >= 0) _messages[i] = _messages[i].copyWith(sendState: SendState.failed);
      });
      showToast(context, describeError(e));
    }
  }

  void _resendFailed() {
    for (final m in _messages.where((m) => m.sendState == SendState.failed).toList()) {
      _retry(m);
    }
  }

  void _retry(ChatMessage m) {
    setState(() {
      final i = _messages.indexWhere((x) => x.clientMsgId == m.clientMsgId);
      if (i >= 0) _messages[i] = _messages[i].copyWith(sendState: SendState.pending);
    });
    _deliver(m);
  }

  _Tick _tickFor(ChatMessage m) {
    if (m.sendState == SendState.pending) return _Tick.pending;
    if (m.sendState == SendState.failed) return _Tick.failed;
    final c = _conv;
    if (c == null) return _Tick.sent;
    final others = c.members.where((x) => x.account.id != _myId && x.state == 'active').toList();
    if (others.isEmpty) return _Tick.sent;
    final reads = others.map((x) => x.readSeq).toList();
    if (!reads.contains(null) && reads.every((r) => r! >= m.seq)) return _Tick.read;
    if (others.every((x) => x.deliveredSeq >= m.seq)) return _Tick.delivered;
    return _Tick.sent;
  }

  Future<void> _startCall(String kind) async {
    try {
      final r = await _repo.startCall(widget.conversationId, kind);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(kind == 'video' ? 'Video call' : 'Voice call'),
          content: Text(r.message ?? 'Calling is not available yet.'),
          actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('OK'))],
        ),
      );
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    }
  }

  void _showSecurityInfo() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Encryption status'),
        content: Text(
          _repo.isDemo
              ? 'This is demo mode: messages stay on this phone and are never sent.'
              : 'This development build sends messages in a labelled development envelope that the server can technically read. '
                  'End-to-end encryption (MLS) is designed and the server side is built, but the app does not use it yet. '
                  'Production servers refuse these messages. See docs/SECURITY.md.',
        ),
        actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('OK'))],
      ),
    );
  }

  void _showAttachInfo() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Attachments are coming'),
        content: const Text('Photos, videos, documents and voice messages will be encrypted on your phone before upload. '
            'The server side is ready; the app part is the next milestone.'),
        actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('OK'))],
      ),
    );
  }

  void _messageActions(ChatMessage m) {
    final mine = m.senderId == _myId;
    final canDelete = mine && m.sendState == SendState.sent && !m.deleted && DateTime.now().difference(m.createdAt) < const Duration(hours: 48);
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!m.deleted && m.body.kind == 'text')
              ListTile(
                leading: const Icon(Icons.reply_rounded),
                title: const Text('Reply'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  setState(() => _replyTo = m);
                },
              ),
            if (!m.deleted)
              ListTile(
                leading: const Icon(Icons.content_copy_rounded),
                title: const Text('Copy'),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: m.body.text));
                  Navigator.of(sheetContext).pop();
                },
              ),
            if (m.sendState == SendState.failed)
              ListTile(
                leading: const Icon(Icons.refresh_rounded),
                title: const Text('Try sending again'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _retry(m);
                },
              ),
            if (canDelete)
              ListTile(
                leading: Icon(Icons.delete_outline_rounded, color: EpPalette.of(context).danger),
                title: Text('Delete for everyone', style: TextStyle(color: EpPalette.of(context).danger)),
                onTap: () async {
                  Navigator.of(sheetContext).pop();
                  try {
                    await _repo.deleteMessage(widget.conversationId, m.id);
                    if (!mounted) return;
                    setState(() {
                      final i = _messages.indexWhere((x) => x.id == m.id);
                      if (i >= 0) _messages[i] = m.copyWith(deleted: true, body: const MessageBody(kind: 'deleted', text: 'This message was deleted'));
                    });
                  } catch (e) {
                    if (mounted) showToast(context, describeError(e));
                  }
                },
              ),
            if (!mine)
              ListTile(
                leading: const Icon(Icons.flag_outlined),
                title: const Text('Report'),
                onTap: () async {
                  Navigator.of(sheetContext).pop();
                  try {
                    await _repo.report('message', m.id, 'other');
                    if (mounted) showToast(context, 'Reported. Thank you.');
                  } catch (e) {
                    if (mounted) showToast(context, describeError(e));
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _answerRequest(bool accept) async {
    try {
      if (accept) {
        await _repo.acceptRequest(widget.conversationId);
        await _load();
      } else {
        await _repo.declineRequest(widget.conversationId);
        if (mounted) context.pop();
      }
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final c = _conv;
    if (c == null) {
      return Scaffold(
        appBar: AppBar(),
        body: _loading ? const EpLoading() : EpError(message: _error ?? 'Could not open this chat', onRetry: _load),
      );
    }
    final title = c.displayTitle(_myId);
    final peer = c.peer(_myId);
    final typingName = _typingFrom == null
        ? null
        : c.members.where((m) => m.account.id == _typingFrom).map((m) => m.account.displayName.split(' ').first).firstOrNull;
    String status;
    Color statusColor = p.secondary;
    if (typingName != null) {
      status = c.isGroup ? '$typingName is typing…' : 'typing…';
      statusColor = p.onlineText;
    } else if (c.isGroup) {
      status = '${c.members.length} members';
    } else if (_peerOnline == true) {
      status = 'Online';
      statusColor = p.onlineText;
    } else {
      status = peer == null ? '' : '@${peer.account.username}';
    }

    final visible = _messages.where((m) => m.isVisible).toList()..sort((a, b) => a.seq.compareTo(b.seq));
    final lastMine = visible.lastIndexWhere((m) => m.senderId == _myId);
    final entries = <Widget>[];
    for (var i = 0; i < visible.length; i++) {
      final m = visible[i];
      final prev = i > 0 ? visible[i - 1] : null;
      final next = i + 1 < visible.length ? visible[i + 1] : null;
      if (prev == null || !_sameDay(prev.createdAt, m.createdAt)) entries.add(_DaySeparator(dayLabel(m.createdAt)));
      final mine = m.senderId == _myId;
      final firstInGroup = prev == null || prev.senderId != m.senderId || !_sameDay(prev.createdAt, m.createdAt);
      final lastInGroup = next == null || next.senderId != m.senderId;
      final tick = mine ? _tickFor(m) : null;
      final senderName = c.isGroup && !mine && firstInGroup
          ? c.members.where((x) => x.account.id == m.senderId).map((x) => x.account.displayName).firstOrNull
          : null;
      entries.add(_Bubble(
        message: m,
        mine: mine,
        firstInGroup: firstInGroup,
        lastInGroup: lastInGroup,
        tick: tick,
        senderName: senderName,
        caption: i == lastMine && tick != null ? _caption(tick) : null,
        onLongPress: () => _messageActions(m),
        onRetry: () => _retry(m),
      ));
    }
    if (_typingFrom != null) entries.add(const _TypingBubble());

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 74,
        centerTitle: true,
        backgroundColor: p.bar,
        shape: Border(bottom: BorderSide(color: p.hairline)),
        leading: IconButton(tooltip: 'Back', icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 22), onPressed: () => context.pop()),
        title: InkWell(
          borderRadius: BorderRadius.circular(EpRadius.medium),
          onTap: peer == null || c.isGroup ? null : () => context.push('/person/${peer.account.id}'),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                EpAvatar(
                  id: c.isGroup ? c.id : (peer?.account.id ?? c.id),
                  name: title,
                  size: 38,
                  presence: c.isGroup || _peerOnline == null ? Presence.hidden : (_peerOnline! ? Presence.online : Presence.offline),
                ),
                const SizedBox(height: 3),
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: EpType.footnote.copyWith(color: p.ink, fontWeight: FontWeight.w600)),
                Text(status, maxLines: 1, overflow: TextOverflow.ellipsis, style: EpType.meta.copyWith(color: statusColor)),
              ],
            ),
          ),
        ),
        actions: [
          EpIconButton(icon: Icons.videocam_outlined, label: 'Video call', onPressed: () => _startCall('video')),
          EpIconButton(icon: Icons.call_outlined, label: 'Voice call', onPressed: () => _startCall('voice')),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              controller: _scroll,
              reverse: true,
              padding: const EdgeInsets.fromLTRB(EpSpace.m, EpSpace.m, EpSpace.m, EpSpace.s),
              itemCount: entries.length + 1,
              itemBuilder: (context, i) {
                if (i == entries.length) {
                  return Padding(
                    padding: const EdgeInsets.only(top: EpSpace.s, bottom: EpSpace.l),
                    child: Center(
                      child: EpNotice(
                        icon: _repo.isDemo ? Icons.science_outlined : Icons.lock_open_rounded,
                        text: _repo.isDemo ? 'Demo chat — nothing leaves this phone' : 'Not end-to-end encrypted yet (development build)',
                        onTap: _showSecurityInfo,
                      ),
                    ),
                  );
                }
                return entries[entries.length - 1 - i];
              },
            ),
          ),
          if (c.isRequest)
            _RequestBar(name: title, onAccept: () => _answerRequest(true), onDecline: () => _answerRequest(false))
          else
            _Composer(
              controller: _text,
              replyTo: _replyTo,
              replyName: _replyTo == null ? null : (_replyTo!.senderId == _myId ? 'You' : (c.members.where((x) => x.account.id == _replyTo!.senderId).map((x) => x.account.displayName).firstOrNull ?? '')),
              onCancelReply: () => setState(() => _replyTo = null),
              onChanged: _onChanged,
              onSend: _send,
              onAttach: _showAttachInfo,
            ),
        ],
      ),
    );
  }

  String? _caption(_Tick t) => switch (t) {
        _Tick.read => 'Read',
        _Tick.delivered => 'Delivered',
        _ => null,
      };

  static bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
  static String _clip(String s, int n) => s.length <= n ? s : '${s.substring(0, n)}…';
}

class _DaySeparator extends StatelessWidget {
  const _DaySeparator(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: EpSpace.m),
        child: Center(child: Text(label, style: EpType.caption.copyWith(color: EpPalette.of(context).secondary, fontWeight: FontWeight.w600))),
      );
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.message,
    required this.mine,
    required this.firstInGroup,
    required this.lastInGroup,
    required this.tick,
    required this.onLongPress,
    required this.onRetry,
    this.senderName,
    this.caption,
  });

  final ChatMessage message;
  final bool mine;
  final bool firstInGroup;
  final bool lastInGroup;
  final _Tick? tick;
  final String? senderName;
  final String? caption;
  final VoidCallback onLongPress;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final bg = mine ? p.bubbleOut : p.bubbleIn;
    final fg = mine ? p.onBubbleOut : p.ink;
    final meta = mine ? p.bubbleMetaOut : p.secondary;
    final body = message.body;
    final special = body.kind != 'text';
    final radius = BorderRadius.only(
      topLeft: const Radius.circular(EpRadius.bubble),
      topRight: const Radius.circular(EpRadius.bubble),
      bottomLeft: Radius.circular(!mine && lastInGroup ? EpRadius.bubbleTail : EpRadius.bubble),
      bottomRight: Radius.circular(mine && lastInGroup ? EpRadius.bubbleTail : EpRadius.bubble),
    );
    final maxWidth = MediaQuery.sizeOf(context).width * 0.78;

    Widget metaRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(clockTime(message.createdAt), style: EpType.meta.copyWith(color: meta)),
        if (tick != null) ...[const SizedBox(width: 3), _TickIcon(tick: tick!, base: meta, strong: fg)],
      ],
    );

    final bubble = Container(
      constraints: BoxConstraints(maxWidth: maxWidth),
      padding: const EdgeInsets.fromLTRB(12, 7, 10, 7),
      decoration: BoxDecoration(color: bg, borderRadius: radius),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (body.replyPreview != null)
            Container(
              margin: const EdgeInsets.only(bottom: 6, top: 2),
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
              decoration: BoxDecoration(
                color: mine ? p.onBubbleOut.withValues(alpha: 0.07) : p.ground.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(10),
                border: Border(left: BorderSide(color: mine ? p.onBubbleOut : p.secondary, width: 3)),
              ),
              child: Text(body.replyPreview!, maxLines: 2, overflow: TextOverflow.ellipsis, style: EpType.footnote.copyWith(color: meta)),
            ),
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: 8,
            runSpacing: 2,
            children: [
              Text(
                body.text,
                style: EpType.body.copyWith(color: special ? meta : fg, fontStyle: special ? FontStyle.italic : FontStyle.normal),
              ),
              Padding(padding: const EdgeInsets.only(top: 4), child: metaRow),
            ],
          ),
        ],
      ),
    );

    return Padding(
      padding: EdgeInsets.only(top: firstInGroup ? 10 : 2),
      child: Column(
        crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (senderName != null)
            Padding(
              padding: const EdgeInsets.only(left: 12, bottom: 3),
              child: Text(senderName!, style: EpType.caption.copyWith(color: p.secondary)),
            ),
          Semantics(
            label: '${mine ? 'You' : (senderName ?? 'They')} said ${body.text}, ${clockTime(message.createdAt)}',
            child: GestureDetector(onLongPress: onLongPress, onTap: tick == _Tick.failed ? onRetry : null, child: bubble),
          ),
          if (tick == _Tick.failed)
            Padding(
              padding: const EdgeInsets.only(top: 3, right: 6),
              child: Text('Not sent. Tap to try again.', style: EpType.meta.copyWith(color: p.danger, fontWeight: FontWeight.w500)),
            )
          else if (caption != null)
            Padding(
              padding: const EdgeInsets.only(top: 3, right: 6),
              child: Text(caption!, style: EpType.meta.copyWith(color: p.secondary, fontWeight: FontWeight.w500)),
            ),
        ],
      ),
    );
  }
}

class _TickIcon extends StatelessWidget {
  const _TickIcon({required this.tick, required this.base, required this.strong});
  final _Tick tick;
  final Color base;
  final Color strong;

  @override
  Widget build(BuildContext context) {
    final (IconData icon, Color color, String label) = switch (tick) {
      _Tick.pending => (Icons.schedule_rounded, base, 'Sending'),
      _Tick.sent => (Icons.done_rounded, base, 'Sent'),
      _Tick.delivered => (Icons.done_all_rounded, base, 'Delivered'),
      _Tick.read => (Icons.done_all_rounded, strong, 'Read'),
      _Tick.failed => (Icons.error_outline_rounded, EpPalette.of(context).danger, 'Not sent'),
    };
    return Semantics(label: label, child: Icon(icon, size: 15, color: color));
  }
}

class _TypingBubble extends StatefulWidget {
  const _TypingBubble();

  @override
  State<_TypingBubble> createState() => _TypingBubbleState();
}

class _TypingBubbleState extends State<_TypingBubble> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final still = MediaQuery.disableAnimationsOf(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: Semantics(
        label: 'Typing',
        child: Container(
          margin: const EdgeInsets.only(top: 10),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            color: p.bubbleIn,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(20),
              topRight: Radius.circular(20),
              bottomRight: Radius.circular(20),
              bottomLeft: Radius.circular(6),
            ),
          ),
          child: AnimatedBuilder(
            animation: _c,
            builder: (context, _) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < 3; i++)
                  Container(
                    width: 7,
                    height: 7,
                    margin: EdgeInsets.only(right: i < 2 ? 5 : 0),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: p.secondary.withValues(alpha: still ? 0.8 : 0.35 + 0.65 * _pulse(_c.value, i)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  double _pulse(double t, int i) {
    final x = (t - i * 0.15) % 1.0;
    return x < 0.3 ? math.sin(x / 0.3 * math.pi) : 0;
  }
}

class _RequestBar extends StatelessWidget {
  const _RequestBar({required this.name, required this.onAccept, required this.onDecline});
  final String name;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return Container(
      color: p.bar,
      padding: EdgeInsets.fromLTRB(EpSpace.l, EpSpace.l, EpSpace.l, EpSpace.l + MediaQuery.paddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$name wants to message you', style: EpType.name.copyWith(color: p.ink)),
          const SizedBox(height: 4),
          Text('They won’t see that you read this unless you accept.', textAlign: TextAlign.center, style: EpType.footnote.copyWith(color: p.secondary)),
          const SizedBox(height: EpSpace.m),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: onDecline, child: const Text('Decline'))),
            const SizedBox(width: EpSpace.m),
            Expanded(child: FilledButton(onPressed: onAccept, child: const Text('Accept'))),
          ]),
        ],
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.replyTo,
    required this.replyName,
    required this.onCancelReply,
    required this.onChanged,
    required this.onSend,
    required this.onAttach,
  });

  final TextEditingController controller;
  final ChatMessage? replyTo;
  final String? replyName;
  final VoidCallback onCancelReply;
  final ValueChanged<String> onChanged;
  final VoidCallback onSend;
  final VoidCallback onAttach;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final hasText = controller.text.trim().isNotEmpty;
    return Container(
      decoration: BoxDecoration(color: p.bar, border: Border(top: BorderSide(color: p.hairline))),
      padding: EdgeInsets.fromLTRB(10, 8, 10, 8 + MediaQuery.paddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (replyTo != null)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
              decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(EpRadius.small), border: Border(left: BorderSide(color: p.ink, width: 3))),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Replying to ${replyName ?? ''}', style: EpType.caption.copyWith(color: p.ink)),
                    Text(replyTo!.body.text, maxLines: 1, overflow: TextOverflow.ellipsis, style: EpType.footnote.copyWith(color: p.secondary)),
                  ]),
                ),
                IconButton(tooltip: 'Cancel reply', onPressed: onCancelReply, icon: Icon(Icons.close_rounded, color: p.secondary, size: 20)),
              ]),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Semantics(
                button: true,
                label: 'Attach',
                child: InkResponse(
                  onTap: onAttach,
                  radius: 24,
                  child: Container(
                    width: 38,
                    height: 38,
                    margin: const EdgeInsets.only(bottom: 3),
                    decoration: BoxDecoration(color: p.raised, shape: BoxShape.circle),
                    child: Icon(Icons.add_rounded, color: p.ink, size: 22),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Container(
                  constraints: const BoxConstraints(minHeight: 40),
                  padding: const EdgeInsets.only(left: 14, right: 4),
                  decoration: BoxDecoration(border: Border.all(color: p.border), borderRadius: BorderRadius.circular(20)),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: controller,
                          onChanged: onChanged,
                          minLines: 1,
                          maxLines: 5,
                          textCapitalization: TextCapitalization.sentences,
                          keyboardType: TextInputType.multiline,
                          style: EpType.body.copyWith(color: p.ink),
                          decoration: const InputDecoration(
                            hintText: 'Message',
                            filled: false,
                            isDense: true,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            contentPadding: EdgeInsets.symmetric(vertical: 10),
                          ),
                        ),
                      ),
                      if (hasText)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4, left: 4),
                          child: Semantics(
                            button: true,
                            label: 'Send',
                            child: InkResponse(
                              onTap: onSend,
                              radius: 22,
                              child: Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(color: p.ink, shape: BoxShape.circle),
                                child: Icon(Icons.arrow_upward_rounded, color: p.ground, size: 20),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
