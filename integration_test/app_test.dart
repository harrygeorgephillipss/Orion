// Runs on a real Android emulator and a real iOS simulator in CI
// (.github/workflows/build.yml). Each test name carries the platform so the
// logs show exactly which platform each result came from.
import 'dart:io';

import 'package:eidos/app.dart';
import 'package:eidos/core/conflict.dart';
import 'package:eidos/core/crypto.dart';
import 'package:eidos/core/media.dart';
import 'package:eidos/core/organizer.dart';
import 'package:eidos/core/record.dart';
import 'package:eidos/core/seeds.dart';
import 'package:eidos/core/services.dart';
import 'package:eidos/core/store.dart';
import 'package:eidos/core/voice.dart';
import 'package:eidos/ui/theme.dart';
import 'package:eidos/ui/voice_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

Future<void> settle(WidgetTester t, [int frames = 10]) async {
  for (var i = 0; i < frames; i++) {
    await t.pump(const Duration(milliseconds: 120));
  }
}

/// A scripted stand-in for the phone's speech services.
class FakeVoice implements VoiceIO {
  int listens = 0, cancels = 0;
  final spoken = <String>[];
  void Function(String words, bool isFinal)? words;
  String? finalOnStop;

  @override
  Future<bool> init({required void Function(String status) onStatus, required void Function(String error) onError}) async => true;

  @override
  Future<List<String>> localeIds() async => const [];

  @override
  Future<void> listen({String? localeId, required void Function(String words, bool isFinal) onWords, required void Function(double level) onLevel}) async {
    listens++;
    words = onWords;
    onLevel(0.6);
  }

  @override
  Future<void> stop() async {
    if (finalOnStop != null) words?.call(finalOnStop!, true);
  }

  @override
  Future<void> cancel() async {
    cancels++;
  }

  @override
  Future<void> speak(String text, String lang) async {
    spoken.add(text);
  }

  @override
  Future<void> stopSpeaking() async {}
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

  testWidgets('[$os] starting data from the brief is present once', (t) async {
    final s = Services.I;
    expect(s.store.get(kProjectOrion)?.title, 'ORION');
    expect(s.store.get(kProjectFirex)?.data['status'], 'archived');
    expect(s.store.get(kProjectAuralis)?.data['status'], 'idea');
    // Seeds are not pushed and never win against a real edit from another device.
    expect(s.store.get(kProjectOrion)!.dirty, isFalse);
    await ensureSeeds(s.store);
    expect(s.store.list(RecType.project).where((p) => p.title == 'ORION').length, 1);
  });

  testWidgets('[$os] Claude organizing applies, logs and undoes', (t) async {
    final s = Services.I;
    final n = await s.store.create(RecType.note, {'title': 'Wiring', 'body': 'Buy an MQ-2 sensor for the ORION board', 'tags': ['draft']});
    final fp = contentFingerprint(n);
    final sug = parseSuggestion(
      '{"summary":"ORION wiring.","tags":["orion"],"collection":"ORION docs","project":"$kProjectOrion",'
      '"tasks":[{"title":"Buy an MQ-2 sensor","priority":"high"}],"related":[]}',
      projectIds: {kProjectOrion},
      candidateIds: {},
    );
    expect(await s.organizer.apply(n.id, sug, fp, overwrite: false), 1);
    final after = s.store.get(n.id)!;
    expect(after.tags, containsAll(['draft', 'orion']));
    expect(after.collection, 'ORION docs');
    expect(after.project, kProjectOrion);
    expect(s.store.list(RecType.task).where((x) => x.title == 'Buy an MQ-2 sensor').length, 1);

    // Retrying the same suggestion never duplicates the task.
    expect(await s.organizer.apply(n.id, sug, fp, overwrite: false), 0);

    final act = s.organizer.activity.firstWhere((a) => a.data['target'] == n.id && a.data['status'] == 'done' && (a.data['applied'] as Map)['created'] is List && ((a.data['applied'] as Map)['created'] as List).isNotEmpty);
    await s.organizer.undo(act.id);
    final undone = s.store.get(n.id)!;
    expect(undone.tags, ['draft']);
    expect(undone.collection, '');
    expect(undone.project, isNull);
    expect(s.store.list(RecType.task).where((x) => x.title == 'Buy an MQ-2 sensor'), isEmpty);

    // Private and wellbeing records are never queued.
    final v = await s.store.create(RecType.vault, {'title': 'secret', 'body': 'a long private note body'});
    expect(isEligible(v, organizeJournal: true), isFalse);
  });

  testWidgets('[$os] Talk with Claude: one message per phrase, saved, hands-free', (t) async {
    final s = Services.I;
    final io = FakeVoice()..finalOnStop = 'what is on my plan today';
    var asked = 0;
    await t.pumpWidget(MaterialApp(
      theme: EidosTheme.dark(),
      home: VoiceChatPage(
        voice: io,
        ready: () async => true,
        reply: (turns) async {
          asked++;
          return 'You have two tasks today.';
        },
      ),
    ));
    await settle(t);
    expect(io.listens, 1, reason: 'opening Talk starts listening');
    expect(find.text('Listening'), findsOneWidget);
    io.words!('what is on my plan', false);
    await settle(t, 3);
    expect(find.byKey(const Key('voice-live')), findsOneWidget);

    // Tapping to finish while the recognizer also delivers its final words
    // used to send the message twice.
    await t.tap(find.byKey(const Key('voice-chat-mic')));
    await settle(t);
    expect(asked, 1);
    expect(find.byWidgetPredicate((w) => w is SelectableText && w.data == 'You have two tasks today.'), findsOneWidget);
    expect(io.spoken, ['You have two tasks today.']);
    expect(io.listens, 2, reason: 'hands-free listens again after the answer');
    final chats = s.store.list(RecType.chat).where((r) => r.data['voice'] == true && r.title == 'what is on my plan').toList();
    expect(chats, hasLength(1));
    expect((chats.single.data['turns'] as List).length, 2);

    await t.tap(find.byKey(const Key('voice-settings')));
    await settle(t);
    expect(find.text('Hands-free'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    await t.tapAt(const Offset(20, 40));
    await settle(t);

    // Leaving the page stops the microphone.
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
    expect(io.cancels, greaterThan(0));
  });

  testWidgets('[$os] Talk with Claude asks to connect Claude first', (t) async {
    final io = FakeVoice();
    await t.pumpWidget(MaterialApp(theme: EidosTheme.dark(), home: VoiceChatPage(voice: io, ready: () async => false, reply: (_) async => '')));
    await settle(t);
    expect(find.text("Claude isn't connected yet."), findsOneWidget);
    expect(find.byKey(const Key('voice-issue-action')), findsOneWidget);
    expect(io.listens, 0, reason: 'nothing listens until Claude is connected');
    await t.pumpWidget(const SizedBox());
    await settle(t, 2);
  });

  testWidgets('[$os] the phone voice speaks without hanging', (t) async {
    final v = DeviceVoice();
    final sw = Stopwatch()..start();
    await v.speak('EIDOS is ready.', 'en-IN');
    await v.stopSpeaking();
    expect(sw.elapsed, lessThan(const Duration(seconds: 15)));
  });

  testWidgets('[$os] every tab, segment and main screen opens', (t) async {
    final s = Services.I;
    await t.pumpWidget(EidosApp(services: s));
    await settle(t, 20);
    expect(find.text('EIDOS'), findsWidgets);

    Future<void> tapIn(Finder f) async {
      await t.ensureVisible(f.first);
      await settle(t, 4);
      await t.tap(f.hitTestable().first);
    }

    Future<void> open(Finder f, String what) async {
      await tapIn(f);
      await settle(t);
      expect(find.byType(BackButton).hitTestable(), findsWidgets, reason: '$what should open as a screen');
      await t.pageBack();
      await settle(t);
    }

    // Header actions first: once Home scrolls, finders treat the header as
    // off stage.
    await open(find.byKey(const Key('action-search')), 'Search');
    await open(find.byKey(const Key('action-ai')), 'Intelligence');
    await open(find.byKey(const Key('action-you')), 'You');
    await open(find.byKey(const Key('capture-note')), 'New note');

    const segments = {
      'Vault': ['All', 'Notes', 'Files', 'Links'],
      'Create': ['Journal', 'Voice', 'Visual', 'Creative'],
      'Plan': ['Today', 'Tasks', 'Habits', 'Projects', 'Calendar'],
      'SOUND': ['Tracks', 'Artists', 'Albums', 'Playlists', 'Favorites', 'Recent'],
    };
    for (final e in segments.entries) {
      await t.tap(find.byKey(Key('tab-${e.key}')));
      await settle(t);
      for (final seg in e.value) {
        await tapIn(find.byKey(Key('seg-${e.key}-$seg')));
        await settle(t);
      }
    }

    await t.tap(find.byKey(const Key('tab-Plan')));
    await settle(t);
    await tapIn(find.byKey(const Key('seg-Plan-Projects')));
    await settle(t);
    await open(find.text('ORION'), 'ORION project');

    await t.tap(find.byKey(const Key('tab-Home')));
    await settle(t);
    expect(find.byKey(const Key('capture-voice')).hitTestable(), findsOneWidget);
  });
}
