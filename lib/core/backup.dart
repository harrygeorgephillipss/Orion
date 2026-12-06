import 'dart:convert';

import 'record.dart';
import 'store.dart';

/// Brings records from the EIDOS web edition (the Claude artifact) into the
/// app. The web edition's "Download backup" writes {app: "EIDOS", records: [...]}
/// with the same record types and fields, so most records map one to one.
class ImportReport {
  int added = 0;
  int updated = 0;
  int skipped = 0;

  @override
  String toString() => 'Added $added · updated $updated · skipped $skipped';
}

typedef Mapped = ({String type, Map<String, dynamic> data});

/// Maps one web record to the app's shape, or null when it cannot come across:
/// Private and Wellbeing items (encrypted with the web passphrase), activity and
/// settings (per edition), and media records whose files live in the web
/// edition's storage (photos, videos, music, recordings, files, playlists).
Mapped? mapWebRecord(Map<String, dynamic> r) {
  final type = r['type'];
  final raw = r['data'];
  if (type is! String || raw is! Map) return null;
  final d = Map<String, dynamic>.from(raw)
    ..remove('media')
    ..remove('org');
  switch (type) {
    case RecType.note:
    case RecType.journal:
    case RecType.task:
    case RecType.aspiration:
    case RecType.creation:
    case RecType.chat:
    case RecType.link:
    case RecType.project:
    case RecType.habit:
      return (type: type, data: d);
    case RecType.identity:
      if (d.containsKey('share')) d['shareWithClaude'] = d.remove('share') == true;
      return (type: type, data: d);
    case RecType.voice:
      if (raw['media'] != null) return null;
      return (type: RecType.voice, data: {'title': d['title'] ?? 'Voice note', 'text': d['text'] ?? '', 'tags': d['tags'] ?? <String>[]});
  }
  return null;
}

Future<ImportReport> importWebBackup(Store store, String json) async {
  final j = jsonDecode(json);
  if (j is! Map || j['app'] != 'EIDOS' || j['records'] is! List) {
    throw const FormatException('This is not an EIDOS backup file.');
  }
  final rep = ImportReport();
  // Imported items were organized in the web edition already; do not queue
  // them for Claude again.
  final hook = store.onUserChange;
  store.onUserChange = null;
  try {
    await _importAll(store, j['records'] as List, rep);
  } finally {
    store.onUserChange = hook;
  }
  return rep;
}

Future<void> _importAll(Store store, List records, ImportReport rep) async {
  for (final raw in records) {
    if (raw is! Map) continue;
    final r = Map<String, dynamic>.from(raw);
    final id = r['id'];
    final m = r['deleted'] == true ? null : mapWebRecord(r);
    if (m == null || id is! String || id.isEmpty || id.length > 120) {
      rep.skipped++;
      continue;
    }
    final appId = m.type == RecType.identity ? kIdentityId : (m.type == r['type'] ? id : 'web-$id');
    final createdAt = (r['createdAt'] as num?)?.toInt();
    final updatedAt = (r['updatedAt'] as num?)?.toInt() ?? 0;
    final cur = store.get(appId);
    if (cur == null) {
      await store.create(m.type, m.data, id: appId, createdAt: createdAt);
      rep.added++;
    } else if (updatedAt > cur.updatedAt || cur.deleted) {
      await store.edit(appId, {...cur.data, ...m.data}, reason: 'import', deleted: false);
      rep.updated++;
    } else {
      rep.skipped++;
    }
  }
}
