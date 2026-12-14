// Data models for the EPISTO API. Parsing is defensive: a missing or oddly
// typed field falls back to a safe default instead of crashing the app.
import 'dart:convert';

typedef Json = Map<String, dynamic>;

String jStr(Object? v, [String fallback = '']) => v is String ? v : fallback;
String? jStrN(Object? v) => v is String ? v : null;
int jInt(Object? v, [int fallback = 0]) => v is int ? v : (v is num ? v.toInt() : fallback);
int? jIntN(Object? v) => v is int ? v : (v is num ? v.toInt() : null);
bool jBool(Object? v, [bool fallback = false]) => v is bool ? v : fallback;
Json jMap(Object? v) => v is Map ? v.map((k, val) => MapEntry('$k', val)) : <String, dynamic>{};
List<Json> jList(Object? v) => v is List ? v.whereType<Map>().map(jMap).toList() : <Json>[];
List<String> jStrList(Object? v) => v is List ? v.whereType<String>().toList() : <String>[];
DateTime jTime(Object? v) => DateTime.fromMillisecondsSinceEpoch(jInt(v));
DateTime? jTimeN(Object? v) => v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;

class PublicAccount {
  const PublicAccount({required this.id, required this.epistoId, required this.username, required this.displayName, this.avatarMediaId});
  final String id;
  final String epistoId;
  final String username;
  final String displayName;
  final String? avatarMediaId;

  factory PublicAccount.fromJson(Object? raw) {
    final j = jMap(raw);
    return PublicAccount(
      id: jStr(j['id']),
      epistoId: jStr(j['epistoId']),
      username: jStr(j['username']),
      displayName: jStr(j['displayName'], jStr(j['username'], 'Unknown')),
      avatarMediaId: jStrN(j['avatarMediaId']),
    );
  }

  Json toJson() => {
        'id': id,
        'epistoId': epistoId,
        'username': username,
        'displayName': displayName,
        if (avatarMediaId != null) 'avatarMediaId': avatarMediaId,
      };
}

class Privacy {
  const Privacy({
    this.profileVisibility = 'public',
    this.searchable = true,
    this.discoverable = true,
    this.dmPolicy = 'requests',
    this.connectionRequests = 'everyone',
    this.showOnline = true,
    this.readReceipts = true,
  });
  final String profileVisibility;
  final bool searchable;
  final bool discoverable;
  final String dmPolicy;
  final String connectionRequests;
  final bool showOnline;
  final bool readReceipts;

  factory Privacy.fromJson(Object? raw) {
    final j = jMap(raw);
    return Privacy(
      profileVisibility: jStr(j['profileVisibility'], 'public'),
      searchable: jBool(j['searchable'], true),
      discoverable: jBool(j['discoverable'], true),
      dmPolicy: jStr(j['dmPolicy'], 'requests'),
      connectionRequests: jStr(j['connectionRequests'], 'everyone'),
      showOnline: jBool(j['showOnline'], true),
      readReceipts: jBool(j['readReceipts'], true),
    );
  }

  Json toJson() => {
        'profileVisibility': profileVisibility,
        'searchable': searchable,
        'discoverable': discoverable,
        'dmPolicy': dmPolicy,
        'connectionRequests': connectionRequests,
        'showOnline': showOnline,
        'readReceipts': readReceipts,
      };

  Privacy copyWith({String? profileVisibility, bool? searchable, bool? discoverable, String? dmPolicy, String? connectionRequests, bool? showOnline, bool? readReceipts}) =>
      Privacy(
        profileVisibility: profileVisibility ?? this.profileVisibility,
        searchable: searchable ?? this.searchable,
        discoverable: discoverable ?? this.discoverable,
        dmPolicy: dmPolicy ?? this.dmPolicy,
        connectionRequests: connectionRequests ?? this.connectionRequests,
        showOnline: showOnline ?? this.showOnline,
        readReceipts: readReceipts ?? this.readReceipts,
      );
}

class Me {
  const Me({required this.account, required this.bio, required this.privacy, required this.interests, required this.deviceId, required this.scope});
  final PublicAccount account;
  final String bio;
  final Privacy privacy;
  final List<String> interests;
  final String deviceId;
  final String scope;

  String get id => account.id;

  factory Me.fromJson(Object? raw) {
    final j = jMap(raw);
    final a = jMap(j['account']);
    return Me(
      account: PublicAccount.fromJson(a),
      bio: jStr(a['bio']),
      privacy: Privacy.fromJson(j['privacy']),
      interests: jStrList(j['interests']),
      deviceId: jStr(j['deviceId']),
      scope: jStr(j['scope'], 'full'),
    );
  }

  Json toJson() => {
        'account': {...account.toJson(), 'bio': bio},
        'privacy': privacy.toJson(),
        'interests': interests,
        'deviceId': deviceId,
        'scope': scope,
      };

  Me copyWith({PublicAccount? account, String? bio, Privacy? privacy, List<String>? interests}) => Me(
        account: account ?? this.account,
        bio: bio ?? this.bio,
        privacy: privacy ?? this.privacy,
        interests: interests ?? this.interests,
        deviceId: deviceId,
        scope: scope,
      );
}

class Member {
  const Member({required this.account, required this.role, required this.state, required this.deliveredSeq, this.readSeq});
  final PublicAccount account;
  final String role;
  final String state;
  final int deliveredSeq;
  final int? readSeq;

  factory Member.fromJson(Object? raw) {
    final j = jMap(raw);
    return Member(
      account: PublicAccount.fromJson(j['account']),
      role: jStr(j['role'], 'member'),
      state: jStr(j['state'], 'active'),
      deliveredSeq: jInt(j['deliveredSeq']),
      readSeq: jIntN(j['readSeq']),
    );
  }

  Json toJson() => {
        'account': account.toJson(),
        'role': role,
        'state': state,
        'deliveredSeq': deliveredSeq,
        'readSeq': readSeq,
      };

  Member copyWith({int? deliveredSeq, int? readSeq}) =>
      Member(account: account, role: role, state: state, deliveredSeq: deliveredSeq ?? this.deliveredSeq, readSeq: readSeq ?? this.readSeq);
}

class Conversation {
  const Conversation({
    required this.id,
    required this.type,
    required this.title,
    required this.description,
    required this.lastSeq,
    required this.lastMessageAt,
    required this.lastSenderId,
    required this.unread,
    required this.members,
    required this.myRole,
    required this.myState,
    required this.myReadSeq,
    required this.archived,
    required this.mutedUntil,
    required this.disappearSeconds,
    required this.createdAt,
    this.preview,
  });

  final String id;
  final String type;
  final String? title;
  final String description;
  final int lastSeq;
  final DateTime? lastMessageAt;
  final String? lastSenderId;
  final int unread;
  final List<Member> members;
  final String myRole;
  final String myState;
  final int myReadSeq;
  final bool archived;
  final DateTime? mutedUntil;
  final int? disappearSeconds;
  final DateTime createdAt;
  final String? preview;

  bool get isGroup => type == 'group';
  bool get isRequest => myState == 'request';
  bool get isMuted => mutedUntil != null && mutedUntil!.isAfter(DateTime.now());
  bool get isAdmin => myRole == 'owner' || myRole == 'admin';

  Member? peer(String myId) {
    for (final m in members) {
      if (m.account.id != myId) return m;
    }
    return null;
  }

  String displayTitle(String myId) {
    if (isGroup) return (title == null || title!.isEmpty) ? 'Group' : title!;
    return peer(myId)?.account.displayName ?? 'Conversation';
  }

  factory Conversation.fromJson(Object? raw) {
    final j = jMap(raw);
    final me = jMap(j['me']);
    return Conversation(
      id: jStr(j['id']),
      type: jStr(j['type'], 'direct'),
      title: jStrN(j['title']),
      description: jStr(j['description']),
      lastSeq: jInt(j['lastSeq']),
      lastMessageAt: jTimeN(j['lastMessageAt']),
      lastSenderId: jStrN(j['lastSenderId']),
      unread: jInt(j['unread']),
      members: jList(j['members']).map(Member.fromJson).toList(),
      myRole: jStr(me['role'], 'member'),
      myState: jStr(me['state'], 'active'),
      myReadSeq: jInt(me['readSeq']),
      archived: jBool(me['archived']),
      mutedUntil: jTimeN(me['mutedUntil']),
      disappearSeconds: jIntN(j['disappearSeconds']),
      createdAt: jTime(j['createdAt']),
    );
  }

  Json toJson() => {
        'id': id,
        'type': type,
        'title': title,
        'description': description,
        'lastSeq': lastSeq,
        'lastMessageAt': lastMessageAt?.millisecondsSinceEpoch,
        'lastSenderId': lastSenderId,
        'unread': unread,
        'members': [for (final m in members) m.toJson()],
        'me': {
          'role': myRole,
          'state': myState,
          'readSeq': myReadSeq,
          'archived': archived,
          'mutedUntil': mutedUntil?.millisecondsSinceEpoch,
        },
        'disappearSeconds': disappearSeconds,
        'createdAt': createdAt.millisecondsSinceEpoch,
      };

  Conversation copyWith({int? lastSeq, DateTime? lastMessageAt, String? lastSenderId, int? unread, List<Member>? members, String? preview, String? myState, int? myReadSeq, bool? archived}) =>
      Conversation(
        id: id,
        type: type,
        title: title,
        description: description,
        lastSeq: lastSeq ?? this.lastSeq,
        lastMessageAt: lastMessageAt ?? this.lastMessageAt,
        lastSenderId: lastSenderId ?? this.lastSenderId,
        unread: unread ?? this.unread,
        members: members ?? this.members,
        myRole: myRole,
        myState: myState ?? this.myState,
        myReadSeq: myReadSeq ?? this.myReadSeq,
        archived: archived ?? this.archived,
        mutedUntil: mutedUntil,
        disappearSeconds: disappearSeconds,
        createdAt: createdAt,
        preview: preview ?? this.preview,
      );
}

/// A file sent in a chat: a photo, video, voice note or document.
///
/// On this phone the file is kept in the app's private storage; [file] is its
/// path relative to the app's documents folder (or an absolute path while a
/// picked file is still being saved). [viewOnce] media can be opened once,
/// then the file is deleted and only [openedAt] remains.
class Attachment {
  const Attachment({
    required this.id,
    required this.kind,
    required this.file,
    required this.name,
    required this.mime,
    required this.size,
    this.width,
    this.height,
    this.durationMs,
    this.waveform = const [],
    this.viewOnce = false,
    this.full = false,
    this.openedAt,
    this.sticker,
    this.media,
  });

  final String id;
  final String kind; // photo | video | voice | file | sticker
  final String file;
  final String name;
  final String mime;
  final int size;
  final int? width;
  final int? height;
  final int? durationMs;
  final List<double> waveform; // 0..1 levels, for voice notes
  final bool viewOnce;
  final bool full; // sent in full quality (photos)
  final DateTime? openedAt; // view-once media that has been opened

  /// One of EPISTO's own stickers (drawn by the app, no file), by name.
  final String? sticker;

  /// With a server: the uploaded file's id (GET /v1/media/<id>). [file] is
  /// then this phone's copy, if it has one; it never travels in a message.
  final String? media;

  /// Came through the server (and may still need downloading).
  bool get isRemote => media != null && media!.isNotEmpty;

  bool get isVisual => kind == 'photo' || kind == 'video';
  bool get isSticker => kind == 'sticker';
  bool get isBuiltinSticker => isSticker && sticker != null;
  bool get opened => openedAt != null;
  double? get aspect => (width != null && height != null && width! > 0 && height! > 0) ? width! / height! : null;

  String get extension {
    final dot = name.lastIndexOf('.');
    return dot < 0 || dot == name.length - 1 ? '' : name.substring(dot + 1).toUpperCase();
  }

  Json toJson() => {
        'id': id,
        'kind': kind,
        'file': file,
        'name': name,
        'mime': mime,
        'size': size,
        if (width != null) 'w': width,
        if (height != null) 'h': height,
        if (durationMs != null) 'ms': durationMs,
        if (waveform.isNotEmpty) 'wave': [for (final v in waveform) (v * 100).round()],
        if (viewOnce) 'once': true,
        if (full) 'full': true,
        if (openedAt != null) 'openedAt': openedAt!.millisecondsSinceEpoch,
        if (sticker != null) 'stk': sticker,
        if (media != null) 'mid': media,
      };

  factory Attachment.fromJson(Object? raw) {
    final j = jMap(raw);
    final wave = j['wave'];
    return Attachment(
      id: jStr(j['id']),
      kind: jStr(j['kind'], 'file'),
      file: jStr(j['file']),
      name: jStr(j['name'], 'File'),
      mime: jStr(j['mime'], 'application/octet-stream'),
      size: jInt(j['size']),
      width: jIntN(j['w']),
      height: jIntN(j['h']),
      durationMs: jIntN(j['ms']),
      waveform: wave is List ? [for (final v in wave) (jInt(v) / 100).clamp(0.0, 1.0).toDouble()] : const [],
      viewOnce: jBool(j['once']),
      full: jBool(j['full']),
      openedAt: jTimeN(j['openedAt']),
      sticker: jStrN(j['stk']),
      media: jStrN(j['mid']),
    );
  }

  Attachment copyWith({String? file, int? size, int? width, int? height, DateTime? openedAt, String? media}) => Attachment(
        id: id,
        kind: kind,
        file: file ?? this.file,
        name: name,
        mime: mime,
        size: size ?? this.size,
        width: width ?? this.width,
        height: height ?? this.height,
        durationMs: durationMs,
        waveform: waveform,
        viewOnce: viewOnce,
        full: full,
        openedAt: openedAt ?? this.openedAt,
        sticker: sticker,
        media: media ?? this.media,
      );
}

/// A sticker in your collection: a 512 × 512 PNG with transparency, kept in
/// EPISTO's storage on this phone.
class Sticker {
  const Sticker({required this.id, required this.file, required this.createdAt});
  final String id;

  /// Path under the app's documents folder (media/stickers/…).
  final String file;
  final DateTime createdAt;

  Json toJson() => {'id': id, 'file': file, 'createdAt': createdAt.millisecondsSinceEpoch};

  factory Sticker.fromJson(Object? raw) {
    final j = jMap(raw);
    return Sticker(id: jStr(j['id']), file: jStr(j['file']), createdAt: jTime(j['createdAt']));
  }
}

/// The decrypted content of a message. In this build it travels in the
/// clearly labelled "dev-plain-v0" envelope; the MLS client will carry the
/// same structure encrypted.
class MessageBody {
  const MessageBody({required this.kind, this.text = '', this.replyToId, this.replyPreview, this.storyId, this.noteId, this.attachment});
  final String kind; // text | photo | video | voice | file | sticker | deleted | unreadable
  final String text; // the message, or a photo or video caption
  final String? replyToId;
  final String? replyPreview;
  final String? storyId;
  final String? noteId;
  final Attachment? attachment;

  bool get hasAttachment => attachment != null;

  /// One line for chat lists, notifications and reply previews.
  String get summary {
    final a = attachment;
    if (a == null) return text;
    final once = a.viewOnce ? ' (view once)' : '';
    switch (a.kind) {
      case 'photo':
        return text.isNotEmpty && !a.viewOnce ? 'Photo: $text' : 'Photo$once';
      case 'video':
        return text.isNotEmpty && !a.viewOnce ? 'Video: $text' : 'Video$once';
      case 'voice':
        return 'Voice message (${formatDuration(Duration(milliseconds: a.durationMs ?? 0))})';
      case 'sticker':
        return 'Sticker';
      default:
        return 'Document: ${a.name}';
    }
  }

  Json toJson() => {
        'v': 1,
        'kind': kind,
        'text': text,
        if (replyToId != null) 'replyTo': replyToId,
        if (replyPreview != null) 'replyPreview': replyPreview,
        if (storyId != null) 'storyId': storyId,
        if (noteId != null) 'noteId': noteId,
        if (attachment != null) 'att': attachment!.toJson(),
      };

  String encode() => base64Encode(utf8.encode(jsonEncode(toJson())));

  MessageBody withAttachment(Attachment a) =>
      MessageBody(kind: kind, text: text, replyToId: replyToId, replyPreview: replyPreview, storyId: storyId, noteId: noteId, attachment: a);

  static MessageBody decode(String scheme, String? ciphertext, bool deleted) {
    if (deleted || ciphertext == null) return const MessageBody(kind: 'deleted', text: 'This message was deleted');
    if (scheme != 'dev-plain-v0') {
      return const MessageBody(kind: 'unreadable', text: 'Encrypted message — this build cannot decrypt MLS messages yet');
    }
    try {
      final j = jMap(jsonDecode(utf8.decode(base64Decode(ciphertext))));
      return MessageBody(
        kind: jStr(j['kind'], 'text'),
        text: jStr(j['text']),
        replyToId: jStrN(j['replyTo']),
        replyPreview: jStrN(j['replyPreview']),
        storyId: jStrN(j['storyId']),
        noteId: jStrN(j['noteId']),
        attachment: j['att'] is Map ? Attachment.fromJson(j['att']) : null,
      );
    } catch (_) {
      return const MessageBody(kind: 'unreadable', text: 'Message could not be read');
    }
  }
}

/// 0:07, 1:05, 1:02:03.
String formatDuration(Duration d) {
  final s = d.inSeconds;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = (s % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$sec' : '$m:$sec';
}

/// 820 KB, 4.2 MB.
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

enum SendState { pending, sent, failed }

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.conversationId,
    required this.seq,
    required this.senderId,
    required this.clientMsgId,
    required this.kind,
    required this.scheme,
    required this.body,
    required this.createdAt,
    required this.deleted,
    this.sendState = SendState.sent,
  });

  final String id;
  final String conversationId;
  final int seq;
  final String senderId;
  final String clientMsgId;
  final String kind; // application | commit | proposal
  final String scheme;
  final MessageBody body;
  final DateTime createdAt;
  final bool deleted;
  final SendState sendState;

  bool get isVisible => kind == 'application';

  factory ChatMessage.fromJson(Object? raw) {
    final j = jMap(raw);
    final scheme = jStr(j['scheme'], 'mls');
    final deleted = jBool(j['deleted']);
    return ChatMessage(
      id: jStr(j['id']),
      conversationId: jStr(j['conversationId']),
      seq: jInt(j['seq']),
      senderId: jStr(j['senderId']),
      clientMsgId: jStr(j['clientMsgId']),
      kind: jStr(j['kind'], 'application'),
      scheme: scheme,
      body: MessageBody.decode(scheme, jStrN(j['ciphertext']), deleted),
      createdAt: jTime(j['createdAt']),
      deleted: deleted,
    );
  }

  Json toJson() => {
        'id': id,
        'conversationId': conversationId,
        'seq': seq,
        'senderId': senderId,
        'clientMsgId': clientMsgId,
        'kind': kind,
        'scheme': scheme,
        'ciphertext': deleted ? null : body.encode(),
        'deleted': deleted,
        'createdAt': createdAt.millisecondsSinceEpoch,
      };

  ChatMessage copyWith({SendState? sendState, bool? deleted, MessageBody? body}) => ChatMessage(
        id: id,
        conversationId: conversationId,
        seq: seq,
        senderId: senderId,
        clientMsgId: clientMsgId,
        kind: kind,
        scheme: scheme,
        body: body ?? this.body,
        createdAt: createdAt,
        deleted: deleted ?? this.deleted,
        sendState: sendState ?? this.sendState,
      );
}

class Note {
  const Note({required this.id, required this.ownerId, required this.text, this.emoji, this.prompt, required this.audience, required this.createdAt, this.expiresAt, this.pinned = false});
  final String id;
  final String ownerId;
  final String text;
  final String? emoji;
  final String? prompt;
  final String audience;
  final DateTime createdAt;
  final DateTime? expiresAt;
  final bool pinned;

  factory Note.fromJson(Object? raw) {
    final j = jMap(raw);
    return Note(
      id: jStr(j['id']),
      ownerId: jStr(j['ownerId']),
      text: jStr(j['text']),
      emoji: jStrN(j['emoji']),
      prompt: jStrN(j['prompt']),
      audience: jStr(j['audience'], 'connections'),
      createdAt: jTime(j['createdAt']),
      expiresAt: jTimeN(j['expiresAt']),
      pinned: jBool(j['pinned']),
    );
  }

  Json toJson() => {
        'id': id,
        'ownerId': ownerId,
        'text': text,
        if (emoji != null) 'emoji': emoji,
        if (prompt != null) 'prompt': prompt,
        'audience': audience,
        'createdAt': createdAt.millisecondsSinceEpoch,
        if (expiresAt != null) 'expiresAt': expiresAt!.millisecondsSinceEpoch,
        'pinned': pinned,
      };
}

class NoteItem {
  const NoteItem({required this.owner, required this.isMe, required this.note});
  final PublicAccount owner;
  final bool isMe;
  final Note note;

  factory NoteItem.fromJson(Object? raw) {
    final j = jMap(raw);
    return NoteItem(owner: PublicAccount.fromJson(j['owner']), isMe: jBool(j['isMe']), note: Note.fromJson(j['note']));
  }

  Json toJson() => {'owner': owner.toJson(), 'isMe': isMe, 'note': note.toJson()};
}

class StoryPoll {
  const StoryPoll({required this.question, required this.options, this.counts, this.myVote});
  final String question;
  final List<String> options;
  final List<int>? counts;
  final int? myVote;

  factory StoryPoll.fromJson(Object? raw) {
    final j = jMap(raw);
    final counts = j['counts'];
    return StoryPoll(
      question: jStr(j['question']),
      options: jStrList(j['options']),
      counts: counts is List ? counts.map((e) => jInt(e)).toList() : null,
      myVote: jIntN(j['myVote']),
    );
  }

  Json toJson() => {
        'question': question,
        'options': options,
        if (counts != null) 'counts': counts,
        if (myVote != null) 'myVote': myVote,
      };
}

class Story {
  const Story({
    required this.id,
    required this.ownerId,
    required this.kind,
    this.mediaId,
    this.text,
    this.background = 'ink',
    this.font = 'serif',
    this.caption,
    required this.audience,
    required this.createdAt,
    required this.expiresAt,
    required this.viewed,
    this.myReaction,
    this.poll,
    this.allowReplies = true,
    this.viewCount,
  });

  final String id;
  final String ownerId;
  final String kind; // photo | video | text
  final String? mediaId;
  final String? text;
  final String background;
  final String font;
  final String? caption;
  final String audience;
  final DateTime createdAt;
  final DateTime expiresAt;
  final bool viewed;
  final String? myReaction;
  final StoryPoll? poll;
  final bool allowReplies;
  final int? viewCount;

  factory Story.fromJson(Object? raw) {
    final j = jMap(raw);
    final style = jMap(j['style']);
    return Story(
      id: jStr(j['id']),
      ownerId: jStr(j['ownerId']),
      kind: jStr(j['kind'], 'text'),
      mediaId: jStrN(j['mediaId']),
      text: jStrN(j['text']),
      background: jStr(style['background'], 'ink'),
      font: jStr(style['font'], 'serif'),
      caption: jStrN(j['caption']),
      audience: jStr(j['audience'], 'shared'),
      createdAt: jTime(j['createdAt']),
      expiresAt: jTime(j['expiresAt']),
      viewed: jBool(j['viewed']),
      myReaction: jStrN(j['myReaction']),
      poll: j['poll'] == null ? null : StoryPoll.fromJson(j['poll']),
      allowReplies: jBool(j['allowReplies'], true),
      viewCount: jIntN(j['viewCount']),
    );
  }

  Json toJson() => {
        'id': id,
        'ownerId': ownerId,
        'kind': kind,
        if (mediaId != null) 'mediaId': mediaId,
        if (text != null) 'text': text,
        'style': {'background': background, 'font': font},
        if (caption != null) 'caption': caption,
        'audience': audience,
        'createdAt': createdAt.millisecondsSinceEpoch,
        'expiresAt': expiresAt.millisecondsSinceEpoch,
        'viewed': viewed,
        if (myReaction != null) 'myReaction': myReaction,
        if (poll != null) 'poll': poll!.toJson(),
        'allowReplies': allowReplies,
        if (viewCount != null) 'viewCount': viewCount,
      };

  Story copyWith({bool? viewed, String? myReaction, StoryPoll? poll, int? viewCount}) => Story(
        id: id,
        ownerId: ownerId,
        kind: kind,
        mediaId: mediaId,
        text: text,
        background: background,
        font: font,
        caption: caption,
        audience: audience,
        createdAt: createdAt,
        expiresAt: expiresAt,
        viewed: viewed ?? this.viewed,
        myReaction: myReaction ?? this.myReaction,
        poll: poll ?? this.poll,
        allowReplies: allowReplies,
        viewCount: viewCount ?? this.viewCount,
      );
}

class StoryGroup {
  const StoryGroup({required this.owner, required this.isMe, required this.hasUnseen, required this.closeFriends, required this.stories});
  final PublicAccount owner;
  final bool isMe;
  final bool hasUnseen;
  final bool closeFriends;
  final List<Story> stories;

  factory StoryGroup.fromJson(Object? raw) {
    final j = jMap(raw);
    return StoryGroup(
      owner: PublicAccount.fromJson(j['owner']),
      isMe: jBool(j['isMe']),
      hasUnseen: jBool(j['hasUnseen']),
      closeFriends: jBool(j['closeFriends']),
      stories: jList(j['stories']).map(Story.fromJson).toList(),
    );
  }
}

class StoryViewer {
  const StoryViewer({required this.account, required this.viewedAt, this.reaction});
  final PublicAccount account;
  final DateTime viewedAt;
  final String? reaction;

  factory StoryViewer.fromJson(Object? raw) {
    final j = jMap(raw);
    return StoryViewer(account: PublicAccount.fromJson(j['account']), viewedAt: jTime(j['viewedAt']), reaction: jStrN(j['reaction']));
  }
}

class Person {
  const Person({required this.account, this.bio = '', this.relationship = 'none', this.mutualInterests = const [], this.reasons = const []});
  final PublicAccount account;
  final String bio;
  final String relationship; // self | connected | request_sent | request_received | blocked | none
  final List<String> mutualInterests;
  final List<String> reasons;

  factory Person.fromJson(Object? raw) {
    final j = jMap(raw);
    return Person(
      account: PublicAccount.fromJson(j),
      bio: jStr(j['bio']),
      relationship: jStr(j['relationship'], 'none'),
      mutualInterests: jStrList(j['mutualInterests']),
      reasons: jStrList(j['reasons']),
    );
  }

  Person withRelationship(String r) => Person(account: account, bio: bio, relationship: r, mutualInterests: mutualInterests, reasons: reasons);
}

class CircleChannel {
  const CircleChannel({required this.id, required this.name, required this.kind});
  final String id;
  final String name;
  final String kind; // discussion | announcements

  factory CircleChannel.fromJson(Object? raw) {
    final j = jMap(raw);
    return CircleChannel(id: jStr(j['id']), name: jStr(j['name']), kind: jStr(j['kind'], 'discussion'));
  }

  Json toJson() => {'id': id, 'name': name, 'kind': kind};
}

class Circle {
  const Circle({
    required this.id,
    required this.slug,
    required this.name,
    required this.description,
    required this.visibility,
    required this.memberCount,
    required this.interests,
    this.myRole,
    this.myState,
    this.channels = const [],
    this.reasons = const [],
  });

  final String id;
  final String slug;
  final String name;
  final String description;
  final String visibility;
  final int memberCount;
  final List<String> interests;
  final String? myRole;
  final String? myState;
  final List<CircleChannel> channels;
  final List<String> reasons;

  bool get isMember => myState == 'active';
  bool get canModerate => myRole == 'owner' || myRole == 'admin' || myRole == 'moderator';

  factory Circle.fromJson(Object? raw) {
    final j = jMap(raw);
    final me = j['me'] is Map ? jMap(j['me']) : null;
    return Circle(
      id: jStr(j['id']),
      slug: jStr(j['slug']),
      name: jStr(j['name']),
      description: jStr(j['description']),
      visibility: jStr(j['visibility'], 'public'),
      memberCount: jInt(j['memberCount'], jInt(j['members'])),
      interests: jStrList(j['interests']),
      myRole: me == null ? null : jStrN(me['role']),
      myState: me == null ? null : jStrN(me['state']),
      channels: jList(j['channels']).map(CircleChannel.fromJson).toList(),
      reasons: jStrList(j['reasons']),
    );
  }

  Json toJson() => {
        'id': id,
        'slug': slug,
        'name': name,
        'description': description,
        'visibility': visibility,
        'memberCount': memberCount,
        'interests': interests,
        'me': myState == null ? null : {'role': myRole, 'state': myState},
        'channels': [for (final c in channels) c.toJson()],
        'reasons': reasons,
      };

  Circle copyWith({int? memberCount, String? myRole, String? myState, bool clearMembership = false}) => Circle(
        id: id,
        slug: slug,
        name: name,
        description: description,
        visibility: visibility,
        memberCount: memberCount ?? this.memberCount,
        interests: interests,
        myRole: clearMembership ? null : (myRole ?? this.myRole),
        myState: clearMembership ? null : (myState ?? this.myState),
        channels: channels,
        reasons: reasons,
      );
}

class Reaction {
  const Reaction({required this.emoji, required this.count, required this.mine});
  final String emoji;
  final int count;
  final bool mine;

  factory Reaction.fromJson(Object? raw) {
    final j = jMap(raw);
    return Reaction(emoji: jStr(j['emoji']), count: jInt(j['count']), mine: jBool(j['mine']));
  }

  Json toJson() => {'emoji': emoji, 'count': count, 'mine': mine};
}

class CirclePost {
  const CirclePost({
    required this.id,
    required this.channelId,
    this.author,
    this.body,
    required this.createdAt,
    required this.replyCount,
    required this.reactions,
    required this.pinned,
    required this.deleted,
    this.parentId,
  });

  final String id;
  final String channelId;
  final PublicAccount? author;
  final String? body;
  final DateTime createdAt;
  final int replyCount;
  final List<Reaction> reactions;
  final bool pinned;
  final bool deleted;
  final String? parentId;

  factory CirclePost.fromJson(Object? raw) {
    final j = jMap(raw);
    return CirclePost(
      id: jStr(j['id']),
      channelId: jStr(j['channelId']),
      author: j['author'] is Map ? PublicAccount.fromJson(j['author']) : null,
      body: jStrN(j['body']),
      createdAt: jTime(j['createdAt']),
      replyCount: jInt(j['replyCount']),
      reactions: jList(j['reactions']).map(Reaction.fromJson).toList(),
      pinned: jBool(j['pinned']),
      deleted: jBool(j['deleted']),
      parentId: jStrN(j['parentId']),
    );
  }

  Json toJson() => {
        'id': id,
        'channelId': channelId,
        if (author != null) 'author': author!.toJson(),
        'body': body,
        'createdAt': createdAt.millisecondsSinceEpoch,
        'replyCount': replyCount,
        'reactions': [for (final r in reactions) r.toJson()],
        'pinned': pinned,
        'deleted': deleted,
        if (parentId != null) 'parentId': parentId,
      };

  CirclePost withReactions(List<Reaction> next) => CirclePost(
        id: id,
        channelId: channelId,
        author: author,
        body: body,
        createdAt: createdAt,
        replyCount: replyCount,
        reactions: next,
        pinned: pinned,
        deleted: deleted,
        parentId: parentId,
      );
}

class Profile {
  const Profile({
    required this.account,
    required this.relationship,
    required this.following,
    required this.access,
    this.bio = '',
    this.interests = const [],
    this.mutualInterests = const [],
    this.pinnedNote,
    this.connectionCount = 0,
    this.highlights = const [],
  });

  final PublicAccount account;
  final String relationship;
  final bool following;
  final String access; // full | limited
  final String bio;
  final List<String> interests;
  final List<String> mutualInterests;
  final String? pinnedNote;
  final int connectionCount;
  final List<({String id, String title})> highlights;

  factory Profile.fromJson(Object? raw) {
    final j = jMap(raw);
    final note = j['pinnedNote'] is Map ? jMap(j['pinnedNote']) : null;
    return Profile(
      account: PublicAccount.fromJson(j),
      relationship: jStr(j['relationship'], 'none'),
      following: jBool(j['following']),
      access: jStr(j['access'], 'limited'),
      bio: jStr(j['bio']),
      interests: jStrList(j['interests']),
      mutualInterests: jStrList(j['mutualInterests']),
      pinnedNote: note == null ? null : jStr(note['text']),
      connectionCount: jInt(j['connectionCount']),
      highlights: jList(j['highlights']).map((h) => (id: jStr(h['id']), title: jStr(h['title']))).toList(),
    );
  }
}

class SessionInfo {
  const SessionInfo({required this.id, required this.deviceName, required this.platform, required this.lastSeenAt, required this.current});
  final String id;
  final String deviceName;
  final String platform;
  final DateTime lastSeenAt;
  final bool current;

  factory SessionInfo.fromJson(Object? raw) {
    final j = jMap(raw);
    return SessionInfo(
      id: jStr(j['id']),
      deviceName: jStr(j['deviceName'], 'Device'),
      platform: jStr(j['platform']),
      lastSeenAt: jTime(j['lastSeenAt']),
      current: jBool(j['current']),
    );
  }
}

class DeviceInfo {
  const DeviceInfo({required this.id, required this.name, required this.platform, required this.lastSeenAt, required this.current, required this.hasIdentityKey});
  final String id;
  final String name;
  final String platform;
  final DateTime lastSeenAt;
  final bool current;
  final bool hasIdentityKey;

  factory DeviceInfo.fromJson(Object? raw) {
    final j = jMap(raw);
    return DeviceInfo(
      id: jStr(j['id']),
      name: jStr(j['name'], 'Device'),
      platform: jStr(j['platform']),
      lastSeenAt: jTime(j['lastSeenAt']),
      current: jBool(j['current']),
      hasIdentityKey: jBool(j['hasIdentityKey']),
    );
  }
}

class PasskeyInfo {
  const PasskeyInfo({required this.id, required this.name, required this.createdAt, this.lastUsedAt, required this.synced});
  final String id;
  final String name;
  final DateTime createdAt;
  final DateTime? lastUsedAt;
  final bool synced;

  factory PasskeyInfo.fromJson(Object? raw) {
    final j = jMap(raw);
    return PasskeyInfo(
      id: jStr(j['id']),
      name: jStr(j['name'], 'Passkey'),
      createdAt: jTime(j['createdAt']),
      lastUsedAt: jTimeN(j['lastUsedAt']),
      synced: jBool(j['synced']),
    );
  }
}

class CallRecord {
  const CallRecord({required this.id, required this.conversationId, required this.kind, required this.state, required this.createdAt, required this.initiatorId, required this.missed});
  final String id;
  final String conversationId;
  final String kind;
  final String state;
  final DateTime createdAt;
  final String initiatorId;
  final bool missed;

  factory CallRecord.fromJson(Object? raw) {
    final j = jMap(raw);
    return CallRecord(
      id: jStr(j['id']),
      conversationId: jStr(j['conversationId']),
      kind: jStr(j['kind'], 'voice'),
      state: jStr(j['state']),
      createdAt: jTime(j['createdAt']),
      initiatorId: jStr(j['initiatorId']),
      missed: jBool(j['missed']),
    );
  }
}

class ConnectionRequest {
  const ConnectionRequest({required this.account, required this.at, required this.mutualInterests});
  final PublicAccount account;
  final DateTime at;
  final List<String> mutualInterests;

  factory ConnectionRequest.fromJson(Object? raw) {
    final j = jMap(raw);
    return ConnectionRequest(account: PublicAccount.fromJson(j['account']), at: jTime(j['at']), mutualInterests: jStrList(j['mutualInterests']));
  }
}

class RealtimeEvent {
  const RealtimeEvent(this.event, this.data);
  final String event;
  final Json data;
}

/// Outcome of starting a call. Media needs a LiveKit server; when the server
/// has none configured the app says so instead of pretending to connect.
class CallStart {
  const CallStart({required this.callId, required this.mediaConfigured, this.message});
  final String callId;
  final bool mediaConfigured;
  final String? message;
}
