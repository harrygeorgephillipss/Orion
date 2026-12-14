// Two people chatting through a real EPISTO server: the Cloudflare build of
// server/ running locally in CI (`wrangler dev`, reached from the emulator as
// 10.0.2.2:8787). The person on the phone signs up through the real screens
// without a passkey (the emulator can't make one); a friend is played by this
// test over the same HTTP API the app uses. Text, a photo, stickers, a lost
// session renewed with the device key, and signing out.
//
// Runs only with --dart-define=EPISTO_SERVER_TESTS=true (CI starts the server).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:episto/app/app.dart';
import 'package:episto/core/app_state.dart';
import 'package:episto/core/models.dart';
import 'package:episto/core/session_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

const enabled = bool.fromEnvironment('EPISTO_SERVER_TESTS');
const server = String.fromEnvironment('EPISTO_TEST_SERVER', defaultValue: 'http://10.0.2.2:8787');

final _shotKey = GlobalKey();
late AppState state;

Future<void> shot(WidgetTester tester, String name) async {
  await tester.pump();
  await tester.runAsync(() async {
    final boundary = _shotKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    final image = await boundary.toImage(pixelRatio: 1.5);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (data == null) return;
    final b64 = base64Encode(data.buffer.asUint8List());
    const size = 3000;
    final count = (b64.length / size).ceil();
    for (var i = 0; i < count; i++) {
      // ignore: avoid_print
      print('EPISTO-SHOT-PART $name $i $count ${b64.substring(i * size, math.min(b64.length, (i + 1) * size))}');
    }
  });
}

Future<void> settle(WidgetTester tester, [Duration d = const Duration(milliseconds: 600)]) async {
  final end = DateTime.now().add(d);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 50));
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

Future<void> until(WidgetTester tester, String what, bool Function() ok, {Duration timeout = const Duration(seconds: 30)}) async {
  final end = DateTime.now().add(timeout);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) throw TestFailure('Timed out waiting for: $what');
    await tester.pump(const Duration(milliseconds: 50));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  await settle(tester, const Duration(milliseconds: 300));
}

/// Scrolls the screen's list down until [finder] has something, when it
/// isn't built yet because it is further down (small screens, keyboard up).
Future<void> scrollTo(WidgetTester tester, Finder finder) async {
  final lists = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down);
  if (finder.evaluate().isNotEmpty || lists.evaluate().isEmpty) return;
  try {
    await tester.scrollUntilVisible(finder, 240, scrollable: lists.first, maxScrolls: 40);
  } catch (_) {
    // Not in this list: the caller's wait reports it.
  }
}

Future<void> tapText(WidgetTester tester, String text) async {
  // The keyboard hides the lower half of a small screen.
  FocusManager.instance.primaryFocus?.unfocus();
  final end = DateTime.now().add(const Duration(seconds: 4));
  while (find.text(text).evaluate().isEmpty && DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 50));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  await scrollTo(tester, find.text(text));
  await until(tester, text, () => find.text(text).evaluate().isNotEmpty);
  await tester.ensureVisible(find.text(text).first);
  await settle(tester, const Duration(milliseconds: 300));
  await tester.tap(find.text(text).first);
  await settle(tester);
}

Future<void> tapLabel(WidgetTester tester, String label) async {
  await until(tester, label, () => find.bySemanticsLabel(label).evaluate().isNotEmpty);
  await tester.tap(find.bySemanticsLabel(label).last);
  await settle(tester);
}

/// The friend: an account on the same server, used over the HTTP API.
class Friend {
  Friend(this.token, this.id, this.deviceId);
  final String token;
  final String id;
  final String deviceId;

  Map<String, String> get _auth => {'authorization': 'Bearer $token'};

  static Future<Json> _check(http.Response r) async {
    final body = r.body.isEmpty ? <String, dynamic>{} : jMap(jsonDecode(r.body));
    if (r.statusCode < 200 || r.statusCode >= 300) throw TestFailure('${r.request?.url}: ${r.statusCode} ${r.body}');
    return body;
  }

  static Future<Friend> signUp(String username, String name) async {
    final r = await http.post(
      Uri.parse('$server/v1/auth/device/register'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({'username': username, 'displayName': name, 'deviceKey': AppState.newDeviceKey(), 'deviceName': 'test', 'platform': 'test'}),
    );
    final j = await _check(r);
    return Friend(jStr(j['token']), jStr(jMap(j['account'])['id']), jStr(j['deviceId']));
  }

  Future<Json> post(String path, [Json? body]) async => _check(await http.post(
        Uri.parse('$server$path'),
        headers: {..._auth, 'content-type': 'application/json'},
        body: jsonEncode(body ?? const <String, dynamic>{}),
      ));

  Future<Json> get(String path) async => _check(await http.get(Uri.parse('$server$path'), headers: _auth));

  Future<Uint8List> download(String mediaId) async {
    final r = await http.get(Uri.parse('$server/v1/media/$mediaId'), headers: _auth);
    if (r.statusCode != 200) throw TestFailure('download $mediaId: ${r.statusCode}');
    return r.bodyBytes;
  }

  Future<String> upload(String conversationId, Uint8List bytes) async {
    final r = await http.post(
      Uri.parse('$server/v1/media?purpose=message&conversationId=${Uri.encodeComponent(conversationId)}'),
      headers: {..._auth, 'content-type': 'application/octet-stream'},
      body: bytes,
    );
    return jStr(jMap((await _check(r))['media'])['id']);
  }

  Future<void> say(String conversationId, MessageBody body) => post('/v1/conversations/$conversationId/messages', {
        'clientMsgId': 'cm${DateTime.now().microsecondsSinceEpoch}xx',
        'kind': 'application',
        'scheme': 'dev-plain-v0',
        'ciphertext': body.encode(),
      });

  Future<List<ChatMessage>> messages(String conversationId) async =>
      jList((await get('/v1/conversations/$conversationId/messages'))['messages']).map(ChatMessage.fromJson).toList();
}

/// A square PNG with transparency (a sticker), drawn on the phone.
Future<Uint8List> drawSticker() async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  canvas.drawCircle(const Offset(256, 256), 220, Paint()..color = const Color(0xFFF4A261));
  canvas.drawCircle(const Offset(256, 256), 120, Paint()..color = const Color(0xFF1B2A4A));
  final image = await rec.endRecording().toImage(512, 512);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return png!.buffer.asUint8List();
}

/// A photo for the phone to send (through the fake picker).
Future<String> drawPhoto(String name) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  canvas.drawRect(const Rect.fromLTWH(0, 0, 1200, 900), Paint()..color = const Color(0xFF0E3B4F));
  canvas.drawCircle(const Offset(800, 380), 160, Paint()..color = const Color(0xFFFFE8B0));
  final image = await rec.endRecording().toImage(1200, 900);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  final f = File('${(await getTemporaryDirectory()).path}/$name');
  await f.writeAsBytes(png!.buffer.asUint8List(), flush: true);
  return f.path;
}

class FakeImagePicker extends ImagePickerPlatform {
  String? next;

  @override
  Future<List<XFile>> getMedia({required MediaOptions options}) async => next == null ? <XFile>[] : [XFile(next!)];

  @override
  Future<XFile?> getImageFromSource({required ImageSource source, ImagePickerOptions options = const ImagePickerOptions()}) async =>
      next == null ? null : XFile(next!);

  @override
  Future<LostDataResponse> getLostData() async => LostDataResponse.empty();
}

/// The server tests run only when CI has started the server.
void serverTest(String name, Future<void> Function(WidgetTester) body) => testWidgets(name, body, skip: !enabled);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final picker = FakeImagePicker();
  final tag = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
  final me = 'phone$tag';
  late Friend friend;
  late String convId;

  serverTest('sign up on the phone without a passkey', (tester) async {
    ImagePickerPlatform.instance = picker;
    final health = await tester.runAsync(() => http.get(Uri.parse('$server/healthz')));
    expect(health?.statusCode, 200, reason: 'the local EPISTO server must be running');
    state = AppState();
    await tester.pumpWidget(RepaintBoundary(key: _shotKey, child: EpistoApp(state: state)));
    await tester.runAsync(state.bootstrap);
    await settle(tester, const Duration(seconds: 2));
    if (state.status == AuthStatus.signedIn) {
      await tester.runAsync(() => state.signOut());
      await settle(tester);
    }
    expect(await tester.runAsync(() => state.setServer(server)), isNull);
    await settle(tester, const Duration(seconds: 3));
    await tapText(tester, 'Create account');
    await until(tester, 'the sign-up screen', () => find.text('Create your account').evaluate().isNotEmpty);
    await tester.enterText(find.byType(TextField).at(0), me);
    await tester.enterText(find.byType(TextField).at(1), 'Test Phone');
    await settle(tester, const Duration(seconds: 1));
    await shot(tester, 'server-signup');
    await tapText(tester, 'Create without a passkey');
    await until(tester, 'recovery codes', () => find.text('Save your recovery codes').evaluate().isNotEmpty);
    expect(state.pendingRecoveryCodes?.length, 10);
    await shot(tester, 'server-recovery-codes');
    await tapText(tester, 'I have saved these codes');
    await tapText(tester, 'Continue');
    await until(tester, 'signed in', () => state.status == AuthStatus.signedIn && find.text('Chats').evaluate().isNotEmpty);
    expect(await tester.runAsync(() => SessionStore().deviceKey()), isNotNull, reason: 'the device key is kept for quiet renewal');
    expect(find.text('Not end-to-end encrypted yet'), findsNothing, reason: 'shown inside chats only');
  });

  serverTest('a friend connects and writes; the phone answers', (tester) async {
    await tester.pumpWidget(RepaintBoundary(key: _shotKey, child: EpistoApp(state: state)));
    await settle(tester);
    friend = (await tester.runAsync(() => Friend.signUp('friend$tag', 'Friend $tag')))!;
    await tester.runAsync(() async {
      await friend.post('/v1/connections/requests', {'accountId': state.me!.id});
      await state.repo.acceptConnection(friend.id);
      final conv = await friend.post('/v1/conversations/direct', {'accountId': state.me!.id});
      convId = jStr(jMap(conv['conversation'])['id']);
      await friend.say(convId, const MessageBody(kind: 'text', text: 'Hi from a real server'));
    });
    await until(tester, 'the chat in the list', () => find.text('Friend $tag').evaluate().isNotEmpty);
    await shot(tester, 'server-chats');
    await tapText(tester, 'Friend $tag');
    await until(tester, 'the message', () => find.text('Hi from a real server').evaluate().isNotEmpty);
    expect(find.text('Not end-to-end encrypted yet'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Hello back, through Cloudflare');
    await settle(tester, const Duration(milliseconds: 300));
    await tapLabel(tester, 'Send');
    await until(tester, 'my reply', () => find.text('Hello back, through Cloudflare').evaluate().isNotEmpty);
    final got = await tester.runAsync(() async {
      for (var i = 0; i < 20; i++) {
        final list = await friend.messages(convId);
        if (list.any((m) => m.body.text == 'Hello back, through Cloudflare')) return true;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      return false;
    });
    expect(got, isTrue, reason: 'the friend received the reply');
    // The friend's next message arrives live (WebSocket), without reloading.
    await tester.runAsync(() => friend.say(convId, const MessageBody(kind: 'text', text: 'Got it, live')));
    await until(tester, 'the live message', () => find.text('Got it, live').evaluate().isNotEmpty);
    await shot(tester, 'server-chat');
  });

  serverTest('a photo goes up; a sticker and a photo come down', (tester) async {
    await tester.pumpWidget(RepaintBoundary(key: _shotKey, child: EpistoApp(state: state)));
    await settle(tester);
    await tapText(tester, 'Friend $tag');
    await until(tester, 'the chat', () => find.text('Got it, live').evaluate().isNotEmpty);

    // Up: through the picker and the send screen, as a person would.
    picker.next = await tester.runAsync(() => drawPhoto('harbour.png'));
    await tapLabel(tester, 'Attach');
    await tapText(tester, 'Photos and videos');
    await until(tester, 'the send screen', () => find.text('Standard').evaluate().isNotEmpty);
    await tester.enterText(find.byType(TextField).last, 'Harbour at dusk');
    await settle(tester);
    await tapLabel(tester, 'Send');
    await until(tester, 'the photo bubble', () => find.text('Harbour at dusk').evaluate().isNotEmpty);
    final bytes = await tester.runAsync(() async {
      for (var i = 0; i < 40; i++) {
        final photo = (await friend.messages(convId)).where((m) => m.body.attachment?.kind == 'photo').toList();
        if (photo.isNotEmpty) {
          final a = photo.last.body.attachment!;
          expect(a.isRemote, isTrue, reason: 'the message names the uploaded file');
          expect(a.file, isEmpty, reason: "the phone's own path never travels");
          return friend.download(a.media!);
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      return null;
    });
    expect(bytes, isNotNull, reason: 'the friend got the photo');
    expect(bytes!.sublist(0, 3), [0xFF, 0xD8, 0xFF], reason: 'a JPEG (standard quality re-encodes on the phone)');

    // Down: the friend's own sticker (an uploaded PNG), one of EPISTO's, and a photo.
    await tester.runAsync(() async {
      final png = await drawSticker();
      final mid = await friend.upload(convId, png);
      await friend.say(
        convId,
        MessageBody(
          kind: 'sticker',
          attachment: Attachment(id: 's1', kind: 'sticker', file: '', name: 'sticker.png', mime: 'image/png', size: png.length, width: 512, height: 512, media: mid),
        ),
      );
      await friend.say(convId, const MessageBody(kind: 'sticker', attachment: Attachment(id: 's2', kind: 'sticker', file: '', name: 'Sticker', mime: '', size: 0, sticker: 'yay')));
      final photoMid = await friend.upload(convId, png);
      await friend.say(
        convId,
        MessageBody(
          kind: 'photo',
          text: 'From the friend',
          attachment: Attachment(id: 'p1', kind: 'photo', file: '', name: 'photo.png', mime: 'image/png', size: png.length, width: 512, height: 512, media: photoMid),
        ),
      );
    });
    await until(tester, 'the photo from the friend', () => find.text('From the friend').evaluate().isNotEmpty);
    // The chat downloads what it shows: the friend's photo is the newest message.
    final shown = await tester.runAsync(() async {
      for (var i = 0; i < 40; i++) {
        final list = await state.repo.messages(convId);
        final photo = list.map((m) => m.body.attachment).whereType<Attachment>().where((a) => a.isRemote && a.kind == 'photo' && a.width == 512).toList();
        if (photo.isNotEmpty && await state.repo.media!.fileFor(photo.last).exists()) return true;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      return false;
    });
    expect(shown, isTrue, reason: "the friend's photo was downloaded to the phone as the chat showed it");
    // The custom sticker downloads the same way (asked for directly here: on a
    // small screen it may be above the visible part of the chat).
    final sticker = await tester.runAsync(() async {
      final list = await state.repo.messages(convId);
      final a = list.map((m) => m.body.attachment).whereType<Attachment>().firstWhere((a) => a.isRemote && a.kind == 'sticker');
      final f = await state.repo.ensureMedia(a);
      return f == null ? null : await f.readAsBytes();
    });
    expect(sticker?.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47], reason: 'the sticker PNG arrived intact');
    await settle(tester, const Duration(seconds: 1));
    await shot(tester, 'server-media');
  });

  serverTest('a lost session comes back quietly with the device key', (tester) async {
    final token = await tester.runAsync(() => SessionStore().token());
    // The session ends on the server (as when it expires).
    await tester.runAsync(() => http.post(Uri.parse('$server/v1/auth/logout'), headers: {'authorization': 'Bearer $token'}));
    state = AppState();
    await tester.pumpWidget(RepaintBoundary(key: _shotKey, child: EpistoApp(state: state)));
    await tester.runAsync(state.bootstrap);
    await until(tester, 'signed in again', () => state.status == AuthStatus.signedIn);
    final fresh = await tester.runAsync(() => SessionStore().token());
    expect(fresh, isNot(token));
    await until(tester, 'the chat', () => find.text('Friend $tag').evaluate().isNotEmpty);
  });

  serverTest('signing out leaves nothing that could sign the phone back in', (tester) async {
    await tester.pumpWidget(RepaintBoundary(key: _shotKey, child: EpistoApp(state: state)));
    await settle(tester);
    final key = await tester.runAsync(() => SessionStore().deviceKey());
    final deviceId = await tester.runAsync(() => SessionStore().deviceId());
    await tester.runAsync(() => state.signOut());
    await settle(tester, const Duration(seconds: 1));
    expect(state.status, AuthStatus.signedOut);
    expect(await tester.runAsync(() => SessionStore().deviceKey()), isNull);
    final again = await tester.runAsync(() => http.post(
          Uri.parse('$server/v1/auth/device/login'),
          headers: {'content-type': 'application/json'},
          body: jsonEncode({'deviceId': deviceId, 'deviceKey': key}),
        ));
    expect(again?.statusCode, 401, reason: 'the device was revoked on the server');
  });
}
