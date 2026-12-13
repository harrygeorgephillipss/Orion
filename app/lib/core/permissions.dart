import 'dart:io';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import 'lock/app_lock.dart';

/// What EPISTO may use on this phone. Each is asked for at the moment it is
/// needed, with the reason in the app's words first.
enum AppPermission {
  camera(Permission.camera, 'Camera', 'Take photos and videos to send in a chat.', Icons.photo_camera_outlined),
  microphone(Permission.microphone, 'Microphone', 'Record voice messages. EPISTO only listens while you are recording one.', Icons.mic_none_rounded),
  notifications(Permission.notification, 'Notifications', 'Know when a message arrives. Previews stay hidden unless you turn them on.', Icons.notifications_none_rounded);

  const AppPermission(this.permission, this.title, this.why, this.icon);
  final Permission permission;
  final String title;
  final String why;
  final IconData icon;
}

/// allowed: granted. ask: not decided yet, so Android can show its dialog.
/// blocked: turned off; only the phone's Settings can turn it back on.
enum Access { allowed, ask, blocked }

abstract final class Permissions {
  static bool get supported => Platform.isAndroid || Platform.isIOS;

  static Future<Access> status(AppPermission p) async {
    if (!supported) return Access.allowed;
    try {
      final s = await p.permission.status;
      if (s.isGranted || s.isLimited) return Access.allowed;
      if (s.isPermanentlyDenied || s.isRestricted) return Access.blocked;
      return Access.ask;
    } catch (_) {
      return Access.ask;
    }
  }

  /// Shows Android's dialog for [p] (when it still can) and returns whether
  /// EPISTO may use it now. Does not explain anything: see [ensure].
  static Future<bool> request(AppPermission p) async {
    if (!supported) return true;
    try {
      final s = await p.permission.request();
      return s.isGranted || s.isLimited;
    } catch (_) {
      return false;
    }
  }

  /// Makes sure EPISTO may use [p]: asks when Android still can, and when
  /// access was turned off, says so and offers the phone's Settings.
  static Future<bool> ensure(BuildContext context, AppPermission p) async {
    var access = await status(p);
    if (access == Access.allowed) return true;
    if (access == Access.ask) {
      if (await request(p)) return true;
      access = await status(p);
      if (access != Access.blocked) return false;
    }
    if (!context.mounted) return false;
    await explainBlocked(context, p);
    return false;
  }

  static Future<void> explainBlocked(BuildContext context, AppPermission p) async {
    final open = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        icon: Icon(p.icon),
        title: Text('${p.title} is off for EPISTO'),
        content: Text('${p.why}\n\nTurn it on in your phone’s Settings, under Permissions.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Open Settings')),
        ],
      ),
    );
    if (open == true) await openSettings();
  }

  static Future<bool> openSettings() async {
    try {
      leavingEpisto();
      return await openAppSettings();
    } catch (_) {
      return false;
    }
  }
}
