// Runs on a real Android emulator and a real iOS simulator in CI
// (.github/workflows/build.yml). Each test name carries the platform so the
// logs show exactly which platform each result came from.
import 'dart:io';

import 'package:eidos/app.dart';
import 'package:eidos/core/conflict.dart';
import 'package:eidos/core/crypto.dart';
import 'package:eidos/core/media.dart';
import 'package:eidos/core/record.dart';
import 'package:eidos/core/services.dart';
import 'package:eidos/core/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

Future<void> settle(WidgetTester t, [int frames = 10]) async {
  for (var i = 0; i < frames; i++) {
    await t.pump(const Duration(milliseconds: 120));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final os = Platform.operatingSystem;

  testWidgets('[$os] secure storage, encrypted database, history and trash', (t) async {
    final s = await Services.boot(testMode: true, fresh: true);

    final note = await s.store.create(RecType.note, {'title': 'Cross-platform check', 'body': 'Created on $os', 'tags': ['eidos']});
    expect(note.version, 1);
    final edited = await s.store.edit(note.id, {...note.data, 'body': 'Edited on $os'});
    expect(edited.version, 2);
    expect(edited.createdAt, note.createdAt);
    expect((await s.store.history(note.id)).length, 1);

    // What is on disk is ciphertext.
    final row = (await s.db.records()).firstWhere((r) => r['id'] == note.id);
    expect(String.fromCharCodes(row['payload'] as List<int>).contains('Edited on'), isFalse);

    // Re-reading from disk gives identical ids, versions, timestamps and data.
    final again = Store(s.db, s.store.box, s.store.deviceId);
    await again.load();
    final back = again.get(note.id)!;
    expect(back.body, 'Edited on $os');
    expect(back.version, 2);
    expect(back.createdAt, note.createdAt);
    expect(back.updatedAt, edited.updatedAt);
    expect(back.dirty, isTrue);

    expect(s.store.search('edited #eidos').map((h) => h.rec.id), contains(note.id));

    await s.store.delete(note.id);
    expect(s.store.get(note.id)!.deleted, isTrue);
    expect(s.store.search('edited'), isEmpty);
    await s.store.restore(note.id);
    expect(s.store.get(note.id)!.deleted, isFalse);

    final hist = await s.store.history(note.id);
    await s.store.restoreRevision(note.id, hist.last);
    expect(s.store.get(note.id)!.body, 'Created on $os');
  });

  testWidgets('[$os] conflicting edits keep both versions', (t) async {
    final s = Services.I;
    final r = await s.store.create(RecType.journal, {'date': '2026-12-06', 'body': 'mine'});
    await s.store.markSynced(r.id, 1);
    final local = await s.store.edit(r.id, {...r.data, 'body': 'mine, edited'});
    final remote = Rec(
      id: r.id,
      type: r.type,
      data: {...r.data, 'body': 'theirs'},
      createdAt: r.createdAt,
      updatedAt: local.updatedAt + 5000,
      version: 2,
      deviceId: 'another-device',
      dirty: false,
    );
    final d = decide(s.store.metaOf(local), s.store.metaOf(remote));
    expect(d.outcome, SyncOutcome.remoteWins);
    expect(d.keepLoserCopy, isTrue);
    await s.store.addConflictCopy(local);
    await s.store.applyRemote(remote);
    expect(s.store.get(r.id)!.body, 'theirs');
    expect(s.store.get(r.id)!.dirty, isFalse);
    expect(s.store.conflictCopies.any((c) => c.body == 'mine, edited'), isTrue);
  });

  testWidgets('[$os] media folder and file encryption', (t) async {
    final s = Services.I;
    final f = Media.file(Media.newName('m4a'));
    final bytes = List<int>.generate(64 * 1024, (i) => i % 251);
    await f.writeAsBytes(bytes, flush: true);
    final sealed = await s.store.box.encrypt(await f.readAsBytes());
    expect(await s.store.box.decrypt(sealed), bytes);
    await f.delete();
  });

  testWidgets('[$os] passphrase key wrapping for a second device', (t) async {
    final key = Services.I.store.keyBytes;
    final salt = KeyWrap.randomBytes(16);
    final wrapped = await KeyWrap.wrap(key, 'a long sync passphrase', salt, 2000);
    expect(await KeyWrap.unwrap(wrapped, 'a long sync passphrase', salt, 2000), key);
  });

  testWidgets('[$os] every tab and every module screen opens', (t) async {
    final s = Services.I;
    await t.pumpWidget(EidosApp(services: s));
    await settle(t, 20);
    expect(find.text('EIDOS'), findsWidgets);

    for (final tab in ['Library', 'Studio', 'Plan', 'You', 'Home']) {
      await t.tap(find.text(tab).last);
      await settle(t);
    }

    const labels = [
      'Journal',
      'Notes',
      'Voice Studio',
      'Visual Diary',
      'Planner',
      'Aspirations',
      'Creative Studio',
      'SOUND',
      'Ask Claude',
      'Identity',
      'Cloud sync',
      'Search',
    ];
    for (final label in labels) {
      final tile = find.byKey(Key('module-$label'));
      await t.scrollUntilVisible(tile, 250, scrollable: find.byType(Scrollable).first);
      await t.tap(tile);
      await settle(t);
      expect(find.byType(BackButton), findsWidgets, reason: '$label should open as a screen');
      await t.pageBack();
      await settle(t);
    }
  });
}
