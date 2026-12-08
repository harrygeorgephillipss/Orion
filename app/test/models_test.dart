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
