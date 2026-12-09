import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'api_client.dart';
import 'local/media_store.dart';
import 'models.dart';
import 'passkey_service.dart';
import 'realtime.dart';
import 'repository.dart';

/// Talks to a real EPISTO server.
class ApiRepository implements Repository {
  ApiRepository({required this.api, required Me me, required this.passkeysService})
      : _myId = me.id,
        link = RealtimeLink(baseUrl: api.baseUrl, token: api.token ?? '');

  final ApiClient api;
  final PasskeyService passkeysService;
  final String _myId;
  final RealtimeLink link;

  /// Last readable message per conversation, so the chat list can show a
  /// preview (the server only ever holds ciphertext).
  final Map<String, ChatMessage> _last = {};

  void start() => link.connect();

  @override
  bool get isLocal => false;
  @override
  String get myId => _myId;
  @override
  Stream<RealtimeEvent> get events => link.events;
  @override
  ValueListenable<LinkState> get linkState => link.state;
  @override
  String mediaUrl(String mediaId) => api.mediaUrl(mediaId);
  @override
  Map<String, String> get mediaHeaders => api.authHeaders;
  @override
  ImageProvider? mediaImage(String mediaId) => NetworkImage(api.mediaUrl(mediaId), headers: api.authHeaders);
  @override
  MediaStore? get media => null;
  @override
  Future<void> viewOnceOpened(String conversationId, String messageId) async {}

  void remember(ChatMessage m) {
    if (!m.isVisible) return;
    final prev = _last[m.conversationId];
    if (prev == null || prev.seq <= m.seq) _last[m.conversationId] = m;
  }

  // ── Me & profile ──────────────────────────────────────────────────────
  @override
  Future<Me> me() async => Me.fromJson(await api.get('/v1/me'));

  @override
  Future<Me> updateProfile({String? displayName, String? bio}) async {
    await api.patch('/v1/me', {if (displayName != null) 'displayName': displayName, if (bio != null) 'bio': bio});
    return me();
  }

  @override
  Future<List<String>> setInterests(List<String> interests) async =>
      jStrList((await api.put('/v1/me/interests', {'interests': interests}))['interests']);

  @override
  Future<Privacy> updatePrivacy(Privacy privacy) async => Privacy.fromJson((await api.patch('/v1/me/privacy', privacy.toJson()))['privacy']);

  @override
  Future<List<String>> interestCatalog() async => jStrList((await api.get('/v1/interests/catalog'))['interests']);

  @override
  Future<({String url, String epistoId, String username})> invite() async {
    final j = await api.get('/v1/me/invite');
    return (url: jStr(j['url']), epistoId: jStr(j['epistoId']), username: jStr(j['username']));
  }

  @override
  Future<Profile> profile(String accountId) async => Profile.fromJson((await api.get('/v1/accounts/${Uri.encodeComponent(accountId)}'))['profile']);

  @override
  Future<Profile> lookup(String handle) async {
    final h = handle.trim();
    final path = RegExp(r'^EPI-?[0-9A-Za-z]{4}-?[0-9A-Za-z]{4}$').hasMatch(h)
        ? '/v1/accounts/by-episto-id/${Uri.encodeComponent(h)}'
        : '/v1/accounts/by-username/${Uri.encodeComponent(h.replaceFirst('@', ''))}';
    return Profile.fromJson((await api.get(path))['profile']);
  }

  // ── Chats ─────────────────────────────────────────────────────────────
  @override
  Future<List<Conversation>> conversations(String filter) async {
    final list = jList((await api.get('/v1/conversations', query: {'filter': filter}))['conversations']).map(Conversation.fromJson).toList();
    // Fill previews we don't have yet (bounded, in parallel).
    final missing = list.where((c) => c.lastSeq > 0 && _last[c.id] == null).take(25).toList();
    await Future.wait(missing.map((c) async {
      try {
        final msgs = await messages(c.id, before: c.lastSeq + 1);
        for (final m in msgs) {
          remember(m);
        }
      } catch (_) {}
    }));
    return list.map(_withPreview).toList();
  }

  Conversation _withPreview(Conversation c) {
    final m = _last[c.id];
    if (m == null) return c;
    final prefix = m.senderId == _myId ? 'You: ' : '';
    return c.copyWith(preview: '$prefix${m.body.text}');
  }

  @override
  Future<Conversation> conversation(String id) async => _withPreview(Conversation.fromJson((await api.get('/v1/conversations/$id'))['conversation']));

  @override
  Future<List<ChatMessage>> messages(String conversationId, {int? before, int? after}) async {
    final q = <String, String>{'limit': '50'};
    if (before != null) q['before'] = '$before';
    if (after != null) q['after'] = '$after';
    final list = jList((await api.get('/v1/conversations/$conversationId/messages', query: q))['messages']).map(ChatMessage.fromJson).toList();
    for (final m in list) {
      remember(m);
    }
    return list;
  }

  @override
  Future<ChatMessage> send(String conversationId, MessageBody body, String clientMsgId) async {
    if (body.attachment != null) {
      throw StateError('Attachments need encrypted media upload, which this build does not have yet.');
    }
    final res = await api.post('/v1/conversations/$conversationId/messages', {
      'clientMsgId': clientMsgId,
      'kind': 'application',
      // Development envelope until the MLS client lands (see docs/SECURITY.md).
      'scheme': 'dev-plain-v0',
      'ciphertext': body.encode(),
    });
    final m = ChatMessage.fromJson(res['message']);
    remember(m);
    return m;
  }

  @override
  Future<void> receipts(String conversationId, {int? delivered, int? read}) async {
    await api.post('/v1/conversations/$conversationId/receipts', {
      if (delivered != null) 'deliveredSeq': delivered,
      if (read != null) 'readSeq': read,
    });
  }

  @override
  Future<void> deleteMessage(String conversationId, String messageId) async {
    await api.delete('/v1/conversations/$conversationId/messages/$messageId');
  }

  @override
  Future<Conversation> openDirect(String accountId) async =>
      Conversation.fromJson((await api.post('/v1/conversations/direct', {'accountId': accountId}))['conversation']);

  @override
  Future<Conversation> createGroup(String title, List<String> memberIds) async =>
      Conversation.fromJson((await api.post('/v1/conversations/group', {'title': title, 'memberIds': memberIds}))['conversation']);

  @override
  Future<void> acceptRequest(String conversationId) async {
    await api.post('/v1/conversations/$conversationId/accept');
  }

  @override
  Future<void> declineRequest(String conversationId) async {
    await api.post('/v1/conversations/$conversationId/decline');
  }

  @override
  Future<void> setArchived(String conversationId, bool archived) async {
    await api.patch('/v1/conversations/$conversationId/me', {'archived': archived});
  }

  @override
  void typing(String conversationId, bool typing) => link.send({'type': 'typing', 'conversationId': conversationId, 'typing': typing});

  @override
  Future<List<PublicAccount>> connections() async =>
      jList((await api.get('/v1/connections'))['connections']).map((c) => PublicAccount.fromJson(c['account'])).toList();

  @override
  Future<Map<String, bool>> presence(List<String> accountIds) async {
    if (accountIds.isEmpty) return const {};
    final j = jMap((await api.get('/v1/presence', query: {'ids': accountIds.take(100).join(',')}))['presence']);
    return {for (final e in j.entries) if (e.value is bool) e.key: e.value as bool};
  }

  // ── Stickers ──────────────────────────────────────────────────────────
  // Sending a sticker is sending an image: with a server that needs the
  // encrypted media upload this build doesn't have yet (like attachments).
  @override
  Future<List<Sticker>> stickers() async => const [];

  @override
  Future<Sticker> addSticker(Uint8List png) async =>
      throw StateError('Stickers need encrypted media upload, which this build can’t do with an EPISTO server yet. They work fully in on-phone mode.');

  @override
  Future<void> deleteSticker(String id) async {}

  // ── Notes ─────────────────────────────────────────────────────────────
  @override
  Future<List<NoteItem>> noteTray() async => jList((await api.get('/v1/notes/tray'))['notes']).map(NoteItem.fromJson).toList();

  @override
  Future<void> postNote(String text, {String audience = 'connections', String? prompt}) async {
    await api.post('/v1/notes', {'text': text, 'audience': audience, if (prompt != null) 'prompt': prompt});
  }

  @override
  Future<void> deleteNote(String id) async {
    await api.delete('/v1/notes/$id');
  }

  @override
  Future<String> noteReply(String noteId) async {
    final t = await api.post('/v1/notes/$noteId/reply-target');
    return (await openDirect(jStr(t['accountId']))).id;
  }

  // ── Stories ───────────────────────────────────────────────────────────
  @override
  Future<List<StoryGroup>> storyFeed() async => jList((await api.get('/v1/stories/feed'))['groups']).map(StoryGroup.fromJson).toList();

  @override
  Future<void> markStoryViewed(String id) async {
    await api.post('/v1/stories/$id/view');
  }

  @override
  Future<void> reactStory(String id, String emoji) async {
    await api.post('/v1/stories/$id/react', {'emoji': emoji});
  }

  @override
  Future<Story?> votePoll(String id, int option) async {
    final res = await api.post('/v1/stories/$id/poll', {'option': option});
    return res['story'] == null ? null : Story.fromJson(res['story']);
  }

  @override
  Future<String> storyReply(String id) async {
    final t = await api.post('/v1/stories/$id/reply-target');
    return (await openDirect(jStr(t['accountId']))).id;
  }

  @override
  Future<void> createTextStory({required String text, required String background, required String font, required String audience, required int durationHours}) async {
    await api.post('/v1/stories', {
      'kind': 'text',
      'text': text,
      'style': {'background': background, 'font': font},
      'audience': audience,
      'durationHours': durationHours,
    });
  }

  @override
  Future<void> createPhotoStory({required Uint8List bytes, required String mime, String? caption, required String audience, required int durationHours}) async {
    final up = await api.upload('/v1/media', bytes, mime, query: {'purpose': 'story'});
    final mediaId = jStr(jMap(up['media'])['id']);
    await api.post('/v1/stories', {
      'kind': 'photo',
      'mediaId': mediaId,
      if (caption != null && caption.trim().isNotEmpty) 'caption': caption.trim(),
      'audience': audience,
      'durationHours': durationHours,
    });
  }

  @override
  Future<List<StoryViewer>> storyViewers(String id) async => jList((await api.get('/v1/stories/$id/viewers'))['viewers']).map(StoryViewer.fromJson).toList();

  @override
  Future<void> deleteStory(String id) async {
    await api.delete('/v1/stories/$id');
  }

  // ── Discover & people ─────────────────────────────────────────────────
  @override
  Future<List<Person>> suggestions({String? interest}) async =>
      jList((await api.get('/v1/discover/people', query: {if (interest != null) 'interest': interest}))['people']).map(Person.fromJson).toList();

  @override
  Future<({List<Person> people, List<Circle> circles})> search(String query) async {
    final j = await api.get('/v1/discover/search', query: {'q': query});
    return (people: jList(j['people']).map(Person.fromJson).toList(), circles: jList(j['circles']).map(Circle.fromJson).toList());
  }

  @override
  Future<String> connect(String accountId) async => jStr((await api.post('/v1/connections/requests', {'accountId': accountId}))['status'], 'request_sent');

  @override
  Future<void> dismiss(String accountId) async {
    await api.post('/v1/discover/dismiss', {'accountId': accountId});
  }

  @override
  Future<List<ConnectionRequest>> incomingRequests() async =>
      jList((await api.get('/v1/connections/requests'))['incoming']).map(ConnectionRequest.fromJson).toList();

  @override
  Future<void> acceptConnection(String accountId) async {
    await api.post('/v1/connections/requests/$accountId/accept');
  }

  @override
  Future<void> declineConnection(String accountId) async {
    await api.post('/v1/connections/requests/$accountId/decline');
  }

  @override
  Future<void> block(String accountId) async {
    await api.post('/v1/blocks/$accountId');
  }

  @override
  Future<void> report(String targetType, String targetId, String reason) async {
    await api.post('/v1/reports', {'targetType': targetType, 'targetId': targetId, 'reason': reason});
  }

  // ── Circles ───────────────────────────────────────────────────────────
  @override
  Future<List<Circle>> myCircles() async => jList((await api.get('/v1/circles'))['circles']).map(Circle.fromJson).toList();

  @override
  Future<List<Circle>> suggestedCircles({String? interest}) async =>
      jList((await api.get('/v1/discover/circles', query: {if (interest != null) 'interest': interest}))['circles']).map(Circle.fromJson).toList();

  @override
  Future<Circle> circle(String id) async => Circle.fromJson((await api.get('/v1/circles/$id'))['circle']);

  @override
  Future<Circle> createCircle({required String name, required String description, required String visibility, required List<String> interests}) async =>
      Circle.fromJson((await api.post('/v1/circles', {'name': name, 'description': description, 'visibility': visibility, 'interests': interests}))['circle']);

  @override
  Future<String> joinCircle(String id) async => jStr((await api.post('/v1/circles/$id/join'))['state'], 'active');

  @override
  Future<void> leaveCircle(String id) async {
    await api.post('/v1/circles/$id/leave');
  }

  @override
  Future<List<CirclePost>> posts(String circleId, String channelId) async =>
      jList((await api.get('/v1/circles/$circleId/channels/$channelId/posts'))['posts']).map(CirclePost.fromJson).toList();

  @override
  Future<CirclePost> createPost(String circleId, String channelId, String body) async =>
      CirclePost.fromJson((await api.post('/v1/circles/$circleId/channels/$channelId/posts', {'body': body}))['post']);

  @override
  Future<void> setHeart(String postId, bool on) async {
    if (on) {
      await api.post('/v1/circle-posts/$postId/reactions', {'emoji': '♥'});
    } else {
      await api.delete('/v1/circle-posts/$postId/reactions/${Uri.encodeComponent('♥')}');
    }
  }

  // ── Calls ─────────────────────────────────────────────────────────────
  @override
  Future<List<CallRecord>> callHistory() async => jList((await api.get('/v1/calls/history'))['calls']).map(CallRecord.fromJson).toList();

  @override
  Future<CallStart> startCall(String conversationId, String kind) async {
    final cfg = await api.get('/v1/calls/config');
    // This build has no media client yet, so it never rings anyone for a
    // call it cannot connect.
    return CallStart(
      callId: '',
      mediaConfigured: jBool(cfg['configured']),
      message: jBool(cfg['configured'])
          ? 'The server is ready for calls, but this app build does not include the calling client yet.'
          : 'Calling is not set up yet: the server needs a LiveKit project, and the app needs its calling client.',
    );
  }

  // ── Account & security ────────────────────────────────────────────────
  @override
  Future<List<SessionInfo>> sessions() async => jList((await api.get('/v1/sessions'))['sessions']).map(SessionInfo.fromJson).toList();

  @override
  Future<void> revokeSession(String id) async {
    await api.delete('/v1/sessions/$id');
  }

  @override
  Future<List<DeviceInfo>> devices() async => jList((await api.get('/v1/devices'))['devices']).map(DeviceInfo.fromJson).toList();

  @override
  Future<void> revokeDevice(String id) async {
    await api.delete('/v1/devices/$id');
  }

  @override
  Future<List<PasskeyInfo>> passkeys() async => jList((await api.get('/v1/auth/passkeys'))['passkeys']).map(PasskeyInfo.fromJson).toList();

  @override
  Future<List<String>?> addPasskey() async {
    final opts = await api.post('/v1/auth/passkeys/options');
    final credential = await passkeysService.create(jMap(opts['publicKey']));
    final res = await api.post('/v1/auth/passkeys/verify', {'credential': credential, 'name': 'Android passkey'});
    final codes = jStrList(res['recoveryCodes']);
    return codes.isEmpty ? null : codes;
  }

  @override
  Future<List<String>> regenerateRecoveryCodes() async => jStrList((await api.post('/v1/auth/recovery-codes/regenerate'))['recoveryCodes']);

  @override
  Future<int> recoveryCodesRemaining() async => jInt((await api.get('/v1/auth/recovery-codes'))['remaining']);

  @override
  Future<String> exportData() async => const JsonEncoder.withIndent('  ').convert(await api.get('/v1/me/export'));

  @override
  Future<void> deleteAccount(String confirmUsername) async {
    await api.post('/v1/me/delete', {'confirmUsername': confirmUsername});
  }

  @override
  Future<void> signOut() async {
    try {
      await api.post('/v1/auth/logout');
    } catch (_) {
      // Signing out locally still matters if the server is unreachable.
    }
  }

  @override
  Future<void> dispose() async {
    await link.close();
    api.close();
  }
}
