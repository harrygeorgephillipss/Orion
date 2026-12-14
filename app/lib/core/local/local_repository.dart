import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../models.dart';
import '../realtime.dart';
import '../repository.dart';
import 'local_store.dart';
import 'media_store.dart';
import 'sample_world.dart';

/// EPISTO on this phone only: your profile, chats, attachments, Notes,
/// Stories and Circles are kept in a database and files in the app's private
/// storage, and survive closing the app. The other people are samples
/// ([SampleWorld]); nothing is sent anywhere. The app labels this mode
/// wherever it matters.
class LocalRepository implements Repository {
  LocalRepository._(this._store, this.media);

  final LocalStore _store;
  @override
  final MediaStore? media;

  final _events = StreamController<RealtimeEvent>.broadcast();
  final _link = ValueNotifier<LinkState>(LinkState.online);
  final List<Timer> _timers = [];
  Future<void> _writes = Future.value();
  bool _closed = false;

  late Me _me;
  final Map<String, Conversation> _convs = {};
  final Map<String, List<ChatMessage>> _msgs = {};
  final List<NoteItem> _notes = [];
  final List<Story> _stories = [];
  final List<Circle> _circles = [];
  final List<CirclePost> _posts = [];
  final List<Sticker> _stickers = [];
  final Map<String, Set<String>> _sets = {};
  int _replyIndex = 0;

  static const _setNames = ['requested', 'connected', 'declined', 'dismissed', 'blocked', 'hearts'];

  /// Opens the on-phone data. When there is none yet, [username] and
  /// [displayName] create your profile and the sample world.
  static Future<LocalRepository> open(LocalStore store, MediaStore? media, {String? username, String? displayName, DateTime? now}) async {
    final repo = LocalRepository._(store, media);
    final snap = await store.load();
    final meRow = snap[T.kv].where((r) => r['key'] == 'me').firstOrNull;
    if (meRow == null) {
      if (username == null) throw StateError('There is no EPISTO profile on this phone yet.');
      await repo._create(username, displayName ?? username, now ?? DateTime.now());
    } else {
      repo._read(snap, meRow);
    }
    await repo._housekeeping(now ?? DateTime.now());
    return repo;
  }

  /// True when this phone already has an on-phone profile.
  static Future<bool> hasProfile(LocalStore store) async {
    final snap = await store.load();
    return snap[T.kv].any((r) => r['key'] == 'me');
  }

  // ── Loading and saving ──────────────────────────────────────────────────
  Future<void> _create(String username, String displayName, DateTime now) async {
    _me = Me(
      account: PublicAccount(id: 'me', epistoId: newEpistoId(), username: username, displayName: displayName),
      bio: '',
      privacy: const Privacy(),
      interests: const ['Literature', 'Music', 'Writing'],
      deviceId: 'this-phone',
      scope: 'full',
    );
    final ops = <StoreOp>[_meOp()];
    for (final chat in SampleWorld.chats(_me.account, now)) {
      final last = chat.messages.last;
      final c = chat.conversation.copyWith(
        lastSeq: last.seq,
        lastMessageAt: last.createdAt,
        lastSenderId: last.senderId,
        unread: chat.unread,
        myReadSeq: last.seq - chat.unread,
      );
      _convs[c.id] = c;
      _msgs[c.id] = List.of(chat.messages);
      ops.add(StoreOp.put(T.conversations, c.id, c.toJson()));
      ops.addAll(chat.messages.map(StoreOp.message));
    }
    _notes.addAll(SampleWorld.notes(_me.account, now));
    ops.addAll(_notes.map((n) => StoreOp.put(T.notes, n.note.id, n.toJson())));
    _stories.addAll(SampleWorld.stories(now));
    ops.addAll(_stories.map(StoreOp.story));
    _circles.addAll(SampleWorld.circles());
    ops.addAll(_circles.map((c) => StoreOp.put(T.circles, c.id, c.toJson())));
    _posts.addAll(SampleWorld.posts(_me.account, now));
    ops.addAll(_posts.map(StoreOp.post));
    for (final name in _setNames) {
      _sets[name] = <String>{};
    }
    ops.add(_stateOp());
    await _store.apply(ops);
  }

  void _read(LocalSnapshot snap, Json meRow) {
    _me = Me.fromJson(meRow['value']);
    final state = snap[T.kv].where((r) => r['key'] == 'state').firstOrNull;
    final v = jMap(state?['value']);
    _replyIndex = jInt(v['replyIndex']);
    for (final name in _setNames) {
      _sets[name] = jStrList(v[name]).toSet();
    }
    for (final j in snap[T.conversations]) {
      final c = Conversation.fromJson(j);
      _convs[c.id] = c;
    }
    for (final j in snap[T.messages]) {
      final m = ChatMessage.fromJson(j);
      _msgs.putIfAbsent(m.conversationId, () => []).add(m);
    }
    for (final list in _msgs.values) {
      list.sort((a, b) => a.seq.compareTo(b.seq));
    }
    _notes.addAll(snap[T.notes].map(NoteItem.fromJson));
    _stories.addAll(snap[T.stories].map(Story.fromJson));
    _circles.addAll(snap[T.circles].map(Circle.fromJson));
    _posts.addAll(snap[T.posts].map(CirclePost.fromJson));
    _stickers.addAll(snap[T.stickers].map(Sticker.fromJson));
  }

  StoreOp _meOp() => StoreOp.put(T.kv, 'me', {'key': 'me', 'value': _me.toJson()});

  StoreOp _stateOp() => StoreOp.put(T.kv, 'state', {
        'key': 'state',
        'value': {
          'replyIndex': _replyIndex,
          for (final name in _setNames) name: (_sets[name] ?? const <String>{}).toList(),
        },
      });

  Set<String> _set(String name) => _sets.putIfAbsent(name, () => <String>{});

  /// Saves changes in order, one transaction each. A failed write is
  /// reported in the log and does not stop later ones.
  void _save(List<StoreOp> ops) {
    if (_closed || ops.isEmpty) return;
    _writes = _writes.then((_) => _store.apply(ops)).catchError((Object e) {
      debugPrint('EPISTO: could not save to the on-phone database: $e');
    });
  }

  /// Waits for every pending write (used before closing, and in tests).
  Future<void> flush() => _writes;

  StoreOp _convOp(Conversation c) => StoreOp.put(T.conversations, c.id, c.toJson());

  /// Deletes expired Stories and their files, and gives the sample people
  /// fresh Stories when theirs have all expired.
  Future<void> _housekeeping(DateTime now) async {
    final expired = _stories.where((s) => !s.expiresAt.isAfter(now)).toList();
    if (expired.isNotEmpty) {
      _stories.removeWhere((s) => !s.expiresAt.isAfter(now));
      _save([for (final s in expired) StoreOp.delete(T.stories, s.id)]);
      for (final s in expired) {
        if (s.mediaId != null) await media?.delete(s.mediaId!);
      }
    }
    if (!_stories.any((s) => s.ownerId != 'me')) {
      final fresh = SampleWorld.stories(now);
      _stories.addAll(fresh);
      _save(fresh.map(StoreOp.story).toList());
    }
  }

  // ── Repository basics ───────────────────────────────────────────────────
  @override
  bool get isLocal => true;
  @override
  String get myId => 'me';
  @override
  Stream<RealtimeEvent> get events => _events.stream;
  @override
  ValueListenable<LinkState> get linkState => _link;
  @override
  String mediaUrl(String mediaId) => '';
  @override
  Map<String, String> get mediaHeaders => const {};
  @override
  ImageProvider? mediaImage(String mediaId) => media == null ? null : FileImage(media!.fileOf(mediaId));

  void _emit(String event, Json data) {
    if (!_closed) _events.add(RealtimeEvent(event, data));
  }

  void _later(Duration d, void Function() fn) {
    if (_closed) return;
    late final Timer t;
    t = Timer(d, () {
      _timers.remove(t);
      if (!_closed) fn();
    });
    _timers.add(t);
  }

  PublicAccount _p(String id) => SampleWorld.person(id, _me.account);

  // ── Me & profile ────────────────────────────────────────────────────────
  @override
  Future<Me> me() async => _me;

  @override
  Future<Me> updateProfile({String? displayName, String? bio}) async {
    final a = _me.account;
    _me = _me.copyWith(
      account: displayName == null ? null : PublicAccount(id: a.id, epistoId: a.epistoId, username: a.username, displayName: displayName.trim()),
      bio: bio?.trim(),
    );
    _refreshMyAccount();
    _save([_meOp()]);
    return _me;
  }

  /// Your name appears inside saved conversations, Notes and posts too.
  void _refreshMyAccount() {
    final ops = <StoreOp>[];
    for (final c in _convs.values.toList()) {
      if (!c.members.any((m) => m.account.id == 'me')) continue;
      final members = [
        for (final m in c.members)
          m.account.id == 'me' ? Member(account: _me.account, role: m.role, state: m.state, deliveredSeq: m.deliveredSeq, readSeq: m.readSeq) : m,
      ];
      final next = c.copyWith(members: members);
      _convs[c.id] = next;
      ops.add(_convOp(next));
    }
    for (var i = 0; i < _notes.length; i++) {
      if (_notes[i].isMe) {
        _notes[i] = NoteItem(owner: _me.account, isMe: true, note: _notes[i].note);
        ops.add(StoreOp.put(T.notes, _notes[i].note.id, _notes[i].toJson()));
      }
    }
    _save(ops);
  }

  @override
  Future<List<String>> setInterests(List<String> interests) async {
    _me = _me.copyWith(interests: List.of(interests));
    _save([_meOp()]);
    return interests;
  }

  @override
  Future<Privacy> updatePrivacy(Privacy privacy) async {
    _me = _me.copyWith(privacy: privacy);
    _save([_meOp()]);
    return privacy;
  }

  @override
  Future<List<String>> interestCatalog() async => SampleWorld.interestCatalog;

  @override
  Future<({String url, String epistoId, String username})> invite() async =>
      (url: 'episto://open/u/${_me.account.username}', epistoId: _me.account.epistoId, username: _me.account.username);

  String _relationship(String id) {
    if (id == 'me') return 'self';
    if (_set('blocked').contains(id)) return 'blocked';
    if (_set('connected').contains(id)) return 'connected';
    if (_set('requested').contains(id)) return 'request_sent';
    if (id == 'arjun' && !_set('declined').contains(id)) return 'request_received';
    if (SampleWorld.people.containsKey(id) && !SampleWorld.notConnected.contains(id)) return 'connected';
    return 'none';
  }

  @override
  Future<Profile> profile(String accountId) async {
    final self = accountId == 'me';
    if (!self && !SampleWorld.people.containsKey(accountId)) throw StateError('Profile not found');
    final theirs = SampleWorld.interests[accountId] ?? const <String>[];
    return Profile(
      account: _p(accountId),
      relationship: _relationship(accountId),
      following: false,
      access: 'full',
      bio: self ? _me.bio : (SampleWorld.bios[accountId] ?? ''),
      interests: self ? _me.interests : theirs,
      mutualInterests: self ? const [] : theirs.where(_me.interests.contains).toList(),
      pinnedNote: self ? _notes.where((n) => n.isMe).map((n) => n.note.text).firstOrNull : null,
      connectionCount: self ? (await connections()).length : 12 + accountId.length * 3,
      highlights: const [],
    );
  }

  @override
  Future<Profile> lookup(String handle) async {
    final h = handle.trim().replaceFirst('@', '').toLowerCase();
    if (h == _me.account.username.toLowerCase() || h == _me.account.epistoId.toLowerCase()) return profile('me');
    for (final p in SampleWorld.people.values) {
      if (p.username == h || p.epistoId.toLowerCase() == h) return profile(p.id);
    }
    throw StateError('Nobody on this phone has that username or Episto ID.');
  }

  // ── Chats ───────────────────────────────────────────────────────────────
  Conversation _decorate(Conversation c) {
    final msgs = _msgs[c.id] ?? const <ChatMessage>[];
    final visible = msgs.where((m) => m.isVisible).toList();
    if (visible.isEmpty) return c;
    final last = visible.last;
    return c.copyWith(preview: '${last.senderId == 'me' ? 'You: ' : ''}${last.body.summary}');
  }

  bool _hidden(Conversation c) {
    if (c.isGroup) return false;
    final peer = c.peer('me')?.account.id;
    return peer != null && _set('blocked').contains(peer);
  }

  @override
  Future<List<Conversation>> conversations(String filter) async {
    final list = _convs.values.where((c) {
      if (_hidden(c)) return false;
      if (filter == 'requests') return c.isRequest;
      if (filter == 'all') return true;
      return !c.isRequest;
    }).map(_decorate).toList()
      ..sort((a, b) => (b.lastMessageAt ?? b.createdAt).compareTo(a.lastMessageAt ?? a.createdAt));
    return list;
  }

  @override
  Future<Conversation> conversation(String id) async => _decorate(_convs[id] ?? (throw StateError('This chat is no longer on this phone.')));

  @override
  Future<List<ChatMessage>> messages(String conversationId, {int? before, int? after}) async {
    final all = _msgs[conversationId] ?? const <ChatMessage>[];
    final hits = all.where((m) => (before == null || m.seq < before) && (after == null || m.seq > after)).toList();
    return hits.length <= 50 ? hits : hits.sublist(hits.length - 50);
  }

  @override
  Future<ChatMessage> send(String conversationId, MessageBody body, String clientMsgId) async {
    final c = _convs[conversationId];
    if (c == null) throw StateError('This chat is no longer on this phone.');
    final list = _msgs.putIfAbsent(conversationId, () => []);
    final existing = list.where((m) => m.clientMsgId == clientMsgId).firstOrNull;
    if (existing != null) return existing;
    final m = ChatMessage(
      id: 'm-${DateTime.now().microsecondsSinceEpoch}',
      conversationId: conversationId,
      seq: (list.isEmpty ? 0 : list.last.seq) + 1,
      senderId: 'me',
      clientMsgId: clientMsgId,
      kind: 'application',
      scheme: 'dev-plain-v0',
      body: body,
      createdAt: DateTime.now(),
      deleted: false,
    );
    list.add(m);
    final next = c.copyWith(lastSeq: m.seq, lastMessageAt: m.createdAt, lastSenderId: 'me', myReadSeq: m.seq, unread: 0);
    _convs[conversationId] = next;
    _save([StoreOp.message(m), _convOp(next)]);
    _simulateReply(conversationId, m);
    return m;
  }

  /// Sample people read your message and answer, so chats feel alive. View
  /// once media is opened by them, after which its file is deleted.
  void _simulateReply(String conversationId, ChatMessage sent) {
    final c = _convs[conversationId];
    if (c == null || c.isRequest) return;
    final others = c.members.where((x) => x.account.id != 'me').toList();
    if (others.isEmpty) return;
    final peer = others[math.Random().nextInt(others.length)].account;
    final seq = sent.seq;

    void receipt(int? read) {
      final cc = _convs[conversationId];
      if (cc == null) return;
      final next = cc.copyWith(
        members: [
          for (final m in cc.members)
            m.account.id == 'me' ? m : m.copyWith(deliveredSeq: math.max(m.deliveredSeq, seq), readSeq: read == null ? m.readSeq : math.max(m.readSeq ?? 0, read)),
        ],
      );
      _convs[conversationId] = next;
      _save([_convOp(next)]);
      for (final m in next.members.where((m) => m.account.id != 'me')) {
        _emit('receipt', {'conversationId': conversationId, 'accountId': m.account.id, 'deliveredSeq': m.deliveredSeq, 'readSeq': m.readSeq});
      }
    }

    _later(const Duration(milliseconds: 700), () => receipt(null));
    _later(const Duration(milliseconds: 1500), () => receipt(seq));
    final a = sent.body.attachment;
    if (a != null && a.viewOnce) {
      _later(const Duration(milliseconds: 2600), () => _openViewOnce(conversationId, sent.id));
    }
    _later(const Duration(milliseconds: 1800), () => _emit('typing', {'conversationId': conversationId, 'accountId': peer.id, 'typing': true}));
    _later(const Duration(milliseconds: 3600), () {
      final list = _msgs[conversationId];
      final cc = _convs[conversationId];
      if (list == null || cc == null) return;
      final kind = sent.body.attachment?.kind;
      final MessageBody body;
      if (kind == 'sticker') {
        // A sticker gets a sticker back.
        final name = SampleWorld.stickerReplies[_replyIndex++ % SampleWorld.stickerReplies.length];
        body = MessageBody(
          kind: 'sticker',
          attachment: Attachment(id: 'r-$name-${DateTime.now().microsecondsSinceEpoch}', kind: 'sticker', file: '', name: 'Sticker', mime: '', size: 0, sticker: name),
        );
      } else {
        final pool = kind == null ? SampleWorld.replies : (SampleWorld.mediaReplies[kind] ?? SampleWorld.replies);
        body = MessageBody(kind: 'text', text: pool[_replyIndex++ % pool.length]);
      }
      final reply = ChatMessage(
        id: 'm-${DateTime.now().microsecondsSinceEpoch}',
        conversationId: conversationId,
        seq: list.last.seq + 1,
        senderId: peer.id,
        clientMsgId: 'r-${DateTime.now().microsecondsSinceEpoch}',
        kind: 'application',
        scheme: 'dev-plain-v0',
        body: body,
        createdAt: DateTime.now(),
        deleted: false,
      );
      list.add(reply);
      final next = cc.copyWith(lastSeq: reply.seq, lastMessageAt: reply.createdAt, lastSenderId: peer.id, unread: cc.unread + 1);
      _convs[conversationId] = next;
      _save([StoreOp.message(reply), _convOp(next), _stateOp()]);
      _emit('typing', {'conversationId': conversationId, 'accountId': peer.id, 'typing': false});
      _emit('message.new', reply.toJson());
    });
  }

  Future<void> _openViewOnce(String conversationId, String messageId) async {
    final list = _msgs[conversationId];
    if (list == null) return;
    final i = list.indexWhere((m) => m.id == messageId);
    if (i < 0) return;
    final m = list[i];
    final a = m.body.attachment;
    if (a == null || !a.viewOnce || a.opened) return;
    final next = m.copyWith(body: m.body.withAttachment(a.copyWith(openedAt: DateTime.now())));
    list[i] = next;
    _save([StoreOp.message(next)]);
    await media?.delete(a.file);
    _emit('message.updated', next.toJson());
  }

  @override
  Future<File?> ensureMedia(Attachment a) async {
    final m = media;
    if (m == null || a.isBuiltinSticker) return null;
    final f = m.fileFor(a);
    return await f.exists() ? f : null;
  }

  @override
  Future<void> viewOnceOpened(String conversationId, String messageId) => _openViewOnce(conversationId, messageId);

  @override
  Future<void> receipts(String conversationId, {int? delivered, int? read}) async {
    final c = _convs[conversationId];
    if (c == null || read == null) return;
    final next = c.copyWith(myReadSeq: math.max(c.myReadSeq, read), unread: 0);
    _convs[conversationId] = next;
    _save([_convOp(next)]);
  }

  @override
  Future<void> deleteMessage(String conversationId, String messageId) async {
    final list = _msgs[conversationId];
    if (list == null) return;
    final i = list.indexWhere((m) => m.id == messageId);
    if (i < 0) return;
    final a = list[i].body.attachment;
    list[i] = list[i].copyWith(deleted: true, body: const MessageBody(kind: 'deleted', text: 'This message was deleted'));
    _save([StoreOp.message(list[i])]);
    if (a != null) await media?.delete(a.file);
    _emit('message.deleted', {'conversationId': conversationId, 'messageId': messageId});
  }

  Conversation _newDirect(String accountId) => SampleWorld.conversation(
        'c-$accountId',
        'direct',
        [
          Member(account: _me.account, role: 'member', state: 'active', deliveredSeq: 0, readSeq: 0),
          Member(account: _p(accountId), role: 'member', state: 'active', deliveredSeq: 0, readSeq: 0),
        ],
        createdAt: DateTime.now(),
      );

  @override
  Future<Conversation> openDirect(String accountId) async {
    if (!SampleWorld.people.containsKey(accountId)) throw StateError('Nobody with that account is on this phone.');
    for (final c in _convs.values) {
      if (!c.isGroup && c.peer('me')?.account.id == accountId) return _decorate(c);
    }
    final c = _newDirect(accountId);
    _convs[c.id] = c;
    _msgs[c.id] = [];
    _save([_convOp(c)]);
    return c;
  }

  @override
  Future<Conversation> createGroup(String title, List<String> memberIds) async {
    final id = 'g-${DateTime.now().millisecondsSinceEpoch}';
    final c = SampleWorld.conversation(
      id,
      'group',
      [
        Member(account: _me.account, role: 'owner', state: 'active', deliveredSeq: 0, readSeq: 0),
        for (final m in memberIds.where(SampleWorld.people.containsKey)) Member(account: _p(m), role: 'member', state: 'active', deliveredSeq: 0, readSeq: 0),
      ],
      title: title.trim(),
      myRole: 'owner',
      createdAt: DateTime.now(),
    );
    _convs[id] = c;
    _msgs[id] = [];
    _save([_convOp(c)]);
    return c;
  }

  @override
  Future<void> acceptRequest(String conversationId) async {
    final c = _convs[conversationId];
    if (c == null) return;
    final next = c.copyWith(myState: 'active');
    _convs[conversationId] = next;
    final peer = c.peer('me')?.account.id;
    if (peer != null) _set('connected').add(peer);
    _save([_convOp(next), _stateOp()]);
    _emit('conversation.request_accepted', {'conversationId': conversationId});
  }

  @override
  Future<void> declineRequest(String conversationId) async {
    await _removeConversation(conversationId);
  }

  Future<void> _removeConversation(String conversationId) async {
    _convs.remove(conversationId);
    final msgs = _msgs.remove(conversationId) ?? const <ChatMessage>[];
    _save([StoreOp.delete(T.conversations, conversationId), for (final m in msgs) StoreOp.delete(T.messages, m.id)]);
    for (final m in msgs) {
      final a = m.body.attachment;
      if (a != null) await media?.delete(a.file);
    }
  }

  @override
  Future<void> setArchived(String conversationId, bool archived) async {
    final c = _convs[conversationId];
    if (c == null) return;
    final next = c.copyWith(archived: archived);
    _convs[conversationId] = next;
    _save([_convOp(next)]);
  }

  @override
  void typing(String conversationId, bool typing) {}

  @override
  Future<List<PublicAccount>> connections() async =>
      SampleWorld.people.values.where((p) => _relationship(p.id) == 'connected').toList();

  @override
  Future<Map<String, bool>> presence(List<String> accountIds) async =>
      {for (final id in accountIds) if (_relationship(id) == 'connected') id: SampleWorld.online.contains(id)};

  // ── Stickers ──────────────────────────────────────────────────────────
  @override
  Future<List<Sticker>> stickers() async => _stickers.reversed.toList();

  @override
  Future<Sticker> addSticker(Uint8List png) async {
    final m = media;
    if (m == null) throw StateError('EPISTO can’t keep files on this phone right now.');
    final file = await m.saveSticker(png);
    final s = Sticker(id: 's-${DateTime.now().microsecondsSinceEpoch}', file: file, createdAt: DateTime.now());
    _stickers.add(s);
    _save([StoreOp.put(T.stickers, s.id, s.toJson())]);
    return s;
  }

  @override
  Future<void> deleteSticker(String id) async {
    final i = _stickers.indexWhere((s) => s.id == id);
    if (i < 0) return;
    final s = _stickers.removeAt(i);
    _save([StoreOp.delete(T.stickers, id)]);
    // Messages have their own copies, so sent stickers stay in the chats.
    await media?.delete(s.file);
  }

  // ── Notes ───────────────────────────────────────────────────────────────
  @override
  Future<List<NoteItem>> noteTray() async {
    final mine = _notes.where((n) => n.isMe);
    final theirs = _notes.where((n) => !n.isMe && !_set('blocked').contains(n.owner.id));
    return [...mine, ...theirs];
  }

  @override
  Future<void> postNote(String text, {String audience = 'connections', String? prompt}) async {
    final old = _notes.where((n) => n.isMe).toList();
    _notes.removeWhere((n) => n.isMe);
    final n = NoteItem(
      owner: _me.account,
      isMe: true,
      note: Note(id: 'n-me-${DateTime.now().millisecondsSinceEpoch}', ownerId: 'me', text: text.trim(), prompt: prompt, audience: audience, createdAt: DateTime.now()),
    );
    _notes.insert(0, n);
    _save([for (final o in old) StoreOp.delete(T.notes, o.note.id), StoreOp.put(T.notes, n.note.id, n.toJson())]);
  }

  @override
  Future<void> deleteNote(String id) async {
    _notes.removeWhere((n) => n.note.id == id);
    _save([StoreOp.delete(T.notes, id)]);
  }

  @override
  Future<String> noteReply(String noteId) async {
    final n = _notes.firstWhere((x) => x.note.id == noteId, orElse: () => throw StateError('That Note has gone.'));
    return (await openDirect(n.owner.id)).id;
  }

  // ── Stories ─────────────────────────────────────────────────────────────
  @override
  Future<List<StoryGroup>> storyFeed() async {
    await _housekeeping(DateTime.now());
    final byOwner = <String, List<Story>>{};
    for (final s in _stories) {
      if (s.ownerId != 'me' && _set('blocked').contains(s.ownerId)) continue;
      byOwner.putIfAbsent(s.ownerId, () => []).add(s);
    }
    final groups = <StoryGroup>[];
    for (final e in byOwner.entries) {
      final list = e.value..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      groups.add(StoryGroup(
        owner: _p(e.key),
        isMe: e.key == 'me',
        hasUnseen: e.key != 'me' && list.any((s) => !s.viewed),
        closeFriends: SampleWorld.closeFriends.contains(e.key),
        stories: list,
      ));
    }
    groups.sort((a, b) {
      if (a.isMe != b.isMe) return a.isMe ? -1 : 1;
      if (a.hasUnseen != b.hasUnseen) return a.hasUnseen ? -1 : 1;
      return b.stories.last.createdAt.compareTo(a.stories.last.createdAt);
    });
    return groups;
  }

  void _replaceStory(Story next) {
    final i = _stories.indexWhere((s) => s.id == next.id);
    if (i < 0) return;
    _stories[i] = next;
    _save([StoreOp.story(next)]);
  }

  Story? _story(String id) => _stories.where((s) => s.id == id).firstOrNull;

  @override
  Future<void> markStoryViewed(String id) async {
    final s = _story(id);
    if (s != null && !s.viewed) _replaceStory(s.copyWith(viewed: true));
  }

  @override
  Future<void> reactStory(String id, String emoji) async {
    final s = _story(id);
    if (s != null) _replaceStory(s.copyWith(myReaction: emoji));
  }

  @override
  Future<Story?> votePoll(String id, int option) async {
    final s = _story(id);
    final poll = s?.poll;
    if (s == null || poll == null) return null;
    // Sample tallies, with your vote added.
    final counts = List<int>.generate(poll.options.length, (i) => poll.counts?.elementAtOrNull(i) ?? [23, 12, 7, 4][i % 4]);
    if (poll.myVote == null && option >= 0 && option < counts.length) counts[option] += 1;
    final next = s.copyWith(viewed: true, poll: StoryPoll(question: poll.question, options: poll.options, counts: counts, myVote: poll.myVote ?? option));
    _replaceStory(next);
    return next;
  }

  @override
  Future<String> storyReply(String id) async {
    final s = _story(id);
    if (s == null) throw StateError('That Story has expired.');
    if (s.ownerId == 'me') throw StateError('That is your own Story.');
    return (await openDirect(s.ownerId)).id;
  }

  Future<void> _addMyStory(Story s) async {
    _stories.add(s);
    _save([StoreOp.story(s)]);
  }

  @override
  Future<void> createTextStory({required String text, required String background, required String font, required String audience, required int durationHours}) async {
    final now = DateTime.now();
    await _addMyStory(Story(
      id: 'story-${now.microsecondsSinceEpoch}',
      ownerId: 'me',
      kind: 'text',
      text: text.trim(),
      background: background,
      font: font,
      audience: audience,
      createdAt: now,
      expiresAt: now.add(Duration(hours: durationHours.clamp(1, 24))),
      viewed: true,
      viewCount: 0,
    ));
  }

  @override
  Future<void> createPhotoStory({required Uint8List bytes, required String mime, String? caption, required String audience, required int durationHours}) async {
    final m = media;
    if (m == null) throw StateError('Photo Stories need storage on this phone.');
    final now = DateTime.now();
    final path = await m.saveStoryImage(bytes, mime);
    await _addMyStory(Story(
      id: 'story-${now.microsecondsSinceEpoch}',
      ownerId: 'me',
      kind: 'photo',
      mediaId: path,
      caption: caption?.trim().isEmpty ?? true ? null : caption!.trim(),
      audience: audience,
      createdAt: now,
      expiresAt: now.add(Duration(hours: durationHours.clamp(1, 24))),
      viewed: true,
      viewCount: 0,
    ));
  }

  @override
  Future<List<StoryViewer>> storyViewers(String id) async {
    final s = _story(id);
    if (s == null) return const [];
    // Sample viewers: people who would have seen it by now.
    final minutes = DateTime.now().difference(s.createdAt).inMinutes;
    if (minutes < 1) return const [];
    return [
      StoryViewer(account: _p('meera'), viewedAt: s.createdAt.add(Duration(minutes: math.min(minutes, 2))), reaction: '♥'),
      if (minutes > 4) StoryViewer(account: _p('kai'), viewedAt: s.createdAt.add(Duration(minutes: math.min(minutes, 5)))),
    ];
  }

  @override
  Future<void> deleteStory(String id) async {
    final s = _story(id);
    if (s == null || s.ownerId != 'me') return;
    _stories.removeWhere((x) => x.id == id);
    _save([StoreOp.delete(T.stories, id)]);
    if (s.mediaId != null) await media?.delete(s.mediaId!);
  }

  // ── Discover & people ───────────────────────────────────────────────────
  Person _person(String id, {List<String> reasons = const []}) {
    final theirs = SampleWorld.interests[id] ?? const <String>[];
    return Person(
      account: _p(id),
      bio: SampleWorld.bios[id] ?? '',
      relationship: _relationship(id),
      mutualInterests: theirs.where(_me.interests.contains).toList(),
      reasons: reasons,
    );
  }

  @override
  Future<List<Person>> suggestions({String? interest}) async {
    const pool = ['anaya', 'dev', 'lena', 'arjun', 'sofia'];
    final out = <Person>[];
    for (final id in pool) {
      if (_set('dismissed').contains(id) || _set('blocked').contains(id)) continue;
      final shared = (SampleWorld.interests[id] ?? const <String>[]).where(_me.interests.contains).toList();
      if (interest != null && !(SampleWorld.interests[id] ?? const <String>[]).contains(interest)) continue;
      out.add(_person(id, reasons: [shared.isEmpty ? 'New on EPISTO' : 'You both follow ${shared.join(', ')}']));
    }
    return out;
  }

  @override
  Future<({List<Person> people, List<Circle> circles})> search(String query) async {
    final q = query.trim().toLowerCase().replaceFirst('@', '');
    if (q.isEmpty) return (people: const <Person>[], circles: const <Circle>[]);
    final people = SampleWorld.people.values
        .where((p) => !_set('blocked').contains(p.id))
        .where((p) => p.username.contains(q) || p.displayName.toLowerCase().contains(q) || p.epistoId.toLowerCase() == q)
        .map((p) => _person(p.id))
        .toList();
    final circles = _circles.where((c) => c.name.toLowerCase().contains(q) || c.interests.any((i) => i.toLowerCase().contains(q))).toList();
    return (people: people, circles: circles);
  }

  @override
  Future<String> connect(String accountId) async {
    if (!SampleWorld.people.containsKey(accountId)) throw StateError('Nobody with that account is on this phone.');
    final r = _relationship(accountId);
    if (r == 'connected') return r;
    if (r == 'request_received') {
      await acceptConnection(accountId);
      return 'connected';
    }
    _set('requested').add(accountId);
    _save([_stateOp()]);
    // Sample people accept after a moment.
    _later(const Duration(seconds: 4), () {
      _set('requested').remove(accountId);
      _set('connected').add(accountId);
      _save([_stateOp()]);
      _emit('connection.accepted', {'accountId': accountId});
    });
    return 'request_sent';
  }

  @override
  Future<void> dismiss(String accountId) async {
    _set('dismissed').add(accountId);
    _save([_stateOp()]);
  }

  @override
  Future<List<ConnectionRequest>> incomingRequests() async => [
        if (_relationship('arjun') == 'request_received')
          ConnectionRequest(account: _p('arjun'), at: DateTime.now().subtract(const Duration(hours: 3)), mutualInterests: _person('arjun').mutualInterests),
      ];

  @override
  Future<void> acceptConnection(String accountId) async {
    _set('connected').add(accountId);
    _set('declined').remove(accountId);
    _save([_stateOp()]);
  }

  @override
  Future<void> declineConnection(String accountId) async {
    _set('declined').add(accountId);
    _save([_stateOp()]);
  }

  @override
  Future<void> block(String accountId) async {
    _set('blocked').add(accountId);
    _set('connected').remove(accountId);
    _save([_stateOp()]);
  }

  @override
  Future<void> report(String targetType, String targetId, String reason) async {
    throw StateError('Reports go to an EPISTO server’s moderators. On this phone there is nobody to send them to.');
  }

  // ── Circles ─────────────────────────────────────────────────────────────
  @override
  Future<List<Circle>> myCircles() async => _circles.where((c) => c.isMember).toList();

  @override
  Future<List<Circle>> suggestedCircles({String? interest}) async =>
      _circles.where((c) => !c.isMember && (interest == null || c.interests.contains(interest))).toList();

  @override
  Future<Circle> circle(String id) async =>
      _circles.firstWhere((c) => c.id == id || c.slug == id, orElse: () => throw StateError('That Circle is not on this phone.'));

  void _replaceCircle(Circle next) {
    final i = _circles.indexWhere((c) => c.id == next.id);
    if (i < 0) return;
    _circles[i] = next;
    _save([StoreOp.put(T.circles, next.id, next.toJson())]);
  }

  @override
  Future<Circle> createCircle({required String name, required String description, required String visibility, required List<String> interests}) async {
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final c = Circle(
      id: 'circ-$stamp',
      slug: name.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-'),
      name: name.trim(),
      description: description.trim(),
      visibility: visibility,
      memberCount: 1,
      interests: interests,
      myRole: 'owner',
      myState: 'active',
      channels: [CircleChannel(id: 'ann-$stamp', name: 'announcements', kind: 'announcements'), CircleChannel(id: 'gen-$stamp', name: 'general', kind: 'discussion')],
    );
    _circles.add(c);
    _save([StoreOp.put(T.circles, c.id, c.toJson())]);
    return c;
  }

  @override
  Future<String> joinCircle(String id) async {
    final c = await circle(id);
    if (!c.isMember) _replaceCircle(c.copyWith(memberCount: c.memberCount + 1, myRole: 'member', myState: 'active'));
    return 'active';
  }

  @override
  Future<void> leaveCircle(String id) async {
    final c = await circle(id);
    if (c.isMember) _replaceCircle(c.copyWith(memberCount: math.max(0, c.memberCount - 1), clearMembership: true));
  }

  @override
  Future<List<CirclePost>> posts(String circleId, String channelId) async {
    final list = _posts.where((x) => x.channelId == channelId && !x.deleted).toList()
      ..sort((a, b) {
        if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
        return b.createdAt.compareTo(a.createdAt);
      });
    return list.map(_withMyHeart).toList();
  }

  CirclePost _withMyHeart(CirclePost x) {
    if (!_set('hearts').contains(x.id)) return x;
    final hearts = x.reactions.where((r) => r.emoji == '♥').firstOrNull;
    final others = x.reactions.where((r) => r.emoji != '♥');
    return x.withReactions([...others, Reaction(emoji: '♥', count: (hearts?.count ?? 0) + 1, mine: true)]);
  }

  @override
  Future<CirclePost> createPost(String circleId, String channelId, String body) async {
    final x = CirclePost(
      id: 'post-${DateTime.now().microsecondsSinceEpoch}',
      channelId: channelId,
      author: _me.account,
      body: body.trim(),
      createdAt: DateTime.now(),
      replyCount: 0,
      reactions: const [],
      pinned: false,
      deleted: false,
    );
    _posts.insert(0, x);
    _save([StoreOp.post(x)]);
    return x;
  }

  @override
  Future<void> setHeart(String postId, bool on) async {
    if (on) {
      _set('hearts').add(postId);
    } else {
      _set('hearts').remove(postId);
    }
    _save([_stateOp()]);
  }

  // ── Calls ───────────────────────────────────────────────────────────────
  @override
  Future<List<CallRecord>> callHistory() async => SampleWorld.calls(DateTime.now());

  @override
  Future<CallStart> startCall(String conversationId, String kind) async => const CallStart(
        callId: '',
        mediaConfigured: false,
        message: 'Calls need an EPISTO server with a calling service, and this build does not include the calling client yet. '
            'On this phone the people are samples, so there is nobody to call.',
      );

  // ── Account & security ──────────────────────────────────────────────────
  @override
  Future<List<SessionInfo>> sessions() async =>
      [SessionInfo(id: 'this-phone', deviceName: 'This phone', platform: Platform.isAndroid ? 'android' : Platform.operatingSystem, lastSeenAt: DateTime.now(), current: true)];

  @override
  Future<void> revokeSession(String id) async {}

  @override
  Future<List<DeviceInfo>> devices() async => [
        DeviceInfo(
          id: 'this-phone',
          name: 'This phone',
          platform: Platform.isAndroid ? 'android' : Platform.operatingSystem,
          lastSeenAt: DateTime.now(),
          current: true,
          hasIdentityKey: false,
        ),
      ];

  @override
  Future<void> revokeDevice(String id) async {}

  @override
  Future<List<PasskeyInfo>> passkeys() async => const [];

  @override
  Future<List<String>?> addPasskey() async =>
      throw StateError('Passkeys belong to an account on an EPISTO server. Connect a server to create one.');

  @override
  Future<List<String>> regenerateRecoveryCodes() async =>
      throw StateError('Recovery codes belong to an account on an EPISTO server.');

  @override
  Future<int> recoveryCodesRemaining() async => 0;

  /// A JSON copy of everything EPISTO keeps on this phone (media files are
  /// listed, not included).
  @override
  Future<String> exportData() async {
    final out = {
      'exportedAt': DateTime.now().toIso8601String(),
      'mode': 'on this phone (sample people)',
      'profile': _me.toJson(),
      'conversations': [
        for (final c in _convs.values)
          {
            ...c.toJson(),
            'messages': [
              for (final m in _msgs[c.id] ?? const <ChatMessage>[])
                {
                  'from': m.senderId,
                  'at': m.createdAt.toIso8601String(),
                  if (m.deleted) 'deleted': true else ...m.body.toJson(),
                },
            ],
          },
      ],
      'notes': [for (final n in _notes.where((n) => n.isMe)) n.note.toJson()],
      'stories': [for (final s in _stories.where((s) => s.ownerId == 'me')) s.toJson()],
      'circles': [for (final c in _circles.where((c) => c.isMember)) c.toJson()],
      'stickers': [for (final s in _stickers) s.toJson()],
    };
    return const JsonEncoder.withIndent('  ').convert(out);
  }

  @override
  Future<void> deleteAccount(String confirmUsername) async {
    if (confirmUsername.trim().replaceFirst('@', '') != _me.account.username) {
      throw StateError('Type your username to confirm.');
    }
    await erase();
  }

  /// Deletes everything EPISTO keeps on this phone: the database and every
  /// media file.
  Future<void> erase() async {
    _cancelTimers();
    await _writes;
    _closed = true;
    await _store.erase();
    await media?.eraseAll();
  }

  void _cancelTimers() {
    for (final t in _timers.toList()) {
      t.cancel();
    }
    _timers.clear();
  }

  @override
  Future<void> signOut() async {}

  @override
  Future<void> dispose() async {
    _cancelTimers();
    await _writes;
    final wasClosed = _closed;
    _closed = true;
    await _events.close();
    _link.dispose();
    if (!wasClosed) await _store.close();
  }
}

/// A new permanent-looking Episto ID: EPI-XXXX-XXXX (Crockford base 32).
String newEpistoId() {
  const alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  final r = math.Random.secure();
  String part() => List.generate(4, (_) => alphabet[r.nextInt(alphabet.length)]).join();
  return 'EPI-${part()}-${part()}';
}
