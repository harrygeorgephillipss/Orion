import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../app/config.dart';
import 'api_client.dart';
import 'api_repository.dart';
import 'background_check.dart';
import 'local/local_repository.dart';
import 'local/local_store.dart';
import 'local/media_store.dart';
import 'lock/app_lock.dart';
import 'models.dart';
import 'notifier.dart';
import 'passkey_service.dart';
import 'repository.dart';
import 'session_store.dart';
import 'wallpaper.dart';

enum AuthStatus { unknown, unreachable, signedOut, recovery, signedIn }

/// App-wide session state: who is signed in, against which server, and the
/// repository every screen uses.
class AppState extends ChangeNotifier {
  AppState({
    SessionStore? store,
    PasskeyService? passkeys,
    Future<LocalStore> Function()? openLocalStore,
    Future<MediaStore?> Function()? openMedia,
    AppLock? lock,
  })  : store = store ?? SessionStore(),
        passkeys = passkeys ?? PasskeyService(),
        _openLocalStore = openLocalStore ?? _sqlite,
        _openMedia = openMedia ?? _files,
        _lockOverride = lock;

  static Future<LocalStore> _sqlite() => SqliteStore.open();
  static Future<MediaStore?> _files() => MediaStore.open();

  final SessionStore store;
  final PasskeyService passkeys;
  final Future<LocalStore> Function() _openLocalStore;
  final Future<MediaStore?> Function() _openMedia;
  final AppLock? _lockOverride;

  /// EPISTO's own PIN and fingerprint lock.
  late final AppLock lock = _lockOverride ?? AppLock(store: store);

  /// The chat on screen right now, so its messages do not also notify.
  String? openConversationId;
  bool foreground = true;

  /// Notifications show who wrote and what (off by default).
  bool previews = false;

  /// A chat to open, e.g. after a notification was tapped.
  final ValueNotifier<String?> openRequest = ValueNotifier<String?>(null);

  /// A photo or video the camera returned while Android had closed EPISTO.
  ({String conversationId, String path, bool video})? recoveredCapture;

  AuthStatus status = AuthStatus.unknown;
  Repository? _repo;

  /// The last repository, kept after signing out so that screens still on
  /// their way out can finish drawing.
  Repository? _lastRepo;
  Me? me;
  String server = AppConfig.defaultServerUrl;
  ThemeMode themeMode = ThemeMode.dark;

  /// The chat wallpaper (this phone only).
  final WallpaperSettings wallpaper = WallpaperSettings();
  String? problem;
  StreamSubscription<dynamic>? _eventsSub;

  /// Codes shown once after sign-up or recovery; cleared when acknowledged.
  List<String>? pendingRecoveryCodes;

  Repository get repo => (_repo ?? _lastRepo)!;
  bool get hasRepo => _repo != null;
  bool get isLocal => _repo?.isLocal ?? false;
  bool get hasServer => server.isNotEmpty;

  String get _deviceName => Platform.isAndroid ? 'Android phone' : Platform.operatingSystem;

  Future<void> bootstrap() async {
    // First of all, so nothing is shown before the lock when it is on.
    if (!lock.loaded) await lock.load();
    server = (await store.server()) ?? AppConfig.defaultServerUrl;
    final theme = await store.theme();
    themeMode = switch (theme) { 'light' => ThemeMode.light, 'system' => ThemeMode.system, _ => ThemeMode.dark };
    await wallpaper.load(store);
    previews = await store.previews();
    Notifier.instance.onOpen = (id) => openRequest.value = id;
    await Notifier.instance.init();
    if (await store.local()) {
      await _startLocal();
    } else {
      final token = await store.token();
      if (token == null || !hasServer) {
        _set(AuthStatus.signedOut);
        return;
      }
      await _startApi(token);
    }
    if (status == AuthStatus.signedIn) {
      final id = await Notifier.instance.launchConversation();
      if (id != null) openRequest.value = id;
      await _recoverCapture();
    }
  }

  Future<void> notePendingCapture(String conversationId, {required bool video}) =>
      store.setPendingCapture(jsonEncode({'c': conversationId, 'v': video}));

  Future<void> clearPendingCapture() => store.setPendingCapture(null);

  /// Phones short on memory may close EPISTO while the camera is open. The
  /// photo or video is then handed back on the next start: reopen its chat.
  Future<void> _recoverCapture() async {
    if (!Platform.isAndroid || !isLocal) return;
    final raw = await store.pendingCapture();
    if (raw == null || raw.isEmpty) return;
    await clearPendingCapture();
    try {
      final lost = await ImagePicker().retrieveLostData();
      if (lost.isEmpty) return;
      final f = lost.files?.firstOrNull ?? lost.file;
      if (f == null) return;
      final j = jMap(jsonDecode(raw));
      final conv = jStr(j['c']);
      if (conv.isEmpty) return;
      recoveredCapture = (conversationId: conv, path: f.path, video: lost.type == RetrieveType.video || jBool(j['v']));
      openRequest.value = conv;
    } catch (e) {
      debugPrint('EPISTO: could not recover a photo taken while the app was closed: $e');
    }
  }

  Future<void> retry() async {
    _set(AuthStatus.unknown);
    await bootstrap();
  }

  Future<void> _startApi(String token, {bool renewed = false}) async {
    final api = ApiClient(baseUrl: server, token: token);
    try {
      final m = Me.fromJson(await api.get('/v1/me'));
      MediaStore? media;
      try {
        media = await _openMedia();
      } catch (e) {
        debugPrint('EPISTO: attachments unavailable, no storage: $e');
      }
      await _replaceRepo(ApiRepository(api: api, me: m, passkeysService: passkeys, media: media)..start());
      me = m;
      problem = null;
      _set(m.scope == 'recovery' ? AuthStatus.recovery : AuthStatus.signedIn);
      // Notices new messages while EPISTO is closed (there is no push service).
      if (m.scope != 'recovery') unawaited(BackgroundCheck.schedule());
    } on ApiException catch (e) {
      api.close();
      if (e.isAuth) {
        // An expired session: this phone's device key gets a new one quietly.
        if (!renewed) {
          final r = await _renewWithDeviceKey();
          if (r.token != null) return _startApi(r.token!, renewed: true);
          if (r.problem != null) {
            problem = r.problem;
            _set(AuthStatus.unreachable);
            return;
          }
        }
        await store.clearSession();
        problem = 'Your session ended. Please sign in again.';
        _set(AuthStatus.signedOut);
      } else {
        problem = e.message;
        _set(AuthStatus.unreachable);
      }
    } on Object catch (e) {
      api.close();
      problem = 'Unexpected answer from the server: $e';
      _set(AuthStatus.unreachable);
    }
  }

  /// Opens EPISTO's on-phone data; [username] and [displayName] create the
  /// profile when there is none yet.
  Future<void> _startLocal({String? username, String? displayName}) async {
    LocalStore? db;
    try {
      db = await _openLocalStore();
      MediaStore? media;
      try {
        media = await _openMedia();
      } catch (e) {
        debugPrint('EPISTO: media storage unavailable: $e');
      }
      final local = await LocalRepository.open(db, media, username: username, displayName: displayName);
      await _replaceRepo(local);
      me = await local.me();
      problem = null;
      _set(AuthStatus.signedIn);
    } catch (e) {
      await db?.close().catchError((_) {});
      problem = 'EPISTO could not open its storage on this phone. ${e is StateError ? e.message : e}';
      _set(AuthStatus.signedOut);
    }
  }

  Future<void> _replaceRepo(Repository? next) async {
    await _eventsSub?.cancel();
    final old = _repo;
    _repo = next;
    _lastRepo = next ?? old ?? _lastRepo;
    if (old != null) await old.dispose();
    if (next != null) {
      _eventsSub = next.events.listen((e) {
        if (e.event == 'link.unauthorized') unawaited(_sessionLost());
        if (e.event == 'message.new') unawaited(_notify(e.data));
      });
    }
  }

  /// A notification for a new message, unless that chat is on screen. In
  /// the app, the chat list updates by itself, so only messages for another
  /// chat than the open one notify.
  Future<void> _notify(Json data) async {
    final r = _repo;
    if (r == null) return;
    final m = ChatMessage.fromJson(data);
    if (m.senderId == r.myId || m.conversationId.isEmpty || !m.isVisible) return;
    final open = openConversationId;
    if (foreground && (open == null || open == m.conversationId)) return;
    var title = 'EPISTO';
    var body = 'New message';
    if (previews) {
      try {
        final c = await r.conversation(m.conversationId);
        final from = c.members.where((x) => x.account.id == m.senderId).map((x) => x.account.displayName).firstOrNull ?? 'New message';
        title = c.isGroup ? '$from · ${c.displayTitle(r.myId)}' : from;
        body = m.body.summary;
      } catch (_) {}
    }
    await Notifier.instance.message(conversationId: m.conversationId, title: title, body: body);
  }

  void setForeground(bool on) {
    foreground = on;
    final id = openConversationId;
    if (on && id != null) unawaited(Notifier.instance.clear(id));
  }

  void chatOpened(String? conversationId) {
    openConversationId = conversationId;
    if (conversationId != null) unawaited(Notifier.instance.clear(conversationId));
  }

  Future<void> setPreviews(bool on) async {
    previews = on;
    await store.setPreviews(on);
    notifyListeners();
  }

  void _set(AuthStatus s) {
    status = s;
    notifyListeners();
  }

  // ── Server ────────────────────────────────────────────────────────────
  Future<String?> setServer(String input) async {
    final error = AppConfig.validateServer(input);
    if (error != null) return error;
    server = AppConfig.normalizeServer(input);
    await store.setServer(server);
    notifyListeners();
    return null;
  }

  ApiClient _anon() => ApiClient(baseUrl: server);

  Future<({bool available, String? reason})> checkUsername(String name) async {
    final api = _anon();
    try {
      final j = await api.get('/v1/usernames/${Uri.encodeComponent(name.trim().replaceFirst('@', ''))}/available');
      return (available: jBool(j['available']), reason: jStrN(j['reason']));
    } finally {
      api.close();
    }
  }

  // ── Device keys ───────────────────────────────────────────────────────
  // 32 random bytes made on this phone and kept in Keystore-backed storage;
  // the server stores only a hash. They renew the session without a passkey
  // prompt, and sign up phones that can't make a passkey (server:
  // auth/device-keys.js, docs/SECURITY.md → Device keys).

  static String newDeviceKey() {
    final r = Random.secure();
    final bytes = List<int>.generate(32, (_) => r.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  /// A new session from this phone's device key. `problem` is set when the
  /// server couldn't be asked (keep everything and try again later); both are
  /// null when there is no key or the server refused it.
  Future<({String? token, String? problem})> _renewWithDeviceKey() async {
    final key = await store.deviceKey();
    final deviceId = await store.deviceId();
    if (key == null || deviceId == null || !hasServer) return (token: null, problem: null);
    final api = _anon();
    try {
      final res = await api.post('/v1/auth/device/login', {'deviceId': deviceId, 'deviceKey': key});
      final token = jStr(res['token']);
      await store.saveSession(token: token, deviceId: jStr(res['deviceId'], deviceId));
      return (token: token, problem: null);
    } on ApiException catch (e) {
      if (e.isAuth) {
        // Revoked or deleted: the key is useless now.
        await store.setDeviceKey(null);
        return (token: null, problem: null);
      }
      return (token: null, problem: e.message);
    } catch (e) {
      return (token: null, problem: 'Could not reach the server: $e');
    } finally {
      api.close();
    }
  }

  /// Gives this phone a device key on the server (after a passkey sign-up or
  /// sign-in), so later sessions renew without a prompt. Best effort.
  Future<void> _attachDeviceKey(String token) async {
    final key = newDeviceKey();
    final api = ApiClient(baseUrl: server, token: token);
    try {
      await api.put('/v1/auth/device/key', {'deviceKey': key});
      await store.setDeviceKey(key);
    } catch (e) {
      debugPrint('EPISTO: no device key for quiet session renewal: $e');
    } finally {
      api.close();
    }
  }

  /// Creates the account without a passkey: for phones that can't make one.
  Future<void> registerWithDeviceKey({required String username, required String displayName}) async {
    final api = _anon();
    final key = newDeviceKey();
    try {
      final res = await api.post('/v1/auth/device/register', {
        'username': username,
        'displayName': displayName,
        'deviceKey': key,
        'deviceName': _deviceName,
        'platform': Platform.operatingSystem,
      });
      await store.saveSession(token: jStr(res['token']), deviceId: jStr(res['deviceId']));
      await store.setDeviceKey(key);
      await store.setLocal(false);
      pendingRecoveryCodes = jStrList(res['recoveryCodes']);
      await _startApi(jStr(res['token']));
    } finally {
      api.close();
    }
  }

  /// Ends account recovery with a device key instead of a new passkey.
  Future<void> finishRecoveryWithDeviceKey() async {
    final token = await store.token();
    if (token == null) throw StateError('Start recovery again.');
    final key = newDeviceKey();
    final api = ApiClient(baseUrl: server, token: token);
    try {
      final res = await api.put('/v1/auth/device/key', {'deviceKey': key});
      await store.setDeviceKey(key);
      final codes = jStrList(res['recoveryCodes']);
      if (codes.isNotEmpty) pendingRecoveryCodes = codes;
    } finally {
      api.close();
    }
    me = await repo.me();
    _set(AuthStatus.signedIn);
  }

  // ── Passkey sign-up / sign-in ─────────────────────────────────────────
  Future<void> register({required String username, required String displayName}) async {
    final api = _anon();
    try {
      final opts = await api.post('/v1/auth/register/options', {'username': username, 'displayName': displayName});
      final credential = await passkeys.create(jMap(opts['publicKey']));
      final res = await api.post('/v1/auth/register/verify', {
        'credential': credential,
        'deviceName': _deviceName,
        'platform': Platform.operatingSystem,
      });
      await store.saveSession(token: jStr(res['token']), deviceId: jStr(res['deviceId']));
      await store.setLocal(false);
      pendingRecoveryCodes = jStrList(res['recoveryCodes']);
      await _attachDeviceKey(jStr(res['token']));
      await _startApi(jStr(res['token']));
    } finally {
      api.close();
    }
  }

  Future<void> signIn() async {
    final api = _anon();
    try {
      final opts = await api.post('/v1/auth/login/options');
      final credential = await passkeys.get(jMap(opts['publicKey']));
      final res = await api.post('/v1/auth/login/verify', {
        'credential': credential,
        'deviceId': await store.deviceId(),
        'deviceName': _deviceName,
        'platform': Platform.operatingSystem,
      });
      await store.saveSession(token: jStr(res['token']), deviceId: jStr(res['deviceId']));
      await store.setLocal(false);
      await _attachDeviceKey(jStr(res['token']));
      await _startApi(jStr(res['token']));
    } finally {
      api.close();
    }
  }

  /// Signs in with a one-time recovery code. The resulting session can only
  /// register a new passkey; [finishRecovery] completes it.
  Future<void> recover({required String username, required String code}) async {
    final api = _anon();
    try {
      final res = await api.post('/v1/auth/recovery', {
        'username': username.trim().replaceFirst('@', ''),
        'code': code,
        'deviceName': _deviceName,
        'platform': Platform.operatingSystem,
      });
      await store.saveSession(token: jStr(res['token']), deviceId: jStr(res['deviceId']));
      await store.setLocal(false);
      await _startApi(jStr(res['token']));
    } finally {
      api.close();
    }
  }

  Future<void> finishRecovery() async {
    final codes = await repo.addPasskey();
    if (codes != null) pendingRecoveryCodes = codes;
    final token = await store.token();
    if (token != null) await _attachDeviceKey(token);
    me = await repo.me();
    _set(AuthStatus.signedIn);
  }

  void acknowledgeRecoveryCodes() {
    pendingRecoveryCodes = null;
    notifyListeners();
  }

  /// Starts EPISTO on this phone only, creating the profile.
  Future<void> startOnPhone({required String displayName, required String username}) async {
    await store.setLocal(true);
    await _startLocal(username: username, displayName: displayName);
    if (status != AuthStatus.signedIn) {
      await store.setLocal(false);
      throw StateError(problem ?? 'EPISTO could not start on this phone.');
    }
  }

  /// Opens the profile already kept on this phone, if there is one.
  Future<bool> resumeOnPhone() async {
    LocalStore? db;
    try {
      db = await _openLocalStore();
      final has = await LocalRepository.hasProfile(db);
      await db.close();
      db = null;
      if (!has) return false;
      await store.setLocal(true);
      await _startLocal();
      return status == AuthStatus.signedIn;
    } catch (_) {
      await db?.close().catchError((_) {});
      return false;
    }
  }

  /// Deletes everything EPISTO keeps on this phone and returns to the start.
  Future<void> eraseOnPhone() async {
    final r = _repo;
    if (r is LocalRepository) await r.erase();
    await store.setLocal(false);
    await _replaceRepo(null);
    await lock.forget();
    me = null;
    problem = null;
    pendingRecoveryCodes = null;
    _set(AuthStatus.signedOut);
  }

  /// For a forgotten app-lock PIN, which no one can look up or reset:
  /// erases everything EPISTO keeps on this phone (also while signed out),
  /// signs out of a server, and turns the lock off.
  Future<void> startOver() async {
    final r = _repo;
    if (r is LocalRepository) {
      await r.erase();
    } else {
      if (r != null) {
        try {
          await r.signOut();
        } catch (e) {
          debugPrint('EPISTO: could not reach the server to sign out: $e');
        }
      }
      try {
        final db = await _openLocalStore();
        await db.erase();
        final media = await _openMedia();
        await media?.eraseAll();
      } catch (e) {
        debugPrint('EPISTO: could not erase on-phone data: $e');
      }
    }
    await store.forgetDevice();
    unawaited(BackgroundCheck.cancel());
    await store.setLocal(false);
    await _replaceRepo(null);
    await lock.forget();
    me = null;
    problem = null;
    pendingRecoveryCodes = null;
    _set(AuthStatus.signedOut);
  }

  Future<void> refreshMe() async {
    if (!hasRepo) return;
    me = await repo.me();
    notifyListeners();
  }

  void updateMe(Me next) {
    me = next;
    notifyListeners();
  }

  Future<void> signOut({String? message}) async {
    final r = _repo;
    if (r != null) {
      // Revoking this device ends its sessions and its device key on the
      // server; plain sign-out is the fallback.
      final deviceId = await store.deviceId();
      var revoked = false;
      if (!r.isLocal && deviceId != null) {
        try {
          await r.revokeDevice(deviceId);
          revoked = true;
        } catch (_) {}
      }
      if (!revoked) await r.signOut();
    }
    await _signOutHere(message: message);
  }

  /// Forgets the session and device key on this phone (no server calls).
  Future<void> _signOutHere({String? message}) async {
    await store.forgetDevice();
    unawaited(BackgroundCheck.cancel());
    await store.setLocal(false);
    await _replaceRepo(null);
    me = null;
    pendingRecoveryCodes = null;
    problem = message;
    _set(AuthStatus.signedOut);
  }

  bool _recovering = false;

  /// The server closed the live connection because this session ended. It may
  /// simply have expired: the device key renews it. If this phone was removed
  /// from another device, that fails too, and the phone signs out.
  Future<void> _sessionLost() async {
    if (_recovering) return;
    _recovering = true;
    try {
      final r = await _renewWithDeviceKey();
      if (r.token != null) {
        await _startApi(r.token!, renewed: true);
      } else if (r.problem == null) {
        await _signOutHere(message: 'This phone was signed out from another device.');
      }
      // Otherwise the server couldn't be asked: keep everything; the next
      // start tries again.
    } finally {
      _recovering = false;
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    themeMode = mode;
    await store.setTheme(switch (mode) { ThemeMode.light => 'light', ThemeMode.system => 'system', ThemeMode.dark => 'dark' });
    notifyListeners();
  }

  void onResume() {
    final r = _repo;
    if (r is ApiRepository) r.link.nudge();
  }
}

/// Makes [AppState] available to the widget tree.
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
  static AppState read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
