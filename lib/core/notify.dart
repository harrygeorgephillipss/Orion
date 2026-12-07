import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'reminders.dart';

/// Reminders. Local notifications work on Android and iOS without a push
/// server. On Android they are exact alarms (allowed while the phone dozes),
/// and the system puts them back after a restart or an app update.
class Notifier {
  static final FlutterLocalNotificationsPlugin _p = FlutterLocalNotificationsPlugin();
  static const MethodChannel _system = MethodChannel('eidos/system');
  static bool _ready = false;
  static bool get ready => _ready;

  static const _channel = AndroidNotificationChannel(
    'eidos_reminders',
    'Reminders',
    description: 'Reminders and tasks you asked EIDOS to remind you about',
    importance: Importance.high,
  );

  static Future<void> init() async {
    if (_ready) return;
    try {
      tzdata.initializeTimeZones();
      _useDeviceZone();
      const android = AndroidInitializationSettings('@mipmap/ic_launcher');
      // Permission is asked later, the first time a reminder is set.
      const darwin = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      await _p.initialize(const InitializationSettings(android: android, iOS: darwin));
      await _android?.createNotificationChannel(_channel);
      _ready = true;
    } catch (e) {
      debugPrint('EIDOS: notifications unavailable: $e');
    }
  }

  /// Repeating reminders follow local time, so the time zone must be the
  /// phone's, not UTC.
  static void _useDeviceZone() {
    final now = DateTime.now();
    final offset = now.timeZoneOffset.inMilliseconds;
    tz.Location? pick;
    for (final l in tz.timeZoneDatabase.locations.values) {
      final z = l.currentTimeZone;
      if (z.offset != offset) continue;
      if (z.abbreviation == now.timeZoneName) {
        pick = l;
        break;
      }
      pick ??= l;
    }
    if (pick != null) tz.setLocalLocation(pick);
  }

  static AndroidFlutterLocalNotificationsPlugin? get _android =>
      Platform.isAndroid ? _p.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>() : null;

  static Future<bool> requestPermission() async {
    if (!_ready) return false;
    try {
      if (Platform.isAndroid) {
        final ok = await _android?.requestNotificationsPermission() ?? false;
        if (!await canExact()) await _android?.requestExactAlarmsPermission();
        return ok;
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

  static Future<bool> notificationsAllowed() async {
    if (!_ready) return false;
    try {
      if (Platform.isAndroid) return await _android?.areNotificationsEnabled() ?? false;
    } catch (_) {}
    return true;
  }

  /// Whether reminders can ring at the exact minute (Android 12+ asks).
  static Future<bool> canExact() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _android?.canScheduleExactNotifications() ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Stable 31-bit id for a record (FNV-1a), the same on every run.
  static int idFor(String recId) {
    var h = 0x811c9dc5;
    for (final c in recId.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h & 0x7fffffff;
  }

  /// Schedules (or replaces) the reminder for [recId]. [repeat] is none,
  /// daily, weekly or monthly; repeating reminders are repeated by the
  /// system, so they keep coming without EIDOS running.
  static Future<bool> schedule(String recId, String title, String body, DateTime when, {String repeat = 'none'}) async {
    if (!_ready) return false;
    final next = nextOccurrence(when, repeat, DateTime.now());
    if (next == null) return false;
    final match = switch (repeat) {
      'daily' => DateTimeComponents.time,
      'weekly' => DateTimeComponents.dayOfWeekAndTime,
      'monthly' => DateTimeComponents.dayOfMonthAndTime,
      _ => null,
    };
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'eidos_reminders',
        'Reminders',
        channelDescription: 'Reminders and tasks you asked EIDOS to remind you about',
        importance: Importance.high,
        priority: Priority.high,
        category: AndroidNotificationCategory.reminder,
        visibility: NotificationVisibility.private,
      ),
      iOS: DarwinNotificationDetails(interruptionLevel: InterruptionLevel.timeSensitive),
    );
    final at = tz.TZDateTime.from(next, tz.local);
    for (final exact in [await canExact(), false]) {
      try {
        await _p.zonedSchedule(
          idFor(recId),
          title,
          body,
          at,
          details,
          androidScheduleMode: exact ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle,
          matchDateTimeComponents: match,
          payload: recId,
        );
        return true;
      } catch (e) {
        debugPrint('EIDOS: could not schedule reminder (exact: $exact): $e');
        if (!exact) return false;
      }
    }
    return false;
  }

  static Future<void> cancel(String recId) async {
    if (!_ready) return;
    try {
      await _p.cancel(idFor(recId));
    } catch (_) {}
  }

  /// Ids of the reminders the system holds now.
  static Future<Set<int>> pendingIds() async {
    if (!_ready) return {};
    try {
      return {for (final r in await _p.pendingNotificationRequests()) r.id};
    } catch (_) {
      return {};
    }
  }

  // ---- Android: letting reminders survive the phone's battery saving ----

  /// True when Android lets EIDOS run in the background without limits.
  static Future<bool> batteryUnrestricted() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _system.invokeMethod<bool>('batteryUnrestricted') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Shows Android's one-tap "let this app run in the background" question.
  static Future<void> askBatteryUnrestricted() async {
    try {
      await _system.invokeMethod<void>('askBatteryUnrestricted');
    } catch (_) {
      await openAppSettings();
    }
  }

  static Future<void> openAppSettings() async {
    try {
      await _system.invokeMethod<void>('openAppSettings');
    } catch (_) {}
  }

  /// Opens the maker's "auto-start" or background list (vivo, iQOO, OPPO,
  /// realme, Xiaomi), or the app's settings. Returns true for a maker screen.
  static Future<bool> openAutostart() async {
    try {
      return await _system.invokeMethod<bool>('openAutostart') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<String> manufacturer() async {
    if (!Platform.isAndroid) return '';
    try {
      return (await _system.invokeMethod<String>('manufacturer') ?? '').toLowerCase();
    } catch (_) {
      return '';
    }
  }
}
