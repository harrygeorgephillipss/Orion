import 'package:episto/app/app.dart';
import 'package:episto/core/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('starts on the welcome screen', (tester) async {
    final state = AppState();
    await tester.pumpWidget(EpistoApp(state: state));
    await state.bootstrap();
    await tester.pumpAndSettle();
    expect(state.status, AuthStatus.signedOut);
  });
}
