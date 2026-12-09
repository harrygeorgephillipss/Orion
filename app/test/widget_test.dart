import 'package:episto/app/app.dart';
import 'package:episto/core/app_state.dart';
import 'package:episto/core/local/local_store.dart';
import 'package:episto/core/lock/app_lock.dart';
import 'package:episto/core/lock/biometrics.dart';
import 'package:episto/core/lock/pin_hash.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/memory_session.dart';

AppState newState({MemoryStore? db, MemorySession? session, bool quickLock = false}) {
  final store = db ?? MemoryStore();
  final s = session ?? MemorySession();
  return AppState(
    store: s,
    openLocalStore: () async => store,
    openMedia: () async => null,
    // The real PBKDF2 without an isolate and with few rounds, for widget tests.
    lock: quickLock
        ? AppLock(store: s, biometrics: const NoBiometrics(), derive: (pin, salt, rounds) async => PinHash.derive(pin, salt, rounds), iterations: 10)
        : null,
  );
}

Future<void> tapKeys(WidgetTester tester, String digits) async {
  for (final d in digits.split('')) {
    await tester.tap(find.text(d));
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pump(const Duration(milliseconds: 500));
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

  testWidgets('app lock: EPISTO opens locked, and only the right PIN opens it', (tester) async {
    final db = MemoryStore();
    final session = MemorySession();
    final first = newState(db: db, session: session, quickLock: true);
    await tester.runAsync(first.bootstrap);
    await tester.runAsync(() => first.startOnPhone(displayName: 'Harry', username: 'harry'));
    await tester.runAsync(() => first.lock.setPin('2580'));

    final state = newState(db: db, session: session, quickLock: true);
    await tester.pumpWidget(EpistoApp(state: state));
    await tester.runAsync(state.bootstrap);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(state.status, AuthStatus.signedIn);
    expect(state.lock.locked, isTrue);
    expect(find.text('Enter your EPISTO PIN'), findsOneWidget);
    // The chats underneath are not drawn while locked.
    expect(find.text('Meera Pillai'), findsNothing);

    await tapKeys(tester, '1111');
    expect(find.text('Wrong PIN. Try again.'), findsOneWidget);
    expect(state.lock.locked, isTrue);

    await tapKeys(tester, '2580');
    expect(state.lock.locked, isFalse);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Enter your EPISTO PIN'), findsNothing);
    expect(find.text('Meera Pillai'), findsOneWidget);

    // Locking again keeps the screen underneath as it was.
    state.lock.lockNow();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Enter your EPISTO PIN'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('forgot PIN: starting over erases EPISTO on this phone and turns the lock off', (tester) async {
    final db = MemoryStore();
    final session = MemorySession();
    final state = newState(db: db, session: session, quickLock: true);
    await tester.pumpWidget(EpistoApp(state: state));
    await tester.runAsync(state.bootstrap);
    await tester.runAsync(() => state.startOnPhone(displayName: 'Harry', username: 'harry'));
    await tester.runAsync(() => state.lock.setPin('2580'));
    state.lock.lockNow();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('Forgot PIN?'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Forgot your PIN?'), findsOneWidget);
    await tester.tap(find.text('Erase and start over'));
    await tester.pump(const Duration(milliseconds: 100));
    // A single tap never erases anything.
    expect(state.status, AuthStatus.signedIn);
    await tester.tap(find.text('Tap again to erase everything'));
    // Erasing closes the database the test opened outside the fake clock,
    // so let real time and frames take turns until it is done.
    for (var i = 0; i < 40 && state.status != AuthStatus.signedOut; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(state.status, AuthStatus.signedOut);
    expect(state.lock.enabled, isFalse);
    expect(session.values.containsKey('lock'), isFalse);
    expect(await tester.runAsync(() => state.resumeOnPhone()), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('rejects non-https servers', (tester) async {
    final state = newState();
    expect(await state.setServer('http://example.com'), isNotNull);
    expect(await state.setServer('https://episto.example.com/'), isNull);
    expect(state.server, 'https://episto.example.com');
  });
}
