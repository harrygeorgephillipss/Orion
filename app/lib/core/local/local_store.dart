import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models.dart';

/// Tables of the on-phone database. Every row is `id` plus its JSON `data`;
/// the extra columns are there for ordering and clean-up queries.
abstract final class T {
  static const kv = 'kv';
  static const conversations = 'conversations';
  static const messages = 'messages';
  static const notes = 'notes';
  static const stories = 'stories';
  static const circles = 'circles';
  static const posts = 'posts';
  static const stickers = 'stickers';
  static const all = [kv, conversations, messages, notes, stories, circles, posts, stickers];
}

/// One change to the database.
class StoreOp {
  const StoreOp.put(this.table, this.id, Json this.data, [this.columns = const {}]) : remove = false;
  const StoreOp.delete(this.table, this.id)
      : data = null,
        columns = const {},
        remove = true;

  final String table;
  final String id;
  final Json? data;
  final Map<String, Object?> columns;
  final bool remove;

  static StoreOp message(ChatMessage m) => StoreOp.put(T.messages, m.id, m.toJson(), {
        'conversation_id': m.conversationId,
        'seq': m.seq,
        'created_at': m.createdAt.millisecondsSinceEpoch,
      });

  static StoreOp story(Story s) => StoreOp.put(T.stories, s.id, s.toJson(), {'expires_at': s.expiresAt.millisecondsSinceEpoch});

  static StoreOp post(CirclePost x) =>
      StoreOp.put(T.posts, x.id, x.toJson(), {'channel_id': x.channelId, 'created_at': x.createdAt.millisecondsSinceEpoch});
}

/// Everything saved on this phone, read once when EPISTO opens.
class LocalSnapshot {
  LocalSnapshot(this.tables);
  final Map<String, List<Json>> tables;

  List<Json> operator [](String table) => tables[table] ?? const [];
  bool get isEmpty => tables.values.every((rows) => rows.isEmpty);
}

/// Where on-phone data is kept: [SqliteStore] on the phone, [MemoryStore] in
/// tests.
abstract class LocalStore {
  Future<LocalSnapshot> load();

  /// Applies [ops] in one transaction: all of them or none.
  Future<void> apply(List<StoreOp> ops);

  /// Deletes the database itself.
  Future<void> erase();

  Future<void> close();
}

/// A SQLite database in the app's private storage (`episto.db`).
class SqliteStore implements LocalStore {
  SqliteStore._(this._db, this._path);

  final Database _db;
  final String _path;

  /// 1: EPISTO 0.2. 2: adds your sticker collection.
  static const _version = 2;

  static Future<SqliteStore> open({String name = 'episto.db'}) async {
    final path = p.join(await getDatabasesPath(), name);
    final db = await openDatabase(path, version: _version, onCreate: _create, onUpgrade: _upgrade);
    return SqliteStore._(db, path);
  }

  /// Brings a database from an earlier EPISTO up to date, keeping everything in it.
  static Future<void> _upgrade(Database db, int from, int to) async {
    if (from < 2) {
      await db.execute('CREATE TABLE IF NOT EXISTS ${T.stickers} (id TEXT PRIMARY KEY, data TEXT NOT NULL)');
    }
  }

  static Future<void> _create(Database db, int version) async {
    final b = db.batch();
    b.execute('CREATE TABLE ${T.kv} (id TEXT PRIMARY KEY, data TEXT NOT NULL)');
    b.execute('CREATE TABLE ${T.conversations} (id TEXT PRIMARY KEY, data TEXT NOT NULL)');
    b.execute('CREATE TABLE ${T.messages} (id TEXT PRIMARY KEY, data TEXT NOT NULL, '
        'conversation_id TEXT NOT NULL, seq INTEGER NOT NULL, created_at INTEGER NOT NULL)');
    b.execute('CREATE INDEX messages_by_conversation ON ${T.messages} (conversation_id, seq)');
    b.execute('CREATE TABLE ${T.notes} (id TEXT PRIMARY KEY, data TEXT NOT NULL)');
    b.execute('CREATE TABLE ${T.stories} (id TEXT PRIMARY KEY, data TEXT NOT NULL, expires_at INTEGER NOT NULL)');
    b.execute('CREATE TABLE ${T.circles} (id TEXT PRIMARY KEY, data TEXT NOT NULL)');
    b.execute('CREATE TABLE ${T.posts} (id TEXT PRIMARY KEY, data TEXT NOT NULL, '
        'channel_id TEXT NOT NULL, created_at INTEGER NOT NULL)');
    b.execute('CREATE TABLE ${T.stickers} (id TEXT PRIMARY KEY, data TEXT NOT NULL)');
    await b.commit(noResult: true);
  }

  @override
  Future<LocalSnapshot> load() async {
    final tables = <String, List<Json>>{};
    for (final t in T.all) {
      final order = switch (t) {
        T.messages => 'conversation_id, seq',
        T.posts => 'created_at DESC',
        _ => 'rowid',
      };
      final rows = await _db.query(t, columns: ['data'], orderBy: order);
      final list = <Json>[];
      for (final r in rows) {
        try {
          list.add(jMap(jsonDecode(r['data']! as String)));
        } catch (_) {
          // A damaged row is skipped rather than stopping the app.
        }
      }
      tables[t] = list;
    }
    return LocalSnapshot(tables);
  }

  @override
  Future<void> apply(List<StoreOp> ops) async {
    if (ops.isEmpty) return;
    await _db.transaction((txn) async {
      final b = txn.batch();
      for (final op in ops) {
        if (op.remove) {
          b.delete(op.table, where: 'id = ?', whereArgs: [op.id]);
        } else {
          b.insert(op.table, {'id': op.id, 'data': jsonEncode(op.data), ...op.columns}, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
      await b.commit(noResult: true);
    });
  }

  @override
  Future<void> erase() async {
    await _db.close();
    await deleteDatabase(_path);
  }

  @override
  Future<void> close() => _db.close();
}

/// Keeps rows in memory: for tests, and the same contract as [SqliteStore].
class MemoryStore implements LocalStore {
  final Map<String, Map<String, Json>> _t = {for (final t in T.all) t: {}};

  @override
  Future<LocalSnapshot> load() async {
    final tables = <String, List<Json>>{};
    for (final e in _t.entries) {
      final rows = e.value.values.map((j) => jMap(jsonDecode(jsonEncode(j)))).toList();
      if (e.key == T.messages) {
        rows.sort((a, b) {
          final c = jStr(a['conversationId']).compareTo(jStr(b['conversationId']));
          return c != 0 ? c : jInt(a['seq']).compareTo(jInt(b['seq']));
        });
      } else if (e.key == T.posts) {
        rows.sort((a, b) => jInt(b['createdAt']).compareTo(jInt(a['createdAt'])));
      }
      tables[e.key] = rows;
    }
    return LocalSnapshot(tables);
  }

  @override
  Future<void> apply(List<StoreOp> ops) async {
    for (final op in ops) {
      if (op.remove) {
        _t[op.table]!.remove(op.id);
      } else {
        _t[op.table]![op.id] = jMap(jsonDecode(jsonEncode(op.data)));
      }
    }
  }

  @override
  Future<void> erase() async {
    for (final t in _t.values) {
      t.clear();
    }
  }

  @override
  Future<void> close() async {}
}
