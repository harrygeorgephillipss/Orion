import 'dart:convert';

import 'package:episto/app/config.dart';
import 'package:episto/core/models.dart';
import 'package:episto/core/repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('message envelope', () {
    test('round-trips a text message with a reply', () {
      const body = MessageBody(kind: 'text', text: 'Hello ✦ മലയാളം', replyToId: 'm1', replyPreview: 'Earlier');
      final decoded = MessageBody.decode('dev-plain-v0', body.encode(), false);
      expect(decoded.text, 'Hello ✦ മലയാളം');
      expect(decoded.replyToId, 'm1');
      expect(decoded.replyPreview, 'Earlier');
    });

    test('never pretends to read MLS ciphertext', () {
      final decoded = MessageBody.decode('mls', base64Encode([1, 2, 3]), false);
      expect(decoded.kind, 'unreadable');
    });

    test('deleted messages have no content', () {
      expect(MessageBody.decode('dev-plain-v0', null, true).kind, 'deleted');
    });

    test('garbage is handled without crashing', () {
      expect(MessageBody.decode('dev-plain-v0', 'not base64!', false).kind, 'unreadable');
    });
  });

  group('parsing', () {
    test('conversation from server JSON', () {
      final c = Conversation.fromJson({
        'id': 'c1',
        'type': 'direct',
        'lastSeq': 4,
        'unread': 2,
        'createdAt': 1700000000000,
        'me': {'role': 'member', 'state': 'request', 'readSeq': 2},
        'members': [
          {'account': {'id': 'me', 'username': 'harry', 'displayName': 'Harry', 'epistoId': 'EPI-82K9-X7P4'}, 'role': 'member', 'state': 'active', 'deliveredSeq': 4, 'readSeq': 4},
          {'account': {'id': 'p', 'username': 'meera.p', 'displayName': 'Meera'}, 'role': 'member', 'state': 'active', 'deliveredSeq': 3, 'readSeq': null},
        ],
      });
      expect(c.isRequest, isTrue);
      expect(c.displayTitle('me'), 'Meera');
      expect(c.peer('me')!.readSeq, isNull);
    });

    test('odd types fall back to defaults', () {
      final a = PublicAccount.fromJson({'id': 5, 'username': null});
      expect(a.id, '');
      expect(a.displayName, 'Unknown');
    });
  });

  group('saved on the phone', () {
    test('an attachment survives the envelope', () {
      final a = Attachment(
        id: 'a1',
        kind: 'voice',
        file: 'media/voice/a1.m4a',
        name: 'voice.m4a',
        mime: 'audio/mp4',
        size: 12345,
        durationMs: 7300,
        waveform: const [0.1, 0.5, 1.0],
        viewOnce: false,
      );
      final body = MessageBody(kind: 'voice', attachment: a, replyPreview: 'Hi');
      final back = MessageBody.decode('dev-plain-v0', body.encode(), false);
      expect(back.attachment!.durationMs, 7300);
      expect(back.attachment!.waveform, [0.1, 0.5, 1.0]);
      expect(back.attachment!.file, 'media/voice/a1.m4a');
      expect(back.summary, 'Voice message (0:07)');
      expect(back.replyPreview, 'Hi');
    });

    test('view once and opened are kept', () {
      final a = Attachment(id: 'p', kind: 'photo', file: 'x.jpg', name: 'photo.jpg', mime: 'image/jpeg', size: 1, viewOnce: true, openedAt: DateTime(2026, 1, 2));
      final back = Attachment.fromJson(a.toJson());
      expect(back.viewOnce, isTrue);
      expect(back.opened, isTrue);
      expect(MessageBody(kind: 'photo', attachment: a).summary, 'Photo (view once)');
    });

    test('stickers: EPISTO’s by name, yours as a file', () {
      const pack = Attachment(id: 's', kind: 'sticker', file: '', name: 'Sticker', mime: '', size: 0, sticker: 'haha');
      final back = MessageBody.decode('dev-plain-v0', const MessageBody(kind: 'sticker', attachment: pack).encode(), false);
      expect(back.attachment!.isBuiltinSticker, isTrue);
      expect(back.attachment!.sticker, 'haha');
      expect(back.summary, 'Sticker');
      const mine = Attachment(id: 'm', kind: 'sticker', file: 'media/stickers/a.png', name: 'sticker.png', mime: 'image/png', size: 9);
      expect(Attachment.fromJson(mine.toJson()).isBuiltinSticker, isFalse);
      expect(Attachment.fromJson(mine.toJson()).isSticker, isTrue);
      final s = Sticker(id: 's1', file: 'media/stickers/a.png', createdAt: DateTime(2026, 12, 9));
      expect(Sticker.fromJson(s.toJson()).file, s.file);
    });

    test('conversations, messages, stories and circles round-trip', () {
      final c = Conversation.fromJson({
        'id': 'c1',
        'type': 'group',
        'title': 'Night Readers',
        'lastSeq': 9,
        'unread': 3,
        'createdAt': 1700000000000,
        'lastMessageAt': 1700000500000,
        'me': {'role': 'owner', 'state': 'active', 'readSeq': 6, 'archived': true},
        'members': [
          {'account': {'id': 'me', 'username': 'harry', 'displayName': 'Harry', 'epistoId': 'EPI-1'}, 'role': 'owner', 'state': 'active', 'deliveredSeq': 9, 'readSeq': 9},
        ],
      });
      final c2 = Conversation.fromJson(jsonDecode(jsonEncode(c.toJson())));
      expect(c2.title, 'Night Readers');
      expect(c2.myRole, 'owner');
      expect(c2.myReadSeq, 6);
      expect(c2.archived, isTrue);
      expect(c2.lastMessageAt, c.lastMessageAt);
      expect(c2.members.single.account.epistoId, 'EPI-1');

      final m = ChatMessage(
        id: 'm1',
        conversationId: 'c1',
        seq: 3,
        senderId: 'me',
        clientMsgId: 'x',
        kind: 'application',
        scheme: 'dev-plain-v0',
        body: const MessageBody(kind: 'text', text: 'Hello'),
        createdAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
        deleted: false,
      );
      final m2 = ChatMessage.fromJson(jsonDecode(jsonEncode(m.toJson())));
      expect(m2.body.text, 'Hello');
      expect(m2.seq, 3);
      expect(ChatMessage.fromJson(m.copyWith(deleted: true).toJson()).body.kind, 'deleted');

      final s = Story(
        id: 's',
        ownerId: 'me',
        kind: 'text',
        text: 'Hi',
        background: 'moss',
        font: 'sans',
        audience: 'shared',
        createdAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
        expiresAt: DateTime.fromMillisecondsSinceEpoch(1700086400000),
        viewed: true,
        poll: const StoryPoll(question: 'Q', options: ['a', 'b'], counts: [1, 2], myVote: 1),
      );
      final s2 = Story.fromJson(jsonDecode(jsonEncode(s.toJson())));
      expect(s2.background, 'moss');
      expect(s2.poll!.counts, [1, 2]);
      expect(s2.poll!.myVote, 1);

      const circle = Circle(id: 'c', slug: 'c', name: 'C', description: 'd', visibility: 'public', memberCount: 3, interests: ['Music'], myRole: 'owner', myState: 'active');
      final circle2 = Circle.fromJson(jsonDecode(jsonEncode(circle.toJson())));
      expect(circle2.isMember, isTrue);
      expect(Circle.fromJson(circle.copyWith(clearMembership: true).toJson()).isMember, isFalse);
    });

    test('sizes and durations read naturally', () {
      expect(formatBytes(820), '820 B');
      expect(formatBytes(4 * 1024 * 1024 + 300000), '4.3 MB');
      expect(formatDuration(const Duration(seconds: 65)), '1:05');
      expect(formatDuration(const Duration(hours: 1, minutes: 2, seconds: 3)), '1:02:03');
    });
  });

  test('client message ids are URL-safe and unique', () {
    final ids = {for (var i = 0; i < 500; i++) newClientMsgId()};
    expect(ids.length, 500);
    expect(ids.every((id) => RegExp(r'^[A-Za-z0-9]{21}$').hasMatch(id)), isTrue);
  });

  test('server addresses must be https (except local development)', () {
    expect(AppConfig.validateServer('https://episto.example.com'), isNull);
    expect(AppConfig.validateServer('http://10.0.2.2:8080'), isNull);
    expect(AppConfig.validateServer('http://episto.example.com'), isNotNull);
    expect(AppConfig.validateServer('episto'), isNotNull);
  });
}
