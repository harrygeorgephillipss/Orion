import 'package:eidos/core/backup.dart';
import 'package:eidos/core/record.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('writing records map one to one', () {
    for (final t in [RecType.note, RecType.journal, RecType.task, RecType.aspiration, RecType.creation, RecType.chat]) {
      final m = mapWebRecord({'type': t, 'data': {'title': 'x'}});
      expect(m, isNotNull);
      expect(m!.type, t);
      expect(m.data['title'], 'x');
    }
  });

  test('identity sharing flag is renamed', () {
    final m = mapWebRecord({'type': 'identity', 'data': {'name': 'Harry', 'share': true}})!;
    expect(m.data['shareWithClaude'], isTrue);
    expect(m.data.containsKey('share'), isFalse);
  });

  test('a spoken voice note becomes a note tagged voice', () {
    final m = mapWebRecord({'type': 'voice', 'data': {'title': 'Idea', 'text': 'rain on the roof'}})!;
    expect(m.type, RecType.note);
    expect(m.data['body'], 'rain on the roof');
    expect(m.data['tags'], ['voice']);
  });

  test('vault and media records stay in the web edition', () {
    expect(mapWebRecord({'type': 'vault', 'data': {'box': {}}}), isNull);
    expect(mapWebRecord({'type': 'visual', 'data': {'media': {'id': 'x'}}}), isNull);
    expect(mapWebRecord({'type': 'track', 'data': {'media': {'id': 'x'}}}), isNull);
    expect(mapWebRecord({'type': 'voice', 'data': {'media': {'id': 'x'}}}), isNull);
    expect(mapWebRecord({'type': 'vaultmeta', 'data': {}}), isNull);
  });
}
