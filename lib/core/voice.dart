import 'dart:async';

import 'package:flutter/foundation.dart';

import 'claude.dart';

/// The phone's speech services, behind a small interface so the turn-taking
/// logic can be tested without a microphone.
abstract class VoiceIO {
  /// Prepares speech recognition. Returns false when the phone has none.
  Future<bool> init({required void Function(String status) onStatus, required void Function(String error) onError});

  /// Recognition locales the phone offers, as `en_IN` style ids. May be empty
  /// when the phone does not say.
  Future<List<String>> localeIds();

  Future<void> listen({
    String? localeId,
    required void Function(String words, bool isFinal) onWords,
    required void Function(double level) onLevel,
  });

  /// Stops listening and lets the recognizer deliver what it heard.
  Future<void> stop();

  /// Stops listening and drops what it heard.
  Future<void> cancel();

  /// Speaks [text] and completes when the phone has finished speaking.
  Future<void> speak(String text, String lang);

  Future<void> stopSpeaking();
}

enum VoicePhase { idle, listening, thinking, speaking }

/// What stopped a turn, so the page can say it plainly.
enum VoiceIssue { claudeNotSetUp, noSpeechService, microphone, language, network, claude }

/// One spoken conversation: listen, send what was heard to Claude once, speak
/// the answer, and in hands-free mode listen again.
///
/// Fixes over the first version:
/// * tapping to finish while the recognizer also delivered its final words
///   sent the same message twice; a synchronous guard and a listen id now
///   make every heard phrase go out exactly once;
/// * phones that end listening without a final result (common on some
///   Android builds) left the page stuck on "Listening"; the heard words are
///   now sent when listening ends;
/// * a tap while Claude speaks interrupts and listens straight away;
/// * nothing listens or speaks while the app is in the background.
class VoiceSession extends ChangeNotifier {
  VoiceSession({
    required this.io,
    required this.reply,
    this.save,
    this.lang = 'en-IN',
    this.handsFree = true,
    this.pauseBeforeListening = const Duration(milliseconds: 350),
  });

  final VoiceIO io;

  /// Asks Claude. Gets every turn so far, the last one being what was heard.
  final Future<String> Function(List<ChatTurn> turns) reply;

  /// Saves the conversation after each turn.
  final Future<void> Function(List<Map<String, dynamic>> turns)? save;

  String lang;
  bool handsFree;
  final Duration pauseBeforeListening;

  VoicePhase phase = VoicePhase.idle;
  String live = '';
  double level = 0;
  VoiceIssue? issue;
  String? message;
  bool missedIt = false;
  final List<Map<String, dynamic>> turns = [];

  bool _ready = false;
  bool _closed = false;
  bool _sending = false;
  bool _background = false;
  int _listenId = 0;
  Timer? _endTimer;

  bool get closed => _closed;

  void _set(void Function() f) {
    if (_closed) return;
    f();
    notifyListeners();
  }

  void showIssue(VoiceIssue i, [String? text]) => _set(() {
        _listenId++;
        issue = i;
        message = text;
        phase = VoicePhase.idle;
        live = '';
        level = 0;
      });

  Future<void> listen() async {
    if (_closed || _background || _sending) return;
    if (phase == VoicePhase.listening || phase == VoicePhase.thinking) return;
    await io.stopSpeaking();
    if (!_ready) {
      try {
        _ready = await io.init(onStatus: _onStatus, onError: _onError);
      } catch (_) {
        _ready = false;
      }
      if (!_ready) {
        showIssue(VoiceIssue.noSpeechService);
        return;
      }
    }
    if (_closed || _background || _sending) return;
    final id = ++_listenId;
    _set(() {
      phase = VoicePhase.listening;
      live = '';
      level = 0;
      issue = null;
      message = null;
      missedIt = false;
    });
    try {
      await io.listen(
        localeId: await _locale(),
        onWords: (w, fin) => _onWords(id, w, fin),
        onLevel: (l) {
          if (id == _listenId && phase == VoicePhase.listening) _set(() => level = l);
        },
      );
    } catch (_) {
      if (id == _listenId) showIssue(VoiceIssue.microphone);
    }
  }

  Future<String?> _locale() async {
    final want = lang.replaceAll('-', '_');
    List<String> ids;
    try {
      ids = await io.localeIds();
    } catch (_) {
      return want;
    }
    if (ids.isEmpty || ids.contains(want)) return want;
    final base = want.split('_').first;
    for (final id in ids) {
      if (id.split(RegExp('[_-]')).first == base) return id;
    }
    return want;
  }

  void _onWords(int id, String words, bool isFinal) {
    if (id != _listenId || phase != VoicePhase.listening) return;
    _set(() => live = words);
    if (isFinal && words.trim().isNotEmpty) _send(words.trim());
  }

  void _onStatus(String s) {
    if (phase != VoicePhase.listening) return;
    if (s == 'notListening') {
      // Give the recognizer a moment to deliver its final words; if it never
      // does, finish with what was heard.
      _endTimer?.cancel();
      final id = _listenId;
      _endTimer = Timer(const Duration(milliseconds: 1500), () {
        if (id == _listenId) _finishListening();
      });
    } else if (s == 'done') {
      _finishListening();
    }
  }

  void _onError(String e) {
    if (phase != VoicePhase.listening) return;
    switch (e) {
      case 'error_permission':
      case 'error_insufficient_permissions':
      case 'error_audio':
      case 'error_audio_error':
        showIssue(VoiceIssue.microphone);
      case 'error_language_not_supported':
      case 'error_language_unavailable':
        showIssue(VoiceIssue.language);
      case 'error_network':
      case 'error_network_timeout':
      case 'error_server':
      case 'error_server_disconnected':
        if (live.trim().isNotEmpty) {
          _send(live.trim());
        } else {
          showIssue(VoiceIssue.network);
        }
      default:
        _finishListening();
    }
  }

  void _finishListening() {
    if (phase != VoicePhase.listening) return;
    _endTimer?.cancel();
    final text = live.trim();
    if (text.isNotEmpty) {
      _send(text);
    } else {
      _listenId++;
      _set(() {
        phase = VoicePhase.idle;
        level = 0;
        missedIt = true;
      });
    }
  }

  Future<void> _send(String text) async {
    if (_sending || _closed) return;
    _sending = true; // set before any await: one phrase, one message
    _endTimer?.cancel();
    _listenId++; // words that arrive late are ignored
    _set(() {
      phase = VoicePhase.thinking;
      live = text;
      level = 0;
      missedIt = false;
    });
    try {
      await io.stop();
    } catch (_) {}
    turns.add({'role': 'user', 'text': text, 'at': DateTime.now().millisecondsSinceEpoch});
    String answer;
    try {
      await save?.call(turns);
      answer = (await reply([for (final m in turns) ChatTurn('${m['role']}', '${m['text']}')])).trim();
      if (answer.isEmpty) throw ClaudeError('Claude gave no answer.');
      turns.add({'role': 'assistant', 'text': answer, 'at': DateTime.now().millisecondsSinceEpoch});
      await save?.call(turns);
    } catch (e) {
      _sending = false;
      // Drop the unanswered turn so the next try is not two questions in a row.
      if (turns.isNotEmpty && turns.last['role'] == 'user') {
        turns.removeLast();
        try {
          if (turns.isNotEmpty) await save?.call(turns);
        } catch (_) {}
      }
      showIssue(VoiceIssue.claude, e is ClaudeError ? e.message : 'Claude could not answer just now. Tap to try again.');
      return;
    }
    _sending = false;
    if (_closed) return;
    _set(() {
      live = '';
      phase = _background ? VoicePhase.idle : VoicePhase.speaking;
    });
    if (_background) return;
    try {
      await io.speak(answer, lang);
    } catch (_) {
      // No voice installed: the answer is still on screen.
    }
    // A tap during speaking already moved on (to listening); leave it.
    if (_closed || phase != VoicePhase.speaking) return;
    _set(() => phase = VoicePhase.idle);
    if (handsFree) {
      await Future<void>.delayed(pauseBeforeListening);
      if (!_closed && !_background && phase == VoicePhase.idle) await listen();
    }
  }

  /// The one control: talk, finish, interrupt.
  Future<void> tap() async {
    switch (phase) {
      case VoicePhase.idle:
        await listen();
      case VoicePhase.listening:
        if (live.trim().isNotEmpty) {
          await _send(live.trim());
        } else {
          _listenId++;
          _set(() {
            phase = VoicePhase.idle;
            level = 0;
          });
          await io.cancel();
        }
      case VoicePhase.speaking:
        await io.stopSpeaking();
        _set(() => phase = VoicePhase.idle);
        await listen();
      case VoicePhase.thinking:
        break;
    }
  }

  /// The app went to the background: stop the microphone and the voice.
  Future<void> background() async {
    _background = true;
    _endTimer?.cancel();
    _listenId++;
    if (phase == VoicePhase.listening || phase == VoicePhase.speaking) {
      _set(() {
        phase = VoicePhase.idle;
        level = 0;
      });
    }
    await io.cancel();
    await io.stopSpeaking();
  }

  void foreground() => _background = false;

  Future<void> close() async {
    if (_closed) return;
    _endTimer?.cancel();
    _listenId++;
    _closed = true;
    try {
      await io.cancel();
      await io.stopSpeaking();
    } catch (_) {}
  }

  @override
  void dispose() {
    close();
    super.dispose();
  }
}
