import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../core/claude.dart';
import '../core/record.dart';
import '../core/voice.dart';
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

/// The phone's own speech recognition and voices.
class DeviceVoice implements VoiceIO {
  final SpeechToText _stt = SpeechToText();
  final FlutterTts _tts = FlutterTts();
  bool _ttsReady = false;

  @override
  Future<bool> init({required void Function(String status) onStatus, required void Function(String error) onError}) =>
      _stt.initialize(onStatus: onStatus, onError: (e) => onError(e.errorMsg));

  @override
  Future<List<String>> localeIds() async => [for (final l in await _stt.locales()) l.localeId];

  @override
  Future<void> listen({
    String? localeId,
    required void Function(String words, bool isFinal) onWords,
    required void Function(double level) onLevel,
  }) =>
      _stt.listen(
        onResult: (r) => onWords(r.recognizedWords, r.finalResult),
        // Android reports roughly -2..10 dB; map it to 0..1.
        onSoundLevelChange: (l) => onLevel(((l + 2) / 12).clamp(0.0, 1.0).toDouble()),
        listenOptions: SpeechListenOptions(
          localeId: localeId,
          partialResults: true,
          listenMode: ListenMode.dictation,
          listenFor: const Duration(minutes: 2),
          pauseFor: const Duration(seconds: 3),
        ),
      );

  @override
  Future<void> stop() => _stt.stop();

  @override
  Future<void> cancel() => _stt.cancel();

  @override
  Future<void> speak(String text, String lang) async {
    if (!_ttsReady) {
      await _tts.awaitSpeakCompletion(true);
      _ttsReady = true;
    }
    try {
      final ok = await _tts.isLanguageAvailable(lang);
      await _tts.setLanguage(ok == true ? lang : 'en-IN');
    } catch (_) {
      // Keep the engine's own language.
    }
    // Some engines never report completion; never wait longer than the
    // answer could take to read.
    final words = text.split(RegExp(r'\s+')).length;
    await _tts.speak(text).timeout(Duration(seconds: 8 + words ~/ 2), onTimeout: () => 0);
  }

  @override
  Future<void> stopSpeaking() async {
    await _tts.stop();
  }
}

/// Talk with Claude. There is no public Claude speech model to connect to,
/// so this is the pattern Claude's own voice mode uses: the phone turns
/// speech into text, Claude answers in text, and the phone reads the answer
/// aloud. One quiet circle does everything: tap to talk, tap to finish, tap
/// to interrupt.
class VoiceChatPage extends StatefulWidget {
  const VoiceChatPage({super.key, this.voice, this.reply, this.ready});

  /// For tests: replace the phone's speech services, Claude and the set-up check.
  final VoiceIO? voice;
  final Future<String> Function(List<ChatTurn> turns)? reply;
  final Future<bool> Function()? ready;

  @override
  State<VoiceChatPage> createState() => _VoiceChatPageState();
}

class _VoiceChatPageState extends State<VoiceChatPage> with WidgetsBindingObserver {
  late final VoiceSession _s;
  final _scroll = ScrollController();
  String? _chatId;
  int _shownTurns = 0;

  String get _lang => svc.prefs.get('voice_lang', 'en-IN');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _s = VoiceSession(
      io: widget.voice ?? DeviceVoice(),
      reply: widget.reply ??
          (turns) => svc.claude.ask(
                system: '${Prompts.base}\n${Prompts.spoken}\n\n${eidosContext(turns.last.text)}',
                turns: turns,
                maxTokens: 600,
              ),
      save: _persist,
      lang: _lang,
      handsFree: svc.prefs.get('voice_hands_free', '1') == '1',
    )..addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    final ready = await (widget.ready ?? svc.claude.available)();
    if (!mounted) return;
    if (!ready) {
      _s.showIssue(VoiceIssue.claudeNotSetUp);
      return;
    }
    await _s.listen();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    if (_s.turns.length != _shownTurns) {
      _shownTurns = _s.turns.length;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent, duration: kCalm, curve: kEase);
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _s.foreground();
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      // Not on "inactive": the microphone permission prompt causes that.
      _s.background();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _s.removeListener(_changed);
    _s.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _persist(List<Map<String, dynamic>> turns) async {
    final first = turns.isEmpty ? 'Voice conversation' : '${turns.first['text']}';
    final data = {'title': first.length > 60 ? '${first.substring(0, 58)}…' : first, 'turns': turns, 'voice': true};
    if (_chatId == null) {
      _chatId = (await svc.store.create(RecType.chat, data)).id;
    } else {
      await svc.store.edit(_chatId!, data);
    }
  }

  String get _status => switch (_s.phase) {
        VoicePhase.idle => _s.missedIt ? 'Didn\'t catch that. Tap to talk' : 'Tap to talk',
        VoicePhase.listening => 'Listening',
        VoicePhase.thinking => 'Thinking',
        VoicePhase.speaking => 'Tap to interrupt',
      };

  (String, String?, VoidCallback?) _issueText(VoiceIssue i) => switch (i) {
        VoiceIssue.claudeNotSetUp => (
            'Claude isn\'t connected yet.',
            'Connect',
            () async {
              await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ClaudeSettingsPage()));
              if (mounted) _start();
            },
          ),
        VoiceIssue.noSpeechService => ('This phone has no speech recognition. Turn on Google speech services, then come back.', null, null),
        VoiceIssue.microphone => ('Allow the microphone for EIDOS in your phone\'s settings, then tap again.', null, null),
        VoiceIssue.language => ('That language isn\'t ready for speech on this phone. Pick English, or add it in Google voice settings.', null, null),
        VoiceIssue.network => ('Speech recognition needs a connection right now.', null, null),
        VoiceIssue.claude => (_s.message ?? 'Claude could not answer just now.', null, null),
      };

  void _openSettings() {
    showModalBottomSheet<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          final cs = Theme.of(c).colorScheme;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                DotChoice<String>(
                  options: [for (final l in voiceLanguages) l.$1],
                  selected: _lang,
                  labelOf: (code) => voiceLanguages.firstWhere((l) => l.$1 == code, orElse: () => (code, code)).$2,
                  onChanged: (v) async {
                    if (v == null) return;
                    await svc.prefs.set('voice_lang', v);
                    _s.lang = v;
                    set(() {});
                  },
                ),
                const SizedBox(height: 4),
                DotToggle(
                  label: 'Hands-free',
                  value: _s.handsFree,
                  onChanged: (v) async {
                    await svc.prefs.set('voice_hands_free', v ? '1' : '0');
                    _s.handsFree = v;
                    set(() {});
                  },
                ),
                const SizedBox(height: 14),
                Text(
                  'Your phone hears you and reads the answers aloud; Claude only sees text. Conversations are saved with your others.',
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13, height: 1.45),
                ),
              ]),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final issue = _s.issue;
    final turns = _s.turns;
    return Scaffold(
      appBar: AppBar(actions: [
        IconButton(
          key: const Key('voice-settings'),
          tooltip: 'Voice settings',
          icon: Icon(Icons.tune_rounded, color: cs.onSurfaceVariant),
          onPressed: _openSettings,
        ),
      ]),
      body: SafeArea(
        top: false,
        child: Column(children: [
          Expanded(
            child: turns.isEmpty && _s.live.isEmpty
                ? const SizedBox.shrink()
                : ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(28, 8, 28, 16),
                    children: [
                      for (final m in turns)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 18),
                          child: m['role'] == 'user'
                              ? Text('${m['text']}', style: TextStyle(fontSize: 16, height: 1.5, color: cs.onSurfaceVariant))
                              : SelectableText('${m['text']}', style: TextStyle(fontSize: 18, height: 1.55, color: cs.onSurface)),
                        ),
                      if (_s.phase == VoicePhase.listening && _s.live.isNotEmpty)
                        Text(_s.live, key: const Key('voice-live'), style: TextStyle(fontSize: 16, height: 1.5, color: cs.onSurfaceVariant.withValues(alpha: 0.7))),
                    ],
                  ),
          ),
          if (issue != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(36, 0, 36, 18),
              child: Builder(builder: (c) {
                final (text, action, onAction) = _issueText(issue);
                return Column(children: [
                  Text(text, key: const Key('voice-issue'), textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14, height: 1.45)),
                  if (action != null)
                    Pressable(
                      key: const Key('voice-issue-action'),
                      onTap: onAction,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(action, style: TextStyle(color: cs.onSurface, fontWeight: FontWeight.w600, fontSize: 15)),
                      ),
                    ),
                ]);
              }),
            ),
          VoiceOrb(
            key: const Key('voice-chat-mic'),
            phase: _s.phase,
            level: _s.level,
            label: _status,
            onTap: issue == VoiceIssue.claudeNotSetUp ? null : _s.tap,
          ),
          const SizedBox(height: 14),
          AnimatedSwitcher(
            duration: kQuick,
            child: Text(_status, key: ValueKey(_status), style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13.5, letterSpacing: 0.2)),
          ),
          const SizedBox(height: 40),
        ]),
      ),
    );
  }
}

/// A single quiet circle. Grey at rest; white while it listens, thinks or
/// speaks. It swells with your voice, turns while Claude thinks and breathes
/// while it speaks.
class VoiceOrb extends StatefulWidget {
  const VoiceOrb({super.key, required this.phase, this.level = 0, this.onTap, required this.label, this.size = 96});
  final VoicePhase phase;
  final double level;
  final VoidCallback? onTap;
  final String label;
  final double size;

  @override
  State<VoiceOrb> createState() => _VoiceOrbState();
}

class _VoiceOrbState extends State<VoiceOrb> with SingleTickerProviderStateMixin {
  late final AnimationController _t = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant VoiceOrb old) {
    super.didUpdateWidget(old);
    if (old.phase != widget.phase) _sync();
  }

  void _sync() {
    final moving = widget.phase == VoicePhase.thinking || widget.phase == VoicePhase.speaking;
    if (moving && !_t.isAnimating) {
      _t.repeat();
    } else if (!moving && _t.isAnimating) {
      _t.stop();
    }
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final on = widget.phase != VoicePhase.idle;
    final ink = on ? cs.primary : cs.onSurfaceVariant;
    final icon = switch (widget.phase) {
      VoicePhase.speaking => Icons.graphic_eq_rounded,
      VoicePhase.thinking => null,
      _ => Icons.mic_none_rounded,
    };
    return Semantics(
      button: true,
      label: widget.label,
      child: Pressable(
        scale: 0.94,
        onTap: widget.onTap,
        child: SizedBox(
          width: widget.size * 1.5,
          height: widget.size * 1.5,
          child: AnimatedBuilder(
            animation: _t,
            builder: (c, _) {
              final listen = widget.phase == VoicePhase.listening ? widget.level : 0.0;
              final breath = widget.phase == VoicePhase.speaking ? (math.sin(_t.value * 2 * math.pi) + 1) / 2 : 0.0;
              return CustomPaint(
                painter: _OrbPainter(
                  color: ink,
                  on: on,
                  swell: listen * 0.22 + breath * 0.07,
                  spin: widget.phase == VoicePhase.thinking ? _t.value : null,
                ),
                child: Center(
                  child: AnimatedSwitcher(
                    duration: kQuick,
                    child: icon == null ? const SizedBox(key: ValueKey('none')) : Icon(icon, key: ValueKey(icon), size: widget.size * 0.32, color: ink),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _OrbPainter extends CustomPainter {
  _OrbPainter({required this.color, required this.on, required this.swell, this.spin});
  final Color color;
  final bool on;
  final double swell;
  final double? spin;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 3;
    if (on) {
      canvas.drawCircle(c, r * (1 + swell), Paint()..color = color.withValues(alpha: 0.08));
    }
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = color.withValues(alpha: on ? 0.9 : 0.55);
    if (spin == null) {
      canvas.drawCircle(c, r, ring);
    } else {
      canvas.drawCircle(c, r, ring..color = color.withValues(alpha: 0.18));
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r),
        spin! * 2 * math.pi,
        math.pi / 2,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round
          ..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _OrbPainter o) => o.color != color || o.on != on || o.swell != swell || o.spin != spin;
}
