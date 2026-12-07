import 'dart:io';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import 'datakey.dart';
import 'notify.dart';
import 'reminders.dart';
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
      final Services s;
      try {
        s = await Services.boot(background: true);
      } on KeyUnavailable {
        return true; // Nothing to do without the key; nothing was changed.
      }
      // Reminders can go missing when the phone stops the app; put them back.
      await Notifier.init();
      await reconcileReminders(s.store);
      // While the app is open it does this work itself. Writing from here at
      // the same time could undo what the person is typing.
      if (await s.foregroundRecently()) return true;
      var wrote = false;
      if (s.sync.keyReady) {
        await s.sync.syncNow();
        wrote = true;
      }
      // Organize a few waiting items while the app is closed.
      for (var i = 0; i < 3; i++) {
        if (!await s.organizer.runOnce()) break;
        wrote = true;
      }
      if (wrote) await s.db.setMeta(Services.kBackgroundWrote, '${DateTime.now().millisecondsSinceEpoch}');
      // The database stays open: in the app's process it is the same
      // connection the app uses.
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
