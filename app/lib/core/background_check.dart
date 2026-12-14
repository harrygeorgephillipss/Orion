import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:workmanager/workmanager.dart';

import '../app/config.dart';
import 'api_client.dart';
import 'models.dart';
import 'notifier.dart';
import 'session_store.dart';

const _task = 'episto.check-messages';

/// Android runs this every 15 minutes or so (when the phone is online and not
/// in deep sleep), even after EPISTO is closed. It asks the server which chats
/// have unread messages and shows a notification for new ones. There is no
/// push service, so this is the only way messages are noticed while EPISTO is
/// closed; while it is open they arrive live.
@pragma('vm:entry-point')
void backgroundDispatcher() {
  Workmanager().executeTask((task, input) async {
    try {
      DartPluginRegistrant.ensureInitialized();
      await BackgroundCheck.run();
    } catch (e) {
      debugPrint('EPISTO: background check failed: $e');
    }
    // Always "done": a failed check simply waits for the next one.
    return true;
  });
}

abstract final class BackgroundCheck {
  static bool _initialized = false;

  /// Starts the periodic check (Android only; safe to call repeatedly).
  static Future<void> schedule() async {
    if (!Platform.isAndroid) return;
    try {
      if (!_initialized) {
        await Workmanager().initialize(backgroundDispatcher);
        _initialized = true;
      }
      await Workmanager().registerPeriodicTask(
        _task,
        _task,
        frequency: const Duration(minutes: 15),
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
      );
    } catch (e) {
      debugPrint('EPISTO: background checks unavailable: $e');
    }
  }

  /// Stops it (signed out, or EPISTO on this phone only).
  static Future<void> cancel() async {
    if (!Platform.isAndroid) return;
    try {
      if (!_initialized) {
        await Workmanager().initialize(backgroundDispatcher);
        _initialized = true;
      }
      await Workmanager().cancelByUniqueName(_task);
    } catch (_) {}
  }

  /// One check. Notifications say only "New message" unless previews are on,
  /// and even then never what a message says.
  static Future<void> run() async {
    final store = SessionStore();
    if (await store.local()) return;
    final server = (await store.server()) ?? AppConfig.defaultServerUrl;
    final token = await store.token();
    if (server.isEmpty || token == null) return;
    final api = ApiClient(baseUrl: server, token: token);
    try {
      final me = Me.fromJson(await api.get('/v1/me')).id;
      final convs = jList((await api.get('/v1/conversations', query: {'filter': 'all'}))['conversations']).map(Conversation.fromJson).toList();
      final seen = await _seen(store);
      final previews = await store.previews();
      await Notifier.instance.init();
      var changed = false;
      for (final c in convs) {
        final muted = c.mutedUntil != null && c.mutedUntil!.isAfter(DateTime.now());
        final last = seen[c.id] ?? 0;
        if (c.unread > 0 && c.lastSeq > last && !muted && c.lastSenderId != me) {
          await Notifier.instance.message(
            conversationId: c.id,
            title: previews ? c.displayTitle(me) : 'EPISTO',
            body: c.unread == 1 ? 'New message' : '${c.unread} new messages',
          );
        }
        if (c.lastSeq != last) {
          seen[c.id] = c.lastSeq;
          changed = true;
        }
      }
      if (changed) await store.setNotifiedSeq(jsonEncode(seen));
    } on ApiException catch (e) {
      // Signed out or expired: EPISTO renews the session when it next opens.
      if (!e.isAuth) rethrow;
    } finally {
      api.close();
    }
  }

  static Future<Map<String, int>> _seen(SessionStore store) async {
    try {
      final raw = await store.notifiedSeq();
      if (raw == null) return {};
      return jMap(jsonDecode(raw)).map((k, v) => MapEntry(k, jInt(v)));
    } catch (_) {
      return {};
    }
  }
}
