import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart';

import '../app/config.dart';
import 'api_client.dart';
import 'api_repository.dart';
import 'demo_repository.dart';
import 'models.dart';
import 'passkey_service.dart';
import 'repository.dart';
import 'session_store.dart';

enum AuthStatus { unknown, unreachable, signedOut, recovery, signedIn }

/// App-wide session state: who is signed in, against which server, and the
/// repository every screen uses.
class AppState extends ChangeNotifier {
  AppState({SessionStore? store, PasskeyService? passkeys})
      : store = store ?? SessionStore(),
        passkeys = passkeys ?? PasskeyService();

  final SessionStore store;
  final PasskeyService passkeys;

  AuthStatus status = AuthStatus.unknown;
  Repository? _repo;
  Me? me;
  String server = AppConfig.defaultServerUrl;
  ThemeMode themeMode = ThemeMode.dark;
  String? problem;
  StreamSubscription<dynamic>? _eventsSub;

  /// Codes shown once after sign-up or recovery; cleared when acknowledged.
  List<String>? pendingRecoveryCodes;

  Repository get repo => _repo!;
  bool get hasRepo => _repo != null;
  bool get isDemo => _repo?.isDemo ?? false;
  bool get hasServer => server.isNotEmpty;

  String get _deviceName => Platform.isAndroid ? 'Android phone' : Platform.operatingSystem;

  Future<void> bootstrap() async {
    server = (await store.server()) ?? AppConfig.defaultServerUrl;
    final theme = await store.theme();
    themeMode = switch (theme) { 'light' => ThemeMode.light, 'system' => ThemeMode.system, _ => ThemeMode.dark };
    if (await store.demo()) {
      await _startDemo();
      return;
    }
    final token = await store.token();
    if (token == null || !hasServer) {
      _set(AuthStatus.signedOut);
      return;
    }
    await _startApi(token);
  }

  Future<void> retry() async {
    _set(AuthStatus.unknown);
    await bootstrap();
  }

  Future<void> _startApi(String token) async {
    final api = ApiClient(baseUrl: server, token: token);
    try {
      final m = Me.fromJson(await api.get('/v1/me'));
      await _replaceRepo(ApiRepository(api: api, me: m, passkeysService: passkeys)..start());
      me = m;
      problem = null;
      _set(m.scope == 'recovery' ? AuthStatus.recovery : AuthStatus.signedIn);
    } on ApiException catch (e) {
      api.close();
      if (e.isAuth) {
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

  Future<void> _startDemo() async {
    final demo = DemoRepository();
    await _replaceRepo(demo);
    me = await demo.me();
    problem = null;
    _set(AuthStatus.signedIn);
  }

  Future<void> _replaceRepo(Repository? next) async {
    await _eventsSub?.cancel();
    final old = _repo;
    _repo = next;
    if (old != null) await old.dispose();
    if (next != null) {
      _eventsSub = next.events.listen((e) {
        if (e.event == 'link.unauthorized') unawaited(signOut(message: 'This session was signed out from another device.'));
      });
    }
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
      await store.setDemo(false);
      pendingRecoveryCodes = jStrList(res['recoveryCodes']);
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
      await store.setDemo(false);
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
      await store.setDemo(false);
      await _startApi(jStr(res['token']));
    } finally {
      api.close();
    }
  }

  Future<void> finishRecovery() async {
    final codes = await repo.addPasskey();
    if (codes != null) pendingRecoveryCodes = codes;
    me = await repo.me();
    _set(AuthStatus.signedIn);
  }

  void acknowledgeRecoveryCodes() {
    pendingRecoveryCodes = null;
    notifyListeners();
  }

  Future<void> enterDemo() async {
    await store.setDemo(true);
    await _startDemo();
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
    if (r != null) await r.signOut();
    await store.clearSession();
    await store.setDemo(false);
    await _replaceRepo(null);
    me = null;
    pendingRecoveryCodes = null;
    problem = message;
    _set(AuthStatus.signedOut);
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
