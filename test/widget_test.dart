import 'package:eidos/ui/common.dart';
import 'package:eidos/ui/theme.dart';
import 'package:flutter/cupertino.dart';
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

  testWidgets('the EIDOS mark renders in both themes', (t) async {
    await t.pumpWidget(host(const EidosMark(size: 48)));
    expect(find.byType(EidosMark), findsOneWidget);
    await t.pumpWidget(host(const EidosMark(size: 48), b: Brightness.light));
    expect(find.byType(EidosMark), findsOneWidget);
  });

  testWidgets('segments are Material on Android and Cupertino on iOS', (t) async {
    Widget seg() => AdaptiveSegments<int>(values: const [0, 1], labels: const ['Notes', 'Journal'], selected: 0, onChanged: (_) {});

    await t.pumpWidget(host(seg()));
    expect(find.byType(SegmentedButton<int>), findsOneWidget);

    await t.pumpWidget(host(seg(), platform: TargetPlatform.iOS));
    expect(find.byType(CupertinoSlidingSegmentedControl<int>), findsOneWidget);
  });

  testWidgets('empty states show their text', (t) async {
    await t.pumpWidget(host(const EmptyHint(icon: Icons.notes, title: 'No notes yet', text: 'Everything lands here.')));
    expect(find.text('No notes yet'), findsOneWidget);
    expect(find.text('Everything lands here.'), findsOneWidget);
  });
}
