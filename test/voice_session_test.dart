import 'dart:async';

import 'package:eidos/core/claude.dart';
import 'package:eidos/core/voice.dart';
import 'package:flutter_test/flutter_test.dart';

/// A scripted stand-in for the phone's speech services.
class FakeVoice implements VoiceIO {
  bool available = true;
  List<String> locales = const [];
  int inits = 0, listens = 0, stops = 0, cancels = 0, speakStops = 0;
  String? lastLocale;
  final spoken = <String>[];
  void Function(String status)? status;
  void Function(String error)? error;
  void Function(String words, bool isFinal)? words;

  /// What the recognizer delivers as final words when told to stop, as real
  /// Android recognizers do.
  String? finalOnStop;

  /// When set, speaking lasts until this completes.
  Completer<void>? speaking;

  @override
  Future<bool> init({required void Function(String status) onStatus, required void Function(String error) onError}) async {
    inits++;
    status = onStatus;
    error = onError;
    return available;
  }

  @override
  Future<List<String>> localeIds() async => locales;

  @override
  Future<void> listen({String? localeId, required void Function(String words, bool isFinal) onWords, required void Function(double level) onLevel}) async {
    listens++;
    lastLocale = localeId;
    words = onWords;
  }

  @override
  Future<void> stop() async {
    stops++;
    if (finalOnStop != null) words?.call(finalOnStop!, true);
  }

  @override
  Future<void> cancel() async {
    cancels++;
  }

  @override
  Future<void> speak(String text, String lang) async {
    spoken.add(text);
    if (speaking != null) await speaking!.future;
  }

  @override
  Future<void> stopSpeaking() async {
    speakStops++;
    if (speaking != null && !speaking!.isCompleted) speaking!.complete();
  }
}

Future<void> idle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  late FakeVoice io;
  late List<List<ChatTurn>> asked;
  late List<List<Map<String, dynamic>>> saved;

  VoiceSession session({bool handsFree = false, Future<String> Function(List<ChatTurn>)? reply}) => VoiceSession(
        io: io,
        reply: reply ??
            (t) async {
              asked.add(t);
              return 'Answer ${asked.length}';
            },
        save: (t) async => saved.add([...t]),
        handsFree: handsFree,
        pauseBeforeListening: Duration.zero,
      );

  setUp(() {
    io = FakeVoice();
    asked = [];
    saved = [];
  });

  test('a phrase goes to Claude once even when the recognizer also delivers it on stop', () async {
    final s = session();
    io.finalOnStop = 'what is on my plan today';
    await s.listen();
    expect(s.phase, VoicePhase.listening);
    io.words!('what is on my plan', false);
    expect(s.live, 'what is on my plan');
    await s.tap();
    await idle();
    expect(asked, hasLength(1));
    expect(asked.single.last.text, 'what is on my plan');
    expect(s.turns.map((t) => t['role']), ['user', 'assistant']);
    expect(io.spoken, ['Answer 1']);
    expect(s.phase, VoicePhase.idle);
  });

  test('a final result and a tap arriving together still send once', () async {
    final s = session();
    await s.listen();
    io.words!('remind me to call Aman', true);
    await s.tap();
    await idle();
    expect(asked, hasLength(1));
  });

  test('listening that ends without a final result sends what was heard', () async {
    final s = session();
    await s.listen();
    io.words!('add milk to my list', false);
    io.status!('notListening');
    io.status!('done');
    await idle();
    expect(asked, hasLength(1));
    expect(asked.single.last.text, 'add milk to my list');
  });

  test('if the recognizer never says done, the heard words are sent after a moment', () async {
    final s = session();
    await s.listen();
    io.words!('how was my week', false);
    io.status!('notListening');
    expect(asked, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 1700));
    expect(asked, hasLength(1));
    expect(s.phase, isNot(VoicePhase.listening));
  });

  test('hearing nothing goes back to rest and says so', () async {
    final s = session();
    await s.listen();
    io.error!('error_no_match');
    expect(s.phase, VoicePhase.idle);
    expect(s.missedIt, isTrue);
    expect(asked, isEmpty);
  });

  test('hands-free listens again after Claude has spoken', () async {
    final s = session(handsFree: true);
    await s.listen();
    io.words!('hello', true);
    await idle();
    expect(io.spoken, ['Answer 1']);
    expect(io.listens, 2);
    expect(s.phase, VoicePhase.listening);
  });

  test('a tap while Claude speaks interrupts and listens straight away', () async {
    final s = session(handsFree: true);
    io.speaking = Completer<void>();
    await s.listen();
    io.words!('tell me a long story', true);
    await idle();
    expect(s.phase, VoicePhase.speaking);
    await s.tap();
    await idle();
    expect(io.speakStops, greaterThan(0));
    expect(s.phase, VoicePhase.listening);
    expect(io.listens, 2, reason: 'one listen from the tap, none extra from hands-free');
  });

  test('a phone without speech recognition says so', () async {
    io.available = false;
    final s = session();
    await s.listen();
    expect(s.issue, VoiceIssue.noSpeechService);
    expect(io.listens, 0);
  });

  test('microphone and language problems are named', () async {
    final s = session();
    await s.listen();
    io.error!('error_permission');
    expect(s.issue, VoiceIssue.microphone);
    await s.listen();
    io.error!('error_language_not_supported');
    expect(s.issue, VoiceIssue.language);
  });

  test("Claude's own error is shown and the next tap tries again", () async {
    var fail = true;
    final s = session(reply: (t) async {
      if (fail) throw ClaudeError('Add your Anthropic API key in You › Claude, or sign in to EIDOS Cloud.');
      return 'Fine';
    });
    await s.listen();
    io.words!('hi', true);
    await idle();
    expect(s.issue, VoiceIssue.claude);
    expect(s.message, startsWith('Add your Anthropic API key'));
    expect(s.phase, VoicePhase.idle);
    fail = false;
    await s.tap();
    io.words!('hi again', true);
    await idle();
    expect(s.issue, isNull);
    expect(io.spoken, ['Fine']);
    expect(s.turns.map((t) => t['text']), ['hi again', 'Fine'], reason: 'the unanswered turn is not sent again');
  });

  test('nothing listens or speaks while the app is in the background', () async {
    final s = session(handsFree: true);
    await s.listen();
    await s.background();
    expect(s.phase, VoicePhase.idle);
    expect(io.cancels, greaterThan(0));
    await s.listen();
    expect(io.listens, 1);
    s.foreground();
    await s.listen();
    expect(io.listens, 2);
  });

  test('the conversation is saved after each turn', () async {
    final s = session();
    await s.listen();
    io.words!('note this', true);
    await idle();
    expect(saved.last.map((t) => t['text']), ['note this', 'Answer 1']);
  });

  test('the chosen language is used when the phone offers it', () async {
    io.locales = ['en_US', 'ml_IN'];
    final s = session()..lang = 'ml-IN';
    await s.listen();
    expect(io.lastLocale, 'ml_IN');
  });

  test('closing stops everything and ignores late words', () async {
    final s = session();
    await s.listen();
    await s.close();
    io.words!('too late', true);
    await idle();
    expect(asked, isEmpty);
  });
}
