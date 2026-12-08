import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'models.dart';
import 'realtime.dart';
import 'repository.dart';

/// Sample data that lives only on this phone, so the app can be explored
/// before a server is deployed. The UI always shows a "Demo mode" banner and
/// nothing here is sent anywhere.
class DemoRepository implements Repository {
  DemoRepository() {
    _seed();
  }

  final _events = StreamController<RealtimeEvent>.broadcast();
  final _link = ValueNotifier<LinkState>(LinkState.online);
  final List<Timer> _timers = [];
  int _replyIndex = 0;

  static const _me = PublicAccount(id: 'me', epistoId: 'EPI-82K9-X7P4', username: 'harry', displayName: 'Harry');
  static const _people = {
    'meera': PublicAccount(id: 'meera', epistoId: 'EPI-4MRA-P1LL', username: 'meera.p', displayName: 'Meera Pillai'),
    'kai': PublicAccount(id: 'kai', epistoId: 'EPI-K41L-1N00', username: 'kailin', displayName: 'Kai Lin'),
    'rohan': PublicAccount(id: 'rohan', epistoId: 'EPI-R0HA-NDA5', username: 'rohan.d', displayName: 'Rohan Das'),
    'anaya': PublicAccount(id: 'anaya', epistoId: 'EPI-ANYA-M3N0', username: 'anaya.m', displayName: 'Anaya Menon'),
    'sofia': PublicAccount(id: 'sofia', epistoId: 'EPI-S0F1-AREY', username: 'sofiar', displayName: 'Sofia Reyes'),
    'dev': PublicAccount(id: 'dev', epistoId: 'EPI-DEVN-A1R0', username: 'devplays', displayName: 'Dev Nair'),
    'lena': PublicAccount(id: 'lena', epistoId: 'EPI-1ENA-PARK', username: 'lenaparks', displayName: 'Lena Park'),
    'arjun': PublicAccount(id: 'arjun', epistoId: 'EPI-ARJN-RA00', username: 'arjun.reads', displayName: 'Arjun Rao'),
  };
  static const online = {'meera', 'kai', 'anaya'};

  Me _meState = Me(
    account: _me,
    bio: 'Words, music and long walks. Slow replies, kind ones.',
    privacy: const Privacy(),
    interests: const ['Literature', 'Music', 'Writing', 'Technology', 'Design'],
    deviceId: 'demo-device',
    scope: 'full',
  );

  final Map<String, Conversation> _convs = {};
  final Map<String, List<ChatMessage>> _msgs = {};
  final List<NoteItem> _notes = [];
  final List<StoryGroup> _stories = [];
  final List<Circle> _circles = [];
  final Map<String, List<CirclePost>> _posts = {};
  final Set<String> _requested = {};
  final Set<String> _hearts = {};

  PublicAccount _p(String id) => id == 'me' ? _me : (_people[id] ?? _me);

  DateTime _ago(Duration d) => DateTime.now().subtract(d);

  void _seed() {
    Member m(String id, {String role = 'member', int seq = 0}) => Member(account: _p(id), role: role, state: 'active', deliveredSeq: seq, readSeq: seq);

    Conversation conv(String id, String type, List<Member> members, {String? title, int unread = 0, String state = 'active'}) => Conversation(
          id: id,
          type: type,
          title: title,
          description: '',
          lastSeq: 0,
          lastMessageAt: null,
          lastSenderId: null,
          unread: unread,
          members: members,
          myRole: type == 'group' ? 'owner' : 'member',
          myState: state,
          myReadSeq: 0,
          archived: false,
          mutedUntil: null,
          disappearSeconds: null,
          createdAt: _ago(const Duration(days: 30)),
        );

    void thread(String convId, List<(String, String, Duration)> lines) {
      final list = <ChatMessage>[];
      for (var i = 0; i < lines.length; i++) {
        final (from, text, ago) = lines[i];
        list.add(ChatMessage(
          id: '$convId-$i',
          conversationId: convId,
          seq: i + 1,
          senderId: from,
          clientMsgId: 'seed$convId$i',
          kind: 'application',
          scheme: 'dev-plain-v0',
          body: MessageBody(kind: 'text', text: text),
          createdAt: _ago(ago),
          deleted: false,
        ));
      }
      _msgs[convId] = list;
    }

    _convs['c-meera'] = conv('c-meera', 'direct', [m('me', seq: 6), m('meera', seq: 4)], unread: 2);
    thread('c-meera', [
      ('meera', 'Are you coming to the reading on Friday?', const Duration(minutes: 52)),
      ('me', 'Yes! Bringing Kai too.', const Duration(minutes: 51)),
      ('meera', 'Perfect. I’ll save two seats near the window.', const Duration(minutes: 50)),
      ('me', 'You’re the best.', const Duration(minutes: 49)),
      ('meera', 'The beach this morning was unreal.', const Duration(minutes: 3)),
      ('meera', 'Sending the photos tonight.', const Duration(minutes: 2)),
    ]);
    _convs['c-night'] = conv('c-night', 'group', [m('me', role: 'owner', seq: 3), m('anaya', role: 'admin', seq: 3), m('meera', seq: 3), m('dev', seq: 2)], title: 'Night Readers', unread: 5);
    thread('c-night', [
      ('anaya', 'Mrs Dalloway this month. Who’s in?', const Duration(hours: 5)),
      ('dev', 'In. The Penguin edition has great footnotes.', const Duration(hours: 4)),
      ('me', 'In!', const Duration(hours: 3)),
      ('anaya', 'Chapter six tonight?', const Duration(minutes: 40)),
    ]);
    _convs['c-rohan'] = conv('c-rohan', 'direct', [m('me', seq: 2), m('rohan', seq: 2)]);
    thread('c-rohan', [
      ('rohan', 'Back in Kochi for the week', const Duration(hours: 3)),
      ('me', 'Tea at the usual place?', const Duration(hours: 2)),
    ]);
    _convs['c-kai'] = conv('c-kai', 'direct', [m('me', seq: 3), m('kai', seq: 3)]);
    thread('c-kai', [
      ('kai', 'Exam week. Wish me luck', const Duration(days: 1, hours: 2)),
      ('me', 'You’ve got this. See you Saturday', const Duration(days: 1)),
    ]);
    _convs['c-sofia'] = conv('c-sofia', 'direct', [m('me'), m('sofia', seq: 1)], state: 'request', unread: 1);
    thread('c-sofia', [('sofia', 'Hi! Loved your post in Night Readers.', const Duration(minutes: 20))]);

    for (final id in _convs.keys.toList()) {
      final msgs = _msgs[id]!;
      final last = msgs.last;
      _convs[id] = _convs[id]!.copyWith(lastSeq: last.seq, lastMessageAt: last.createdAt, lastSenderId: last.senderId, myReadSeq: last.seq - _convs[id]!.unread);
    }

    NoteItem note(String id, String text, {String? prompt, Duration ago = const Duration(hours: 1)}) => NoteItem(
          owner: _p(id),
          isMe: id == 'me',
          note: Note(id: 'n-$id', ownerId: id, text: text, prompt: prompt, audience: 'connections', createdAt: _ago(ago)),
        );
    _notes.addAll([
      note('meera', 'Reading Rilke', prompt: 'reading'),
      note('kai', 'Exam week'),
      note('rohan', 'Back in Kochi', ago: const Duration(hours: 5)),
      note('anaya', 'Woolf, again', prompt: 'reading', ago: const Duration(hours: 7)),
    ]);

    Story story(String owner, String id, String text, String bg, {String font = 'serif', Duration ago = const Duration(hours: 2), StoryPoll? poll, bool viewed = false}) => Story(
          id: id,
          ownerId: owner,
          kind: 'text',
          text: text,
          background: bg,
          font: font,
          audience: 'shared',
          createdAt: _ago(ago),
          expiresAt: _ago(ago).add(const Duration(hours: 24)),
          viewed: viewed,
          poll: poll,
        );
    _stories.addAll([
      StoryGroup(owner: _p('meera'), isMe: false, hasUnseen: true, closeFriends: true, stories: [
        story('meera', 's1', 'Low tide, high spirits.', 'dusk'),
        story('meera', 's2', 'Finished the book. The last page made me call my sister.', 'ink', ago: const Duration(hours: 1)),
        story('meera', 's3', 'Swim before sunrise?', 'moss', font: 'sans', ago: const Duration(minutes: 12), poll: const StoryPoll(question: 'Swim before sunrise?', options: ['Yes, obviously', 'Coffee first'])),
      ]),
      StoryGroup(owner: _p('kai'), isMe: false, hasUnseen: true, closeFriends: false, stories: [
        story('kai', 's4', 'Library, hour six. Send snacks.', 'sand', font: 'sans', ago: const Duration(hours: 4)),
      ]),
      StoryGroup(owner: _p('anaya'), isMe: false, hasUnseen: false, closeFriends: false, stories: [
        story('anaya', 's5', '“Life; London; this moment of June.”', 'ivory', viewed: true, ago: const Duration(hours: 9)),
      ]),
    ]);

    _circles.addAll([
      Circle(
        id: 'circ-night',
        slug: 'night-readers',
        name: 'Night Readers',
        description: 'Slow books, read together. One novel a month, a voice room on Fridays.',
        visibility: 'public',
        memberCount: 1284,
        interests: const ['Literature'],
        myRole: 'member',
        myState: 'active',
        channels: const [
          CircleChannel(id: 'ch-ann', name: 'announcements', kind: 'announcements'),
          CircleChannel(id: 'ch-gen', name: 'general', kind: 'discussion'),
        ],
      ),
      Circle(
        id: 'circ-film',
        slug: 'film-grain-club',
        name: 'Film Grain Club',
        description: 'Analog photography and the films that shaped it.',
        visibility: 'public',
        memberCount: 642,
        interests: const ['Film', 'Photography'],
        channels: const [CircleChannel(id: 'ch-film', name: 'general', kind: 'discussion')],
        reasons: const ['Matches your interest in Film'],
      ),
    ]);
    CirclePost post(String id, String channel, String author, String body, Duration ago, {int replies = 0, int hearts = 0, bool pinned = false}) => CirclePost(
          id: id,
          channelId: channel,
          author: _p(author),
          body: body,
          createdAt: _ago(ago),
          replyCount: replies,
          reactions: hearts == 0 ? const [] : [Reaction(emoji: '♥', count: hearts, mine: false)],
          pinned: pinned,
          deleted: false,
        );
    _posts['ch-ann'] = [
      post('p1', 'ch-ann', 'anaya', 'This month we read Mrs Dalloway. Friday’s voice room covers the first half — spoilers welcome after 8.', const Duration(hours: 2), replies: 18, hearts: 42, pinned: true),
    ];
    _posts['ch-gen'] = [
      post('p2', 'ch-gen', 'dev', 'Anyone else reading the Penguin edition? The footnotes are a second book.', const Duration(minutes: 20), replies: 6, hearts: 9),
      post('p3', 'ch-gen', 'lena', 'Started a shared reading list — add anything you loved this year.', const Duration(hours: 1), replies: 11, hearts: 15),
    ];
  }

  void _later(Duration d, void Function() fn) => _timers.add(Timer(d, fn));

  @override
  bool get isDemo => true;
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

  // ── Me & profile ──────────────────────────────────────────────────────
  @override
  Future<Me> me() async => _meState;

  @override
  Future<Me> updateProfile({String? displayName, String? bio}) async {
    _meState = _meState.copyWith(
      account: displayName == null ? null : PublicAccount(id: _me.id, epistoId: _me.epistoId, username: _me.username, displayName: displayName),
      bio: bio,
    );
    return _meState;
  }

  @override
  Future<List<String>> setInterests(List<String> interests) async {
    _meState = _meState.copyWith(interests: interests);
    return interests;
  }

  @override
  Future<Privacy> updatePrivacy(Privacy privacy) async {
    _meState = _meState.copyWith(privacy: privacy);
    return privacy;
  }

  @override
  Future<List<String>> interestCatalog() async => const [
        'Literature', 'Music', 'Technology', 'Art', 'Photography', 'Film', 'Gaming', 'Education', 'Science',
        'Travel', 'Writing', 'Design', 'Sports', 'Food', 'Nature', 'Fashion', 'Languages', 'Wellbeing',
      ];

  @override
  Future<({String url, String epistoId, String username})> invite() async =>
      (url: 'https://episto.example/u/harry', epistoId: _me.epistoId, username: _me.username);

  @override
  Future<Profile> profile(String accountId) async {
    final a = _p(accountId);
    final self = accountId == 'me';
    return Profile(
      account: a,
      relationship: self ? 'self' : (_requested.contains(accountId) ? 'request_sent' : (_people.containsKey(accountId) && accountId != 'sofia' ? 'connected' : 'none')),
      following: false,
      access: 'full',
      bio: self ? _meState.bio : 'Reader, walker, occasional poet.',
      interests: self ? _meState.interests : const ['Literature', 'Music', 'Film'],
      mutualInterests: self ? const [] : const ['Literature', 'Music'],
      pinnedNote: self ? 'Learning to listen more than I speak.' : null,
      connectionCount: 48,
      highlights: const [],
    );
  }

  @override
  Future<Profile> lookup(String handle) async {
    final h = handle.replaceFirst('@', '').toLowerCase();
    for (final p in _people.values) {
      if (p.username == h || p.epistoId.toLowerCase() == h) return profile(p.id);
    }
    if (h == 'harry' || h == _me.epistoId.toLowerCase()) return profile('me');
    throw StateError('Profile not found');
  }

  // ── Chats ─────────────────────────────────────────────────────────────
  Conversation _decorate(Conversation c) {
    final msgs = _msgs[c.id] ?? const [];
    if (msgs.isEmpty) return c;
    final last = msgs.last;
    return c.copyWith(preview: '${last.senderId == 'me' ? 'You: ' : ''}${last.body.text}');
  }

  @override
  Future<List<Conversation>> conversations(String filter) async {
    final list = _convs.values.where((c) {
      if (filter == 'requests') return c.isRequest;
      if (filter == 'all') return true;
      return !c.isRequest;
    }).map(_decorate).toList()
      ..sort((a, b) => (b.lastMessageAt ?? b.createdAt).compareTo(a.lastMessageAt ?? a.createdAt));
    return list;
  }

  @override
  Future<Conversation> conversation(String id) async => _decorate(_convs[id] ?? (throw StateError('Conversation not found')));

  @override
  Future<List<ChatMessage>> messages(String conversationId, {int? before, int? after}) async {
    final all = _msgs[conversationId] ?? const <ChatMessage>[];
    return all.where((m) => (before == null || m.seq < before) && (after == null || m.seq > after)).toList();
  }

  @override
  Future<ChatMessage> send(String conversationId, MessageBody body, String clientMsgId) async {
    final list = _msgs.putIfAbsent(conversationId, () => []);
    final existing = list.where((m) => m.clientMsgId == clientMsgId);
    if (existing.isNotEmpty) return existing.first;
    final m = ChatMessage(
      id: 'local-${DateTime.now().microsecondsSinceEpoch}',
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
    final c = _convs[conversationId];
    if (c != null) _convs[conversationId] = c.copyWith(lastSeq: m.seq, lastMessageAt: m.createdAt, lastSenderId: 'me', myReadSeq: m.seq, unread: 0);
    _simulateReply(conversationId, m.seq);
    return m;
  }

  void _simulateReply(String conversationId, int seq) {
    final c = _convs[conversationId];
    if (c == null || c.isRequest) return;
    final peer = c.isGroup ? c.members.firstWhere((x) => x.account.id != 'me').account : c.peer('me')!.account;
    _later(const Duration(milliseconds: 700), () => _events.add(RealtimeEvent('receipt', {'conversationId': conversationId, 'accountId': peer.id, 'deliveredSeq': seq, 'readSeq': null})));
    _later(const Duration(milliseconds: 1500), () => _events.add(RealtimeEvent('receipt', {'conversationId': conversationId, 'accountId': peer.id, 'deliveredSeq': seq, 'readSeq': seq})));
    _later(const Duration(milliseconds: 1800), () => _events.add(RealtimeEvent('typing', {'conversationId': conversationId, 'accountId': peer.id, 'typing': true})));
    _later(const Duration(milliseconds: 3600), () {
      const replies = ['Ha, yes!', 'Tell me everything on Friday.', 'Okay — sending the rest tonight.', 'Same here. Talk soon?'];
      final list = _msgs[conversationId]!;
      final reply = ChatMessage(
        id: 'local-r-${DateTime.now().microsecondsSinceEpoch}',
        conversationId: conversationId,
        seq: list.last.seq + 1,
        senderId: peer.id,
        clientMsgId: 'reply${DateTime.now().microsecondsSinceEpoch}',
        kind: 'application',
        scheme: 'dev-plain-v0',
        body: MessageBody(kind: 'text', text: replies[_replyIndex++ % replies.length]),
        createdAt: DateTime.now(),
        deleted: false,
      );
      list.add(reply);
      final cc = _convs[conversationId]!;
      _convs[conversationId] = cc.copyWith(lastSeq: reply.seq, lastMessageAt: reply.createdAt, lastSenderId: peer.id);
      _events.add(RealtimeEvent('typing', {'conversationId': conversationId, 'accountId': peer.id, 'typing': false}));
      _events.add(RealtimeEvent('message.new', {
        'id': reply.id,
        'conversationId': conversationId,
        'seq': reply.seq,
        'senderId': reply.senderId,
        'clientMsgId': reply.clientMsgId,
        'kind': 'application',
        'scheme': 'dev-plain-v0',
        'ciphertext': reply.body.encode(),
        'deleted': false,
        'createdAt': reply.createdAt.millisecondsSinceEpoch,
      }));
    });
  }

  @override
  Future<void> receipts(String conversationId, {int? delivered, int? read}) async {
    final c = _convs[conversationId];
    if (c != null && read != null) _convs[conversationId] = c.copyWith(myReadSeq: read, unread: 0);
  }

  @override
  Future<void> deleteMessage(String conversationId, String messageId) async {
    final list = _msgs[conversationId];
    if (list == null) return;
    final i = list.indexWhere((m) => m.id == messageId);
    if (i >= 0) list[i] = list[i].copyWith(deleted: true, body: const MessageBody(kind: 'deleted', text: 'This message was deleted'));
  }

  @override
  Future<Conversation> openDirect(String accountId) async {
    for (final c in _convs.values) {
      if (!c.isGroup && c.peer('me')?.account.id == accountId) return _decorate(c);
    }
    final id = 'c-$accountId';
    final c = Conversation(
      id: id,
      type: 'direct',
      title: null,
      description: '',
      lastSeq: 0,
      lastMessageAt: null,
      lastSenderId: null,
      unread: 0,
      members: [
        Member(account: _me, role: 'member', state: 'active', deliveredSeq: 0, readSeq: 0),
        Member(account: _p(accountId), role: 'member', state: 'active', deliveredSeq: 0, readSeq: 0),
      ],
      myRole: 'member',
      myState: 'active',
      myReadSeq: 0,
      archived: false,
      mutedUntil: null,
      disappearSeconds: null,
      createdAt: DateTime.now(),
    );
    _convs[id] = c;
    _msgs[id] = [];
    return c;
  }

  @override
  Future<Conversation> createGroup(String title, List<String> memberIds) async {
    final id = 'g-${DateTime.now().millisecondsSinceEpoch}';
    final c = Conversation(
      id: id,
      type: 'group',
      title: title,
      description: '',
      lastSeq: 0,
      lastMessageAt: null,
      lastSenderId: null,
      unread: 0,
      members: [
        Member(account: _me, role: 'owner', state: 'active', deliveredSeq: 0, readSeq: 0),
        for (final m in memberIds) Member(account: _p(m), role: 'member', state: 'active', deliveredSeq: 0, readSeq: 0),
      ],
      myRole: 'owner',
      myState: 'active',
      myReadSeq: 0,
      archived: false,
      mutedUntil: null,
      disappearSeconds: null,
      createdAt: DateTime.now(),
    );
    _convs[id] = c;
    _msgs[id] = [];
    return c;
  }

  @override
  Future<void> acceptRequest(String conversationId) async {
    final c = _convs[conversationId];
    if (c != null) _convs[conversationId] = c.copyWith(myState: 'active');
  }

  @override
  Future<void> declineRequest(String conversationId) async {
    _convs.remove(conversationId);
  }

  @override
  Future<void> setArchived(String conversationId, bool archived) async {}

  @override
  void typing(String conversationId, bool typing) {}

  @override
  Future<List<PublicAccount>> connections() async => _people.values.where((p) => p.id != 'sofia').toList();

  @override
  Future<Map<String, bool>> presence(List<String> accountIds) async => {for (final id in accountIds) id: online.contains(id)};

  // ── Notes ─────────────────────────────────────────────────────────────
  @override
  Future<List<NoteItem>> noteTray() async => List.of(_notes);

  @override
  Future<void> postNote(String text, {String audience = 'connections', String? prompt}) async {
    _notes.removeWhere((n) => n.isMe);
    _notes.insert(0, NoteItem(owner: _meState.account, isMe: true, note: Note(id: 'n-me', ownerId: 'me', text: text, prompt: prompt, audience: audience, createdAt: DateTime.now())));
  }

  @override
  Future<void> deleteNote(String id) async {
    _notes.removeWhere((n) => n.note.id == id);
  }

  @override
  Future<String> noteReply(String noteId) async {
    final n = _notes.firstWhere((x) => x.note.id == noteId);
    return (await openDirect(n.owner.id)).id;
  }

  // ── Stories ───────────────────────────────────────────────────────────
  @override
  Future<List<StoryGroup>> storyFeed() async => List.of(_stories);

  @override
  Future<void> markStoryViewed(String id) async {}

  @override
  Future<void> reactStory(String id, String emoji) async {}

  @override
  Future<Story?> votePoll(String id, int option) async {
    for (final g in _stories) {
      for (final s in g.stories) {
        if (s.id == id && s.poll != null) {
          final counts = [64, 36];
          return Story(
            id: s.id,
            ownerId: s.ownerId,
            kind: s.kind,
            text: s.text,
            background: s.background,
            font: s.font,
            audience: s.audience,
            createdAt: s.createdAt,
            expiresAt: s.expiresAt,
            viewed: true,
            poll: StoryPoll(question: s.poll!.question, options: s.poll!.options, counts: counts, myVote: option),
          );
        }
      }
    }
    return null;
  }

  @override
  Future<String> storyReply(String id) async {
    for (final g in _stories) {
      if (g.stories.any((s) => s.id == id)) return (await openDirect(g.owner.id)).id;
    }
    throw StateError('Story not found');
  }

  @override
  Future<void> createTextStory({required String text, required String background, required String font, required String audience, required int durationHours}) async {
    final s = Story(
      id: 'mine-${DateTime.now().millisecondsSinceEpoch}',
      ownerId: 'me',
      kind: 'text',
      text: text,
      background: background,
      font: font,
      audience: audience,
      createdAt: DateTime.now(),
      expiresAt: DateTime.now().add(Duration(hours: durationHours)),
      viewed: true,
      viewCount: 0,
    );
    final i = _stories.indexWhere((g) => g.isMe);
    if (i >= 0) {
      final g = _stories[i];
      _stories[i] = StoryGroup(owner: g.owner, isMe: true, hasUnseen: false, closeFriends: false, stories: [...g.stories, s]);
    } else {
      _stories.insert(0, StoryGroup(owner: _meState.account, isMe: true, hasUnseen: false, closeFriends: false, stories: [s]));
    }
  }

  @override
  Future<void> createPhotoStory({required Uint8List bytes, required String mime, String? caption, required String audience, required int durationHours}) async {
    throw StateError('Photo Stories need a server: demo mode keeps nothing but text.');
  }

  @override
  Future<List<StoryViewer>> storyViewers(String id) async => [
        StoryViewer(account: _p('meera'), viewedAt: _ago(const Duration(minutes: 5)), reaction: '♥'),
        StoryViewer(account: _p('kai'), viewedAt: _ago(const Duration(minutes: 9))),
      ];

  @override
  Future<void> deleteStory(String id) async {
    for (var i = 0; i < _stories.length; i++) {
      final g = _stories[i];
      if (!g.isMe) continue;
      final rest = g.stories.where((s) => s.id != id).toList();
      if (rest.isEmpty) {
        _stories.removeAt(i);
      } else {
        _stories[i] = StoryGroup(owner: g.owner, isMe: true, hasUnseen: false, closeFriends: false, stories: rest);
      }
      return;
    }
  }

  // ── Discover & people ─────────────────────────────────────────────────
  List<Person> get _suggested => [
        Person(account: _p('anaya'), bio: 'Moderator of Night Readers.', relationship: 'none', mutualInterests: const ['Literature', 'Writing'], reasons: const ['You both follow Literature, Writing', '2 mutual connections']),
        Person(account: _p('dev'), bio: 'Sound and code.', relationship: 'none', mutualInterests: const ['Music', 'Technology'], reasons: const ['You both follow Music, Technology']),
        Person(account: _p('lena'), bio: 'Film photography.', relationship: 'none', mutualInterests: const ['Design'], reasons: const ['You both follow Design']),
        Person(account: _p('arjun'), bio: 'Reads on trains.', relationship: 'none', mutualInterests: const ['Literature'], reasons: const ['You both follow Literature']),
      ].map((p) => _requested.contains(p.account.id) ? p.withRelationship('request_sent') : p).toList();

  @override
  Future<List<Person>> suggestions({String? interest}) async =>
      interest == null ? _suggested : _suggested.where((p) => p.mutualInterests.contains(interest)).toList();

  @override
  Future<({List<Person> people, List<Circle> circles})> search(String query) async {
    final q = query.toLowerCase().replaceFirst('@', '');
    final people = _people.values
        .where((p) => p.username.contains(q) || p.displayName.toLowerCase().contains(q) || p.epistoId.toLowerCase() == q)
        .map((p) => Person(account: p, relationship: _requested.contains(p.id) ? 'request_sent' : 'none'))
        .toList();
    final circles = _circles.where((c) => c.name.toLowerCase().contains(q)).toList();
    return (people: people, circles: circles);
  }

  @override
  Future<String> connect(String accountId) async {
    _requested.add(accountId);
    return 'request_sent';
  }

  @override
  Future<void> dismiss(String accountId) async {}

  @override
  Future<List<ConnectionRequest>> incomingRequests() async => [
        ConnectionRequest(account: _p('arjun'), at: _ago(const Duration(hours: 3)), mutualInterests: const ['Literature']),
      ];

  @override
  Future<void> acceptConnection(String accountId) async {}

  @override
  Future<void> declineConnection(String accountId) async {}

  @override
  Future<void> block(String accountId) async {}

  @override
  Future<void> report(String targetType, String targetId, String reason) async {}

  // ── Circles ───────────────────────────────────────────────────────────
  @override
  Future<List<Circle>> myCircles() async => _circles.where((c) => c.isMember).toList();

  @override
  Future<List<Circle>> suggestedCircles({String? interest}) async => _circles.where((c) => !c.isMember).toList();

  @override
  Future<Circle> circle(String id) async => _circles.firstWhere((c) => c.id == id || c.slug == id);

  @override
  Future<Circle> createCircle({required String name, required String description, required String visibility, required List<String> interests}) async {
    final c = Circle(
      id: 'circ-${DateTime.now().millisecondsSinceEpoch}',
      slug: name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-'),
      name: name,
      description: description,
      visibility: visibility,
      memberCount: 1,
      interests: interests,
      myRole: 'owner',
      myState: 'active',
      channels: const [CircleChannel(id: 'new-ann', name: 'announcements', kind: 'announcements'), CircleChannel(id: 'new-gen', name: 'general', kind: 'discussion')],
    );
    _circles.add(c);
    return c;
  }

  @override
  Future<String> joinCircle(String id) async {
    final i = _circles.indexWhere((c) => c.id == id);
    if (i >= 0) {
      final c = _circles[i];
      _circles[i] = Circle(
        id: c.id, slug: c.slug, name: c.name, description: c.description, visibility: c.visibility, memberCount: c.memberCount + 1,
        interests: c.interests, myRole: 'member', myState: 'active', channels: c.channels,
      );
    }
    return 'active';
  }

  @override
  Future<void> leaveCircle(String id) async {}

  @override
  Future<List<CirclePost>> posts(String circleId, String channelId) async => List.of(_posts[channelId] ?? const <CirclePost>[]);

  @override
  Future<CirclePost> createPost(String circleId, String channelId, String body) async {
    final p = CirclePost(id: 'post-${DateTime.now().millisecondsSinceEpoch}', channelId: channelId, author: _meState.account, body: body, createdAt: DateTime.now(), replyCount: 0, reactions: const [], pinned: false, deleted: false);
    _posts.putIfAbsent(channelId, () => []).insert(0, p);
    return p;
  }

  @override
  Future<void> setHeart(String postId, bool on) async {
    if (on) {
      _hearts.add(postId);
    } else {
      _hearts.remove(postId);
    }
  }

  // ── Calls ─────────────────────────────────────────────────────────────
  @override
  Future<List<CallRecord>> callHistory() async => [
        CallRecord(id: 'call1', conversationId: 'c-meera', kind: 'video', state: 'ended', createdAt: _ago(const Duration(hours: 20)), initiatorId: 'meera', missed: false),
        CallRecord(id: 'call2', conversationId: 'c-kai', kind: 'voice', state: 'ended', createdAt: _ago(const Duration(days: 2)), initiatorId: 'kai', missed: true),
      ];

  @override
  Future<CallStart> startCall(String conversationId, String kind) async =>
      const CallStart(callId: '', mediaConfigured: false, message: 'Calls are not available in demo mode, and this build does not include the calling client yet.');

  // ── Account & security ────────────────────────────────────────────────
  @override
  Future<List<SessionInfo>> sessions() async => [SessionInfo(id: 's-this', deviceName: 'This phone (demo)', platform: 'android', lastSeenAt: DateTime.now(), current: true)];

  @override
  Future<void> revokeSession(String id) async {}

  @override
  Future<List<DeviceInfo>> devices() async => [DeviceInfo(id: 'demo-device', name: 'This phone (demo)', platform: 'android', lastSeenAt: DateTime.now(), current: true, hasIdentityKey: false)];

  @override
  Future<void> revokeDevice(String id) async {}

  @override
  Future<List<PasskeyInfo>> passkeys() async => const [];

  @override
  Future<List<String>?> addPasskey() async => throw StateError('Passkeys need a server. Demo mode has no account.');

  @override
  Future<List<String>> regenerateRecoveryCodes() async => throw StateError('Recovery codes need a server account.');

  @override
  Future<int> recoveryCodesRemaining() async => 0;

  @override
  Future<String> exportData() async => '{"note": "Demo mode has no server data to export."}';

  @override
  Future<void> deleteAccount(String confirmUsername) async {}

  @override
  Future<void> signOut() async {}

  @override
  Future<void> dispose() async {
    for (final t in _timers) {
      t.cancel();
    }
    await _events.close();
    _link.dispose();
  }
}
