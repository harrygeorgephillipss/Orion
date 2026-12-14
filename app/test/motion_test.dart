import 'package:episto/app/app.dart';
import 'package:episto/core/app_state.dart';
import 'package:episto/core/local/local_store.dart';
import 'package:episto/design/wallpaper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/memory_session.dart';

/// Signed in on this phone with the sample people, on a phone-sized screen.
Future<(AppState, MemorySession, MemoryStore)> startOnPhone(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final session = MemorySession();
  final db = MemoryStore();
  final state = AppState(store: session, openLocalStore: () async => db, openMedia: () async => null);
  await tester.pumpWidget(EpistoApp(state: state));
  await state.bootstrap();
  await tester.pump();
  await tester.runAsync(() => state.startOnPhone(displayName: 'Harry', username: 'harry'));
  await settle(tester);
  return (state, session, db);
}

/// Lets animations finish (a fixed number of frames: the intro and the
/// typing dots never "settle").
Future<void> settle(WidgetTester tester, [int frames = 30]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> swipe(WidgetTester tester, Offset from, double dx) async {
  final g = await tester.startGesture(from);
  for (var i = 1; i <= 10; i++) {
    await g.moveTo(from + Offset(dx * i / 10, 0));
    await tester.pump(const Duration(milliseconds: 16));
  }
  await g.up();
  await settle(tester);
}

void main() {
  testWidgets('a sideways swipe moves between sections, and back', (tester) async {
    await startOnPhone(tester);
    // (Meera is on both screens: a chat in Chats, a Story in Stories.)
    expect(find.text('Night Readers'), findsOneWidget);
    expect(find.text('Add to your Story'), findsNothing);

    // Left, from the list of chats (not the Notes or the filters, which
    // scroll sideways themselves): Stories.
    final row = tester.getCenter(find.text('Night Readers'));
    await swipe(tester, Offset(300, row.dy), -240);
    expect(find.text('Night Readers'), findsNothing);
    expect(find.text('Add to your Story'), findsOneWidget);

    // Right: Chats again.
    await swipe(tester, const Offset(60, 520), 240);
    expect(find.text('Night Readers'), findsOneWidget);
    expect(find.text('Add to your Story'), findsNothing);

    // A short, slow drag is not enough: it springs back.
    await swipe(tester, Offset(300, row.dy), -30);
    expect(find.text('Night Readers'), findsOneWidget);
    expect(find.text('Add to your Story'), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the tab bar crossfades to the section tapped', (tester) async {
    await startOnPhone(tester);
    await tester.tap(find.text('Discover').last);
    await settle(tester);
    expect(find.text('Meera Pillai'), findsNothing);
    expect(find.text('Search @username or Episto ID'), findsOneWidget);
    await tester.tap(find.text('Chats').last);
    await settle(tester);
    expect(find.text('Meera Pillai'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a swipe to the right from the middle of a chat goes back', (tester) async {
    await startOnPhone(tester);
    await tester.tap(find.text('Meera Pillai'));
    await settle(tester);
    expect(find.text('Sending the photos tonight.'), findsOneWidget);

    // From the header (no message there to reply to).
    expect(find.byTooltip('Video call'), findsOneWidget);
    final header = tester.getCenter(find.text('Meera Pillai').last);
    await swipe(tester, Offset(header.dx - 60, header.dy), 260);
    expect(find.byTooltip('Video call'), findsNothing);
    expect(find.text('Night Readers'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a message swiped to the right is replied to', (tester) async {
    await startOnPhone(tester);
    await tester.tap(find.text('Meera Pillai'));
    await settle(tester);
    final bubble = tester.getCenter(find.text('Sending the photos tonight.'));
    await swipe(tester, Offset(bubble.dx, bubble.dy), 160);
    // Still in the chat, now replying.
    expect(find.text('Sending the photos tonight.'), findsWidgets);
    expect(find.text('Replying to Meera Pillai'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a chat wallpaper shows behind Chats and is kept', (tester) async {
    final (state, session, db) = await startOnPhone(tester);
    expect(find.byType(WallpaperView), findsNothing);
    await state.wallpaper.choose('dusk');
    await settle(tester, 5);
    expect(find.byType(WallpaperView), findsOneWidget);
    expect(session.values['wallpaper'], contains('dusk'));

    await state.wallpaper.setDim(0.4);
    expect(session.values['wallpaper'], contains('0.4'));

    // In a chat too.
    await tester.tap(find.text('Meera Pillai'));
    await settle(tester);
    expect(find.byType(WallpaperView), findsWidgets);
    await tester.pumpWidget(const SizedBox());

    // A new start of EPISTO keeps it.
    final again = AppState(store: session, openLocalStore: () async => db, openMedia: () async => null);
    await tester.runAsync(again.bootstrap);
    expect(again.wallpaper.id, 'dusk');
    expect(again.wallpaper.dim, closeTo(0.4, 0.001));
    expect(again.wallpaper.on, isTrue);
  });

  testWidgets('a Story pulled down closes over the screen it came from', (tester) async {
    await startOnPhone(tester);
    await tester.tap(find.text('Stories').last);
    await settle(tester);
    await tester.tap(find.text('Library, hour six. Send snacks.'), warnIfMissed: false);
    await settle(tester, 10);
    expect(find.byTooltip('Close'), findsOneWidget);

    // Pulled only a little, it springs back and stays open.
    final g = await tester.startGesture(const Offset(180, 300));
    for (var i = 1; i <= 5; i++) {
      await g.moveTo(Offset(180, 300 + 8.0 * i));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await g.up();
    await settle(tester, 12);
    expect(find.byTooltip('Close'), findsOneWidget);

    // Pulled further, it closes.
    final g2 = await tester.startGesture(const Offset(180, 300));
    for (var i = 1; i <= 10; i++) {
      await g2.moveTo(Offset(180, 300 + 24.0 * i));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g2.up();
    await settle(tester);
    expect(find.byTooltip('Close'), findsNothing);
    expect(find.text('Add to your Story'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
