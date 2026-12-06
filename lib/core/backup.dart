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
/// Vault items (encrypted with the web passphrase) and media records (photos,
/// videos, music and recordings live in the web edition's storage).
Mapped? mapWebRecord(Map<String, dynamic> r) {
  final type = r['type'];
  final raw = r['data'];
  if (type is! String || raw is! Map) return null;
  final d = Map<String, dynamic>.from(raw)..remove('media');
  switch (type) {
    case RecType.note:
    case RecType.journal:
    case RecType.task:
    case RecType.aspiration:
    case RecType.creation:
    case RecType.chat:
      return (type: type, data: d);
    case RecType.identity:
      d['shareWithClaude'] = d.remove('share') == true;
      return (type: type, data: d);
    case RecType.voice:
      if (raw['media'] != null) return null;
      return (
        type: RecType.note,
        data: {'title': d['title'] ?? 'Voice note', 'body': d['text'] ?? '', 'tags': ['voice'], 'pinned': false},
      );
  }
  return null;
}

Future<ImportReport> importWebBackup(Store store, String json) async {
  final j = jsonDecode(json);
  if (j is! Map || j['app'] != 'EIDOS' || j['records'] is! List) {
    throw const FormatException('This is not an EIDOS backup file.');
  }
  final rep = ImportReport();
  for (final raw in j['records'] as List) {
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
  return rep;
}
