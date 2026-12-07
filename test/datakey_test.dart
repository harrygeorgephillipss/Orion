import 'package:eidos/core/crypto.dart';
import 'package:eidos/core/datakey.dart';
import 'package:flutter_test/flutter_test.dart';

/// The two places a key is kept, the database's key check and a few saved
/// records, all in memory.
class Phone {
  List<int>? secure;
  List<int>? copy;
  String? check;
  final rows = <List<int>>[];
  int secureWrites = 0, copyWrites = 0, checkWrites = 0;

  Future<ResolvedKey> boot({bool background = false, bool startFresh = false}) => resolveDataKey(
        readSecure: () async => secure,
        readBackupCopy: () async => copy,
        writeSecure: (k) async {
          secure = k;
          secureWrites++;
        },
        writeBackupCopy: (k) async {
          copy = k;
          copyWrites++;
        },
        readKeyCheck: () async => check,
        writeKeyCheck: (v) async {
          check = v;
          checkWrites++;
        },
        samples: () async => rows.reversed.take(40).toList(),
        itemCount: () async => rows.length,
        background: background,
        startFresh: startFresh,
      );

  Future<void> save(List<int> key, String text) async => rows.add(await CryptoBox(key).encryptJson({'t': text}));
}

void main() {
  test('first start makes a key and keeps it in both places with a check', () async {
    final p = Phone();
    final k = await p.boot();
    expect(k.source, KeySource.created);
    expect(p.secure, k.key);
    expect(p.copy, k.key);
    expect(await keyFits(k.key, keyCheck: p.check), isTrue);
  });

  test('the next start uses the same key and writes nothing', () async {
    final p = Phone();
    final first = await p.boot();
    await p.save(first.key, 'journal entry');
    p.secureWrites = p.copyWrites = p.checkWrites = 0;
    final again = await p.boot();
    expect(again.key, first.key);
    expect(again.source, KeySource.secure);
    expect(p.secureWrites + p.copyWrites + p.checkWrites, 0);
  });

  test('if secure storage loses the key, the copy opens everything and repairs it', () async {
    final p = Phone();
    final first = await p.boot();
    await p.save(first.key, 'photo caption');
    p.secure = null;
    final again = await p.boot();
    expect(again.source, KeySource.backupCopy);
    expect(again.key, first.key);
    expect(p.secure, first.key, reason: 'secure storage is repaired');
  });

  test('a wrong key in secure storage is never used over the right copy', () async {
    final p = Phone();
    final first = await p.boot();
    await p.save(first.key, 'voice note');
    p.secure = await CryptoBox.newKey();
    final again = await p.boot();
    expect(again.key, first.key);
    expect(p.secure, first.key);
  });

  test('with saved items and no fitting key, nothing is replaced', () async {
    final p = Phone();
    final first = await p.boot();
    await p.save(first.key, 'reminder');
    p.secure = null;
    p.copy = null;
    final check = p.check;
    await expectLater(p.boot(), throwsA(isA<KeyUnavailable>().having((e) => e.items, 'items', 1)));
    expect(p.secure, isNull, reason: 'no new key was made');
    expect(p.copy, isNull);
    expect(p.check, check);
  });

  test('a background task never makes or writes a key', () async {
    final p = Phone();
    await expectLater(p.boot(background: true), throwsA(isA<KeyUnavailable>()));
    expect(p.secure, isNull);
    final first = await p.boot();
    p.secure = null;
    final bg = await p.boot(background: true);
    expect(bg.key, first.key);
    expect(p.secure, isNull, reason: 'repairs are left to the app');
  });

  test('an install from before key checks is recognised from its records', () async {
    final p = Phone();
    final old = await CryptoBox.newKey();
    p.secure = old;
    await p.save(old, 'old note');
    final k = await p.boot();
    expect(k.key, old);
    expect(p.copy, old);
    expect(await keyFits(old, keyCheck: p.check), isTrue);
  });

  test('records written after an earlier key loss still identify the current key', () async {
    final p = Phone();
    final lost = await CryptoBox.newKey();
    await p.save(lost, 'from before');
    final current = await CryptoBox.newKey();
    p.secure = current;
    await p.save(current, 'recent');
    final k = await p.boot();
    expect(k.key, current);
  });

  test('starting fresh is only on request, and keeps the locked items', () async {
    final p = Phone();
    final first = await p.boot();
    await p.save(first.key, 'kept');
    p.secure = null;
    p.copy = null;
    final fresh = await p.boot(startFresh: true);
    expect(fresh.source, KeySource.startedFresh);
    expect(fresh.key, isNot(first.key));
    expect(p.rows, hasLength(1));
    expect(await keyFits(fresh.key, keyCheck: p.check), isTrue);
  });
}
