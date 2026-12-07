import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'conflict.dart';
import 'crypto.dart';
import 'datakey.dart';
import 'db.dart';
import 'media.dart';
import 'record.dart';
import 'search.dart';
import 'seeds.dart';

class Revision {
  Revision({
    required this.rid,
    required this.version,
    required this.updatedAt,
    required this.deviceId,
    required this.deleted,
    required this.reason,
    required this.data,
  });

  final int rid;
  final int version;
  final int updatedAt;
  final String deviceId;
  final bool deleted;
  final String reason;
  final Map<String, dynamic> data;
}

/// The single source of truth on a device: decrypted records in memory,
/// encrypted rows on disk, a history entry for every change.
class Store extends ChangeNotifier {
  Store(this._db, this._box, this.deviceId);

  final Db _db;
  CryptoBox _box;
  final String deviceId;
  final Map<String, Rec> _recs = {};
  int unreadable = 0;

  /// Called after every local change (sync schedules itself from this).
  VoidCallback? onLocalChange;

  /// Called after a person (not the organizer) creates or edits a record.
  void Function(Rec r)? onUserChange;

  static const _uuid = Uuid();

  CryptoBox get box => _box;
  List<int> get keyBytes => _box.keyBytes;

  /// When this store last read the database.
  int loadedAt = 0;

  Future<void> load() async {
    loadedAt = DateTime.now().millisecondsSinceEpoch;
    _recs.clear();
    unreadable = 0;
    for (final row in await _db.records()) {
      try {
        final data = await _box.decryptJson(row['payload'] as List<int>);
        final r = _fromRow(row, data);
        _recs[r.id] = r;
      } catch (e) {
        unreadable++;
        debugPrint('EIDOS: record ${row['id']} could not be decrypted: $e');
      }
    }
    notifyListeners();
  }

  Rec _fromRow(Map<String, Object?> row, Map<String, dynamic> data) => Rec(
        id: row['id'] as String,
        type: row['type'] as String,
        data: data,
        createdAt: row['created_at'] as int,
        updatedAt: row['updated_at'] as int,
        version: row['version'] as int,
        deviceId: row['device_id'] as String,
        deleted: (row['deleted'] as int) == 1,
        dirty: (row['dirty'] as int) == 1,
        syncedVersion: row['synced_version'] as int,
        media: row['media'] as String?,
        remoteMedia: row['remote_media'] as String?,
      );

  Future<Map<String, Object?>> _toRow(Rec r) async => {
        'id': r.id,
        'type': r.type,
        'payload': await _box.encryptJson(r.data),
        'created_at': r.createdAt,
        'updated_at': r.updatedAt,
        'version': r.version,
        'device_id': r.deviceId,
        'deleted': r.deleted ? 1 : 0,
        'dirty': r.dirty ? 1 : 0,
        'synced_version': r.syncedVersion,
        'media': r.media,
        'remote_media': r.remoteMedia,
      };

  Future<void> _put(Rec r) async {
    _recs[r.id] = r;
    await _db.putRecord(await _toRow(r));
  }

  void _changed() {
    notifyListeners();
    onLocalChange?.call();
  }

  int get _now => DateTime.now().millisecondsSinceEpoch;

  // ---------- reading ----------

  Rec? get(String id) => _recs[id];
  Iterable<Rec> get alive => _recs.values.where((r) => !r.deleted);
  int get total => alive.length;

  List<Rec> list(String type) {
    final l = _recs.values.where((r) => r.type == type && !r.deleted).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return l;
  }

  List<Rec> get trash {
    const hidden = {RecType.identity, RecType.activity, RecType.settings, RecType.wellbeing};
    final l = _recs.values.where((r) => r.deleted && !hidden.contains(r.type) && !retiredProjectSeeds.contains(r.id)).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return l;
  }

  List<Rec> get conflictCopies => alive.where((r) => r.isConflictCopy).toList();
  List<Rec> get dirty => _recs.values.where((r) => r.dirty).toList();

  List<SearchHit> search(String q, {String? type}) =>
      runSearch(alive.where((r) => !RecType.restricted.contains(r.type)), q, onlyType: type);

  SyncMeta metaOf(Rec r) => SyncMeta(
        version: r.version,
        updatedAt: r.updatedAt,
        deviceId: r.deviceId,
        deleted: r.deleted,
        dirty: r.dirty,
        syncedVersion: r.syncedVersion,
        fingerprint: fingerprintOf({'d': r.data, 'm': r.remoteMedia}),
      );

  // ---------- local changes ----------

  Future<Rec> create(String type, Map<String, dynamic> data, {String? id, String? media, int? createdAt}) async {
    final now = _now;
    final r = Rec(
      id: id ?? _uuid.v4(),
      type: type,
      data: Rec.deepCopy(data),
      createdAt: createdAt ?? now,
      updatedAt: now,
      version: 1,
      deviceId: deviceId,
      media: media,
    );
    await _put(r);
    _changed();
    onUserChange?.call(r);
    return r;
  }

  /// Creates starting data that any real edit, on any device, replaces without
  /// a conflict: version 1, an old timestamp, and nothing to push.
  Future<Rec> seed(String type, Map<String, dynamic> data, {required String id}) async {
    const t = 1767225600000; // 2026-01-01 UTC
    final r = Rec(
      id: id,
      type: type,
      data: Rec.deepCopy(data),
      createdAt: t,
      updatedAt: t,
      version: 1,
      deviceId: 'seed',
      dirty: false,
    );
    await _put(r);
    notifyListeners();
    return r;
  }

  /// Replaces a record's data. The previous state is kept in history unless
  /// [keepHistory] is false (play counts and other bookkeeping).
  Future<Rec> edit(String id, Map<String, dynamic> data, {String reason = 'edit', bool? deleted, bool keepHistory = true}) async {
    final cur = _recs[id];
    if (cur == null) throw StateError('No record $id');
    final same = fingerprintOf(cur.data) == fingerprintOf(data) && (deleted == null || deleted == cur.deleted);
    if (same) return cur;
    if (keepHistory) await _saveRevision(cur, reason);
    final next = cur.clone()
      ..data = Rec.deepCopy(data)
      ..version = cur.version + 1
      ..updatedAt = _now
      ..deviceId = deviceId
      ..deleted = deleted ?? cur.deleted
      ..dirty = true;
    await _put(next);
    _changed();
    if (reason == 'edit' || reason == 'restore') onUserChange?.call(next);
    return next;
  }

  Future<Rec> patch(String id, Map<String, dynamic> changes, {String reason = 'edit', bool keepHistory = true}) {
    final cur = _recs[id]!;
    final data = Rec.deepCopy(cur.data)..addAll(changes);
    return edit(id, data, reason: reason, keepHistory: keepHistory);
  }

  /// Moves to trash (a tombstone that syncs, recoverable from Recovery).
  Future<void> delete(String id) async {
    final cur = _recs[id];
    if (cur == null || cur.deleted) return;
    await edit(id, cur.data, reason: 'delete', deleted: true);
  }

  Future<void> restore(String id) async {
    final cur = _recs[id];
    if (cur == null || !cur.deleted) return;
    await edit(id, cur.data, reason: 'restore', deleted: false);
  }

  Future<void> restoreRevision(String id, Revision rev) async {
    await edit(id, rev.data, reason: 'restore v${rev.version}', deleted: false);
  }

  /// Removes from this device. Records the server already knows stay there as
  /// tombstones, so other devices still learn about the deletion.
  Future<void> purge(String id) async {
    final cur = _recs.remove(id);
    await _db.removeRecord(id);
    if (cur?.media != null && !_recs.values.any((r) => r.media == cur!.media)) {
      await Media.remove(cur!.media);
    }
    notifyListeners();
  }

  /// Drops a just-created record the person left empty.
  Future<void> discardIfEmpty(String id) async {
    final r = _recs[id];
    if (r == null || r.version > 1 || r.syncedVersion > 0 || r.media != null) return;
    const ignore = {'date', 'kind', 'status', 'priority', 'repeat', 'mood'};
    final hasText = r.data.entries.any((e) => !ignore.contains(e.key) && e.value is String && (e.value as String).trim().isNotEmpty) ||
        r.data.values.any((v) => v is List && v.isNotEmpty);
    if (!hasText) await purge(id);
  }

  Future<void> _saveRevision(Rec r, String reason) async {
    await _db.addRevision({
      'record_id': r.id,
      'version': r.version,
      'payload': await _box.encryptJson(r.data),
      'updated_at': r.updatedAt,
      'device_id': r.deviceId,
      'deleted': r.deleted ? 1 : 0,
      'reason': reason,
    });
  }

  Future<List<Revision>> history(String id) async {
    final out = <Revision>[];
    for (final row in await _db.revisions(id)) {
      try {
        out.add(Revision(
          rid: row['rid'] as int,
          version: row['version'] as int,
          updatedAt: row['updated_at'] as int,
          deviceId: row['device_id'] as String,
          deleted: (row['deleted'] as int) == 1,
          reason: row['reason'] as String,
          data: await _box.decryptJson(row['payload'] as List<int>),
        ));
      } catch (_) {
        // Unreadable history entries are skipped, never fatal.
      }
    }
    return out;
  }

  // ---------- media bookkeeping (local only, no version bump) ----------

  Future<void> setLocalMedia(String id, String name) async {
    final r = _recs[id];
    if (r == null) return;
    r.media = name;
    await _put(r);
    notifyListeners();
  }

  Future<Rec> setRemoteMedia(String id, String path) async {
    final r = _recs[id]!;
    r.remoteMedia = path;
    await _put(r);
    return r;
  }

  // ---------- sync ----------

  /// Takes the server's copy. The previous local state goes to history.
  Future<void> applyRemote(Rec remote) async {
    final cur = _recs[remote.id];
    if (cur != null) {
      await _saveRevision(cur, 'sync');
      if (cur.remoteMedia == remote.remoteMedia || remote.remoteMedia == null) {
        remote.media ??= cur.media;
      }
    }
    remote
      ..dirty = false
      ..syncedVersion = remote.version;
    await _put(remote);
    notifyListeners();
  }

  /// Local change won a conflict: keep it, record the loser, push again.
  Future<void> keepLocal(Rec local, {required Rec loser, required int nextVersion}) async {
    await _saveRevision(loser, 'conflict: other device');
    final next = local.clone()
      ..version = nextVersion
      ..syncedVersion = loser.version
      ..dirty = true;
    await _put(next);
    notifyListeners();
  }

  /// Keeps the losing side of a conflict as its own record.
  Future<Rec> addConflictCopy(Rec loser) async {
    final data = Rec.deepCopy(loser.data)
      ..['conflictOf'] = loser.id
      ..['conflictDevice'] = loser.deviceId
      ..['conflictAt'] = loser.updatedAt;
    if (data['title'] is String || loser.type == RecType.note || loser.type == RecType.creation) {
      data['title'] = '${loser.displayTitle} (other copy)';
    }
    final copy = await create(loser.type, data, media: loser.media);
    if (loser.remoteMedia != null) await setRemoteMedia(copy.id, loser.remoteMedia!);
    return copy;
  }

  Future<void> markSynced(String id, int version) async {
    final r = _recs[id];
    if (r == null) return;
    r.syncedVersion = version;
    if (r.version == version) r.dirty = false;
    await _put(r);
    notifyListeners();
  }

  /// Re-encrypts every row with a new data key (after unlocking sync with the
  /// passphrase on a second device).
  Future<void> rekey(CryptoBox next) async {
    final recs = <String, List<int>>{};
    final revs = <int, List<int>>{};
    for (final row in await _db.records()) {
      try {
        final clear = await _box.decrypt(row['payload'] as List<int>);
        recs[row['id'] as String] = await next.encrypt(clear);
      } catch (_) {}
    }
    for (final row in await _db.allRevisions()) {
      try {
        final clear = await _box.decrypt(row['payload'] as List<int>);
        revs[row['rid'] as int] = await next.encrypt(clear);
      } catch (_) {}
    }
    await _db.rewritePayloads(recs, revs);
    _box = next;
    await _db.setMeta('key_check', await sealKeyCheck(next.keyBytes));
    await load();
  }
}
