import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../core/app_state.dart';
import '../../core/local/media_store.dart';
import '../../core/lock/app_lock.dart';
import '../../core/models.dart';
import '../../core/permissions.dart';
import '../../core/repository.dart';
import '../../core/sticker_pack.dart';
import '../../design/async_view.dart';
import '../../design/motion.dart';
import '../../design/tokens.dart';
import '../../design/sheet.dart';
import '../../design/wallpaper.dart';
import '../../design/widgets.dart';
import '../stickers/sticker_art.dart';
import '../stickers/sticker_panel.dart';
import 'media_widgets.dart';
import 'swipe_reply.dart';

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
  final _textFocus = FocusNode();
  final _scroll = ScrollController();

  /// The sticker tray is open in place of the keyboard.
  bool _stickers = false;

  /// The attach menu is open (its + turns into a ×).
  bool _attachOpen = false;

  /// How far the messages have scrolled from the oldest one, 0 to 1: they
  /// fade out under the header once there is something under it.
  final ValueNotifier<double> _underHeader = ValueNotifier(0);
  StreamSubscription<RealtimeEvent>? _sub;

  // Attachments: saving progress per message, and what to retry if saving fails.
  final _picker = ImagePicker();
  final Map<String, ValueNotifier<double>> _progress = {};
  final Map<String, Future<Attachment> Function(void Function(double))> _retrySave = {};
  final _attachKey = GlobalKey();
  final _voice = VoicePlayback();
  _Recording? _rec;
  late final AppState _app;

  static const _pendingBase = 1 << 50;

  @override
  void initState() {
    super.initState();
    _app = AppScope.read(context);
    _repo = _app.repo;
    _app.chatOpened(widget.conversationId);
    _sub = _repo.events.listen(_onEvent);
    _scroll.addListener(_onScroll);
    _textFocus.addListener(() {
      if (_textFocus.hasFocus && _stickers && mounted) setState(() => _stickers = false);
    });
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) => _resumeCapture());
  }

  @override
  void dispose() {
    if (_app.openConversationId == widget.conversationId) _app.chatOpened(null);
    _sub?.cancel();
    _typingClear?.cancel();
    if (_text.text.isNotEmpty) _repo.typing(widget.conversationId, false);
    _text.dispose();
    _textFocus.dispose();
    _scroll.dispose();
    _underHeader.dispose();
    _voice.dispose();
    final rec = _rec;
    if (rec != null) unawaited(rec.cancel());
    for (final n in _progress.values) {
      n.dispose();
    }
    super.dispose();
  }

  MediaStore? get _media => _repo.media;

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
      case 'message.updated': {
        final m = ChatMessage.fromJson(d);
        setState(() {
          final i = _messages.indexWhere((x) => x.id == m.id);
          if (i >= 0) _messages[i] = m;
        });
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
      replyPreview: reply == null ? null : _clip(reply.body.summary, 80),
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
      var body = pending.body;
      final save = _retrySave[pending.clientMsgId];
      if (save != null) {
        final progress = _progress.putIfAbsent(pending.clientMsgId, () => ValueNotifier<double>(0));
        progress.value = 0.02;
        final a = await save((v) {
          if (mounted) progress.value = 0.02 + 0.93 * v;
        });
        body = body.withAttachment(a);
        _retrySave.remove(pending.clientMsgId);
        // A retry after this point sends the saved file, without saving it again.
        if (mounted) {
          setState(() {
            final i = _messages.indexWhere((m) => m.clientMsgId == pending.clientMsgId);
            if (i >= 0) _messages[i] = _messages[i].copyWith(body: body);
          });
        }
        if (mounted) {
          progress.value = 1;
          // Let the ring finish before the bubble settles.
          await Future<void>.delayed(const Duration(milliseconds: 420));
        }
      }
      final saved = await _repo.send(widget.conversationId, body, pending.clientMsgId);
      if (!mounted) return;
      setState(() {
        _messages.removeWhere((m) => m.clientMsgId == pending.clientMsgId && m.senderId == _myId);
        if (!_messages.any((m) => m.id == saved.id)) _messages.add(saved);
        _conv = _conv?.copyWith(lastSeq: math.max(_conv!.lastSeq, saved.seq));
      });
      final ring = _progress.remove(pending.clientMsgId);
      if (ring != null) WidgetsBinding.instance.addPostFrameCallback((_) => ring.dispose());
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
    final i = _messages.indexWhere((x) => x.clientMsgId == m.clientMsgId);
    if (i < 0) return;
    final next = _messages[i].copyWith(sendState: SendState.pending);
    setState(() => _messages[i] = next);
    _deliver(next);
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
          scrollable: true,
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
        scrollable: true,
        title: const Text('Encryption status'),
        content: Text(
          _repo.isLocal
              ? 'EPISTO is running on this phone only. The people here are samples: messages, photos, voice messages and files stay on this phone and are never sent.'
              : 'Messages, photos, voice messages and files travel to your EPISTO server over an encrypted connection (HTTPS), '
                  'but they are not end-to-end encrypted yet: whoever runs the server can read them. '
                  'End-to-end encryption (MLS) is designed and the server side is built; the app does not use it yet. '
                  'Attachments stay on the server for 30 days. See docs/SECURITY.md.',
        ),
        actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('OK'))],
      ),
    );
  }

  void _showAttachInfo() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: const Text('Attachments need encrypted upload'),
        content: const Text('With an EPISTO server, photos, videos, documents and voice messages will be encrypted on your phone before upload. '
            'The server side is ready; this build does not upload them yet. In on-phone mode they work fully and stay on this phone.'),
        actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('OK'))],
      ),
    );
  }

  String get _recipient => _conv?.displayTitle(_myId) ?? 'this chat';

  Future<void> _attach() async {
    if (_media == null) {
      _showAttachInfo();
      return;
    }
    final box = _attachKey.currentContext?.findRenderObject() as RenderBox?;
    final anchor = box == null ? Rect.fromLTWH(10, MediaQuery.sizeOf(context).height - 80, 40, 40) : box.localToGlobal(Offset.zero) & box.size;
    setState(() => _attachOpen = true);
    final choice = await showAttachMenu(context, anchor: anchor);
    if (!mounted) return;
    setState(() => _attachOpen = false);
    if (choice == null) return;
    try {
      switch (choice) {
        case 'photo':
        case 'video':
          await _capture(video: choice == 'video');
        case 'gallery':
          final x = await awayFromEpisto(() => _picker.pickMedia());
          if (x == null || !mounted) return;
          await _review(x.path, _looksLikeVideo(x.path) ? 'video' : 'photo');
        case 'file':
          final res = await awayFromEpisto(() => FilePicker.platform.pickFiles(withData: false));
          final f = res?.files.firstOrNull;
          if (f == null || f.path == null || !mounted) return;
          _sendFile(f.path!, f.name);
      }
    } on PlatformException catch (e) {
      if (mounted) showToast(context, _pickerError(e));
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    }
  }

  static bool _looksLikeVideo(String path) =>
      const {'.mp4', '.mov', '.m4v', '.3gp', '.webm', '.mkv', '.avi'}.contains(p.extension(path).toLowerCase());

  static String _pickerError(PlatformException e) {
    if (e.code.contains('camera_access_denied')) return 'Camera access is off for EPISTO. Turn it on in Settings → Permissions.';
    if (e.code.contains('no_available_camera')) return 'This phone has no camera app EPISTO can use.';
    if (e.code.contains('photo_access_denied')) return 'Photo access is off for EPISTO.';
    return e.message ?? 'Something went wrong (${e.code}).';
  }

  Future<void> _capture({required bool video}) async {
    if (!await Permissions.ensure(context, AppPermission.camera) || !mounted) return;
    await _app.notePendingCapture(widget.conversationId, video: video);
    final XFile? x;
    try {
      x = await awayFromEpisto(() => video
          ? _picker.pickVideo(source: ImageSource.camera, maxDuration: const Duration(minutes: 5))
          : _picker.pickImage(source: ImageSource.camera, requestFullMetadata: false));
    } finally {
      await _app.clearPendingCapture();
    }
    if (x == null || !mounted) return;
    await _review(x.path, video ? 'video' : 'photo');
  }

  /// A photo or video the camera returned while Android had closed EPISTO.
  void _resumeCapture() {
    final rc = _app.recoveredCapture;
    if (rc == null || rc.conversationId != widget.conversationId || !mounted) return;
    _app.recoveredCapture = null;
    _review(rc.path, rc.video ? 'video' : 'photo');
  }

  Future<void> _review(String path, String kind) async {
    final draft = await MediaSendScreen.open(context, path: path, kind: kind, recipient: _recipient);
    if (draft == null || !mounted) return;
    _sendMedia(draft);
  }

  /// Adds the message at once with a progress ring, saves the file into
  /// EPISTO's storage, then sends it.
  void _queueAttachment(MessageBody body, Future<Attachment> Function(void Function(double)) save) {
    final clientMsgId = newClientMsgId();
    _retrySave[clientMsgId] = save;
    _progress[clientMsgId] = ValueNotifier<double>(0);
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
      _replyTo = null;
    });
    HapticFeedback.lightImpact();
    _deliver(pending);
  }

  MessageBody _bodyFor(String kind, Attachment draft, {String text = ''}) {
    final reply = _replyTo;
    return MessageBody(
      kind: kind,
      text: text,
      replyToId: reply?.id,
      replyPreview: reply == null ? null : _clip(reply.body.summary, 80),
      attachment: draft,
    );
  }

  void _sendMedia(MediaDraft d) {
    final media = _media;
    if (media == null) return;
    final preview = Attachment(
      id: 'pending',
      kind: d.kind,
      file: d.path,
      name: p.basename(d.path),
      mime: MediaStore.mimeFor(MediaStore.extensionOf(d.path), d.kind),
      size: 0,
      width: d.width,
      height: d.height,
      durationMs: d.durationMs,
      viewOnce: d.viewOnce,
      full: d.full,
    );
    _queueAttachment(
      _bodyFor(d.kind, preview, text: d.caption),
      (onProgress) => d.kind == 'photo'
          ? media.savePhoto(d.path, full: d.full, viewOnce: d.viewOnce, onProgress: onProgress)
          : media.saveVideo(d.path, viewOnce: d.viewOnce, width: d.width, height: d.height, durationMs: d.durationMs, onProgress: onProgress),
    );
  }

  void _sendFile(String path, String name) {
    final media = _media;
    if (media == null) return;
    final ext = MediaStore.extensionOf(name);
    int size = 0;
    try {
      size = File(path).lengthSync();
    } catch (_) {}
    final preview = Attachment(id: 'pending', kind: 'file', file: path, name: name, mime: MediaStore.mimeFor(ext, 'file'), size: size);
    _queueAttachment(_bodyFor('file', preview), (onProgress) => media.saveFile(path, name: name, onProgress: onProgress));
  }

  // ── Stickers ──────────────────────────────────────────────────────────
  void _toggleStickers() {
    if (_media == null) {
      _showStickerInfo();
      return;
    }
    if (_stickers) {
      setState(() => _stickers = false);
      _textFocus.requestFocus();
    } else {
      FocusScope.of(context).unfocus();
      setState(() => _stickers = true);
    }
  }

  void _showStickerInfo() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: const Text('Stickers need encrypted upload'),
        content: const Text('A sticker is a picture, so with an EPISTO server it would be encrypted on your phone and uploaded, '
            'like photos. This build can’t do that with a server yet. In on-phone mode you can make, keep and send stickers.'),
        actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('OK'))],
      ),
    );
  }

  /// Adds a message straight away and sends it.
  Future<void> _sendPending(MessageBody body) async {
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
      _replyTo = null;
    });
    await _deliver(pending);
  }

  /// One of your stickers: the message gets its own copy of the image.
  Future<void> _sendSticker(Sticker s) async {
    final media = _media;
    if (media == null) return;
    HapticFeedback.selectionClick();
    final Attachment a;
    try {
      a = await media.stickerAttachment(s.file);
    } catch (_) {
      if (mounted) showToast(context, 'This sticker is no longer on this phone.');
      return;
    }
    if (!mounted) return;
    await _sendPending(_bodyFor('sticker', a));
  }

  /// One of EPISTO's stickers: only its name travels.
  Future<void> _sendPackSticker(String name) async {
    HapticFeedback.selectionClick();
    final a = Attachment(id: MediaStore.newId(), kind: 'sticker', file: '', name: 'Sticker', mime: '', size: 0, sticker: name);
    await _sendPending(_bodyFor('sticker', a));
  }

  /// This phone's copy of [a] (downloaded first when it came through the server).
  Future<File?> _fileOf(Attachment a) async {
    final media = _media;
    if (media == null) return null;
    final f = media.fileFor(a);
    if (await f.exists()) return f;
    try {
      final got = await _repo.ensureMedia(a);
      if (got == null && mounted) showToast(context, 'This file is no longer available.');
      return got;
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
      return null;
    }
  }

  Future<void> _saveToMyStickers(File file) async {
    try {
      await _repo.addSticker(await file.readAsBytes());
      if (mounted) showToast(context, 'Added to your stickers');
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    }
  }

  void _stickerActions(File file) {
    showEpSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: EpSpace.l),
          Image.file(file, width: 180, height: 180, fit: BoxFit.contain),
          const SizedBox(height: EpSpace.s),
          ListTile(
            leading: const Icon(Icons.add_reaction_outlined),
            title: const Text('Save to my stickers'),
            onTap: () {
              Navigator.of(sheetContext).pop();
              _saveToMyStickers(file);
            },
          ),
        ]),
      ),
    );
  }

  // ── Voice messages ────────────────────────────────────────────────────
  Future<void> _startRecording() async {
    if (_rec != null || _media == null) return;
    if (!await Permissions.ensure(context, AppPermission.microphone) || !mounted) return;
    final rec = _Recording();
    try {
      final dir = await getTemporaryDirectory();
      final path = p.join(dir.path, 'voice-${DateTime.now().millisecondsSinceEpoch}.m4a');
      await rec.start(path, onTick: () {
        if (mounted) setState(() {});
      }, onLimit: () => _stopRecording(send: true));
      await _voice.stop();
      HapticFeedback.mediumImpact();
      if (mounted) setState(() => _rec = rec);
    } catch (e) {
      await rec.cancel();
      if (mounted) showToast(context, 'Could not start recording: ${describeError(e)}');
    }
  }

  Future<void> _stopRecording({required bool send}) async {
    final rec = _rec;
    if (rec == null) return;
    setState(() => _rec = null);
    if (!send) {
      await rec.cancel();
      HapticFeedback.selectionClick();
      return;
    }
    final result = await rec.stop();
    if (!mounted || result == null) return;
    if (result.durationMs < 700) {
      showToast(context, 'Hold on a little longer to record a voice message');
      await File(result.path).delete().catchError((_) => File(result.path));
      return;
    }
    final media = _media;
    if (media == null) return;
    final preview = Attachment(
      id: 'pending',
      kind: 'voice',
      file: result.path,
      name: 'voice.m4a',
      mime: 'audio/mp4',
      size: 0,
      durationMs: result.durationMs,
      waveform: result.levels,
    );
    _queueAttachment(
      _bodyFor('voice', preview),
      (onProgress) async {
        final a = await media.saveVoice(result.path, durationMs: result.durationMs, waveform: result.levels);
        onProgress(1);
        return a;
      },
    );
  }

  // ── Opening attachments ───────────────────────────────────────────────
  String _senderName(ChatMessage m) {
    if (m.senderId == _myId) return 'You';
    return _conv?.members.where((x) => x.account.id == m.senderId).map((x) => x.account.displayName).firstOrNull ?? '';
  }

  Future<void> _open(ChatMessage m) async {
    final a = m.body.attachment;
    final media = _media;
    if (a == null || media == null || m.sendState != SendState.sent) return;
    final mine = m.senderId == _myId;
    if (a.viewOnce) {
      if (mine) {
        showToast(context, a.opened ? '$_recipient opened it. It’s gone now.' : 'View once: you can’t open what you sent.');
        return;
      }
      if (a.opened) {
        showToast(context, 'Already opened');
        return;
      }
    }
    if (a.isBuiltinSticker) return;
    var file = media.fileFor(a);
    if (!await file.exists() && a.isRemote) {
      if (mounted) showToast(context, a.size > 0 ? 'Downloading ${formatBytes(a.size)}…' : 'Downloading…');
      try {
        file = await _repo.ensureMedia(a) ?? file;
      } catch (e) {
        if (mounted) showToast(context, describeError(e));
        return;
      }
      if (mounted) setState(() {});
    }
    if (!await file.exists()) {
      if (mounted) showToast(context, a.isRemote && a.viewOnce ? 'Already opened' : 'This file is no longer on this phone.');
      return;
    }
    if (!mounted) return;
    switch (a.kind) {
      case 'sticker':
        _stickerActions(file);
      case 'photo':
      case 'video':
        await MediaViewerScreen.open(
          context,
          file: file,
          attachment: a,
          title: _senderName(m),
          subtitle: '${dayLabel(m.createdAt)}, ${clockTime(m.createdAt)}',
          heroTag: a.viewOnce ? null : 'att-${m.id}',
        );
        if (a.viewOnce && !mine) await _repo.viewOnceOpened(widget.conversationId, m.id).catchError((_) {});
      case 'voice':
        try {
          await _voice.toggle(a.id, file, durationMs: a.durationMs);
        } catch (e) {
          if (mounted) showToast(context, 'This voice message can’t be played.');
        }
      default:
        _fileActions(a, file);
    }
  }

  void _fileActions(Attachment a, File file) {
    final pal = EpPalette.of(context);
    showEpSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(a.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: EpType.name.copyWith(color: pal.ink)),
              subtitle: Text('${formatBytes(a.size)}${a.extension.isEmpty ? '' : ' · ${a.extension}'}', style: EpType.footnote.copyWith(color: pal.secondary)),
            ),
            ListTile(
              leading: const Icon(Icons.open_in_new_rounded),
              title: const Text('Open with…'),
              onTap: () async {
                Navigator.of(sheetContext).pop();
                try {
                  await shareFile(file, a);
                } catch (e) {
                  if (mounted) showToast(context, 'Could not open: ${describeError(e)}');
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.download_rounded),
              title: const Text('Save to phone'),
              onTap: () async {
                Navigator.of(sheetContext).pop();
                try {
                  final ok = await saveCopy(file, a.name);
                  if (ok && mounted) showToast(context, 'Saved');
                } catch (e) {
                  if (mounted) showToast(context, 'Could not save: ${describeError(e)}');
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  void _messageActions(ChatMessage m) {
    final mine = m.senderId == _myId;
    final canDelete = mine && m.sendState == SendState.sent && !m.deleted && DateTime.now().difference(m.createdAt) < const Duration(hours: 48);
    showEpSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!m.deleted && m.body.kind != 'unreadable' && m.sendState == SendState.sent)
              ListTile(
                leading: const Icon(Icons.reply_rounded),
                title: const Text('Reply'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  setState(() => _replyTo = m);
                },
              ),
            if (!m.deleted && m.body.text.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.content_copy_rounded),
                title: Text(m.body.hasAttachment ? 'Copy caption' : 'Copy'),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: m.body.text));
                  Navigator.of(sheetContext).pop();
                },
              ),
            if (!m.deleted && m.sendState == SendState.sent && (m.body.attachment?.isSticker ?? false) && !m.body.attachment!.isBuiltinSticker && _media != null)
              ListTile(
                leading: const Icon(Icons.add_reaction_outlined),
                title: const Text('Save to my stickers'),
                onTap: () async {
                  Navigator.of(sheetContext).pop();
                  final f = await _fileOf(m.body.attachment!);
                  if (f != null) await _saveToMyStickers(f);
                },
              ),
            if (!m.deleted &&
                m.sendState == SendState.sent &&
                m.body.attachment != null &&
                !m.body.attachment!.viewOnce &&
                !m.body.attachment!.isBuiltinSticker &&
                _media != null) ...[
              ListTile(
                leading: const Icon(Icons.ios_share_rounded),
                title: const Text('Share'),
                onTap: () async {
                  Navigator.of(sheetContext).pop();
                  try {
                    final f = await _fileOf(m.body.attachment!);
                    if (f != null) await shareFile(f, m.body.attachment!);
                  } catch (e) {
                    if (mounted) showToast(context, 'Could not share: ${describeError(e)}');
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.download_rounded),
                title: const Text('Save to phone'),
                onTap: () async {
                  Navigator.of(sheetContext).pop();
                  try {
                    final a = m.body.attachment!;
                    final f = await _fileOf(a);
                    if (f == null) return;
                    final ok = await saveCopy(f, a.name);
                    if (ok && mounted) showToast(context, 'Saved');
                  } catch (e) {
                    if (mounted) showToast(context, 'Could not save: ${describeError(e)}');
                  }
                },
              ),
            ],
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

    final wall = _app.wallpaper.on;
    final visible = _messages.where((m) => m.isVisible).toList()..sort((a, b) => a.seq.compareTo(b.seq));
    final lastMine = visible.lastIndexWhere((m) => m.senderId == _myId);
    final entries = <Widget>[];
    for (var i = 0; i < visible.length; i++) {
      final m = visible[i];
      final prev = i > 0 ? visible[i - 1] : null;
      final next = i + 1 < visible.length ? visible[i + 1] : null;
      if (prev == null || !_sameDay(prev.createdAt, m.createdAt)) {
        entries.add(_DaySeparator(dayLabel(m.createdAt), pill: wall, key: ValueKey('day-${m.createdAt.year}-${m.createdAt.month}-${m.createdAt.day}')));
      }
      final mine = m.senderId == _myId;
      final firstInGroup = prev == null || prev.senderId != m.senderId || !_sameDay(prev.createdAt, m.createdAt);
      final lastInGroup = next == null || next.senderId != m.senderId;
      final tick = mine ? _tickFor(m) : null;
      final senderName = c.isGroup && !mine && firstInGroup
          ? c.members.where((x) => x.account.id == m.senderId).map((x) => x.account.displayName).firstOrNull
          : null;
      entries.add(_Bubble(
        key: ValueKey(m.clientMsgId),
        message: m,
        mine: mine,
        firstInGroup: firstInGroup,
        lastInGroup: lastInGroup,
        tick: tick,
        senderName: senderName,
        caption: i == lastMine && tick != null ? _caption(tick) : null,
        onLongPress: () => _messageActions(m),
        onReply: !c.isRequest && !m.deleted && m.body.kind != 'unreadable' && m.sendState == SendState.sent ? () => _replyBySwipe(m) : null,
        onRetry: () => _retry(m),
        onOpen: () => _open(m),
        media: _media,
        fetch: _repo.ensureMedia,
        progress: _progress[m.clientMsgId],
        voice: _voice,
      ));
    }
    if (_typingFrom != null) entries.add(const _TypingBubble(key: ValueKey('typing')));

    final dark = Theme.of(context).brightness == Brightness.dark;
    return PopScope(
      canPop: !_stickers,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _stickers) setState(() => _stickers = false);
      },
      // The wallpaper, when there is one, behind everything: the header is
      // see-through and the message box lets it show through, blurred.
      child: Stack(
        children: [
          const Positioned.fill(child: ChatWallpaper()),
          Scaffold(
      backgroundColor: wall ? const Color(0x00000000) : null,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        toolbarHeight: 74,
        centerTitle: true,
        // No bar: the messages fade out under the header instead.
        backgroundColor: const Color(0x00000000),
        surfaceTintColor: const Color(0x00000000),
        shadowColor: const Color(0x00000000),
        elevation: 0,
        scrolledUnderElevation: 0,
        systemOverlayStyle: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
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
      // The sticker tray takes the keyboard's place, never more than half the screen.
      body: LayoutBuilder(builder: (context, box) {
        // Under the header (the body runs behind it).
        final header = MediaQuery.paddingOf(context).top;
        return Column(
        children: [
          Expanded(
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: (n) => _scrolledUnder(n.metrics, n.depth),
              child: NotificationListener<ScrollNotification>(
                onNotification: (n) => _scrolledUnder(n.metrics, n.depth),
                child: ValueListenableBuilder<double>(
                  valueListenable: _underHeader,
                  builder: (context, under, child) => ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (r) => fadeEdges(r, topFrom: header * under, top: 40 * under),
                    child: child,
                  ),
                  child: ListView.builder(
              controller: _scroll,
              reverse: true,
              padding: EdgeInsets.fromLTRB(EpSpace.m, EpSpace.xl + header, EpSpace.m, EpSpace.s),
              itemCount: entries.length + 1,
              // Bubbles keep their state when messages are added below them.
              findChildIndexCallback: (key) {
                final i = entries.indexWhere((w) => w.key == key);
                return i < 0 ? null : entries.length - 1 - i;
              },
              itemBuilder: (context, i) {
                if (i == entries.length) {
                  return Padding(
                    padding: const EdgeInsets.only(top: EpSpace.s, bottom: EpSpace.l),
                    child: Center(
                      child: EpNotice(
                        icon: _repo.isLocal ? Icons.phonelink_lock_outlined : Icons.lock_open_rounded,
                        text: _repo.isLocal ? 'On this phone · sample people · nothing\u00a0is\u00a0sent' : 'Not end-to-end encrypted yet',
                        onTap: _showSecurityInfo,
                      ),
                    ),
                  );
                }
                return entries[entries.length - 1 - i];
              },
                  ),
                ),
              ),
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
              onAttach: _attach,
              attachKey: _attachKey,
              attachOpen: _attachOpen,
              frosted: wall,
              recording: _rec,
              onRecord: _media == null ? null : _startRecording,
              onStopRecording: (send) => _stopRecording(send: send),
              focusNode: _textFocus,
              stickersOpen: _stickers,
              onStickers: _toggleStickers,
            ),
          if (_stickers && !c.isRequest && _rec == null && MediaQuery.viewInsetsOf(context).bottom == 0)
            ColoredBox(
              color: p.bar,
              child: Padding(
                padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
                child: StickerPanel(
                  repo: _repo,
                  onSendMine: _sendSticker,
                  onSendPack: _sendPackSticker,
                  height: math.min(290.0, math.max(120.0, box.maxHeight * 0.5)),
                ),
              ),
            ),
        ],
      );
      }),
          ),
        ],
      ),
    );
  }

  /// The reversed list: the oldest messages are at its far end, under the header.
  bool _scrolledUnder(ScrollMetrics m, int depth) {
    if (depth != 0 || m.axis != Axis.vertical) return false;
    final v = ((m.maxScrollExtent - m.pixels) / 44).clamp(0.0, 1.0);
    if ((v - _underHeader.value).abs() > 0.001 || (v == 0 && _underHeader.value != 0) || (v == 1 && _underHeader.value != 1)) {
      _underHeader.value = v;
    }
    return false;
  }

  void _replyBySwipe(ChatMessage m) {
    setState(() {
      _replyTo = m;
      _stickers = false;
    });
    _textFocus.requestFocus();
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
  const _DaySeparator(this.label, {super.key, this.pill = false});
  final String label;

  /// Over a wallpaper, the day sits on a small pill so that it reads.
  final bool pill;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final text = Text(label, style: EpType.caption.copyWith(color: pill ? p.ink : p.secondary, fontWeight: FontWeight.w600));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: EpSpace.m),
      child: Center(
        child: pill
            ? DecoratedBox(
                decoration: BoxDecoration(color: p.surface.withValues(alpha: 0.78), borderRadius: BorderRadius.circular(EpRadius.pill)),
                child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3), child: text),
              )
            : text,
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    super.key,
    required this.message,
    required this.mine,
    required this.firstInGroup,
    required this.lastInGroup,
    required this.tick,
    required this.onLongPress,
    required this.onRetry,
    required this.onOpen,
    required this.media,
    required this.fetch,
    required this.progress,
    required this.voice,
    this.onReply,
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

  /// Swiping the message to the right replies to it (null: it can't be replied to).
  final VoidCallback? onReply;
  final VoidCallback onRetry;
  final VoidCallback onOpen;
  final MediaStore? media;
  final Future<File?> Function(Attachment) fetch;
  final ValueNotifier<double>? progress;
  final VoicePlayback voice;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final bg = mine ? p.bubbleOut : p.bubbleIn;
    final fg = mine ? p.onBubbleOut : p.ink;
    final meta = mine ? p.bubbleMetaOut : p.secondary;
    final body = message.body;
    final a = message.deleted ? null : body.attachment;
    final special = body.kind != 'text' && a == null;
    final radius = BorderRadius.only(
      topLeft: const Radius.circular(EpRadius.bubble),
      topRight: const Radius.circular(EpRadius.bubble),
      bottomLeft: Radius.circular(!mine && lastInGroup ? EpRadius.bubbleTail : EpRadius.bubble),
      bottomRight: Radius.circular(mine && lastInGroup ? EpRadius.bubbleTail : EpRadius.bubble),
    );
    final maxWidth = MediaQuery.sizeOf(context).width * 0.78;
    final saving = progress != null && message.sendState == SendState.pending;

    Widget metaRow(Color base, Color strong) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(clockTime(message.createdAt), style: EpType.meta.copyWith(color: base)),
            if (tick != null) ...[const SizedBox(width: 3), _TickIcon(tick: tick!, base: base, strong: strong)],
          ],
        );

    final Widget? quote = body.replyPreview == null
        ? null
        : Container(
            margin: const EdgeInsets.only(bottom: 6, top: 2),
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
            decoration: BoxDecoration(
              color: mine ? p.onBubbleOut.withValues(alpha: 0.07) : p.ground.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(10),
              border: Border(left: BorderSide(color: mine ? p.onBubbleOut : p.secondary, width: 3)),
            ),
            child: Text(body.replyPreview!, maxLines: 2, overflow: TextOverflow.ellipsis, style: EpType.footnote.copyWith(color: meta)),
          );

    final Widget bubble;
    if (a == null) {
      bubble = Container(
        constraints: BoxConstraints(maxWidth: maxWidth),
        padding: const EdgeInsets.fromLTRB(12, 7, 10, 7),
        decoration: BoxDecoration(color: bg, borderRadius: radius),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (quote != null) quote,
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
                Padding(padding: const EdgeInsets.only(top: 4), child: metaRow(meta, fg)),
              ],
            ),
          ],
        ),
      );
    } else if (a.isSticker) {
      Widget sticker(File? file, bool loading) => _StickerBubble(
            a: a,
            file: file,
            loading: loading,
            mine: mine,
            quote: quote,
            meta: metaRow(p.secondary, p.ink),
          );
      bubble = a.isRemote && !a.isBuiltinSticker
          ? _RemoteFile(a: a, file: media?.fileFor(a), fetch: fetch, builder: sticker)
          : sticker(a.isBuiltinSticker ? null : media?.fileFor(a), false);
    } else if (a.viewOnce && a.isVisual) {
      bubble = _OnceBubble(a: a, mine: mine, bg: bg, fg: fg, meta: meta, radius: radius, saving: saving, progress: progress, quote: quote, metaRow: metaRow(meta, fg));
    } else if (a.isVisual) {
      Widget visual(File? file, bool loading) => _VisualBubble(
        message: message,
        a: a,
        file: file,
        loading: loading,
        bg: bg,
        fg: fg,
        radius: radius,
        maxWidth: maxWidth,
        saving: saving,
        progress: progress,
        quote: quote,
        metaRow: metaRow(meta, fg),
        overlayMeta: metaRow(const Color(0xD9FFFFFF), const Color(0xFFFFFFFF)),
      );
      bubble = a.isRemote ? _RemoteFile(a: a, file: media?.fileFor(a), fetch: fetch, builder: visual) : visual(media?.fileFor(a), false);
    } else if (a.kind == 'voice') {
      bubble = _VoiceBubble(
        a: a,
        mine: mine,
        bg: bg,
        fg: fg,
        meta: meta,
        radius: radius,
        maxWidth: maxWidth,
        saving: saving,
        progress: progress,
        quote: quote,
        metaRow: metaRow(meta, fg),
        voice: voice,
        onPlay: onOpen,
      );
    } else {
      bubble = _FileBubble(a: a, bg: bg, fg: fg, meta: meta, radius: radius, maxWidth: maxWidth, saving: saving, progress: progress, quote: quote, metaRow: metaRow(meta, fg));
    }

    final who = mine ? 'You' : (senderName ?? 'They');
    final said = a == null
        ? 'said ${body.text}'
        : a.isBuiltinSticker
            ? 'sent a ${stickerPack[a.sticker] ?? ''} sticker'
            : 'sent ${body.summary}';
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
          SwipeToReply(
            enabled: onReply != null,
            onReply: () => onReply?.call(),
            child: Semantics(
            label: '$who $said, ${clockTime(message.createdAt)}',
            child: GestureDetector(
              onLongPress: onLongPress,
              onTap: tick == _Tick.failed ? onRetry : (a != null && !saving ? onOpen : null),
              child: TweenAnimationBuilder<double>(
                // New messages rise and settle in; older ones are already in place.
                tween: Tween(begin: DateTime.now().difference(message.createdAt).inSeconds < 3 ? 0 : 1, end: 1),
                duration: const Duration(milliseconds: 320),
                curve: const Cubic(0.32, 0.72, 0, 1),
                builder: (context, t, child) => Opacity(
                  opacity: t,
                  child: Transform.translate(
                    offset: Offset(0, 10 * (1 - t)),
                    child: Transform.scale(scale: 0.96 + 0.04 * t, alignment: mine ? Alignment.bottomRight : Alignment.bottomLeft, child: child),
                  ),
                ),
                child: bubble,
              ),
            ),
          ),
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

/// A sticker: no bubble around it, the time underneath.
class _StickerBubble extends StatelessWidget {
  const _StickerBubble({required this.a, required this.file, required this.mine, required this.quote, required this.meta, this.loading = false});
  final Attachment a;
  final File? file;
  final bool loading;
  final bool mine;
  final Widget? quote;
  final Widget meta;

  static const side = 148.0;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final Widget art;
    if (a.isBuiltinSticker) {
      art = EpistoSticker(name: a.sticker!, size: side);
    } else if (file == null) {
      art = SizedBox.square(dimension: side, child: loading ? const Center(child: _Spinner()) : null);
    } else {
      art = Image.file(
        file!,
        width: side,
        height: side,
        fit: BoxFit.contain,
        cacheWidth: 512,
        gaplessPlayback: true,
        errorBuilder: (context, error, stack) => SizedBox.square(dimension: side, child: Icon(Icons.broken_image_outlined, color: p.secondary)),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        if (quote != null)
          Container(
            constraints: const BoxConstraints(maxWidth: 240),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(color: mine ? p.bubbleOut : p.bubbleIn, borderRadius: BorderRadius.circular(EpRadius.medium)),
            child: quote,
          ),
        art,
        const SizedBox(height: 2),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(9)),
          child: meta,
        ),
      ],
    );
  }
}

BorderRadius _inner(BorderRadius r, double by) {
  Radius shrink(Radius x) => Radius.circular(math.max(2, x.x - by));
  return BorderRadius.only(topLeft: shrink(r.topLeft), topRight: shrink(r.topRight), bottomLeft: shrink(r.bottomLeft), bottomRight: shrink(r.bottomRight));
}

/// A photo or video in the chat.
class _VisualBubble extends StatelessWidget {
  const _VisualBubble({
    required this.message,
    required this.a,
    required this.file,
    required this.bg,
    required this.fg,
    required this.radius,
    required this.maxWidth,
    required this.saving,
    required this.progress,
    required this.quote,
    required this.metaRow,
    required this.overlayMeta,
    this.loading = false,
  });

  final ChatMessage message;
  final Attachment a;
  final File? file;
  final bool loading;
  final Color bg;
  final Color fg;
  final BorderRadius radius;
  final double maxWidth;
  final bool saving;
  final ValueNotifier<double>? progress;
  final Widget? quote;
  final Widget metaRow;
  final Widget overlayMeta;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final w = math.min(maxWidth - 6, 260.0);
    final aspect = (a.aspect ?? (a.kind == 'video' ? 16 / 9 : 3 / 4)).clamp(0.62, 1.9);
    final h = w / aspect;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final caption = message.body.text;
    final f = file;
    Widget visual;
    if (f == null) {
      visual = Container(
        color: p.raised,
        alignment: Alignment.center,
        child: loading
            ? const _Spinner()
            : a.isRemote
                ? Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.download_rounded, color: p.secondary),
                    if (a.size > 0) Text(formatBytes(a.size), style: EpType.meta.copyWith(color: p.secondary)),
                  ])
                : null,
      );
    } else if (a.kind == 'photo') {
      visual = Image.file(
        f,
        fit: BoxFit.cover,
        width: w,
        height: h,
        cacheWidth: (w * dpr).round(),
        gaplessPlayback: true,
        errorBuilder: (context, e, s) => _Missing(icon: Icons.image_not_supported_outlined, color: p.secondary, bg: p.raised),
      );
    } else {
      visual = Stack(
        fit: StackFit.expand,
        children: [
          VideoThumb(key: ValueKey(f.path), file: f),
          if (!saving) const Center(child: _SmallPlay()),
          if (a.durationMs != null)
            Positioned(
              left: 8,
              bottom: 8,
              child: _Chip(child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.videocam_rounded, size: 13, color: Color(0xFFFFFFFF)),
                const SizedBox(width: 4),
                Text(formatDuration(Duration(milliseconds: a.durationMs!)), style: EpType.meta.copyWith(color: const Color(0xFFFFFFFF))),
              ])),
            ),
        ],
      );
    }
    if (!saving && message.sendState == SendState.sent) visual = Hero(tag: 'att-${message.id}', child: visual);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: bg, borderRadius: radius),
      child: SizedBox(
        width: w,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (quote != null) Padding(padding: const EdgeInsets.fromLTRB(6, 4, 6, 2), child: quote),
            ClipRRect(
              borderRadius: _inner(radius, 3),
              child: SizedBox(
                width: w,
                height: h,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    visual,
                    // Saved: the ring and the shade fade away, leaving the photo.
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 360),
                      switchOutCurve: Curves.easeIn,
                      child: saving && progress != null
                          ? Container(
                              key: const ValueKey('saving'),
                              color: const Color(0x40000000),
                              alignment: Alignment.center,
                              child: UploadRing(progress: progress!),
                            )
                          : const SizedBox.shrink(key: ValueKey('saved')),
                    ),
                    if (caption.isEmpty) Positioned(right: 6, bottom: 6, child: _Chip(child: overlayMeta)),
                  ],
                ),
              ),
            ),
            if (caption.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(9, 6, 7, 4),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.end,
                  spacing: 8,
                  runSpacing: 2,
                  children: [
                    Text(caption, style: EpType.body.copyWith(color: fg)),
                    Padding(padding: const EdgeInsets.only(top: 4), child: metaRow),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A server attachment's file on this phone, downloaded first when needed:
/// photos and stickers straight away, videos up to 15 MB straight away,
/// larger ones when tapped (the chat screen's _open).
class _RemoteFile extends StatefulWidget {
  const _RemoteFile({required this.a, required this.file, required this.fetch, required this.builder});
  final Attachment a;
  final File? file;
  final Future<File?> Function(Attachment) fetch;
  final Widget Function(File? file, bool loading) builder;

  static const autoBytes = 15 * 1024 * 1024;

  @override
  State<_RemoteFile> createState() => _RemoteFileState();
}

class _RemoteFileState extends State<_RemoteFile> {
  File? _file;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void didUpdateWidget(covariant _RemoteFile old) {
    super.didUpdateWidget(old);
    if (old.a.media != widget.a.media || old.file?.path != widget.file?.path || _file == null) _check();
  }

  void _check() {
    final f = widget.file;
    if (f != null && f.existsSync()) {
      _file = f;
      _loading = false;
      return;
    }
    _file = null;
    final auto = widget.a.kind != 'video' || widget.a.size <= _RemoteFile.autoBytes;
    if (auto && !_loading) _fetch();
  }

  Future<void> _fetch() async {
    _loading = true;
    try {
      final f = await widget.fetch(widget.a);
      if (mounted) {
        setState(() {
          _file = f;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(_file, _loading);
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(strokeWidth: 2, color: EpPalette.of(context).secondary),
      );
}

class _Missing extends StatelessWidget {
  const _Missing({required this.icon, required this.color, required this.bg});
  final IconData icon;
  final Color color;
  final Color bg;

  @override
  Widget build(BuildContext context) => Container(color: bg, alignment: Alignment.center, child: Icon(icon, color: color));
}

class _SmallPlay extends StatelessWidget {
  const _SmallPlay();

  @override
  Widget build(BuildContext context) => Container(
        width: 46,
        height: 46,
        decoration: const BoxDecoration(color: Color(0xD9FFFFFF), shape: BoxShape.circle),
        child: const Icon(Icons.play_arrow_rounded, size: 30, color: Color(0xFF000000)),
      );
}

class _Chip extends StatelessWidget {
  const _Chip({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(color: const Color(0x73000000), borderRadius: BorderRadius.circular(999)),
        child: child,
      );
}

/// View-once photos and videos: never shown in the chat itself.
class _OnceBubble extends StatelessWidget {
  const _OnceBubble({
    required this.a,
    required this.mine,
    required this.bg,
    required this.fg,
    required this.meta,
    required this.radius,
    required this.saving,
    required this.progress,
    required this.quote,
    required this.metaRow,
  });

  final Attachment a;
  final bool mine;
  final Color bg;
  final Color fg;
  final Color meta;
  final BorderRadius radius;
  final bool saving;
  final ValueNotifier<double>? progress;
  final Widget? quote;
  final Widget metaRow;

  @override
  Widget build(BuildContext context) {
    final kind = a.kind == 'photo' ? 'Photo' : 'Video';
    final String title;
    final String line;
    if (a.opened) {
      title = 'Opened';
      line = '$kind · view once';
    } else if (mine) {
      title = kind;
      line = 'View once · not opened yet';
    } else {
      title = kind;
      line = 'View once · tap to open';
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 9, 12, 9),
      decoration: BoxDecoration(color: bg, borderRadius: radius),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (quote != null) quote!,
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (saving && progress != null)
                SizedBox.square(dimension: 30, child: UploadRing(progress: progress!, size: 30, dark: false))
              else
                ViewOnceIcon(size: 26, color: a.opened ? meta : fg, opened: a.opened),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: EpType.name.copyWith(color: a.opened ? meta : fg)),
                  Text(line, style: EpType.meta.copyWith(color: meta)),
                ],
              ),
              const SizedBox(width: 14),
              Padding(padding: const EdgeInsets.only(top: 14), child: metaRow),
            ],
          ),
        ],
      ),
    );
  }
}

/// A voice message: play, the recorded levels, time and speed.
class _VoiceBubble extends StatelessWidget {
  const _VoiceBubble({
    required this.a,
    required this.mine,
    required this.bg,
    required this.fg,
    required this.meta,
    required this.radius,
    required this.maxWidth,
    required this.saving,
    required this.progress,
    required this.quote,
    required this.metaRow,
    required this.voice,
    required this.onPlay,
  });

  final Attachment a;
  final bool mine;
  final Color bg;
  final Color fg;
  final Color meta;
  final BorderRadius radius;
  final double maxWidth;
  final bool saving;
  final ValueNotifier<double>? progress;
  final Widget? quote;
  final Widget metaRow;
  final VoicePlayback voice;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: voice,
      builder: (context, _) {
        final current = voice.isCurrent(a.id);
        final playing = current && voice.playing;
        final total = current && voice.duration > Duration.zero ? voice.duration : Duration(milliseconds: a.durationMs ?? 0);
        final pos = current ? voice.position : Duration.zero;
        final done = total.inMilliseconds == 0 ? 0.0 : (pos.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
        return Container(
          width: math.min(maxWidth, 260),
          padding: const EdgeInsets.fromLTRB(6, 6, 12, 6),
          decoration: BoxDecoration(color: bg, borderRadius: radius),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (quote != null) Padding(padding: const EdgeInsets.only(left: 6), child: quote),
              Row(
                children: [
                  if (saving && progress != null)
                    SizedBox.square(dimension: 40, child: UploadRing(progress: progress!, size: 40, dark: false))
                  else
                    Semantics(
                      container: true,
                      button: true,
                      label: playing ? 'Pause voice message' : 'Play voice message',
                      child: GestureDetector(
                        onTap: onPlay,
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(color: fg, shape: BoxShape.circle),
                          child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: bg, size: 26),
                        ),
                      ),
                    ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        LayoutBuilder(
                          builder: (context, box) => GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapDown: saving
                                ? null
                                : (d) {
                                    if (current) {
                                      voice.seekTo(a.id, d.localPosition.dx / box.maxWidth);
                                    } else {
                                      onPlay();
                                    }
                                  },
                            child: SizedBox(
                              width: box.maxWidth,
                              height: 30,
                              child: Waveform(levels: a.waveform, progress: done, color: fg, dim: fg.withValues(alpha: 0.3)),
                            ),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Text(
                              formatDuration(current && pos > Duration.zero ? pos : total),
                              style: EpType.meta.copyWith(color: meta, fontFeatures: const [FontFeature.tabularFigures()]),
                            ),
                            if (current) ...[
                              const SizedBox(width: 6),
                              GestureDetector(
                                onTap: voice.cycleSpeed,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                  decoration: BoxDecoration(color: fg.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(999)),
                                  child: Text('${voice.speed == voice.speed.roundToDouble() ? voice.speed.toInt() : voice.speed}×',
                                      style: EpType.meta.copyWith(color: fg, fontWeight: FontWeight.w600)),
                                ),
                              ),
                            ],
                            const Spacer(),
                            metaRow,
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A document: its type, name and size.
class _FileBubble extends StatelessWidget {
  const _FileBubble({
    required this.a,
    required this.bg,
    required this.fg,
    required this.meta,
    required this.radius,
    required this.maxWidth,
    required this.saving,
    required this.progress,
    required this.quote,
    required this.metaRow,
  });

  final Attachment a;
  final Color bg;
  final Color fg;
  final Color meta;
  final BorderRadius radius;
  final double maxWidth;
  final bool saving;
  final ValueNotifier<double>? progress;
  final Widget? quote;
  final Widget metaRow;

  @override
  Widget build(BuildContext context) {
    final ext = a.extension;
    return Container(
      width: math.min(maxWidth, 270),
      padding: const EdgeInsets.fromLTRB(8, 8, 10, 6),
      decoration: BoxDecoration(color: bg, borderRadius: radius),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (quote != null) quote!,
          Row(
            children: [
              SizedBox(
                width: 42,
                height: 50,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Container(
                      decoration: BoxDecoration(color: fg.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(9)),
                      alignment: Alignment.center,
                      child: saving
                          ? null
                          : Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.description_outlined, color: fg, size: 22),
                                if (ext.isNotEmpty)
                                  Text(ext.length > 4 ? ext.substring(0, 4) : ext,
                                      style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: fg, letterSpacing: 0.3)),
                              ],
                            ),
                    ),
                    if (saving && progress != null) Center(child: UploadRing(progress: progress!, size: 34, dark: false)),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(a.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: EpType.subhead.copyWith(color: fg, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text([if (a.size > 0) formatBytes(a.size), if (ext.isNotEmpty) ext].join(' · '), style: EpType.meta.copyWith(color: meta)),
                  ],
                ),
              ),
            ],
          ),
          Align(alignment: Alignment.centerRight, child: Padding(padding: const EdgeInsets.only(top: 2), child: metaRow)),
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
  const _TypingBubble({super.key});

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
    required this.attachKey,
    required this.recording,
    this.attachOpen = false,
    this.frosted = false,
    required this.onRecord,
    required this.onStopRecording,
    required this.focusNode,
    required this.stickersOpen,
    required this.onStickers,
  });

  final TextEditingController controller;
  final ChatMessage? replyTo;
  final String? replyName;
  final VoidCallback onCancelReply;
  final ValueChanged<String> onChanged;
  final VoidCallback onSend;
  final VoidCallback onAttach;
  final GlobalKey attachKey;

  /// The attach menu is open: the + turns into a ×.
  final bool attachOpen;

  /// Over a wallpaper: see-through and blurred instead of solid.
  final bool frosted;
  final _Recording? recording;
  final VoidCallback? onRecord;
  final void Function(bool send) onStopRecording;
  final FocusNode focusNode;
  final bool stickersOpen;
  final VoidCallback onStickers;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final hasText = controller.text.trim().isNotEmpty;
    final rec = recording;
    // No line above it: it is the screen's own background (or, over a
    // wallpaper, a blur of it).
    return ClipRect(
      child: BackdropFilter(
        enabled: frosted,
        filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: Container(
      color: frosted ? p.bar.withValues(alpha: 0.62) : p.ground,
      padding: EdgeInsets.fromLTRB(10, 8, 10, 8 + MediaQuery.paddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (replyTo != null && rec == null)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
              decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(EpRadius.small), border: Border(left: BorderSide(color: p.ink, width: 3))),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Replying to ${replyName ?? ''}', style: EpType.caption.copyWith(color: p.ink)),
                    Text(replyTo!.body.summary, maxLines: 1, overflow: TextOverflow.ellipsis, style: EpType.footnote.copyWith(color: p.secondary)),
                  ]),
                ),
                IconButton(tooltip: 'Cancel reply', onPressed: onCancelReply, icon: Icon(Icons.close_rounded, color: p.secondary, size: 20)),
              ]),
            ),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            switchInCurve: const Cubic(0.32, 0.72, 0, 1),
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: SlideTransition(position: Tween(begin: const Offset(0, 0.25), end: Offset.zero).animate(animation), child: child),
            ),
            child: rec != null
                ? _RecordingBar(key: const ValueKey('rec'), rec: rec, onCancel: () => onStopRecording(false), onSend: () => onStopRecording(true))
                : Row(
                    key: const ValueKey('type'),
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Semantics(
                        container: true,
                        button: true,
                        label: 'Attach',
                        child: InkResponse(
                          key: attachKey,
                          onTap: onAttach,
                          radius: 24,
                          child: Container(
                            width: 38,
                            height: 38,
                            margin: const EdgeInsets.only(bottom: 3),
                            decoration: BoxDecoration(color: p.raised, shape: BoxShape.circle),
                            child: AnimatedRotation(
                              turns: attachOpen ? 0.125 : 0,
                              duration: const Duration(milliseconds: 340),
                              curve: const Cubic(0.3, 1.4, 0.5, 1),
                              child: Icon(Icons.add_rounded, color: p.ink, size: 22),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 40),
                          padding: const EdgeInsets.only(left: 4, right: 4),
                          decoration: BoxDecoration(border: Border.all(color: p.border), borderRadius: BorderRadius.circular(20)),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Semantics(
                                  container: true,
                                  button: true,
                                  label: stickersOpen ? 'Keyboard' : 'Stickers',
                                  excludeSemantics: true,
                                  child: InkResponse(
                                    onTap: onStickers,
                                    radius: 20,
                                    child: SizedBox(
                                      width: 32,
                                      height: 32,
                                      child: Icon(stickersOpen ? Icons.keyboard_outlined : Icons.emoji_emotions_outlined, color: p.secondary, size: 22),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: TextField(
                                  controller: controller,
                                  focusNode: focusNode,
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
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4, left: 4),
                                child: AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 160),
                                  transitionBuilder: (child, animation) => ScaleTransition(scale: animation, child: child),
                                  child: hasText
                                      ? Semantics(
                                          key: const ValueKey('send'),
                                          container: true,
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
                                        )
                                      : onRecord == null
                                          ? const SizedBox(key: ValueKey('none'), width: 32, height: 32)
                                          : Semantics(
                                              key: const ValueKey('mic'),
                                              container: true,
                                              button: true,
                                              label: 'Record a voice message',
                                              child: InkResponse(
                                                onTap: onRecord,
                                                radius: 22,
                                                child: SizedBox(width: 32, height: 32, child: Icon(Icons.mic_none_rounded, color: p.ink, size: 22)),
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
          ),
        ],
      ),
        ),
      ),
    );
  }
}

/// While a voice message is recorded: delete, time and live levels, send.
class _RecordingBar extends StatelessWidget {
  const _RecordingBar({super.key, required this.rec, required this.onCancel, required this.onSend});
  final _Recording rec;
  final VoidCallback onCancel;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final levels = rec.samples.length > 40 ? rec.samples.sublist(rec.samples.length - 40) : rec.samples;
    return Row(
      children: [
        IconButton(
          tooltip: 'Delete recording',
          onPressed: onCancel,
          icon: Icon(Icons.delete_outline_rounded, color: p.danger),
        ),
        Expanded(
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(20)),
            child: Row(
              children: [
                const _RecDot(),
                const SizedBox(width: 8),
                Text(
                  formatDuration(rec.elapsed),
                  style: EpType.subhead.copyWith(color: p.ink, fontWeight: FontWeight.w600, fontFeatures: const [FontFeature.tabularFigures()]),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SizedBox(
                    height: 24,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Waveform(levels: levels.isEmpty ? const [0.05] : levels, progress: 1, color: p.ink, dim: p.ink, height: 24),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        Semantics(
          container: true,
          button: true,
          label: 'Send voice message',
          child: InkResponse(
            onTap: onSend,
            radius: 24,
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: p.ink, shape: BoxShape.circle),
              child: Icon(Icons.arrow_upward_rounded, color: p.ground, size: 22),
            ),
          ),
        ),
      ],
    );
  }
}

class _RecDot extends StatefulWidget {
  const _RecDot();

  @override
  State<_RecDot> createState() => _RecDotState();
}

class _RecDotState extends State<_RecDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: Tween(begin: 0.35, end: 1.0).animate(_c),
        child: Container(width: 10, height: 10, decoration: BoxDecoration(color: EpPalette.of(context).danger, shape: BoxShape.circle)),
      );
}

/// One voice recording, from the microphone to a file.
class _Recording {
  final AudioRecorder _rec = AudioRecorder();
  final List<double> samples = [];
  final Stopwatch _watch = Stopwatch();
  StreamSubscription<Amplitude>? _amp;
  Timer? _limit;
  String? _path;
  bool _done = false;

  Duration get elapsed => _watch.elapsed;

  Future<void> start(String path, {required VoidCallback onTick, required VoidCallback onLimit}) async {
    if (!await _rec.hasPermission()) throw StateError('Microphone access is off for EPISTO.');
    _path = path;
    await _rec.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000, sampleRate: 44100, numChannels: 1), path: path);
    _watch.start();
    _amp = _rec.onAmplitudeChanged(const Duration(milliseconds: 90)).listen((a) {
      samples.add(((a.current + 50) / 50).clamp(0.0, 1.0));
      onTick();
    });
    // Very long recordings are sent automatically.
    _limit = Timer(const Duration(minutes: 15), onLimit);
  }

  Future<({String path, int durationMs, List<double> levels})?> stop() async {
    if (_done) return null;
    _done = true;
    _watch.stop();
    _limit?.cancel();
    await _amp?.cancel();
    String? out;
    try {
      out = await _rec.stop();
    } catch (_) {}
    await _rec.dispose();
    final path = out ?? _path;
    if (path == null || !await File(path).exists()) return null;
    return (path: path, durationMs: _watch.elapsedMilliseconds, levels: squashLevels(samples));
  }

  Future<void> cancel() async {
    if (_done) return;
    _done = true;
    _watch.stop();
    _limit?.cancel();
    await _amp?.cancel();
    try {
      await _rec.cancel();
    } catch (_) {}
    await _rec.dispose();
    final path = _path;
    if (path != null) {
      try {
        final f = File(path);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }
}
