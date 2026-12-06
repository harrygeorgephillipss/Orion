import 'record.dart';

/// Parsed search input. Supports plain words, `#tag` and `in:type`
/// (for example `in:journal rain #school`).
class SearchQuery {
  SearchQuery(this.terms, this.tags, this.type);

  final List<String> terms;
  final List<String> tags;
  final String? type;

  bool get isEmpty => terms.isEmpty && tags.isEmpty && type == null;

  static SearchQuery parse(String input) {
    final terms = <String>[];
    final tags = <String>[];
    String? type;
    for (final raw in input.toLowerCase().split(RegExp(r'\s+'))) {
      final t = raw.trim();
      if (t.isEmpty) continue;
      if (t.startsWith('#') && t.length > 1) {
        tags.add(t.substring(1));
      } else if (t.startsWith('in:') && t.length > 3) {
        final want = t.substring(3);
        type = RecType.all.firstWhere(
          (x) => x == want || RecType.label(x).toLowerCase().startsWith(want),
          orElse: () => want,
        );
      } else {
        terms.add(t);
      }
    }
    return SearchQuery(terms, tags, type);
  }
}

class SearchHit {
  SearchHit(this.rec, this.score, this.snippet);
  final Rec rec;
  final double score;
  final String snippet;
}

/// Ranks records: every word must appear; title matches count most, then tags,
/// then body occurrences, with a gentle boost for recent records.
List<SearchHit> runSearch(Iterable<Rec> recs, String input, {DateTime? now, String? onlyType}) {
  final q = SearchQuery.parse(input);
  final type = onlyType ?? q.type;
  if (q.terms.isEmpty && q.tags.isEmpty && type == null) return <SearchHit>[];
  final t0 = (now ?? DateTime.now()).millisecondsSinceEpoch;
  final hits = <SearchHit>[];

  for (final r in recs) {
    if (r.deleted) continue;
    if (type != null && r.type != type) continue;
    final tags = r.tags.map((e) => e.toLowerCase().replaceFirst('#', '')).toList();
    if (!q.tags.every(tags.contains)) continue;

    final text = r.searchText.toLowerCase();
    final title = r.displayTitle.toLowerCase();
    var score = 0.0;
    var ok = true;
    for (final term in q.terms) {
      if (!text.contains(term)) {
        ok = false;
        break;
      }
      if (title.contains(term)) score += 3;
      if (tags.contains(term)) score += 2;
      score += _count(text, term).clamp(1, 5).toDouble();
    }
    if (!ok) continue;
    final days = (t0 - r.updatedAt) / 86400000.0;
    score += 1 / (1 + (days < 0 ? 0 : days) / 30);
    hits.add(SearchHit(r, score, snippet(r.searchText, q.terms)));
  }
  hits.sort((a, b) => b.score.compareTo(a.score));
  return hits;
}

int _count(String hay, String needle) {
  var n = 0;
  var i = hay.indexOf(needle);
  while (i >= 0) {
    n++;
    i = hay.indexOf(needle, i + needle.length);
  }
  return n;
}

String snippet(String text, List<String> terms, {int radius = 48}) {
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (flat.isEmpty) return '';
  final lower = flat.toLowerCase();
  var at = -1;
  for (final t in terms) {
    at = lower.indexOf(t);
    if (at >= 0) break;
  }
  if (at < 0) return flat.length > radius * 2 ? '${flat.substring(0, radius * 2)}…' : flat;
  final start = at - radius < 0 ? 0 : at - radius;
  final end = at + radius > flat.length ? flat.length : at + radius;
  return '${start > 0 ? '…' : ''}${flat.substring(start, end)}${end < flat.length ? '…' : ''}';
}
