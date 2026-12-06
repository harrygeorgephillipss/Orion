import 'package:eidos/core/record.dart';
import 'package:eidos/core/search.dart';
import 'package:flutter_test/flutter_test.dart';

Rec rec(String id, String type, Map<String, dynamic> data, {int at = 1700000000000, bool deleted = false}) => Rec(
      id: id,
      type: type,
      data: data,
      createdAt: at,
      updatedAt: at,
      version: 1,
      deviceId: 'test',
      deleted: deleted,
    );

void main() {
  final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
  final recs = [
    rec('1', RecType.note, {'title': 'Monsoon lines', 'body': 'Rain on the school roof', 'tags': ['school', 'poem']}),
    rec('2', RecType.journal, {'date': '2026-12-06', 'body': 'The rain came when the last bell rang'}),
    rec('3', RecType.task, {'title': 'Buy strings for the guitar'}),
    rec('4', RecType.note, {'title': 'Old rain note', 'body': 'rain'}, deleted: true),
  ];

  test('every word must match', () {
    final hits = runSearch(recs, 'rain school', now: now);
    expect(hits.map((h) => h.rec.id), ['1']);
  });

  test('title matches rank first', () {
    final hits = runSearch([...recs, rec('5', RecType.note, {'title': 'Rain', 'body': 'rain, rain'})], 'rain', now: now);
    expect(hits.first.rec.id, '5');
  });

  test('tags filter with #', () {
    expect(runSearch(recs, '#school', now: now).map((h) => h.rec.id), ['1']);
    expect(runSearch(recs, 'rain #guitar', now: now), isEmpty);
  });

  test('in:type limits to one module', () {
    expect(runSearch(recs, 'rain in:journal', now: now).map((h) => h.rec.id), ['2']);
  });

  test('deleted records never appear', () {
    expect(runSearch(recs, 'old', now: now), isEmpty);
  });

  test('snippets centre on the match', () {
    final s = snippet('a ' * 100 + 'needle ' + 'b ' * 100, ['needle']);
    expect(s, contains('needle'));
    expect(s.startsWith('…'), isTrue);
  });

  test('parse handles mixed input', () {
    final q = SearchQuery.parse('  Rain #School in:journal ');
    expect(q.terms, ['rain']);
    expect(q.tags, ['school']);
    expect(q.type, RecType.journal);
  });
}
