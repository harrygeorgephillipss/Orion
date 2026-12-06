import 'package:eidos/core/organizer.dart';
import 'package:eidos/core/record.dart';
import 'package:eidos/core/seeds.dart';
import 'package:flutter_test/flutter_test.dart';

Rec rec(String type, Map<String, dynamic> data, {String id = 'r1', bool deleted = false}) => Rec(
      id: id,
      type: type,
      data: data,
      createdAt: 1,
      updatedAt: 1,
      version: 1,
      deviceId: 'd',
      deleted: deleted,
    );

void main() {
  group('parseSuggestion', () {
    test('keeps only valid parts of the answer', () {
      final s = parseSuggestion(
        'Sure! {"summary":"A rain poem.","tags":["#Rain","Poem Draft","rain"],"collection":"Poetry",'
        '"project":"project-orion","tasks":[{"title":"Buy an MQ-2 sensor","due":"2026-12-20","priority":"high"},'
        '{"title":"  "},{"title":"Call Arjun","due":"tomorrow","priority":"urgent"}],"related":["n2","nope"]} done',
        projectIds: {'project-orion'},
        candidateIds: {'n2'},
      );
      expect(s.summary, 'A rain poem.');
      expect(s.tags, ['rain', 'poem-draft']);
      expect(s.collection, 'Poetry');
      expect(s.project, 'project-orion');
      expect(s.tasks.length, 2);
      expect(s.tasks[0].due, '2026-12-20');
      expect(s.tasks[0].priority, 'high');
      expect(s.tasks[1].due, isNull);
      expect(s.tasks[1].priority, 'normal');
      expect(s.related, ['n2']);
    });

    test('ignores unknown projects', () {
      final s = parseSuggestion('{"project":"project-mars","tags":[]}', projectIds: {'project-orion'}, candidateIds: {});
      expect(s.project, isNull);
    });

    test('rejects answers without JSON', () {
      expect(() => parseSuggestion('I could not do that', projectIds: {}, candidateIds: {}), throwsFormatException);
      expect(() => parseSuggestion('{not json}', projectIds: {}, candidateIds: {}), throwsFormatException);
    });

    test('limits tags and tasks', () {
      final s = parseSuggestion(
        '{"tags":["a","b","c","d","e","f","g"],"tasks":[${List.generate(9, (i) => '{"title":"t$i"}').join(',')}]}',
        projectIds: {},
        candidateIds: {},
      );
      expect(s.tags.length, 5);
      expect(s.tasks.length, 6);
    });

    test('round-trips through JSON for suggestions waiting for approval', () {
      final s = parseSuggestion('{"summary":"x","tags":["a"],"tasks":[{"title":"t","due":"2026-01-02"}],"related":[]}',
          projectIds: {}, candidateIds: {});
      final back = OrgSuggestion.fromJson(s.toJson());
      expect(back.summary, 'x');
      expect(back.tags, ['a']);
      expect(back.tasks.single.due, '2026-01-02');
    });
  });

  group('eligibility', () {
    test('private, identity and wellbeing are never organized', () {
      const long = 'a long enough piece of text';
      for (final t in [RecType.vault, RecType.identity, RecType.wellbeing, RecType.activity, RecType.settings, RecType.chat, RecType.task]) {
        expect(isEligible(rec(t, {'body': long}), organizeJournal: true), isFalse, reason: t);
      }
      expect(isEligible(rec(RecType.note, {'body': long}), organizeJournal: false), isTrue);
    });

    test('journal only when the person allows it', () {
      final j = rec(RecType.journal, {'body': 'The rain came when the last bell rang.'});
      expect(isEligible(j, organizeJournal: false), isFalse);
      expect(isEligible(j, organizeJournal: true), isTrue);
    });

    test('too short or deleted items wait', () {
      expect(isEligible(rec(RecType.note, {'body': 'hi'}), organizeJournal: false), isFalse);
      expect(isEligible(rec(RecType.note, {'body': 'a long enough piece of text'}, deleted: true), organizeJournal: false), isFalse);
    });

    test('fingerprint ignores tags and organizer state, follows content', () {
      final a = rec(RecType.note, {'title': 'T', 'body': 'same body text here'});
      final b = rec(RecType.note, {'title': 'T', 'body': 'same body text here', 'tags': ['x'], 'org': {'fp': '1'}});
      final c = rec(RecType.note, {'title': 'T', 'body': 'a different body'});
      expect(contentFingerprint(a), contentFingerprint(b));
      expect(contentFingerprint(a), isNot(contentFingerprint(c)));
    });

    test('task ids are deterministic', () {
      expect(organizerTaskId('r', 'f', 0), organizerTaskId('r', 'f', 0));
      expect(organizerTaskId('r', 'f', 0), isNot(organizerTaskId('r', 'f', 1)));
      expect(organizerTaskId('r', 'f', 0).length, lessThanOrEqualTo(80));
    });
  });

  test('candidates share words with the item', () {
    final me = rec(RecType.note, {'title': 'Wiring the MQ-2 sensor', 'body': 'relay and buzzer'}, id: 'me');
    final all = [
      me,
      rec(RecType.project, {'title': 'ORION sensor board', 'tags': ['relay']}, id: 'p'),
      rec(RecType.note, {'title': 'Shopping list'}, id: 'n'),
      rec(RecType.vault, {'title': 'sensor secret'}, id: 'v'),
    ];
    expect(candidatesFor(me, all).map((r) => r.id), ['p']);
  });

  test('seeds describe ORION without confusing it with Aura or FIREX', () {
    final orion = seedProjects[kProjectOrion]!;
    expect(orion['title'], 'ORION');
    expect('${orion['notes']}', contains('Aura is the AI assistant inside ORION'));
    expect((orion['milestones'] as List).length, 6);
    expect((orion['inventory'] as List), contains('SIM800C GSM module'));
    expect((orion['inventory'] as List).any((x) => '$x'.toLowerCase().contains('water')), isFalse);
    expect(seedProjects[kProjectFirex]!['status'], 'archived');
    expect(seedProjects[kProjectAuralis]!['status'], 'idea');
    for (final k in ['birth', 'family', 'education', 'otherNames', 'background']) {
      expect(seedIdentity[k], '', reason: '$k starts empty');
    }
    expect(seedIdentity['shareFamily'], isFalse);
  });
}
