import 'package:eidos/ui/common.dart';
import 'package:eidos/ui/minimal.dart';
import 'package:eidos/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(Widget child, {TargetPlatform platform = TargetPlatform.android, Brightness b = Brightness.dark}) {
  final theme = (b == Brightness.dark ? EidosTheme.dark() : EidosTheme.light()).copyWith(platform: platform);
  return MaterialApp(theme: theme, home: Scaffold(body: Center(child: child)));
}

void main() {
  test('both themes share the identity colours', () {
    expect(EidosTheme.dark().colorScheme.brightness, Brightness.dark);
    expect(EidosTheme.light().colorScheme.brightness, Brightness.light);
    expect(EidosTheme.dark().colorScheme.secondary, EidosColors.brass);
    expect(EidosTheme.light().colorScheme.secondary, EidosColors.brass);
  });

  test('selection is monochrome: grey at rest, white when chosen, no blue', () {
    expect(EidosTheme.dark().colorScheme.primary, EidosColors.porcelain);
    expect(EidosTheme.light().colorScheme.primary, EidosColors.ink);
    expect(EidosTheme.dark().colorScheme.onSurfaceVariant, EidosColors.mist);
    for (final t in [EidosTheme.dark(), EidosTheme.light()]) {
      final c = t.colorScheme.primary;
      expect((c.b - c.r).abs() < 0.05, isTrue, reason: 'the signal colour is neutral, not blue');
    }
  });

  testWidgets('the EIDOS mark renders in both themes', (t) async {
    await t.pumpWidget(host(const EidosMark(size: 48)));
    expect(find.byType(EidosMark), findsOneWidget);
    await t.pumpWidget(host(const EidosMark(size: 48), b: Brightness.light));
    expect(find.byType(EidosMark), findsOneWidget);
  });

  testWidgets('dot tabs select by colour and a dot, with no Material selection boxes', (t) async {
    var selected = 0;
    await t.pumpWidget(host(StatefulBuilder(
      builder: (c, set) => DotTabs(labels: const ['Notes', 'Journal'], selected: selected, onChanged: (i) => set(() => selected = i)),
    )));
    expect(find.byType(SegmentedButton<int>), findsNothing);
    expect(find.byType(InkWell), findsNothing);
    await t.tap(find.text('Journal'));
    await t.pumpAndSettle();
    expect(selected, 1);
  });

  testWidgets('dot choices can be cleared when allowed', (t) async {
    String? mood = 'Good';
    await t.pumpWidget(host(StatefulBuilder(
      builder: (c, set) => DotChoice<String>(options: const ['Low', 'Good'], selected: mood, allowNone: true, onChanged: (v) => set(() => mood = v)),
    )));
    await t.tap(find.text('Good'));
    await t.pumpAndSettle();
    expect(mood, isNull);
    await t.tap(find.text('Low'));
    await t.pumpAndSettle();
    expect(mood, 'Low');
  });

  testWidgets('round check animates first and reports after', (t) async {
    bool? got;
    await t.pumpWidget(host(RoundCheck(value: false, onChanged: (v) => got = v)));
    await t.tap(find.byType(RoundCheck));
    await t.pump(const Duration(milliseconds: 100));
    expect(got, isNull);
    await t.pump(const Duration(milliseconds: 300));
    expect(got, isTrue);
    await t.pumpAndSettle();
  });

  test('the theme draws no ripples', () {
    expect(EidosTheme.dark().splashFactory, NoSplash.splashFactory);
    expect(EidosTheme.dark().highlightColor, Colors.transparent);
    expect(EidosTheme.dark().navigationBarTheme.indicatorColor, Colors.transparent);
  });

  testWidgets('empty states show their text', (t) async {
    await t.pumpWidget(host(const EmptyHint(icon: Icons.notes, title: 'No notes yet', text: 'Everything lands here.')));
    expect(find.text('No notes yet'), findsOneWidget);
    expect(find.text('Everything lands here.'), findsOneWidget);
  });
}
