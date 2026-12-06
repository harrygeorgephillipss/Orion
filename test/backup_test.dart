import 'package:eidos/core/backup.dart';
import 'package:eidos/core/record.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('writing records map one to one', () {
    for (final t in [RecType.note, RecType.journal, RecType.task, RecType.aspiration, RecType.creation, RecType.chat, RecType.link, RecType.project, RecType.habit]) {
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

  test('identity from web 2.0 keeps its section switches', () {
    final m = mapWebRecord({'type': 'identity', 'data': {'v2': true, 'name': 'Harry', 'shareFamily': false, 'shareBasics': true}})!;
    expect(m.data['shareBasics'], isTrue);
    expect(m.data['shareFamily'], isFalse);
    expect(m.data.containsKey('shareWithClaude'), isFalse);
  });

  test('a spoken voice note keeps its transcript', () {
    final m = mapWebRecord({'type': 'voice', 'data': {'title': 'Idea', 'text': 'rain on the roof'}})!;
    expect(m.type, RecType.voice);
    expect(m.data['text'], 'rain on the roof');
  });

  test('the web organizer state is not imported', () {
    final m = mapWebRecord({'type': 'note', 'data': {'title': 'x', 'org': {'fp': 'abc'}}})!;
    expect(m.data.containsKey('org'), isFalse);
  });

  test('vault and media records stay in the web edition', () {
    expect(mapWebRecord({'type': 'vault', 'data': {'box': {}}}), isNull);
    expect(mapWebRecord({'type': 'visual', 'data': {'media': {'id': 'x'}}}), isNull);
    expect(mapWebRecord({'type': 'track', 'data': {'media': {'id': 'x'}}}), isNull);
    expect(mapWebRecord({'type': 'voice', 'data': {'media': {'id': 'x'}}}), isNull);
    expect(mapWebRecord({'type': 'vaultmeta', 'data': {}}), isNull);
    expect(mapWebRecord({'type': 'wellbeing', 'data': {'box': {}}}), isNull);
    expect(mapWebRecord({'type': 'doc', 'data': {'media': {'id': 'x'}}}), isNull);
    expect(mapWebRecord({'type': 'playlist', 'data': {'tracks': []}}), isNull);
    expect(mapWebRecord({'type': 'activity', 'data': {}}), isNull);
    expect(mapWebRecord({'type': 'settings', 'data': {}}), isNull);
  });
}
