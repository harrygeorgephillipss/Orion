import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Message notifications, shown by the phone itself (no push server is
/// involved). By default they say only "New message"; who it is from and
/// what it says appear only when you turn previews on.
class Notifier {
  Notifier._();
  static final Notifier instance = Notifier._();

  final FlutterLocalNotificationsPlugin _p = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  /// Called with a conversation id when a notification is tapped.
  void Function(String conversationId)? onOpen;

  static const _channel = AndroidNotificationChannel(
    'episto_messages',
    'Messages',
    description: 'New messages in your chats',
    importance: Importance.high,
  );

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      Platform.isAndroid ? _p.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>() : null;

  Future<void> init() async {
    if (_ready || !Platform.isAndroid) return;
    try {
      await _p.initialize(
        const InitializationSettings(android: AndroidInitializationSettings('ic_stat_episto')),
        onDidReceiveNotificationResponse: (r) {
          final id = r.payload;
          if (id != null && id.isNotEmpty) onOpen?.call(id);
        },
      );
      await _android?.createNotificationChannel(_channel);
      _ready = true;
    } catch (e) {
      debugPrint('EPISTO: notifications unavailable: $e');
    }
  }

  /// The conversation whose notification opened the app, if one did.
  Future<String?> launchConversation() async {
    if (!_ready) return null;
    try {
      final d = await _p.getNotificationAppLaunchDetails();
      if (d == null || !d.didNotificationLaunchApp) return null;
      final id = d.notificationResponse?.payload;
      return id == null || id.isEmpty ? null : id;
    } catch (_) {
      return null;
    }
  }

  Future<bool> allowed() async {
    if (!_ready) return false;
    try {
      return await _android?.areNotificationsEnabled() ?? false;
    } catch (_) {
      return false;
    }
  }

  static int _idFor(String key) {
    var h = 0x811c9dc5;
    for (final c in key.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h & 0x7fffffff;
  }

  Future<void> message({required String conversationId, required String title, required String body}) async {
    if (!_ready) return;
    try {
      await _p.show(
        _idFor(conversationId),
        title,
        body,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'episto_messages',
            'Messages',
            channelDescription: 'New messages in your chats',
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.message,
            visibility: NotificationVisibility.private,
            icon: 'ic_stat_episto',
          ),
        ),
        payload: conversationId,
      );
    } catch (e) {
      debugPrint('EPISTO: could not show a notification: $e');
    }
  }

  Future<void> clear(String conversationId) async {
    if (!_ready) return;
    try {
      await _p.cancel(_idFor(conversationId));
    } catch (_) {}
  }
}
