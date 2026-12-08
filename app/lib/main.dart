import 'package:flutter/widgets.dart';

import 'app/app.dart';
import 'core/app_state.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final state = AppState();
  runApp(EpistoApp(state: state));
  state.bootstrap();
}
