import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../core/claude.dart';
import '../core/record.dart';
import 'common.dart';
import 'minimal.dart';
import 'settings.dart';
import 'theme.dart';

/// Languages for talking with Claude: what the phone listens for and speaks.
const voiceLanguages = <(String, String)>[
  ('en-IN', 'English'),
  ('hi-IN', 'हिन्दी'),
  ('ml-IN', 'മലയാളം'),
];

/// Talk with Claude. There is no public Claude speech model to connect to,
/// so this is the same pattern Claude's own voice mode uses: your phone turns
/// speech into text, Claude answers in text, and your phone reads the answer
/// aloud. Hands-free keeps the conversation going until you stop it.
class VoiceChatPage extends StatefulWidget {
  const VoiceChatPage({super.key});

  @override
  State<VoiceChatPage> createState() => _VoiceChatPageState();
}

enum _Phase { idle, listening, thinking, speaking }

class _VoiceChatPageState extends State<VoiceChatPage> {
  final SpeechToText _stt = SpeechToText();
  final FlutterTts _tts = FlutterTts();
  _Phase _phase = _Phase.idle;
  bool _sttReady = false;
  bool _handsFree = true;
  bool _closed = false;
  String _live = '';
  String _reply = '';
  String? _error;
  String? _chatId;
  final List<Map<String, dynamic>> _turns = [];

  String get _lang => svc.prefs.get('voice_lang', 'en-IN');

  @override
  void initState() {
    super.initState();
    _tts.awaitSpeakCompletion(true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _listen());
  }

  @override
  void dispose() {
    _closed = true;
    _stt.cancel();
    _tts.stop();
    super.dispose();
  }

  Future<void> _listen() async {
    if (_closed || _phase == _Phase.listening || _phase == _Phase.thinking) return;
    await _tts.stop();
    try {
      if (!_sttReady) {
        _sttReady = await _stt.initialize(
          onStatus: (s) {
            if ((s == 'done' || s == 'notListening') && _phase == _Phase.listening && mounted) {
              final text = _live.trim();
              if (text.isEmpty) setState(() => _phase = _Phase.idle);
            }
          },
          onError: (e) {
            if (mounted && _phase == _Phase.listening) setState(() => _phase = _Phase.idle);
          },
        );
      }
      if (!_sttReady) {
        setState(() => _error = 'Speech recognition is not available on this phone.');
        return;
      }
      setState(() {
        _phase = _Phase.listening;
        _live = '';
        _error = null;
      });
      await _stt.listen(
        onResult: _onResult,
        localeId: _lang.replaceAll('-', '_'),
        listenOptions: SpeechListenOptions(
          partialResults: true,
          listenMode: ListenMode.dictation,
          listenFor: const Duration(minutes: 2),
          pauseFor: const Duration(seconds: 3),
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _phase = _Phase.idle;
          _error = 'Could not start listening. Check microphone access for EIDOS.';
        });
      }
    }
  }

  void _onResult(SpeechRecognitionResult r) {
    if (!mounted) return;
    setState(() => _live = r.recognizedWords);
    if (r.finalResult && r.recognizedWords.trim().isNotEmpty) _send(r.recognizedWords.trim());
  }

  Future<void> _persist() async {
    final title = _turns.isEmpty ? 'Voice conversation' : '${_turns.first['text']}';
    final data = {'title': title.length > 60 ? '${title.substring(0, 58)}…' : title, 'turns': _turns, 'voice': true};
    if (_chatId == null) {
      _chatId = (await svc.store.create(RecType.chat, data)).id;
    } else {
      await svc.store.edit(_chatId!, data);
    }
  }

  Future<void> _send(String text) async {
    if (_phase == _Phase.thinking) return;
    await _stt.stop();
    setState(() {
      _phase = _Phase.thinking;
      _reply = '';
    });
    _turns.add({'role': 'user', 'text': text, 'at': DateTime.now().millisecondsSinceEpoch});
    try {
      await _persist();
      final reply = await svc.claude.ask(
        system: '${Prompts.base}\n${Prompts.spoken}\n\n${eidosContext(text)}',
        turns: _turns.map((m) => ChatTurn('${m['role']}', '${m['text']}')).toList(),
        maxTokens: 600,
      );
      _turns.add({'role': 'assistant', 'text': reply, 'at': DateTime.now().millisecondsSinceEpoch});
      await _persist();
      if (_closed || !mounted) return;
      setState(() {
        _reply = reply;
        _phase = _Phase.speaking;
      });
      await _speak(reply);
      if (_closed || !mounted) return;
      setState(() => _phase = _Phase.idle);
      if (_handsFree) await _listen();
    } catch (e) {
      if (mounted) {
        setState(() {
          _phase = _Phase.idle;
          _error = '$e';
        });
      }
    }
  }

  Future<void> _speak(String text) async {
    try {
      final ok = await _tts.isLanguageAvailable(_lang);
      await _tts.setLanguage(ok == true ? _lang : 'en-IN');
      await _tts.speak(text);
    } catch (_) {
      // Speaking failed (no voice installed): the reply is still on screen.
    }
  }

  Future<void> _tap() async {
    switch (_phase) {
      case _Phase.idle:
        await _listen();
      case _Phase.listening:
        await _stt.stop();
        final text = _live.trim();
        if (text.isNotEmpty) {
          await _send(text);
        } else {
          setState(() => _phase = _Phase.idle);
        }
      case _Phase.speaking:
        await _tts.stop();
        setState(() => _phase = _Phase.idle);
      case _Phase.thinking:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final label = switch (_phase) {
      _Phase.idle => 'Tap to talk',
      _Phase.listening => 'Listening… tap when you are done',
      _Phase.thinking => 'Thinking…',
      _Phase.speaking => 'Speaking… tap to stop',
    };
    final active = _phase == _Phase.listening || _phase == _Phase.speaking;
    return Scaffold(
      appBar: AppBar(title: const Text('Talk with Claude')),
      body: SafeArea(
        top: false,
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 40), children: [
          DotChoice<String>(
            options: [for (final l in voiceLanguages) l.$1],
            selected: _lang,
            labelOf: (code) => voiceLanguages.firstWhere((l) => l.$1 == code, orElse: () => (code, code)).$2,
            onChanged: (v) {
              if (v != null) svc.prefs.set('voice_lang', v).then((_) => setState(() {}));
            },
          ),
          DotToggle(label: 'Hands-free: listen again after each answer', value: _handsFree, onChanged: (v) => setState(() => _handsFree = v)),
          const SizedBox(height: 36),
          Center(
            child: Pressable(
              key: const Key('voice-chat-mic'),
              label: label,
              scale: 0.92,
              onTap: _tap,
              child: AnimatedContainer(
                duration: kCalm,
                curve: kEase,
                width: 132,
                height: 132,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: cs.primary.withValues(alpha: active ? 0.28 : 0.16),
                  boxShadow: [BoxShadow(color: cs.primary.withValues(alpha: 0.12), spreadRadius: active ? 14 : 0)],
                ),
                child: _phase == _Phase.thinking
                    ? const Center(child: SizedBox(width: 34, height: 34, child: CircularProgressIndicator.adaptive()))
                    : Icon(
                        _phase == _Phase.speaking ? Icons.graphic_eq : Icons.mic_none_rounded,
                        size: 52,
                        color: cs.primary,
                      ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Center(child: Text(label, style: Theme.of(context).textTheme.titleMedium)),
          const SizedBox(height: 24),
          if (_live.isNotEmpty) Text(_live, style: TextStyle(fontSize: 18, height: 1.5, color: cs.onSurfaceVariant)),
          if (_reply.isNotEmpty) ...[
            const SizedBox(height: 16),
            Panel(child: SelectableText(_reply, style: const TextStyle(fontSize: 17, height: 1.55))),
          ],
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 14), child: Text(_error!, style: TextStyle(color: cs.error))),
          const SizedBox(height: 24),
          Text(
            'Your phone turns your voice into text and reads Claude\'s answers aloud with its own voices; Claude only ever '
            'sees text. The conversation is saved with your other conversations. Hindi and Malayalam need those voices '
            'installed in your phone\'s text-to-speech settings.',
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13, height: 1.4),
          ),
        ]),
      ),
    );
  }
}
