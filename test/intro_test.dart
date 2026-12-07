import 'dart:typed_data';

import 'package:eidos/ui/intro.dart';
import 'package:eidos/ui/minimal.dart';
import 'package:eidos/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the point of light starts at the crescent tail and comes to rest at its tip', () {
    expect(introPathAt(0), const Offset(318, 650));
    expect(introPathAt(1.0), const Offset(64, 230));
    expect(introPathAt(1.0165).dx, closeTo(86, 0.5));
    expect(introPathAt(5), const Offset(665, 294));
  });

  test('the reference frame covers the screen and keeps its proportions', () {
    const size = Size(412, 915);
    const k = 915 / 2340;
    final mark = introCover(size, kIntroMarkBox);
    expect(mark.width, closeTo(690 * k, 1e-9));
    expect(mark.height / mark.width, closeTo(754 / 690, 1e-9));
    final frame = introCover(size, const Rect.fromLTWH(0, 0, 1080, 2340));
    expect(frame.center.dx, closeTo(206, 1e-9));
    expect(frame.top, closeTo(0, 1e-9));
    expect(frame.width, greaterThanOrEqualTo(412));
  });

  test('each pixel arrives at its own frame with a two-frame soft front', () {
    expect(introRevealAlpha(10, 12), 0);
    expect(introRevealAlpha(11, 12), closeTo(0, 1e-9));
    expect(introRevealAlpha(12, 12), closeTo(0.5, 1e-9));
    expect(introRevealAlpha(13, 12), closeTo(1, 1e-9));
    expect(introRevealAlpha(256, 255), 1);
  });

  test('strokes are drawn in the order, and at the frame, the reference drew them', () {
    // Five pixels: drawn at frames 5, 10 and 10, a halo pixel (255) and an
    // empty one.
    final r = StrokeReveal(5, 1, Uint8List.fromList([255, 200, 255, 120, 0]), Uint8List.fromList([5, 10, 10, 255, 3]));
    int a(int p) => r.pixels[p * 4 + 3];
    expect(r.strokePixels, 3);
    expect(r.advance(2), isFalse);
    expect([for (var p = 0; p < 5; p++) a(p)], [0, 0, 0, 0, 0]);
    expect(r.advance(5), isTrue);
    expect(a(0), 128, reason: 'the soft front: half way in');
    r.advance(6);
    expect(a(0), 255);
    expect(a(1), 0);
    r.advance(12);
    expect(a(1), 200, reason: 'keeps the mark\'s own soft edges');
    expect(a(2), 255);
    expect(a(3), 0, reason: 'the halo waits for the flare');
    expect(a(4), 0, reason: 'empty pixels stay empty');
    expect(r.pixels[0], a(0), reason: 'premultiplied white');
  });

  test('the header images keep the intro images\' proportions', () {
    expect(kHeaderMarkSize.width / kHeaderMarkSize.height, closeTo(kIntroMarkBox.width / kIntroMarkBox.height, 0.002));
    expect(kHeaderWordSize.width / kHeaderWordSize.height, closeTo(kIntroWordBox.width / kIntroWordBox.height, 1e-9));
  });

  testWidgets('with the intro switched off the app shows at once', (t) async {
    introPhase.value = IntroPhase.playing;
    await t.pumpWidget(MaterialApp(home: IntroHost(enabled: false, child: const Text('app'))));
    expect(find.text('app'), findsOneWidget);
    expect(find.byKey(introCanvasKey), findsNothing);
    expect(introPhase.value, IntroPhase.done);
    expect(introClock.value, kIntroIdle);
  });

  testWidgets('the intro plays through, glides into the header and leaves the app in place', (t) async {
    await t.pumpWidget(MaterialApp(
      theme: EidosTheme.dark(),
      home: IntroHost(
        enabled: true,
        reduceMotion: false,
        child: const Scaffold(body: SafeArea(child: Column(children: [HeaderBrand(), Text('app')]))),
      ),
    ));
    expect(introPhase.value, IntroPhase.playing);
    expect(find.byKey(introCanvasKey), findsOneWidget);
    // The pictures decode for real: let real time pass until the drawing
    // has started.
    for (var i = 0; i < 50 && introTime.value == 0; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(introTime.value, greaterThan(0), reason: 'the intro pictures loaded and the drawing began');
    for (var i = 0; i < 80 && introPhase.value == IntroPhase.playing; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(introTime.value, IntroTimeline.handoff);
    expect(introPhase.value, IntroPhase.handoff, reason: 'the header is there, so the mark glides to it');
    for (var i = 0; i < 40 && find.byKey(introCanvasKey).evaluate().isNotEmpty; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(introCanvasKey), findsNothing);
    expect(introPhase.value, IntroPhase.done);
    expect(introClock.value, kIntroIdle);
    expect(find.text('app'), findsOneWidget);
    expect(t.widget<Opacity>(find.ancestor(of: find.byKey(headerMarkKey), matching: find.byType(Opacity)).first).opacity, 1);
  });

  testWidgets('the app enters after the hand-off; with no intro it is simply there', (t) async {
    introClock.value = kIntroIdle;
    await t.pumpWidget(MaterialApp(home: IntroReveal.row(0, child: const Text('row'))));
    double opacity() => t.widget<Opacity>(find.ancestor(of: find.text('row'), matching: find.byType(Opacity)).first).opacity;
    expect(opacity(), 1);
    introClock.value = -1;
    await t.pump();
    expect(opacity(), 0);
    introClock.value = 1.15;
    await t.pump();
    expect(opacity(), inExclusiveRange(0, 1));
    introClock.value = kIntroIdle;
    await t.pump();
    expect(opacity(), 1);
  });

  testWidgets('edges soften only where there is more to scroll', (t) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: EdgeFade(child: ListView(children: [for (var i = 0; i < 60; i++) SizedBox(height: 40, child: Text('row $i'))])),
      ),
    ));
    await t.pump();
    Finder veils() => find.descendant(of: find.byType(EdgeFade), matching: find.byType(DecoratedBox));
    expect(veils(), findsOneWidget, reason: 'at the top only the bottom edge fades');
    await t.drag(find.byType(ListView), const Offset(0, -200));
    await t.pump();
    expect(veils(), findsNWidgets(2));
    await t.drag(find.byType(ListView), const Offset(0, -10000));
    await t.pumpAndSettle();
    expect(veils(), findsOneWidget, reason: 'at the end only the top edge fades');
  });

  testWidgets('the tab bar dot follows the page and the icons light up', (t) async {
    final pos = ValueNotifier<double>(0);
    var tapped = -1;
    const items = [
      NavItem('A', Icons.home_outlined, Icons.home),
      NavItem('B', Icons.folder_outlined, Icons.folder),
      NavItem('C', Icons.edit_outlined, Icons.edit),
    ];
    await t.pumpWidget(MaterialApp(
      theme: EidosTheme.dark(),
      home: Scaffold(bottomNavigationBar: MinimalNavBar(items: items, position: pos, onTap: (i) => tapped = i)),
    ));
    final dot = find.byWidgetPredicate((w) => w is Container && w.decoration is BoxDecoration && (w.decoration! as BoxDecoration).shape == BoxShape.circle);
    final a = t.getTopLeft(dot).dx;
    pos.value = 1.5;
    await t.pump();
    final b = t.getTopLeft(dot).dx;
    expect(b - a, closeTo(t.getSize(find.byType(MinimalNavBar)).width / 3 * 1.5, 1));
    Color iconColor(IconData d) => t.widget<Icon>(find.byIcon(d)).color!;
    pos.value = 1;
    await t.pump();
    final cs = EidosTheme.dark().colorScheme;
    expect(iconColor(Icons.folder_outlined), cs.primary);
    expect(iconColor(Icons.home_outlined), isNot(cs.primary));
    await t.tap(find.byKey(const Key('tab-C')));
    await t.pump();
    expect(tapped, 2);
    expect(find.byType(InkWell), findsNothing);
  });
}
