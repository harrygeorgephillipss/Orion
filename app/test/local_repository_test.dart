import 'dart:io';
import 'dart:typed_data';

import 'package:episto/core/local/local_repository.dart';
import 'package:episto/core/local/local_store.dart';
import 'package:episto/core/local/media_store.dart';
import 'package:episto/core/models.dart';
import 'package:episto/core/repository.dart';
import 'package:episto/core/sticker_pack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late MemoryStore db;
  late Directory dir;

  setUp(() async {
    db = MemoryStore();
    dir = await Directory.systemTemp.createTemp('episto-test');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<LocalRepository> open({String? username}) =>
      LocalRepository.open(db, MediaStore(dir), username: username, displayName: username == null ? null : 'Harry');

  test('needs a profile the first time', () async {
    expect(() => open(), throwsStateError);
  });

  test('creates your profile and the sample people, and keeps them', () async {
    final r = await open(username: 'harry');
    final me = await r.me();
    expect(me.account.username, 'harry');
    expect(me.account.epistoId, matches(RegExp(r'^EPI-[0-9A-Z]{4}-[0-9A-Z]{4}$')));
    final chats = await r.conversations('inbox');
    expect(chats.map((c) => c.displayTitle('me')), containsAll(['Meera Pillai', 'Night Readers']));
    expect((await r.conversations('requests')).single.displayTitle('me'), 'Sofia Reyes');
    await r.flush();
    await r.dispose();

    final again = await open();
    expect((await again.me()).account.epistoId, me.account.epistoId);
    expect((await again.conversations('inbox')).length, chats.length);
    await again.dispose();
  });

  test('messages you send are saved, and the reply arrives and is saved too', () async {
    final r = await open(username: 'harry');
    final events = <String>[];
    r.events.listen((e) => events.add(e.event));
    final sent = await r.send('c-meera', const MessageBody(kind: 'text', text: 'Hello from the test'), newClientMsgId());
    expect(sent.seq, 7);
    // Sending twice with the same id stores it once.
    expect((await r.send('c-meera', const MessageBody(kind: 'text', text: 'Hello from the test'), sent.clientMsgId)).id, sent.id);
    await Future<void>.delayed(const Duration(milliseconds: 4200));
    expect(events, containsAll(['receipt', 'typing', 'message.new']));
    await r.flush();
    await r.dispose();

    final again = await open();
    final msgs = await again.messages('c-meera');
    expect(msgs.map((m) => m.body.text), contains('Hello from the test'));
    expect(msgs.last.senderId, 'meera');
    final chat = await again.conversation('c-meera');
    expect(chat.lastSeq, 8);
    expect(chat.peer('me')!.readSeq, 7);
    await again.dispose();
  });

  test('a view-once photo is opened by them, then its file is deleted', () async {
    final r = await open(username: 'harry');
    final media = r.media!;
    final src = File('${dir.path}/pick.jpg')..writeAsBytesSync(List.filled(2048, 7));
    final a = await media.savePhoto(src.path, full: true, viewOnce: true);
    expect(await media.fileFor(a).exists(), isTrue);
    final m = await r.send('c-kai', MessageBody(kind: 'photo', attachment: a), newClientMsgId());
    await Future<void>.delayed(const Duration(milliseconds: 3000));
    final after = (await r.messages('c-kai')).firstWhere((x) => x.id == m.id);
    expect(after.body.attachment!.opened, isTrue);
    expect(await media.fileFor(a).exists(), isFalse);
    await r.dispose();
  });

  test('deleting a message deletes its file', () async {
    final r = await open(username: 'harry');
    final media = r.media!;
    final src = File('${dir.path}/notes.pdf')..writeAsStringSync('%PDF-1.4 test');
    final a = await media.saveFile(src.path, name: 'notes.pdf');
    expect(a.mime, 'application/pdf');
    expect(a.extension, 'PDF');
    final m = await r.send('c-rohan', MessageBody(kind: 'file', attachment: a), newClientMsgId());
    await r.deleteMessage('c-rohan', m.id);
    expect(await media.fileFor(a).exists(), isFalse);
    expect((await r.messages('c-rohan')).firstWhere((x) => x.id == m.id).deleted, isTrue);
    expect((await media.usage())['files'], 0);
    await r.dispose();
  });

  test('expired Stories are deleted from storage, not just hidden', () async {
    final r = await open(username: 'harry');
    await r.createTextStory(text: 'Brief', background: 'ink', font: 'serif', audience: 'shared', durationHours: 1);
    await r.flush();
    await r.dispose();
    // Open again two hours later.
    final later = await LocalRepository.open(db, MediaStore(dir), now: DateTime.now().add(const Duration(hours: 2)));
    final feed = await later.storyFeed();
    expect(feed.where((g) => g.isMe), isEmpty);
    await later.flush();
    final rows = (await db.load())[T.stories];
    expect(rows.where((j) => j['ownerId'] == 'me'), isEmpty);
    await later.dispose();
  });

  test('erase removes the database and every file', () async {
    final r = await open(username: 'harry');
    final src = File('${dir.path}/v.m4a')..writeAsBytesSync(List.filled(100, 1));
    await r.media!.saveVoice(src.path, durationMs: 1000, waveform: const [0.2]);
    await r.erase();
    expect((await db.load()).isEmpty, isTrue);
    expect(await Directory('${dir.path}/media').exists(), isFalse);
  });

  test('your stickers: kept, sent as their own copy, deleted without touching chats', () async {
    final r = await open(username: 'harry');
    // A tiny PNG is enough: the collection does not decode it.
    final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4]);
    final first = await r.addSticker(png);
    final second = await r.addSticker(png);
    expect((await r.stickers()).map((s) => s.id), [second.id, first.id], reason: 'newest first');
    expect(first.file.startsWith('media/stickers/'), isTrue);

    final a = await r.media!.stickerAttachment(first.file);
    expect(a.kind, 'sticker');
    expect(a.file, isNot(first.file));
    final sent = await r.send('c-meera', MessageBody(kind: 'sticker', attachment: a), newClientMsgId());
    expect(sent.body.summary, 'Sticker');

    await r.deleteSticker(first.id);
    expect((await r.stickers()).map((s) => s.id), [second.id]);
    expect(await r.media!.fileOf(first.file).exists(), isFalse);
    expect(await r.media!.fileFor(a).exists(), isTrue, reason: 'the sent copy stays in the chat');

    // A sticker gets one of EPISTO's own stickers back.
    await Future<void>.delayed(const Duration(milliseconds: 4200));
    final reply = (await r.messages('c-meera')).last;
    expect(reply.senderId, isNot('me'));
    expect(reply.body.attachment?.isBuiltinSticker, isTrue);
    expect(stickerPack.containsKey(reply.body.attachment!.sticker), isTrue);

    await r.flush();
    await r.dispose();
    final again = await open();
    expect((await again.stickers()).map((s) => s.id), [second.id]);
    final saved = (await again.messages('c-meera')).where((m) => m.body.attachment?.isSticker ?? false).toList();
    expect(saved.length, 2);
    await again.dispose();
  });

  test('reports are not pretended to be sent', () async {
    final r = await open(username: 'harry');
    expect(() => r.report('message', 'x', 'spam'), throwsStateError);
    await r.dispose();
  });
}
