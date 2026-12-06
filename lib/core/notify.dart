import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Planner reminders. Local notifications work on Android and iOS without a
/// push server. Remote push (FCM / APNs) is phase 2: see docs/ROADMAP.md.
class Notifier {
  static final FlutterLocalNotificationsPlugin _p = FlutterLocalNotificationsPlugin();
  static bool _ready = false;

  static Future<void> init() async {
    try {
      tzdata.initializeTimeZones();
      const android = AndroidInitializationSettings('@mipmap/ic_launcher');
      // Permission is asked later, the first time a reminder is set.
      const darwin = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      await _p.initialize(const InitializationSettings(android: android, iOS: darwin));
      _ready = true;
    } catch (e) {
      debugPrint('EIDOS: notifications unavailable: $e');
    }
  }

  static Future<bool> requestPermission() async {
    if (!_ready) return false;
    try {
      if (Platform.isAndroid) {
        final a = _p.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
        return await a?.requestNotificationsPermission() ?? false;
      }
      if (Platform.isIOS) {
        final i = _p.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
        return await i?.requestPermissions(alert: true, badge: true, sound: true) ?? false;
      }
    } catch (e) {
      debugPrint('EIDOS: permission request failed: $e');
    }
    return false;
  }

  /// Stable 31-bit id for a record (FNV-1a), the same on every run.
  static int idFor(String recId) {
    var h = 0x811c9dc5;
    for (final c in recId.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h & 0x7fffffff;
  }

  static Future<bool> schedule(String recId, String title, String body, DateTime when) async {
    if (!_ready || !when.isAfter(DateTime.now())) return false;
    try {
      await _p.zonedSchedule(
        idFor(recId),
        title,
        body,
        tz.TZDateTime.from(when.toUtc(), tz.UTC),
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'eidos_reminders',
            'Reminders',
            channelDescription: 'Planner reminders from EIDOS',
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
      return true;
    } catch (e) {
      debugPrint('EIDOS: could not schedule reminder: $e');
      return false;
    }
  }

  static Future<void> cancel(String recId) async {
    if (!_ready) return;
    try {
      await _p.cancel(idFor(recId));
    } catch (_) {}
  }
}
