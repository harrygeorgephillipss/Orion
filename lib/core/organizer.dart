import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'claude.dart';
import 'conflict.dart';
import 'prefs.dart';
import 'record.dart';
import 'store.dart';

/// How far Claude may go when it organizes new things.
enum OrgMode { read, suggest, auto, execute }

OrgMode orgModeFrom(Object? s) => switch (s) {
      'read' => OrgMode.read,
      'suggest' => OrgMode.suggest,
      'execute' => OrgMode.execute,
      _ => OrgMode.auto,
    };

String orgModeName(OrgMode m) => switch (m) {
      OrgMode.read => 'read',
      OrgMode.suggest => 'suggest',
      OrgMode.auto => 'auto',
      OrgMode.execute => 'execute',
    };

class OrgTask {
  const OrgTask(this.title, this.due, this.priority);
  final String title;

  /// yyyy-MM-dd, only when the item itself states a date.
  final String? due;
  final String priority;

  Map<String, dynamic> toJson() => {'title': title, 'due': due, 'priority': priority};
  static OrgTask fromJson(Map m) => OrgTask('${m['title']}', m['due'] is String ? m['due'] as String : null, '${m['priority'] ?? 'normal'}');
}

class OrgSuggestion {
  const OrgSuggestion({
    required this.summary,
    required this.tags,
    required this.tasks,
    required this.related,
    this.collection,
    this.project,
  });

  final String summary;
  final List<String> tags;
  final String? collection;
  final String? project;
  final List<OrgTask> tasks;
  final List<String> related;

  Map<String, dynamic> toJson() => {
        'summary': summary,
        'tags': tags,
        'collection': collection,
        'project': project,
        'tasks': [for (final t in tasks) t.toJson()],
        'related': related,
      };

  static OrgSuggestion fromJson(Map m) => OrgSuggestion(
        summary: '${m['summary'] ?? ''}',
        tags: [for (final t in (m['tags'] as List? ?? const [])) '$t'],
        collection: m['collection'] is String ? m['collection'] as String : null,
        project: m['project'] is String ? m['project'] as String : null,
        tasks: [for (final t in (m['tasks'] as List? ?? const [])) if (t is Map) OrgTask.fromJson(t)],
        related: [for (final t in (m['related'] as List? ?? const [])) '$t'],
      );
}

/// Types Claude organizes. 2 means only when the person allowed it (journal).
const orgTypes = <String, int>{
  RecType.note: 1,
  RecType.doc: 1,
  RecType.link: 1,
  RecType.voice: 1,
  RecType.visual: 1,
  RecType.creation: 1,
  RecType.journal: 2,
};

String contentTextOf(Rec r) {
  final d = r.data;
  final parts = <String>[
    for (final k in const ['title', 'body', 'text', 'caption', 'notes', 'url', 'fileName'])
      if (d[k] is String && (d[k] as String).trim().isNotEmpty) (d[k] as String).trim(),
  ];
  final s = parts.join('\n');
  return s.length > 6000 ? s.substring(0, 6000) : s;
}

bool isEligible(Rec r, {required bool organizeJournal}) {
  if (r.deleted || RecType.restricted.contains(r.type)) return false;
  final k = orgTypes[r.type];
  if (k == null) return false;
  if (k == 2 && !organizeJournal) return false;
  return contentTextOf(r).trim().length >= 12;
}

String contentFingerprint(Rec r) => fingerprintOf({'t': r.type, 'c': contentTextOf(r)});

/// Deterministic, so retrying the same suggestion never creates a task twice.
String organizerTaskId(String recId, String fp, int i) => 'task-${fingerprintOf({'r': recId, 'f': fp, 'i': i})}';

String normalizeTag(String t) {
  var s = t.toLowerCase().trim().replaceFirst(RegExp(r'^#+'), '').replaceAll(RegExp(r'\s+'), '-');
  if (s.length > 30) s = s.substring(0, 30);
  return s;
}

/// Reads and validates Claude's answer. Anything outside the allowed shape is
/// dropped; unknown project or item ids are ignored; nothing is invented.
OrgSuggestion parseSuggestion(String raw, {required Set<String> projectIds, required Set<String> candidateIds}) {
  final a = raw.indexOf('{');
  final b = raw.lastIndexOf('}');
  if (a < 0 || b <= a) throw const FormatException('Claude gave no structured answer.');
  dynamic j;
  try {
    j = jsonDecode(raw.substring(a, b + 1));
  } catch (_) {
    throw const FormatException('Claude gave an unreadable answer.');
  }
  if (j is! Map) throw const FormatException('Claude gave an unreadable answer.');

  final tags = <String>[];
  for (final t in (j['tags'] is List ? j['tags'] as List : const [])) {
    final n = normalizeTag('$t');
    if (n.isNotEmpty && !tags.contains(n)) tags.add(n);
    if (tags.length == 5) break;
  }
  String? collection;
  if (j['collection'] is String && (j['collection'] as String).trim().isNotEmpty) {
    collection = (j['collection'] as String).trim();
    if (collection.length > 40) collection = collection.substring(0, 40);
  }
  final project = j['project'] is String && projectIds.contains(j['project']) ? j['project'] as String : null;
  final tasks = <OrgTask>[];
  for (final t in (j['tasks'] is List ? j['tasks'] as List : const [])) {
    if (t is! Map || t['title'] is! String || (t['title'] as String).trim().isEmpty) continue;
    var title = (t['title'] as String).trim();
    if (title.length > 140) title = title.substring(0, 140);
    final due = t['due'] is String && RegExp(r'^\d{4}-\d\d-\d\d$').hasMatch(t['due'] as String) ? t['due'] as String : null;
    final pr = const {'high', 'normal', 'low'}.contains(t['priority']) ? t['priority'] as String : 'normal';
    tasks.add(OrgTask(title, due, pr));
    if (tasks.length == 6) break;
  }
  final related = <String>[
    for (final x in (j['related'] is List ? j['related'] as List : const []))
      if (candidateIds.contains('$x')) '$x',
  ].take(6).toList();
  var summary = j['summary'] is String ? (j['summary'] as String).trim() : '';
  if (summary.length > 240) summary = summary.substring(0, 240);
  return OrgSuggestion(summary: summary, tags: tags, collection: collection, project: project, tasks: tasks, related: related);
}

/// Items whose titles or tags share words with [r], for Claude to link.
List<Rec> candidatesFor(Rec r, Iterable<Rec> all) {
  final words = RegExp(r'[a-zऀ-ॿ]{4,}').allMatches(contentTextOf(r).toLowerCase()).map((m) => m.group(0)!).toSet().take(40).toList();
  const types = {RecType.note, RecType.doc, RecType.link, RecType.voice, RecType.visual, RecType.creation, RecType.project, RecType.task};
  final scored = <(int, Rec)>[];
  for (final x in all) {
    if (x.id == r.id || x.deleted || !types.contains(x.type)) continue;
    final t = '${x.displayTitle} ${x.tags.join(' ')}'.toLowerCase();
    var s = 0;
    for (final w in words) {
      if (t.contains(w)) s++;
    }
    if (s > 0) scored.add((s, x));
  }
  scored.sort((a, b) => b.$1.compareTo(a.$1));
  return scored.take(10).map((e) => e.$2).toList();
}

String organizerPrompt({
  required String today,
  required List<Rec> projects,
  required List<String> tags,
  required List<String> collections,
  required List<Rec> candidates,
}) =>
    'You organize items in EIDOS, a private personal knowledge base. Return ONLY one JSON object, no prose, with keys:\n'
    '{"summary": one sentence, "tags": up to 5 short lowercase tags, "collection": short collection name or null, '
    '"project": one id from PROJECTS or null, "tasks": [{"title": "...", "due": "YYYY-MM-DD" or null, "priority": "high"|"normal"|"low"}], '
    '"related": ids from CANDIDATES that are clearly related}\n'
    'Rules: tasks only for concrete actions the owner says they need to do; a due date only if the item states one; '
    'never invent facts; reuse existing tags and collections when they fit; an empty list when nothing applies.\n'
    'TODAY: $today\n'
    'PROJECTS: ${jsonEncode([for (final p in projects) {'id': p.id, 'title': p.displayTitle}])}\n'
    'EXISTING TAGS: ${tags.join(', ')}\n'
    'EXISTING COLLECTIONS: ${collections.join(', ')}\n'
    'CANDIDATES: ${jsonEncode([for (final c in candidates) {'id': c.id, 'title': c.displayTitle, 'type': c.type}])}';

/// The automatic organization pipeline:
/// capture → local save → queue → permission check → Claude → validation →
/// database update → activity log (with undo) → notification.
///
/// The queue lives in this device's database, so it survives restarts and
/// waits while offline. Each item is fingerprinted, so unchanged content is
/// never sent twice. End-to-end encryption means the cloud cannot read notes,
/// so organizing runs here, on the device, through the person's Claude route.
class Organizer extends ChangeNotifier {
  Organizer(this.store, this.claude, this.prefs);

  final Store store;
  final ClaudeService claude;
  final Prefs prefs;

  Timer? _timer;
  bool busy = false;
  String? lastError;

  /// Records open in an editor right now; never organized while open.
  final Set<String> openIds = {};

  Map<String, dynamic> get settings => store.get(kSettingsId)?.data ?? const <String, dynamic>{};
  OrgMode get mode => orgModeFrom(settings['aiMode']);
  bool get paused => settings['aiPaused'] == true;
  bool get organizeJournal => settings['organizeJournal'] == true;
  bool get trackMood => settings['trackMood'] != false;

  Future<void> setSetting(String k, Object v) async {
    final cur = store.get(kSettingsId);
    final d = <String, dynamic>{...?cur?.data, k: v};
    if (cur == null) {
      await store.create(RecType.settings, d, id: kSettingsId);
    } else {
      await store.edit(kSettingsId, d, reason: 'settings', keepHistory: false, deleted: false);
    }
    notifyListeners();
  }

  List<Map<String, dynamic>> _loadQ() {
    try {
      final j = jsonDecode(prefs.get('org_queue', '[]'));
      if (j is List) return j.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    } catch (_) {}
    return <Map<String, dynamic>>[];
  }

  Future<void> _saveQ(List<Map<String, dynamic>> q) => prefs.set('org_queue', jsonEncode(q), notify: false);

  int get waiting => _loadQ().length;

  String get statusText {
    if (paused) return 'Claude is paused';
    if (busy) return 'Organizing now…';
    final n = waiting;
    return n == 0 ? 'All organized' : '$n waiting to be organized';
  }

  /// Called after every change a person makes.
  void enqueue(Rec r) {
    if (!isEligible(r, organizeJournal: organizeJournal)) return;
    final org = r.data['org'];
    if (org is Map && org['fp'] == contentFingerprint(r)) return;
    final q = _loadQ()
      ..removeWhere((j) => j['id'] == r.id)
      ..add({'id': r.id, 'tries': 0, 'next': DateTime.now().add(const Duration(seconds: 20)).millisecondsSinceEpoch});
    _saveQ(q);
    notifyListeners();
  }

  void start() => _timer ??= Timer.periodic(const Duration(seconds: 6), (_) => runOnce());

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// Organizes at most one due item. Returns true when it tried one.
  Future<bool> runOnce() async {
    if (busy || paused) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    Map<String, dynamic>? job;
    for (final j in _loadQ()) {
      if (((j['next'] as num?) ?? 0) <= now && !openIds.contains(j['id'])) {
        job = j;
        break;
      }
    }
    if (job == null) return false;
    if (!await claude.available()) return false;
    busy = true;
    notifyListeners();
    final id = '${job['id']}';
    try {
      await organize(id);
      await _saveQ(_loadQ()..removeWhere((j) => j['id'] == id));
      lastError = null;
    } catch (e) {
      final q = _loadQ();
      final k = q.indexWhere((j) => j['id'] == id);
      if (k >= 0) {
        final tries = ((q[k]['tries'] as num?) ?? 0).toInt() + 1;
        if (tries >= 5) {
          q.removeAt(k);
          await _log(target: id, status: 'failed', summary: 'Could not organize: $e');
        } else {
          q[k] = {...q[k], 'tries': tries, 'next': now + math.min(3600000, 30000 * (1 << tries))};
        }
        await _saveQ(q);
      }
      lastError = '$e';
    } finally {
      busy = false;
      notifyListeners();
    }
    return true;
  }

  Future<void> organize(String id) async {
    final r = store.get(id);
    if (r == null || !isEligible(r, organizeJournal: organizeJournal)) return;
    final fp = contentFingerprint(r);
    final org = r.data['org'];
    if (org is Map && org['fp'] == fp) return;
    final projects = store.list(RecType.project).where((p) => p.data['status'] != 'archived').toList();
    final tags = <String>{for (final x in store.alive) ...x.tags}.take(60).toList();
    final cols = <String>{for (final x in store.alive) if (x.collection.isNotEmpty) x.collection}.take(30).toList();
    final cands = candidatesFor(r, store.alive);
    final now = DateTime.now();
    final today = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final raw = await claude.ask(
      system: organizerPrompt(today: today, projects: projects, tags: tags, collections: cols, candidates: cands),
      turns: [ChatTurn('user', 'ITEM (${RecType.label(r.type)}):\n${contentTextOf(r)}')],
      maxTokens: 600,
      withIdentity: false,
      withInstructions: false,
    );
    final s = parseSuggestion(raw, projectIds: projects.map((p) => p.id).toSet(), candidateIds: cands.map((c) => c.id).toSet());
    switch (mode) {
      case OrgMode.read:
        await _setOrg(id, fp, s.summary, pending: false);
        await _log(target: id, status: 'info', summary: s.summary.isEmpty ? 'Read.' : s.summary, suggestion: s, fp: fp);
      case OrgMode.suggest:
        await _setOrg(id, fp, s.summary, pending: true);
        await _log(target: id, status: 'suggested', summary: s.summary, suggestion: s, fp: fp);
      case OrgMode.auto:
        await apply(id, s, fp, overwrite: false);
      case OrgMode.execute:
        await apply(id, s, fp, overwrite: true);
    }
  }

  Future<void> _setOrg(String id, String fp, String summary, {required bool pending}) async {
    final r = store.get(id);
    if (r == null) return;
    final d = Rec.deepCopy(r.data)..['org'] = {'fp': fp, 'summary': summary, 'at': DateTime.now().millisecondsSinceEpoch, 'pending': pending};
    await store.edit(id, d, reason: 'organize');
  }

  /// Applies a suggestion and logs it with everything needed to undo it.
  Future<int> apply(String id, OrgSuggestion s, String fp, {required bool overwrite}) async {
    final r = store.get(id);
    if (r == null) return 0;
    final prev = {'tags': r.tags, 'collection': r.collection, 'project': r.project, 'links': r.links};
    final d = Rec.deepCopy(r.data);
    d['tags'] = <String>{...r.tags, ...s.tags}.toList();
    d['links'] = <String>{...r.links, ...s.related}.toList();
    if (s.collection != null && (overwrite || r.collection.isEmpty)) d['collection'] = s.collection;
    if (s.project != null && (overwrite || r.project == null)) d['project'] = s.project;
    d['org'] = {'fp': fp, 'summary': s.summary, 'at': DateTime.now().millisecondsSinceEpoch, 'pending': false};
    await store.edit(id, d, reason: 'organize');

    final openTitles = store.list(RecType.task).where((t) => t.data['done'] != true).map((t) => t.title.toLowerCase()).toSet();
    final created = <String>[];
    for (var i = 0; i < s.tasks.length; i++) {
      final t = s.tasks[i];
      final tid = organizerTaskId(id, fp, i);
      if (store.get(tid) != null || openTitles.contains(t.title.toLowerCase())) continue;
      final day = t.due == null ? null : DateTime.tryParse(t.due!);
      final due = day == null ? null : DateTime(day.year, day.month, day.day, 9);
      await store.create(
        RecType.task,
        {
          'title': t.title,
          'notes': '',
          'due': due?.millisecondsSinceEpoch,
          'remind': false,
          'priority': t.priority,
          'repeat': 'none',
          'subtasks': <Map<String, dynamic>>[],
          'project': d['project'],
          'done': false,
          'source': {'from': id, 'by': 'claude'},
        },
        id: tid,
      );
      created.add(tid);
    }
    await _log(
      target: id,
      status: 'done',
      summary: s.summary.isEmpty ? 'Organized.' : s.summary,
      suggestion: s,
      fp: fp,
      applied: {'prev': prev, 'created': created},
    );
    return created.length;
  }

  /// Applies a suggestion that was waiting for approval (Suggest mode).
  Future<void> approve(String activityId) async {
    final a = store.get(activityId);
    if (a == null || a.data['status'] != 'suggested' || a.data['suggestion'] is! Map) return;
    await apply('${a.data['target']}', OrgSuggestion.fromJson(a.data['suggestion'] as Map), '${a.data['fp'] ?? ''}', overwrite: false);
    await store.patch(activityId, {'status': 'applied'}, reason: 'settings', keepHistory: false);
  }

  Future<void> dismiss(String activityId) async {
    if (store.get(activityId) == null) return;
    await store.patch(activityId, {'status': 'dismissed'}, reason: 'settings', keepHistory: false);
  }

  Future<void> undo(String activityId) async {
    final a = store.get(activityId);
    if (a == null || a.data['status'] != 'done') return;
    final applied = a.data['applied'];
    final target = '${a.data['target']}';
    final r = store.get(target);
    if (r != null && applied is Map && applied['prev'] is Map) {
      final prev = applied['prev'] as Map;
      final d = Rec.deepCopy(r.data)
        ..['tags'] = prev['tags']
        ..['collection'] = prev['collection']
        ..['project'] = prev['project']
        ..['links'] = prev['links'];
      await store.edit(target, d, reason: 'undo organize');
    }
    if (applied is Map && applied['created'] is List) {
      for (final t in applied['created'] as List) {
        await store.delete('$t');
      }
    }
    await store.patch(activityId, {'status': 'undone'}, reason: 'settings', keepHistory: false);
  }

  List<Rec> get activity => store.list(RecType.activity)..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  Future<void> _log({
    required String target,
    required String status,
    required String summary,
    OrgSuggestion? suggestion,
    String? fp,
    Map<String, dynamic>? applied,
  }) async {
    await store.create(RecType.activity, {
      'kind': 'organize',
      'at': DateTime.now().millisecondsSinceEpoch,
      'target': target,
      'status': status,
      'summary': summary,
      if (suggestion != null) 'suggestion': suggestion.toJson(),
      if (fp != null) 'fp': fp,
      if (applied != null) 'applied': applied,
    });
    final all = activity;
    if (all.length > 300) {
      for (final old in all.skip(250)) {
        await store.delete(old.id);
      }
    }
  }
}
