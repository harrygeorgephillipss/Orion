import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'cloud.dart';
import 'conflict.dart';
import 'crypto.dart';
import 'keystore.dart';
import 'media.dart';
import 'prefs.dart';
import 'record.dart';
import 'store.dart';

enum SyncPhase { off, signedOut, needsKey, ready, syncing, error }

/// End-to-end encrypted sync with the person's Supabase project.
///
/// * Records travel as AES-256-GCM ciphertext; media files are encrypted
///   before upload. The server sees ids, types, versions and timestamps only.
/// * The server accepts a write only if its version is higher than what it
///   holds (`push_record`). A rejected write is resolved locally with the
///   rules in conflict.dart, and the losing side is kept as a copy.
/// * Pull is incremental by a server-assigned sequence number.
class SyncService extends ChangeNotifier {
  SyncService(this.store, this.prefs, this.keys);

  final Store store;
  final Prefs prefs;
  final KeyStore keys;

  bool busy = false;
  String? lastError;
  String lastResult = '';
  Timer? _debounce;
  StreamSubscription<AuthState>? _authSub;

  static const maxMediaBytes = 45 * 1024 * 1024;

  SupabaseClient? get _c => CloudConfig.client;
  bool get configured => _c != null;
  String? get userId => _c?.auth.currentUser?.id;
  String? get email => _c?.auth.currentUser?.email;
  bool get keyReady => userId != null && prefs.get('sync_key_user') == userId;
  int get pending => store.dirty.length;

  DateTime? get lastSync {
    final v = int.tryParse(prefs.get('last_sync'));
    return v == null ? null : DateTime.fromMillisecondsSinceEpoch(v);
  }

  SyncPhase get phase {
    if (!configured) return SyncPhase.off;
    if (userId == null) return SyncPhase.signedOut;
    if (!keyReady) return SyncPhase.needsKey;
    if (busy) return SyncPhase.syncing;
    if (lastError != null) return SyncPhase.error;
    return SyncPhase.ready;
  }

  String get statusText {
    switch (phase) {
      case SyncPhase.off:
        return 'This device only';
      case SyncPhase.signedOut:
        return 'Signed out';
      case SyncPhase.needsKey:
        return 'Needs sync passphrase';
      case SyncPhase.syncing:
        return 'Syncing…';
      case SyncPhase.error:
        return 'Sync problem';
      case SyncPhase.ready:
        return pending > 0 ? '$pending waiting to sync' : 'Synced';
    }
  }

  void attach() {
    _authSub?.cancel();
    _authSub = _c?.auth.onAuthStateChange.listen((_) => notifyListeners());
    store.onLocalChange = schedule;
  }

  /// Debounced sync after local edits.
  void schedule() {
    if (phase != SyncPhase.ready && phase != SyncPhase.error) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 4), () => syncNow());
  }

  // ---------- account ----------

  Future<void> sendCode(String email) async {
    await _c!.auth.signInWithOtp(email: email.trim());
  }

  Future<void> verifyCode(String email, String code) async {
    await _c!.auth.verifyOTP(email: email.trim(), token: code.trim(), type: OtpType.email);
    notifyListeners();
  }

  Future<void> signOut() async {
    await _c?.auth.signOut();
    notifyListeners();
  }

  Future<bool> hasKeyring() async {
    final row = await _c!.from('keyring').select('user_id').maybeSingle();
    return row != null;
  }

  /// First device: wraps this device's data key with the passphrase.
  Future<void> createKeyring(String passphrase) async {
    final salt = KeyWrap.randomBytes(16);
    const it = KeyWrap.defaultIterations;
    final wrapped = await KeyWrap.wrap(store.keyBytes, passphrase, salt, it);
    await _c!.from('keyring').insert({'wrapped_key': wrapped, 'salt': base64Encode(salt), 'iterations': it});
    await prefs.set('sync_key_user', userId!);
    notifyListeners();
    await syncNow();
  }

  /// Other devices: unwraps the shared data key and re-encrypts local data.
  Future<void> unlockKeyring(String passphrase) async {
    final row = await _c!.from('keyring').select().single();
    final key = await KeyWrap.unwrap(
      row['wrapped_key'] as String,
      passphrase,
      base64Decode(row['salt'] as String),
      (row['iterations'] as num).toInt(),
    );
    if (!sameBytes(key, store.keyBytes)) {
      await store.rekey(CryptoBox(key));
      await keys.setDataKey(key);
    }
    await prefs.set('pull_seq', '0');
    await prefs.set('sync_key_user', userId!);
    notifyListeners();
    await syncNow();
  }

  // ---------- sync ----------

  Future<String> syncNow() async {
    if (busy) return 'Already syncing';
    if (!configured || userId == null || !keyReady) return 'Sync is not set up';
    busy = true;
    lastError = null;
    notifyListeners();
    var pulled = 0;
    var pushed = 0;
    try {
      pulled += await _pull();
      pushed += await _push();
      pulled += await _pull();
      await prefs.set('last_sync', '${DateTime.now().millisecondsSinceEpoch}');
      lastResult = 'Received $pulled · sent $pushed';
    } catch (e) {
      lastError = describe(e);
    } finally {
      busy = false;
      notifyListeners();
    }
    return lastError ?? lastResult;
  }

  Future<int> _pull() async {
    var cursor = int.tryParse(prefs.get('pull_seq', '0')) ?? 0;
    var n = 0;
    while (true) {
      final rows = await _c!.from('records').select().gt('seq', cursor).order('seq', ascending: true).limit(200);
      if (rows.isEmpty) break;
      for (final row in rows) {
        await _absorb(row);
        cursor = (row['seq'] as num).toInt();
        n++;
      }
      await prefs.set('pull_seq', '$cursor');
      if (rows.length < 200) break;
    }
    return n;
  }

  Rec _remoteRec(Map<String, dynamic> row, Map<String, dynamic> data) => Rec(
        id: row['id'] as String,
        type: row['type'] as String,
        data: data,
        createdAt: (row['created_at'] as num).toInt(),
        updatedAt: (row['updated_at'] as num).toInt(),
        version: (row['version'] as num).toInt(),
        deviceId: row['device_id'] as String,
        deleted: row['deleted'] == true,
        dirty: false,
        remoteMedia: row['media_path'] as String?,
      );

  Future<void> _absorb(Map<String, dynamic> row) async {
    final data = await store.box.decryptJson(base64Decode(row['payload'] as String));
    final remote = _remoteRec(row, data);
    final local = store.get(remote.id);
    final d = decide(local == null ? null : store.metaOf(local), store.metaOf(remote));
    switch (d.outcome) {
      case SyncOutcome.insert:
      case SyncOutcome.takeRemote:
      case SyncOutcome.converged:
        await store.applyRemote(remote);
        break;
      case SyncOutcome.ignore:
        break;
      case SyncOutcome.localWins:
        await store.keepLocal(local!, loser: remote, nextVersion: d.nextVersion);
        if (d.keepLoserCopy) await store.addConflictCopy(remote);
        break;
      case SyncOutcome.remoteWins:
        if (d.keepLoserCopy) await store.addConflictCopy(local!);
        await store.applyRemote(remote);
        break;
    }
  }

  Future<int> _push() async {
    var n = 0;
    final uid = userId!;
    for (final first in store.dirty) {
      var attempt = 0;
      Rec? rec = first;
      while (rec != null && rec.dirty && attempt < 2) {
        attempt++;
        if (rec.media != null && rec.remoteMedia == null && !rec.deleted) {
          rec = await _uploadMedia(rec, uid);
        }
        final payload = base64Encode(await store.box.encryptJson(rec.data));
        final res = await _c!.rpc('push_record', params: {
          'p_id': rec.id,
          'p_type': rec.type,
          'p_payload': payload,
          'p_created_at': rec.createdAt,
          'p_updated_at': rec.updatedAt,
          'p_version': rec.version,
          'p_device_id': rec.deviceId,
          'p_deleted': rec.deleted,
          'p_media_path': rec.remoteMedia,
        });
        if (res == true) {
          await store.markSynced(rec.id, rec.version);
          n++;
          break;
        }
        // The server holds a newer version: resolve it, then try once more.
        final row = await _c!.from('records').select().eq('id', rec.id).maybeSingle();
        if (row != null) await _absorb(row);
        rec = store.get(rec.id);
      }
    }
    return n;
  }

  Future<Rec> _uploadMedia(Rec r, String uid) async {
    final f = Media.file(r.media!);
    if (!await f.exists()) return r;
    if (await f.length() > maxMediaBytes) return r; // stays on this device
    final sealed = await store.box.encrypt(await f.readAsBytes());
    final path = '$uid/${r.id}';
    await _c!.storage.from('media').uploadBinary(path, sealed, fileOptions: const FileOptions(upsert: true));
    return store.setRemoteMedia(r.id, path);
  }

  /// Returns the local media file, downloading and decrypting it if needed.
  Future<File?> fetchMedia(Rec r) async {
    if (await Media.exists(r.media)) return Media.file(r.media!);
    if (r.remoteMedia == null || !configured || !keyReady) return null;
    final bytes = await _c!.storage.from('media').download(r.remoteMedia!);
    final clear = await store.box.decrypt(bytes);
    final name = Media.newName((r.data['ext'] ?? 'bin').toString());
    await Media.file(name).writeAsBytes(clear, flush: true);
    await store.setLocalMedia(r.id, name);
    return Media.file(name);
  }

  static String describe(Object e) {
    if (e is AuthException) return e.message;
    if (e is PostgrestException) return e.message;
    if (e is StorageException) return e.message;
    if (e is SocketException) return 'No connection';
    final s = e.toString().replaceFirst('Exception: ', '');
    if (s.contains('SecretBoxAuthenticationError')) return 'Wrong passphrase, or data sealed with another key';
    return s.length > 160 ? '${s.substring(0, 160)}…' : s;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _authSub?.cancel();
    super.dispose();
  }
}
