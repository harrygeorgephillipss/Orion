import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'background.dart';
import 'claude.dart';
import 'cloud.dart';
import 'crypto.dart';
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

  static Future<Services> boot({bool background = false, bool testMode = false, bool fresh = false}) async {
    final ns = testMode ? 'eidos_test' : 'eidos';
    await Media.init(folder: testMode ? 'media_test' : 'media');
    final base = await getApplicationSupportDirectory();
    final dbPath = p.join(base.path, '$ns.db');
    if (fresh) await Db.destroy(dbPath);
    final db = await Db.open(dbPath);
    final prefs = Prefs(db);
    await prefs.load();
    var deviceId = await db.meta('device_id');
    if (deviceId == null) {
      deviceId = const Uuid().v4();
      await db.setMeta('device_id', deviceId);
    }
    final keys = KeyStore(namespace: ns);
    final store = Store(db, CryptoBox(await keys.dataKey()), deviceId);
    await store.load();
    if (!testMode) await CloudConfig.init(keys);
    final sync = SyncService(store, prefs, keys);
    final lock = AppLock(prefs);
    final claude = ClaudeService(prefs, keys, store);
    await ensureSeeds(store);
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
    );
    I = s;
    return s;
  }
}
