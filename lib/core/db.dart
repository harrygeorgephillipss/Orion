import 'package:sqflite/sqflite.dart';

/// Local SQLite store. Record payloads are stored AES-GCM encrypted; only the
/// sync metadata (ids, versions, timestamps) is plain, so it can be indexed.
class Db {
  Db._(this._db);
  final Database _db;

  static Future<Db> open(String path) async {
    final db = await openDatabase(
      path,
      version: 1,
      onCreate: (d, v) async {
        await d.execute('''
          CREATE TABLE records(
            id TEXT PRIMARY KEY,
            type TEXT NOT NULL,
            payload BLOB NOT NULL,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            version INTEGER NOT NULL,
            device_id TEXT NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0,
            dirty INTEGER NOT NULL DEFAULT 1,
            synced_version INTEGER NOT NULL DEFAULT 0,
            media TEXT,
            remote_media TEXT
          )''');
        await d.execute('CREATE INDEX records_type ON records(type)');
        await d.execute('''
          CREATE TABLE revisions(
            rid INTEGER PRIMARY KEY AUTOINCREMENT,
            record_id TEXT NOT NULL,
            version INTEGER NOT NULL,
            payload BLOB NOT NULL,
            updated_at INTEGER NOT NULL,
            device_id TEXT NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0,
            reason TEXT NOT NULL
          )''');
        await d.execute('CREATE INDEX revisions_record ON revisions(record_id)');
        await d.execute('CREATE TABLE meta(k TEXT PRIMARY KEY, v TEXT NOT NULL)');
      },
    );
    return Db._(db);
  }

  static Future<void> destroy(String path) => deleteDatabase(path);

  Future<List<Map<String, Object?>>> records() => _db.query('records');

  Future<int> recordCount() async =>
      Sqflite.firstIntValue(await _db.rawQuery('SELECT COUNT(*) FROM records')) ?? 0;

  /// Payloads of the most recently changed records, to check a key against.
  Future<List<List<int>>> samplePayloads({int limit = 40}) async => [
        for (final r in await _db.query('records', columns: ['payload'], orderBy: 'updated_at DESC', limit: limit))
          r['payload'] as List<int>,
      ];

  Future<void> putRecord(Map<String, Object?> row) async {
    await _db.insert('records', row, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> removeRecord(String id) async {
    await _db.delete('records', where: 'id = ?', whereArgs: [id]);
    await _db.delete('revisions', where: 'record_id = ?', whereArgs: [id]);
  }

  /// Adds a history entry and keeps the newest [keep] per record.
  Future<void> addRevision(Map<String, Object?> row, {int keep = 25}) async {
    await _db.insert('revisions', row);
    final id = row['record_id'];
    await _db.rawDelete(
      'DELETE FROM revisions WHERE record_id = ? AND rid NOT IN '
      '(SELECT rid FROM revisions WHERE record_id = ? ORDER BY rid DESC LIMIT ?)',
      [id, id, keep],
    );
  }

  Future<List<Map<String, Object?>>> revisions(String id) =>
      _db.query('revisions', where: 'record_id = ?', whereArgs: [id], orderBy: 'rid DESC');

  Future<List<Map<String, Object?>>> allRevisions() => _db.query('revisions');

  /// Replaces every encrypted payload in one transaction (used when the data
  /// key changes after unlocking sync on a second device).
  Future<void> rewritePayloads(Map<String, List<int>> records, Map<int, List<int>> revisions) async {
    await _db.transaction((t) async {
      final b = t.batch();
      records.forEach((id, payload) {
        b.update('records', {'payload': payload}, where: 'id = ?', whereArgs: [id]);
      });
      revisions.forEach((rid, payload) {
        b.update('revisions', {'payload': payload}, where: 'rid = ?', whereArgs: [rid]);
      });
      await b.commit(noResult: true);
    });
  }

  Future<Map<String, String>> allMeta() async {
    final rows = await _db.query('meta');
    return {for (final r in rows) r['k'] as String: r['v'] as String};
  }

  Future<String?> meta(String k) async {
    final r = await _db.query('meta', where: 'k = ?', whereArgs: [k], limit: 1);
    return r.isEmpty ? null : r.first['v'] as String?;
  }

  Future<void> setMeta(String k, String v) async {
    await _db.insert('meta', {'k': k, 'v': v}, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> close() => _db.close();
}
