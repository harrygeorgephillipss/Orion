import 'package:flutter/material.dart';

import 'app.dart';
import 'core/services.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Services? services;
  Object? error;
  try {
    services = await Services.boot();
  } catch (e, st) {
    error = e;
    debugPrint('EIDOS boot failed: $e\n$st');
  }
  runApp(services == null ? BootFailure(error: '$error') : EidosApp(services: services));
}
