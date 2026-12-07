import 'package:flutter/material.dart';

import 'app.dart';
import 'core/datakey.dart';
import 'core/services.dart';
import 'ui/intro.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The intro's pictures load while the data opens, so the intro starts on
  // the first frame.
  preloadIntro();
  Services? services;
  Object? error;
  try {
    services = await Services.boot();
  } on KeyUnavailable catch (e) {
    runApp(KeyRecoveryApp(items: e.items));
    return;
  } catch (e, st) {
    error = e;
    debugPrint('EIDOS boot failed: $e\n$st');
  }
  runApp(services == null ? BootFailure(error: '$error') : EidosApp(services: services));
}
