import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import 'services.dart';

const kSyncTask = 'com.harrygeorge.eidos.sync';

/// Runs in a background isolate on both platforms.
/// Android: WorkManager periodic job (about hourly, when the OS allows).
/// iOS: Background App Refresh (`fetch`); iOS decides when, often rarely.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, input) async {
    try {
      WidgetsFlutterBinding.ensureInitialized();
      DartPluginRegistrant.ensureInitialized();
      final s = await Services.boot(background: true);
      if (s.sync.keyReady) await s.sync.syncNow();
      // Organize a few waiting items while the app is closed.
      for (var i = 0; i < 3; i++) {
        if (!await s.organizer.runOnce()) break;
      }
      return true;
    } catch (e) {
      debugPrint('EIDOS background task failed: $e');
      return false;
    }
  });
}

class Background {
  static Future<void> init() async {
    try {
      await Workmanager().initialize(callbackDispatcher);
      if (Platform.isAndroid) {
        await Workmanager().registerPeriodicTask(kSyncTask, kSyncTask, frequency: const Duration(hours: 1));
      }
    } catch (e) {
      debugPrint('EIDOS: background scheduling unavailable: $e');
    }
  }
}
