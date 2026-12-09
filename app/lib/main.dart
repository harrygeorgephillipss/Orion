import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app/app.dart';
import 'core/app_state.dart';
import 'core/e2e_probe.dart';

/// Builds made for the emulator check keep the accessibility tree on, so the
/// test driver can find buttons by their labels (see tool/e2e.sh).
const _e2e = bool.fromEnvironment('EPISTO_E2E');
SemanticsHandle? e2eSemantics;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // EPISTO's screens are laid out for a phone held upright.
  unawaited(SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]));
  if (_e2e) {
    e2eSemantics = SemanticsBinding.instance.ensureSemantics();
    startSemanticsProbe();
  }
  // Errors are logged with a recognisable tag, in release builds too.
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    debugPrint('EPISTO error: ${details.exceptionAsString()}');
    previous?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('EPISTO error: $error');
    return true;
  };
  final state = AppState();
  runApp(EpistoApp(state: state));
  unawaited(state.bootstrap());
}
