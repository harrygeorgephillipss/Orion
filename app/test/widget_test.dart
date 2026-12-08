import 'package:episto/app/app.dart';
import 'package:episto/core/app_state.dart';
import 'package:episto/core/session_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory session storage so tests never touch the platform keystore.
class MemoryStore extends SessionStore {
  final Map<String, String> values = {};

  @override
  Future<String?> token() async => values['token'];
  @override
  Future<String?> deviceId() async => values['device'];
  @override
  Future<String?> server() async => values['server'];
  @override
  Future<String?> theme() async => values['theme'];
  @override
  Future<bool> demo() async => values['demo'] == '1';
  @override
  Future<void> saveSession({required String token, required String deviceId}) async {
    values['token'] = token;
    values['device'] = deviceId;
  }

  @override
  Future<void> clearSession() async {
    values.remove('token');
  }

  @override
  Future<void> setServer(String url) async {
    values['server'] = url;
  }

  @override
  Future<void> setTheme(String mode) async {
    values['theme'] = mode;
  }

  @override
  Future<void> setDemo(bool on) async {
    if (on) {
      values['demo'] = '1';
    } else {
      values.remove('demo');
    }
  }
}

void main() {
  testWidgets('starts signed out on the welcome screen — no phone number asked', (tester) async {
    final state = AppState(store: MemoryStore());
    await tester.pumpWidget(EpistoApp(state: state));
    await state.bootstrap();
    await tester.pumpAndSettle();

    expect(state.status, AuthStatus.signedOut);
    expect(find.text('A quieter way to connect.'), findsOneWidget);
    expect(find.text('Create account with a passkey'), findsOneWidget);
    expect(find.textContaining('phone number', findRichText: true), findsWidgets);
  });

  testWidgets('demo mode shows sample chats, labelled as demo', (tester) async {
    final state = AppState(store: MemoryStore());
    await tester.pumpWidget(EpistoApp(state: state));
    await state.bootstrap();
    await tester.pumpAndSettle();

    await state.enterDemo();
    await tester.pumpAndSettle();

    expect(state.status, AuthStatus.signedIn);
    expect(find.textContaining('Demo mode'), findsOneWidget);
    expect(find.text('Chats'), findsWidgets);
    expect(find.text('Meera Pillai'), findsOneWidget);
    expect(find.text('Night Readers'), findsOneWidget);
  });

  testWidgets('rejects non-https servers', (tester) async {
    final state = AppState(store: MemoryStore());
    expect(await state.setServer('http://example.com'), isNotNull);
    expect(await state.setServer('https://episto.example.com/'), isNull);
    expect(state.server, 'https://episto.example.com');
  });
}
