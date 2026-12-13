// On-device checks of EPISTO on this phone: the intro, setting up, chatting,
// every kind of attachment through the real screens, and that everything is
// kept after the database is closed and opened again. Runs on the Android
// emulator in CI (.github/workflows/android.yml); tool/grant_loop.sh grants
// the camera, microphone and notification permissions, so no system dialog
// interrupts the test.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:episto/app/app.dart';
import 'package:episto/core/app_state.dart';
import 'package:episto/core/local/media_store.dart';
import 'package:episto/core/models.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

final _shotKey = GlobalKey();
late AppState state;

/// The screen, printed in pieces as "EPISTO-SHOT-PART name index count data"
/// lines that the CI log keeps intact.
Future<void> shot(WidgetTester tester, String name, {double ratio = 1.5}) async {
  await tester.pump();
  await tester.runAsync(() async {
    final boundary = _shotKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    final image = await boundary.toImage(pixelRatio: ratio);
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

Future<void> until(WidgetTester tester, String what, bool Function() ok, {Duration timeout = const Duration(seconds: 25)}) async {
  final end = DateTime.now().add(timeout);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) throw TestFailure('Timed out waiting for: $what');
    await tester.pump(const Duration(milliseconds: 50));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  await settle(tester, const Duration(milliseconds: 300));
}

Future<void> granted(Permission p) async {
  final end = DateTime.now().add(const Duration(seconds: 90));
  while (!await p.isGranted) {
    if (DateTime.now().isAfter(end)) throw TestFailure('$p was not granted by tool/grant_loop.sh');
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
}

/// Scrolls the screen's list down until [finder] has something, when it
/// isn't built yet because it is further down (small screens).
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
  // Give the screen a moment to load, then look further down its list.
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

/// Waits until the chat with Meera holds a message that matches [test].
Future<ChatMessage> savedInMeera(WidgetTester tester, String what, bool Function(ChatMessage m) test) async {
  final end = DateTime.now().add(const Duration(seconds: 30));
  while (true) {
    await loadMeera(tester);
    final hit = meeraMessages.where(test).toList();
    if (hit.isNotEmpty) return hit.last;
    if (DateTime.now().isAfter(end)) throw TestFailure('Not saved: $what');
    await settle(tester, const Duration(milliseconds: 400));
  }
}

Future<void> tapLabel(WidgetTester tester, String label) async {
  await until(tester, label, () => find.bySemanticsLabel(label).evaluate().isNotEmpty);
  await tester.tap(find.bySemanticsLabel(label).last);
  await settle(tester);
}

/// A large test photo (2400 × 1800), drawn on the phone.
Future<String> makePhoto(String name) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  const w = 2400.0, h = 1800.0;
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, w, h),
    Paint()..shader = ui.Gradient.linear(Offset.zero, const Offset(0, h), [const Color(0xFF1B2A4A), const Color(0xFFF4A261)]),
  );
  canvas.drawCircle(const Offset(w * 0.7, h * 0.42), 220, Paint()..color = const Color(0xFFFFE8B0));
  canvas.drawRect(const Rect.fromLTWH(0, h * 0.62, w, h * 0.38), Paint()..color = const Color(0xFF0E3B4F));
  final image = await rec.endRecording().toImage(w.toInt(), h.toInt());
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  final dir = await getTemporaryDirectory();
  final f = File('${dir.path}/$name');
  await f.writeAsBytes(png!.buffer.asUint8List(), flush: true);
  return f.path;
}

/// Stands in for Android's photo picker and camera app.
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

/// Stands in for Android's document picker.
class FakeFilePicker extends FilePicker {
  FakeFilePicker(this.path, this.name);
  final String path;
  final String name;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async =>
      FilePickerResult([PlatformFile(path: path, name: name, size: File(path).lengthSync())]);
}

/// Types a PIN on EPISTO's number pad.
Future<void> enterPin(WidgetTester tester, String pin) async {
  for (final d in pin.split('')) {
    await until(tester, 'key $d', () => find.text(d).evaluate().isNotEmpty);
    await tester.tap(find.text(d).last);
    await settle(tester, const Duration(milliseconds: 250));
  }
  await settle(tester);
}

Future<void> openSettings(WidgetTester tester) async {
  await tapText(tester, 'Profile');
  await until(tester, 'profile', () => find.byTooltip('Settings').evaluate().isNotEmpty || find.text('Settings').evaluate().isNotEmpty);
  if (find.byTooltip('Settings').evaluate().isNotEmpty) {
    await tester.tap(find.byTooltip('Settings').first);
  } else {
    await tester.tap(find.text('Settings').first);
  }
  await settle(tester);
}

List<ChatMessage> meeraMessages = [];

Future<void> loadMeera(WidgetTester tester) async {
  await tester.runAsync(() async {
    meeraMessages = await state.repo.messages('c-meera');
  });
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final picker = FakeImagePicker();

  testWidgets('the intro, then setting up on this phone', (tester) async {
    ImagePickerPlatform.instance = picker;
    state = AppState();
    await tester.pumpWidget(RepaintBoundary(key: _shotKey, child: EpistoApp(state: state)));
    await tester.runAsync(state.bootstrap);
    await settle(tester, const Duration(milliseconds: 1300));
    await shot(tester, 'intro-brand');
    await settle(tester, const Duration(seconds: 3));
    await shot(tester, 'intro-page-1');
    expect(find.text('No phone number. Ever.'), findsOneWidget);

    await tapText(tester, 'Get started');
    await until(tester, 'setup screen', () => find.text('Make it yours').evaluate().isNotEmpty);
    await tester.enterText(find.byType(TextField).at(0), 'Harry');
    await tester.enterText(find.byType(TextField).at(1), 'harry');
    await settle(tester);
    await shot(tester, 'setup');
    await granted(Permission.notification);
    await tapText(tester, 'Continue');
    await until(tester, 'chats', () => state.status == AuthStatus.signedIn && find.text('Meera Pillai').evaluate().isNotEmpty);
    expect(find.text('On this phone · sample people · nothing is sent'), findsOneWidget);
    await shot(tester, 'chats');
  });

  testWidgets('a conversation: send, the reply arrives', (tester) async {
    await tester.pumpWidget(RepaintBoundary(key: _shotKey, child: EpistoApp(state: state)));
    await settle(tester);
    await tapText(tester, 'Meera Pillai');
    await until(tester, 'the chat', () => find.text('Sending the photos tonight.').evaluate().isNotEmpty);
    await tester.enterText(find.byType(TextField).last, 'Hello from the integration test');
    await settle(tester, const Duration(milliseconds: 300));
    await tapLabel(tester, 'Send');
    await until(tester, 'my message', () => find.text('Hello from the integration test').evaluate().isNotEmpty);
    await until(tester, 'a reply', () => find.text('Ha, yes!').evaluate().isNotEmpty, timeout: const Duration(seconds: 12));
    await shot(tester, 'conversation-reply');
  });

  testWidgets('a photo in standard quality, through the picker and the send screen', (tester) async {
    await tester.pumpWidget(RepaintBoundary(key: _shotKey, child: EpistoApp(state: state)));
    await settle(tester);
    await tapText(tester, 'Meera Pillai');
    picker.next = await tester.runAsync(() => makePhoto('beach.png'));
    await tapLabel(tester, 'Attach');
    await shot(tester, 'attach-menu');
    await tapText(tester, 'Photos and videos');
    await until(tester, 'the send screen', () => find.text('Standard').evaluate().isNotEmpty);
    await tester.enterText(find.byType(TextField).last, 'Low tide');
    await settle(tester);
    await shot(tester, 'send-photo');
    await tapLabel(tester, 'Send');
    await until(tester, 'the photo bubble', () => find.text('Low tide').evaluate().isNotEmpty);
    final photo = (await savedInMeera(tester, 'the photo', (m) => m.body.attachment?.kind == 'photo')).body.attachment!;
    await settle(tester, const Duration(seconds: 1));
    await shot(tester, 'photo-sent');
    expect(photo.mime, 'image/jpeg');
    expect(math.max(photo.width!, photo.height!), MediaStore.standardSide);
    expect(photo.file.startsWith('media/photos/'), isTrue);
    expect(await tester.runAsync(() => state.repo.media!.fileFor(photo).exists()), isTrue);
  });

  testWidgets('view once: opened by them, then gone', (tester) async {
    await tester.pumpWidget(RepaintBoundary(key: _shotKey, child: EpistoApp(state: state)));
    await settle(tester);
    await tapText(tester, 'Meera Pillai');
    picker.next = await tester.runAsync(() => makePhoto('once.png'));
    await tapLabel(tester, 'Attach');
    await tapText(tester, 'Photos and videos');
    await until(tester, 'the send screen', () => find.text('Standard').evaluate().isNotEmpty);
    await tapLabel(tester, 'View once');
    await tapLabel(tester, 'Send');
    await until(tester, 'the view-once bubble', () => find.text('View once · not opened yet').evaluate().isNotEmpty);
    await until(tester, 'opened', () => find.text('Opened').evaluate().isNotEmpty, timeout: const Duration(seconds: 30));
    await shot(tester, 'view-once-opened');
    final once = (await savedInMeera(tester, 'the view-once photo', (m) => m.body.attachment?.viewOnce ?? false)).body.attachment!;
    expect(once.opened, isTrue);
    expect(await tester.runAsync(() => state.repo.media!.fileFor(once).exists()), isFalse);
  });

  testWidgets('a document', (tester) async {
    await tester.pumpWidget(RepaintBoundary(key: _shotKey, child: EpistoApp(state: state)));
    await settle(tester);
    await tapText(tester, 'Meera Pillai');
    final path = await tester.runAsync(() async {
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/Reading list.pdf');
      await f.writeAsString('%PDF-1.4\n% EPISTO test document\n${'x' * 40000}\n');
      return f.path;
    });
    FilePicker.platform = FakeFilePicker(path!, 'Reading list.pdf');
    await tapLabel(tester, 'Attach');
    await tapText(tester, 'Document');
    await until(tester, 'the document bubble', () => find.text('Reading list.pdf').evaluate().isNotEmpty);
    await savedInMeera(tester, 'the document', (m) => m.body.attachment?.kind == 'file');
    await settle(tester, const Duration(seconds: 1));
    await tester.tap(find.text('Reading list.pdf').first);
    await until(tester, 'document actions', () => find.text('Open with…').evaluate().isNotEmpty);
    await shot(tester, 'document-actions');
    await tester.tapAt(const Offset(10, 10));
    await settle(tester);
  });

  testWidgets('a voice message: record, send, play', (tester) async {
    await tester.pumpWidget(RepaintBoundary(key: _shotKey, child: EpistoApp(state: state)));
    await settle(tester);
    await tapText(tester, 'Meera Pillai');
    await tester.runAsync(() => granted(Permission.microphone));
    await tapLabel(tester, 'Record a voice message');
    await until(tester, 'recording', () => find.bySemanticsLabel('Send voice message').evaluate().isNotEmpty);
    await settle(tester, const Duration(milliseconds: 2500));
    await shot(tester, 'recording');
    await tapLabel(tester, 'Send voice message');
    await until(tester, 'the voice bubble', () => find.bySemanticsLabel('Play voice message').evaluate().isNotEmpty, timeout: const Duration(seconds: 30));
    await settle(tester, const Duration(seconds: 1));
    await tapLabel(tester, 'Play voice message');
    await until(tester, 'playing', () => find.bySemanticsLabel('Pause voice message').evaluate().isNotEmpty, timeout: const Duration(seconds: 10));
    await shot(tester, 'voice-playing');
    final voice = (await savedInMeera(tester, 'the voice message', (m) => m.body.attachment?.kind == 'voice')).body.attachment!;
    expect(voice.durationMs, greaterThan(1500));
    expect(voice.waveform, isNotEmpty);
  });

  testWidgets('stickers: EPISTO’s own, and one made from a photo', (tester) async {
    await tester.pumpWidget(RepaintBoundary(key: _shotKey, child: EpistoApp(state: state)));
    await settle(tester);
    await tapText(tester, 'Meera Pillai');
    await tapLabel(tester, 'Stickers');
    await until(tester, 'the tray', () => find.bySemanticsLabel('EPISTO stickers').evaluate().isNotEmpty);
    await tapLabel(tester, 'EPISTO stickers');
    await settle(tester);
    await shot(tester, 'sticker-tray');
    await tapLabel(tester, 'Send Haha sticker');
    final pack = (await savedInMeera(tester, 'the Haha sticker', (m) => m.body.attachment?.sticker == 'haha')).body.attachment!;
    expect(pack.isBuiltinSticker, isTrue);
    // Meera answers a sticker with one of EPISTO's.
    await savedInMeera(tester, 'a sticker back', (m) => m.senderId != 'me' && (m.body.attachment?.isBuiltinSticker ?? false));

    await tapLabel(tester, 'Mine stickers');
    picker.next = await tester.runAsync(() => makePhoto('sticker-source.png'));
    await tapLabel(tester, 'Make a sticker');
    await tapText(tester, 'Choose a photo');
    await until(tester, 'the sticker editor', () => find.text('White outline').evaluate().isNotEmpty);
    await settle(tester, const Duration(seconds: 1));
    await tapText(tester, 'Heart');
    await tester.enterText(find.byType(TextField).last, 'Low tide');
    await settle(tester);
    await shot(tester, 'sticker-editor');
    await tapText(tester, 'Save');
    await until(tester, 'the new sticker in the tray', () => find.bySemanticsLabel('Send your sticker 1').evaluate().isNotEmpty);
    final mine = await tester.runAsync(() => state.repo.stickers());
    expect(mine, hasLength(1));
    final png = await tester.runAsync(() => state.repo.media!.fileOf(mine!.first.file).readAsBytes());
    expect(png!.sublist(1, 4), [0x50, 0x4E, 0x47], reason: 'saved as a PNG');

    await tapLabel(tester, 'Send your sticker 1');
    final sent = (await savedInMeera(tester, 'my sticker', (m) => (m.body.attachment?.isSticker ?? false) && !m.body.attachment!.isBuiltinSticker))
        .body
        .attachment!;
    expect(sent.file.startsWith('media/stickers/'), isTrue);
    expect(sent.file, isNot(mine!.first.file), reason: 'the message keeps its own copy');
    expect(await tester.runAsync(() => state.repo.media!.fileFor(sent).exists()), isTrue);
    await settle(tester, const Duration(seconds: 1));
    await shot(tester, 'sticker-sent');
  });

  testWidgets('settings: permissions and storage', (tester) async {
    await tester.pumpWidget(RepaintBoundary(key: _shotKey, child: EpistoApp(state: state)));
    await settle(tester);
    await tapText(tester, 'Profile');
    await until(tester, 'profile', () => find.byTooltip('Settings').evaluate().isNotEmpty || find.text('Settings').evaluate().isNotEmpty);
    if (find.byTooltip('Settings').evaluate().isNotEmpty) {
      await tester.tap(find.byTooltip('Settings').first);
    } else {
      await tester.tap(find.text('Settings').first);
    }
    await settle(tester);
    await tapText(tester, 'Permissions');
    await until(tester, 'statuses', () => find.text('Allowed').evaluate().length >= 3);
    await shot(tester, 'permissions');
    await tester.pageBack();
    await settle(tester);
    await tapText(tester, 'Storage');
    await until(tester, 'usage', () => find.text('used by EPISTO on this phone').evaluate().isNotEmpty);
    await shot(tester, 'storage');
  });

  testWidgets('app lock: EPISTO’s own PIN, not the phone’s', (tester) async {
    await tester.pumpWidget(RepaintBoundary(key: _shotKey, child: EpistoApp(state: state)));
    await settle(tester);
    await openSettings(tester);
    await tapText(tester, 'App lock');
    await tapText(tester, 'Turn on app lock');
    await until(tester, 'choosing a PIN', () => find.text('Choose a PIN for EPISTO').evaluate().isNotEmpty);
    await enterPin(tester, '2580');
    await tapText(tester, 'Next');
    await until(tester, 'confirming the PIN', () => find.text('Enter it again').evaluate().isNotEmpty);
    await enterPin(tester, '2580');
    await until(tester, 'the lock on', () => state.lock.enabled && find.text('Change PIN').evaluate().isNotEmpty);
    await shot(tester, 'app-lock-settings');

    state.lock.lockNow();
    await until(tester, 'the lock screen', () => find.text('Enter your EPISTO PIN').evaluate().isNotEmpty);
    await shot(tester, 'lock-screen');
    await enterPin(tester, '1111');
    await until(tester, 'a wrong PIN', () => find.text('Wrong PIN. Try again.').evaluate().isNotEmpty);
    expect(state.lock.locked, isTrue);
    await enterPin(tester, '2580');
    await until(tester, 'unlocked', () => !state.lock.locked && find.text('Change PIN').evaluate().isNotEmpty);

    // Off again, which asks for the PIN, for the checks that follow.
    await tester.tap(find.byType(Switch).first);
    await until(tester, 'the PIN check', () => find.text('Enter your current PIN').evaluate().isNotEmpty);
    await enterPin(tester, '2580');
    await until(tester, 'the lock off', () => !state.lock.enabled);
  });

  testWidgets('everything is kept when EPISTO is closed and opened again', (tester) async {
    await tester.pumpWidget(RepaintBoundary(key: _shotKey, child: EpistoApp(state: state)));
    await settle(tester);
    // Leaving closes the database; starting again reads it from storage.
    await tester.runAsync(() => state.signOut());
    expect(state.hasRepo, isFalse);
    final resumed = await tester.runAsync(state.resumeOnPhone);
    expect(resumed, isTrue);
    await loadMeera(tester);
    expect(meeraMessages.map((m) => m.body.text), containsAll(['Hello from the integration test', 'Low tide']));
    expect(meeraMessages.where((m) => m.body.attachment?.kind == 'voice'), isNotEmpty);
    expect(meeraMessages.where((m) => m.body.attachment?.kind == 'file'), isNotEmpty);
    expect(state.me!.account.username, 'harry');
  });

  // Every other screen, on the emulator's small 320 × 640 screen: anything
  // that doesn't fit (an overflow) fails this test, and the screenshots are
  // there to check alignment by eye.
  testWidgets('a tour of every screen on a small phone', (tester) async {
    await tester.pumpWidget(RepaintBoundary(key: _shotKey, child: EpistoApp(state: state)));
    await settle(tester);
    GoRouter router() => GoRouter.of(tester.element(find.byType(Navigator).first));

    Future<void> tab(String path, String name) async {
      router().go(path);
      await settle(tester, const Duration(milliseconds: 1400));
      await shot(tester, name, ratio: 1);
    }

    Future<void> open(String path, String name, {Duration wait = const Duration(milliseconds: 1400)}) async {
      unawaited(router().push(path));
      await settle(tester, wait);
      await shot(tester, name, ratio: 1);
      router().pop();
      await settle(tester, const Duration(milliseconds: 500));
    }

    // The create sheet and a new Note.
    await tester.tap(find.byTooltip('Create: message, Story, Note or Circle'));
    await settle(tester);
    await shot(tester, 'tour-create-sheet', ratio: 1);
    await tester.tapAt(const Offset(10, 60));
    await settle(tester);
    await tapText(tester, 'Your note');
    await until(tester, 'the note sheet', () => find.text('New Note').evaluate().isNotEmpty);
    await shot(tester, 'tour-new-note', ratio: 1);
    // With the keyboard up the sheet can reach the top, so close it directly.
    Navigator.of(tester.element(find.text('New Note').last)).pop();
    await settle(tester);
    expect(find.text('New Note'), findsNothing);

    await tab('/stories', 'tour-stories');
    await open('/story-view/0', 'tour-story-viewer', wait: const Duration(milliseconds: 1800));
    await open('/story-new', 'tour-story-new');
    await tab('/discover', 'tour-discover');
    await open('/person/meera', 'tour-person');
    await open('/requests', 'tour-requests');
    await tab('/circles', 'tour-circles');
    await open('/circle/circ-night', 'tour-circle');
    await open('/circle-new', 'tour-circle-new');
    await tab('/profile', 'tour-profile');
    await open('/edit-profile', 'tour-edit-profile');
    await open('/settings', 'tour-settings');
    await tab('/chats', 'tour-chats');
    await open('/new-chat', 'tour-new-chat');
    await open('/calls', 'tour-calls');
    await open('/chat/c-night', 'tour-group-chat');
    await open('/chat/c-sofia', 'tour-request-chat');

  });

  testWidgets('erasing removes the database and the files', (tester) async {
    final media = state.repo.media!;
    await tester.runAsync(state.eraseOnPhone);
    expect(state.status, AuthStatus.signedOut);
    expect(await tester.runAsync(() => Directory('${media.root.path}/media').exists()), isFalse);
    final again = await tester.runAsync(state.resumeOnPhone);
    expect(again, isFalse);
  });
}
