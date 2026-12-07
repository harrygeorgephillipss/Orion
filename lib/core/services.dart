import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'background.dart';
import 'claude.dart';
import 'cloud.dart';
import 'crypto.dart';
import 'datakey.dart';
import 'db.dart';
import 'keystore.dart';
import 'lock.dart';
import 'media.dart';
import 'notify.dart';
import 'organizer.dart';
import 'prefs.dart';
import 'seeds.dart';
import 'store.dart';
import 'sync.dart';

/// Wires every service once at start-up (and again inside background tasks).
class Services {
  Services._({
    required this.db,
    required this.prefs,
    required this.keys,
    required this.store,
    required this.sync,
    required this.lock,
    required this.claude,
    required this.organizer,
    required this.testMode,
    required this.keySource,
  });

  static late Services I;

  final Db db;
  final Prefs prefs;
  final KeyStore keys;
  final Store store;
  final SyncService sync;
  final AppLock lock;
  final ClaudeService claude;
  final Organizer organizer;
  final bool testMode;
  final KeySource keySource;

  /// Meta keys: when the app was last seen in the foreground, and when a
  /// background task last changed records.
  static const kForegroundSeen = 'fg_seen';
  static const kBackgroundWrote = 'bg_wrote_at';

  static Future<Db> openDb({bool testMode = false, bool fresh = false}) async {
    final base = await getApplicationSupportDirectory();
    final dbPath = p.join(base.path, '${testMode ? 'eidos_test' : 'eidos'}.db');
    if (fresh) await Db.destroy(dbPath);
    return Db.open(dbPath);
  }

  static Future<KeyStore> keyStore({bool testMode = false}) async =>
      KeyStore(namespace: testMode ? 'eidos_test' : 'eidos', backupDir: KeyStore.androidNoBackupDir(await getApplicationSupportDirectory()));

  /// [startFresh]: only after the person chose it on the recovery screen.
  /// Items that the lost key sealed stay stored, unopened.
  static Future<Services> boot({bool background = false, bool testMode = false, bool fresh = false, bool startFresh = false}) async {
    await Media.init(folder: testMode ? 'media_test' : 'media');
    final db = await openDb(testMode: testMode, fresh: fresh);
    final keys = await keyStore(testMode: testMode);
    final ResolvedKey resolved;
    try {
      resolved = await resolveDataKey(
        readSecure: keys.readSecureKey,
        readBackupCopy: keys.readBackupCopy,
        writeSecure: keys.writeSecureKey,
        writeBackupCopy: keys.writeBackupCopy,
        readKeyCheck: () => db.meta('key_check'),
        writeKeyCheck: (v) => db.setMeta('key_check', v),
        samples: db.samplePayloads,
        itemCount: db.recordCount,
        background: background,
        startFresh: startFresh,
      );
    } catch (_) {
      // A background task shares the app's connection: never close it there.
      if (!background) await db.close();
      rethrow;
    }
    final prefs = Prefs(db);
    await prefs.load();
    var deviceId = await db.meta('device_id');
    if (deviceId == null) {
      deviceId = const Uuid().v4();
      await db.setMeta('device_id', deviceId);
    }
    final store = Store(db, CryptoBox(resolved.key), deviceId);
    await store.load();
    if (!testMode) await CloudConfig.init(keys);
    final sync = SyncService(store, prefs, keys);
    final lock = AppLock(prefs);
    final claude = ClaudeService(prefs, keys, store);
    // Only the app changes starting data; a background task never does.
    if (!background) await ensureSeeds(store);
    final organizer = Organizer(store, claude, prefs);
    store.onUserChange = organizer.enqueue;
    if (!background && !testMode) organizer.start();
    if (!background) {
      lock.attach();
      sync.attach();
      if (!testMode) {
        await Notifier.init();
        await Background.init();
      }
    }
    final s = Services._(
      db: db,
      prefs: prefs,
      keys: keys,
      store: store,
      sync: sync,
      lock: lock,
      claude: claude,
      organizer: organizer,
      testMode: testMode,
      keySource: resolved.source,
    );
    if (!background) I = s;
    return s;
  }

  /// Marks the app as open, so a background task leaves records alone.
  Future<void> markForeground({bool open = true}) =>
      db.setMeta(kForegroundSeen, open ? '${DateTime.now().millisecondsSinceEpoch}' : '0');

  /// True when the app was in the foreground within the last few minutes.
  Future<bool> foregroundRecently() async {
    final v = int.tryParse(await db.meta(kForegroundSeen) ?? '') ?? 0;
    return DateTime.now().millisecondsSinceEpoch - v < const Duration(minutes: 3).inMilliseconds;
  }

  /// Re-reads records a background task changed while the app was away.
  Future<void> reloadIfChangedElsewhere() async {
    final v = int.tryParse(await db.meta(kBackgroundWrote) ?? '') ?? 0;
    if (v > store.loadedAt) await store.load();
  }
}
