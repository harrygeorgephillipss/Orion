import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'local/media_store.dart';
import 'models.dart';
import 'realtime.dart';

/// Everything the screens need. Two implementations: [ApiRepository]
/// (an EPISTO server) and [LocalRepository] (everything kept on this phone,
/// with sample people; always labelled as such in the UI).
abstract class Repository {
  /// True when EPISTO runs on this phone only, with sample people.
  bool get isLocal;
  String get myId;
  Stream<RealtimeEvent> get events;
  ValueListenable<LinkState> get linkState;
  String mediaUrl(String mediaId);
  Map<String, String> get mediaHeaders;

  /// The image for a Story's or avatar's media id, or null when there is none.
  ImageProvider? mediaImage(String mediaId);

  /// Where attachments are kept on this phone (null only in tests without
  /// storage). With a server it holds your uploads and downloaded copies.
  MediaStore? get media;

  /// This phone's copy of an attachment; with a server, downloads it first.
  /// Null when it isn't available (deleted, or a view-once already opened).
  Future<File?> ensureMedia(Attachment a);

  // ── Me & profile ──────────────────────────────────────────────────────
  Future<Me> me();
  Future<Me> updateProfile({String? displayName, String? bio});
  Future<List<String>> setInterests(List<String> interests);
  Future<Privacy> updatePrivacy(Privacy privacy);
  Future<List<String>> interestCatalog();
  Future<({String url, String epistoId, String username})> invite();
  Future<Profile> profile(String accountId);
  Future<Profile> lookup(String handle);

  // ── Chats ─────────────────────────────────────────────────────────────
  Future<List<Conversation>> conversations(String filter);
  Future<Conversation> conversation(String id);
  Future<List<ChatMessage>> messages(String conversationId, {int? before, int? after});
  Future<ChatMessage> send(String conversationId, MessageBody body, String clientMsgId);

  /// Marks view-once media as opened; its file is deleted.
  Future<void> viewOnceOpened(String conversationId, String messageId);
  Future<void> receipts(String conversationId, {int? delivered, int? read});
  Future<void> deleteMessage(String conversationId, String messageId);
  Future<Conversation> openDirect(String accountId);
  Future<Conversation> createGroup(String title, List<String> memberIds);
  Future<void> acceptRequest(String conversationId);
  Future<void> declineRequest(String conversationId);
  Future<void> setArchived(String conversationId, bool archived);
  void typing(String conversationId, bool typing);
  Future<List<PublicAccount>> connections();

  /// Online status for people you are connected with (others are omitted).
  Future<Map<String, bool>> presence(List<String> accountIds);

  // ── Stickers ──────────────────────────────────────────────────────────
  /// Stickers you made or saved, newest first. Kept on this phone.
  Future<List<Sticker>> stickers();

  /// Adds a sticker (a 512 × 512 PNG) to your collection.
  Future<Sticker> addSticker(Uint8List png);
  Future<void> deleteSticker(String id);

  // ── Notes ─────────────────────────────────────────────────────────────
  Future<List<NoteItem>> noteTray();
  Future<void> postNote(String text, {String audience = 'connections', String? prompt});
  Future<void> deleteNote(String id);
  Future<String> noteReply(String noteId);

  // ── Stories ───────────────────────────────────────────────────────────
  Future<List<StoryGroup>> storyFeed();
  Future<void> markStoryViewed(String id);
  Future<void> reactStory(String id, String emoji);
  Future<Story?> votePoll(String id, int option);
  Future<String> storyReply(String id);
  Future<void> createTextStory({required String text, required String background, required String font, required String audience, required int durationHours});
  Future<void> createPhotoStory({required Uint8List bytes, required String mime, String? caption, required String audience, required int durationHours});
  Future<List<StoryViewer>> storyViewers(String id);
  Future<void> deleteStory(String id);

  // ── Discover & people ─────────────────────────────────────────────────
  Future<List<Person>> suggestions({String? interest});
  Future<({List<Person> people, List<Circle> circles})> search(String query);
  Future<String> connect(String accountId);
  Future<void> dismiss(String accountId);
  Future<List<ConnectionRequest>> incomingRequests();
  Future<void> acceptConnection(String accountId);
  Future<void> declineConnection(String accountId);
  Future<void> block(String accountId);
  Future<void> report(String targetType, String targetId, String reason);

  // ── Circles ───────────────────────────────────────────────────────────
  Future<List<Circle>> myCircles();
  Future<List<Circle>> suggestedCircles({String? interest});
  Future<Circle> circle(String id);
  Future<Circle> createCircle({required String name, required String description, required String visibility, required List<String> interests});
  Future<String> joinCircle(String id);
  Future<void> leaveCircle(String id);
  Future<List<CirclePost>> posts(String circleId, String channelId);
  Future<CirclePost> createPost(String circleId, String channelId, String body);
  Future<void> setHeart(String postId, bool on);

  // ── Calls ─────────────────────────────────────────────────────────────
  Future<List<CallRecord>> callHistory();
  Future<CallStart> startCall(String conversationId, String kind);

  // ── Account & security ────────────────────────────────────────────────
  Future<List<SessionInfo>> sessions();
  Future<void> revokeSession(String id);
  Future<List<DeviceInfo>> devices();
  Future<void> revokeDevice(String id);
  Future<List<PasskeyInfo>> passkeys();

  /// Registers an extra passkey. During account recovery the server also
  /// returns a fresh set of recovery codes, which this returns.
  Future<List<String>?> addPasskey();
  Future<List<String>> regenerateRecoveryCodes();
  Future<int> recoveryCodesRemaining();
  Future<String> exportData();
  Future<void> deleteAccount(String confirmUsername);
  Future<void> signOut();
  Future<void> dispose();
}

/// Idempotency key for a message: retries reuse it, so the server never
/// stores a message twice.
String newClientMsgId() {
  const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  return 'm${List.generate(20, (_) => chars[_rng.nextInt(chars.length)]).join()}';
}

final Random _rng = Random.secure();
