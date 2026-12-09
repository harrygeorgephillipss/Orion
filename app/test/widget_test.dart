import 'package:episto/app/app.dart';
import 'package:episto/core/app_state.dart';
import 'package:episto/core/local/local_store.dart';
import 'package:episto/core/session_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory session storage so tests never touch the platform keystore.
class MemorySession extends SessionStore {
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
  Future<bool> local() async => values['local'] == '1';
  @override
  Future<bool> previews() async => values['previews'] == '1';
  @override
  Future<String?> pendingCapture() async => values['capture'];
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
  Future<void> setLocal(bool on) async {
    if (on) {
      values['local'] = '1';
    } else {
      values.remove('local');
    }
  }

  @override
  Future<void> setPreviews(bool on) async {
    if (on) {
      values['previews'] = '1';
    } else {
      values.remove('previews');
    }
  }

  @override
  Future<void> setPendingCapture(String? value) async {
    if (value == null) {
      values.remove('capture');
    } else {
      values['capture'] = value;
    }
  }
}

AppState newState({MemoryStore? db, MemorySession? session}) {
  final store = db ?? MemoryStore();
  return AppState(store: session ?? MemorySession(), openLocalStore: () async => store, openMedia: () async => null);
}

void main() {
  testWidgets('starts with the intro and no phone number', (tester) async {
    final state = newState();
    await tester.pumpWidget(EpistoApp(state: state));
    await state.bootstrap();
    // The intro runs for a few seconds before the buttons appear.
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(state.status, AuthStatus.signedOut);
    expect(find.text('A quieter way to connect.'), findsOneWidget);
    expect(find.text('No phone number. Ever.'), findsOneWidget);
    expect(find.text('Get started'), findsOneWidget);
    expect(find.text('I have an EPISTO server'), findsOneWidget);

    // Unmounting the intro stops its animation.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('with a server, the passkey options are offered', (tester) async {
    final session = MemorySession()..values['server'] = 'https://episto.example.com';
    final state = newState(session: session);
    await tester.pumpWidget(EpistoApp(state: state));
    await state.bootstrap();
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Create account with a passkey'), findsOneWidget);
    expect(find.text('I already have an account'), findsOneWidget);
    expect(find.text('Use EPISTO on this phone only'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('on this phone: sample chats, clearly labelled, kept after a restart', (tester) async {
    final db = MemoryStore();
    final session = MemorySession();
    final state = newState(db: db, session: session);
    await tester.pumpWidget(EpistoApp(state: state));
    await state.bootstrap();
    await tester.pump();

    await tester.runAsync(() => state.startOnPhone(displayName: 'Harry', username: 'harry'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(state.status, AuthStatus.signedIn);
    expect(state.isLocal, isTrue);
    expect(find.text('On this phone · sample people · nothing is sent'), findsOneWidget);
    expect(find.text('Chats'), findsWidgets);
    expect(find.text('Meera Pillai'), findsOneWidget);
    expect(find.text('Night Readers'), findsOneWidget);
    expect(session.values['local'], '1');

    // A new start of the app opens the same profile without asking again.
    await tester.pumpWidget(const SizedBox());
    final again = newState(db: db, session: session);
    await tester.runAsync(again.bootstrap);
    expect(again.status, AuthStatus.signedIn);
    expect(again.me!.account.username, 'harry');
  });

  testWidgets('rejects non-https servers', (tester) async {
    final state = newState();
    expect(await state.setServer('http://example.com'), isNotNull);
    expect(await state.setServer('https://episto.example.com/'), isNull);
    expect(state.server, 'https://episto.example.com');
  });
}
