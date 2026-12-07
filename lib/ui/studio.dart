import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:record/record.dart';

import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../core/beats.dart';
import '../core/claude.dart';
import '../core/media.dart';
import '../core/record.dart';
import 'common.dart';
import 'library.dart';
import 'minimal.dart';
import 'theme.dart';
import 'vault.dart';

// ========================================================== Creative Studio

const kinds = <String>['Poem', 'Story', 'Script', 'Lyrics', 'Open mic', 'Recitation', 'Performance notes', 'Idea', 'Literary note'];

class CreativeBody extends StatelessWidget {
  const CreativeBody({super.key});

  @override
  Widget build(BuildContext context) {
    return StoreBuilder(builder: (c) {
      final list = svc.store.list(RecType.creation);
      return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
        ActionRow(children: [
          FilledButton.icon(
            onPressed: () async {
              final r = await svc.store.create(RecType.creation, {'kind': 'Poem', 'title': '', 'body': '', 'tags': <String>[]});
              if (c.mounted) await openRec(c, r);
            },
            icon: const Icon(Icons.add),
            label: const Text('New piece'),
          ),
        ]),
        if (list.isEmpty)
          const EmptyHint(
            icon: Icons.draw_outlined,
            title: 'Your studio',
            text: 'Poems, stories, scripts, open mic sets and performance notes. Your originals stay intact; every change is in version history.',
          ),
        for (final r in list)
          RecTile(
            rec: r,
            leading: const Icon(Icons.draw_outlined),
            subtitle: '${r.data['kind'] ?? 'Piece'} · ${fmtDay(r.updated)} · ${wordCount(r.body)} words',
          ),
      ]);
    });
  }
}

class CreationEditor extends StatefulWidget {
  const CreationEditor({super.key, required this.id});
  final String id;

  @override
  State<CreationEditor> createState() => _CreationEditorState();
}

class _CreationEditorState extends State<CreationEditor> {
  late final TextEditingController _title;
  late final TextEditingController _body;
  late final MetaController _meta;
  String _kind = 'Poem';
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    keepSaving(this, _saveNow);
    final r = svc.store.get(widget.id)!;
    _title = TextEditingController(text: r.title);
    _body = TextEditingController(text: r.body);
    _meta = MetaController(r);
    _kind = '${r.data['kind'] ?? 'Poem'}';
    editorOpened(widget.id);
  }

  Map<String, dynamic> _collect() => {
        ...?svc.store.get(widget.id)?.data,
        'title': _title.text,
        'body': _body.text,
        'kind': _kind,
        ..._meta.collect(),
      };

  Future<void> _save(Map<String, dynamic> d) async {
    final cur = svc.store.get(widget.id);
    if (cur == null || cur.deleted) return;
    await svc.store.edit(widget.id, d);
  }

  void _changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 900), () => _save(_collect()));
  }

  /// Saves at once (the app is leaving the screen or being closed).
  Future<void> _saveNow() async {
    _debounce?.cancel();
    await _save(_collect());
  }

  @override
  void dispose() {
    stopSaving(this);
    _debounce?.cancel();
    final d = _collect();
    final id = widget.id;
    _save(d).then((_) => svc.store.discardIfEmpty(id));
    editorClosed(id);
    _title.dispose();
    _body.dispose();
    _meta.dispose();
    super.dispose();
  }

  void _askClaude() {
    if (_body.text.trim().isEmpty) {
      toast(context, 'Write something first.');
      return;
    }
    askClaudeAbout(
      context,
      title: 'Ask Claude about this piece',
      material: 'Kind: $_kind\n\n${_body.text}',
      uses: [
        (
          'Use as my text (the original stays in history)',
          (t) {
            setState(() => _body.text = t);
            _save(_collect());
          }
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = wordCount(_body.text);
    return Scaffold(
      appBar: AppBar(title: Text(_kind), actions: editorActions(context, widget.id)),
      body: SafeArea(
        top: false,
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 40), children: [
          DotChoice<String>(
            options: kinds,
            selected: _kind,
            onChanged: (k) {
              setState(() => _kind = k ?? _kind);
              _changed();
            },
          ),
          TextField(
            controller: _title,
            onChanged: (_) => _changed(),
            style: Theme.of(context).textTheme.headlineSmall,
            decoration: const InputDecoration(hintText: 'Title', filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none),
          ),
          TextField(
            controller: _body,
            onChanged: (_) {
              setState(() {});
              _changed();
            },
            maxLines: null,
            minLines: 12,
            keyboardType: TextInputType.multiline,
            style: const TextStyle(fontSize: 18, height: 1.6),
            decoration: const InputDecoration(hintText: 'Start anywhere.', filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none),
          ),
          Text('$words words · ${clock(words / 2.4)} read aloud', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(onPressed: _askClaude, icon: const Icon(Icons.auto_awesome_outlined, size: 18), label: const Text('Ask Claude')),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => BeatsPage(text: _body.text))),
            icon: const Icon(Icons.movie_outlined),
            label: const Text('Reel beats and teleprompter'),
          ),
          MetaFields(controller: _meta, onChanged: _changed),
          ConnectionsSection(id: widget.id),
        ]),
      ),
    );
  }
}

class BeatsPage extends StatefulWidget {
  const BeatsPage({super.key, required this.text});
  final String text;

  @override
  State<BeatsPage> createState() => _BeatsPageState();
}

class _BeatsPageState extends State<BeatsPage> {
  double _pace = 2.4;

  @override
  Widget build(BuildContext context) {
    final beats = splitBeats(widget.text, wordsPerSecond: _pace);
    final total = beats.fold<double>(0, (a, b) => a + b.duration);
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Reel beats')),
      body: SafeArea(
        top: false,
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 40), children: [
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(clock(total), style: Theme.of(context).textTheme.displaySmall),
            const SizedBox(width: 12),
            Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(reelFit(total), style: TextStyle(color: total > 90 ? cs.error : cs.onSurfaceVariant))),
          ]),
          const SizedBox(height: 8),
          Text('Narration pace · ${_pace.toStringAsFixed(1)} words a second', style: TextStyle(color: cs.onSurfaceVariant)),
          Slider.adaptive(value: _pace, min: 1.8, max: 3.2, divisions: 14, onChanged: (v) => setState(() => _pace = v)),
          FilledButton.icon(
            onPressed: beats.isEmpty ? null : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TeleprompterPage(beats: beats))),
            icon: const Icon(Icons.slideshow_outlined),
            label: const Text('Open teleprompter'),
          ),
          const SizedBox(height: 12),
          for (final b in beats)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 64, child: Text(clock(b.start), style: Theme.of(context).textTheme.titleLarge)),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(b.text, style: const TextStyle(fontSize: 16, height: 1.45)),
                    Text('${b.duration.toStringAsFixed(1)}s', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
                  ]),
                ),
              ]),
            ),
        ]),
      ),
    );
  }
}

class TeleprompterPage extends StatefulWidget {
  const TeleprompterPage({super.key, required this.beats});
  final List<Beat> beats;

  @override
  State<TeleprompterPage> createState() => _TeleprompterPageState();
}

class _TeleprompterPageState extends State<TeleprompterPage> {
  late final List<GlobalKey> _keys = List.generate(widget.beats.length, (_) => GlobalKey());
  int _i = -1;
  bool _running = false;
  double _speed = 1;
  Timer? _t;

  void _step() {
    if (!mounted) return;
    if (_i + 1 >= widget.beats.length) {
      setState(() => _running = false);
      return;
    }
    setState(() => _i++);
    final ctx = _keys[_i].currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx, alignment: 0.4, duration: const Duration(milliseconds: 400));
    }
    _t = Timer(Duration(milliseconds: (widget.beats[_i].duration * 1000 / _speed).round()), _step);
  }

  void _toggle() {
    if (_running) {
      _t?.cancel();
      setState(() => _running = false);
      return;
    }
    if (_i + 1 >= widget.beats.length) _i = -1;
    setState(() => _running = true);
    _step();
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: const Text('Teleprompter')),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView(padding: EdgeInsets.fromLTRB(24, h * 0.3, 24, h * 0.5), children: [
              for (var i = 0; i < widget.beats.length; i++)
                Padding(
                  key: _keys[i],
                  padding: const EdgeInsets.only(bottom: 24),
                  child: Text(
                    widget.beats[i].text,
                    style: TextStyle(
                      fontSize: 32,
                      height: 1.3,
                      color: i == _i ? Colors.white : (i < _i ? const Color(0xFF7A7A82) : const Color(0xFF45454B)),
                    ),
                  ),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton(color: Colors.white, onPressed: () => setState(() => _speed = (_speed - 0.1).clamp(0.6, 1.6)), icon: const Icon(Icons.remove)),
              Text('${_speed.toStringAsFixed(1)}×', style: const TextStyle(color: Colors.white)),
              IconButton(color: Colors.white, onPressed: () => setState(() => _speed = (_speed + 0.1).clamp(0.6, 1.6)), icon: const Icon(Icons.add)),
              const SizedBox(width: 16),
              FilledButton(onPressed: _toggle, child: Text(_running ? 'Pause' : (_i < 0 ? 'Start' : 'Resume'))),
            ]),
          ),
        ]),
      ),
    );
  }
}

// ============================================================== Voice Studio

/// Records only while the person holds the screen's record control: no
/// background recording, ever.
class VoiceBody extends StatefulWidget {
  const VoiceBody({super.key});

  @override
  State<VoiceBody> createState() => _VoiceBodyState();
}

class _VoiceBodyState extends State<VoiceBody> with WidgetsBindingObserver {
  final AudioRecorder _rec = AudioRecorder();
  String? _recId;
  final AudioPlayer _player = AudioPlayer();
  final SpeechToText _stt = SpeechToText();
  bool _recording = false;
  bool _paused = false;
  DateTime? _startedAt;
  DateTime? _pausedAt;
  int _pausedMs = 0;
  String? _name;
  Timer? _tick;
  double _level = 0;
  StreamSubscription<Amplitude>? _amp;
  StreamSubscription<PlayerState>? _state;
  String? _playing;
  bool _sttReady = false;
  bool _listening = false;
  String _live = '';
  String _final = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _state = _player.playerStateStream.listen((s) {
      if (s.processingState == ProcessingState.completed && mounted) {
        setState(() => _playing = null);
        _player.stop();
      }
    });
  }

  /// Android gives an app in the background only silence from the
  /// microphone, so a recording ends (and is saved) when EIDOS is left.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_recording && (state == AppLifecycleState.paused || state == AppLifecycleState.hidden)) _stop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    _amp?.cancel();
    _state?.cancel();
    if (_recording) {
      // Leaving the Voice screen keeps what was recorded.
      final id = _recId;
      final ms = _elapsed;
      _rec.stop().whenComplete(() {
        if (id != null && svc.store.get(id) != null) svc.store.patch(id, {'durationMs': ms, 'recording': false});
      });
    }
    if (_listening) _stt.stop();
    _rec.dispose();
    _player.dispose();
    super.dispose();
  }

  int get _elapsed {
    if (_startedAt == null) return 0;
    final end = _paused && _pausedAt != null ? _pausedAt! : DateTime.now();
    return end.difference(_startedAt!).inMilliseconds - _pausedMs;
  }

  Future<void> _toggleRecord() async {
    if (_recording) return _stop();
    if (_listening) return;
    try {
      if (!await _rec.hasPermission()) {
        if (mounted) toast(context, 'Microphone access is off. Turn it on for EIDOS in Settings.');
        return;
      }
      await _player.stop();
      // On Android, ADTS AAC: a recording cut short (the phone closing EIDOS)
      // still plays up to where it stopped.
      final ext = Platform.isAndroid ? 'aac' : 'm4a';
      _name = Media.newName(ext);
      await _rec.start(
        RecordConfig(encoder: Platform.isAndroid ? AudioEncoder.aacAdts : AudioEncoder.aacLc, bitRate: 128000, sampleRate: 44100),
        path: Media.file(_name!).path,
      );
      // Saved from the first second, so nothing is lost if the app is closed.
      final r = await svc.store.create(
        RecType.voice,
        {'title': 'Voice · ${fmtWhen(DateTime.now())}', 'durationMs': 0, 'ext': ext, 'text': '', 'tags': <String>[], 'recording': true},
        media: _name,
      );
      _recId = r.id;
      _amp = _rec.onAmplitudeChanged(const Duration(milliseconds: 120)).listen((a) {
        if (mounted) setState(() => _level = ((a.current + 50) / 50).clamp(0.0, 1.0));
      });
      _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
        if (mounted) setState(() {});
      });
      setState(() {
        _recording = true;
        _paused = false;
        _pausedMs = 0;
        _playing = null;
        _startedAt = DateTime.now();
      });
    } catch (e) {
      if (mounted) toast(context, 'Could not start recording.');
    }
  }

  Future<void> _togglePause() async {
    if (!_recording) return;
    try {
      if (_paused) {
        await _rec.resume();
        _pausedMs += DateTime.now().difference(_pausedAt ?? DateTime.now()).inMilliseconds;
        setState(() => _paused = false);
      } else {
        await _rec.pause();
        setState(() {
          _paused = true;
          _pausedAt = DateTime.now();
          _level = 0;
        });
      }
    } catch (_) {
      if (mounted) toast(context, 'Pausing is not supported on this device.');
    }
  }

  Future<void> _stop() async {
    _tick?.cancel();
    await _amp?.cancel();
    _amp = null;
    final ms = _elapsed;
    String? out;
    try {
      out = await _rec.stop();
    } catch (_) {}
    setState(() {
      _recording = false;
      _paused = false;
      _level = 0;
    });
    final name = out != null ? p.basename(out) : _name;
    final id = _recId;
    _recId = null;
    if (name == null || !Media.file(name).existsSync()) {
      if (id != null) await svc.store.purge(id);
      return;
    }
    if (id != null && svc.store.get(id) != null) {
      await svc.store.patch(id, {'durationMs': ms, 'recording': false});
    } else {
      await svc.store.create(
        RecType.voice,
        {'title': 'Voice · ${fmtWhen(DateTime.now())}', 'durationMs': ms, 'ext': Media.extOf(name), 'text': '', 'tags': <String>[]},
        media: name,
      );
    }
  }

  // Speak a note: live transcription by the phone's own speech service.
  Future<void> _toggleSpeak() async {
    if (_listening) {
      await _stt.stop();
      await _finishSpeak();
      return;
    }
    if (_recording) return;
    try {
      if (!_sttReady) {
        _sttReady = await _stt.initialize(
          onStatus: (s) {
            if ((s == 'done' || s == 'notListening') && _listening) _finishSpeak();
          },
          onError: (_) {
            if (_listening) _finishSpeak();
          },
        );
      }
      if (!_sttReady) {
        if (mounted) toast(context, 'Speech recognition is not available on this device.');
        return;
      }
      setState(() {
        _listening = true;
        _live = '';
        _final = '';
      });
      await _stt.listen(
        onResult: _onSpeech,
        listenOptions: SpeechListenOptions(
          partialResults: true,
          listenMode: ListenMode.dictation,
          listenFor: const Duration(minutes: 5),
          pauseFor: const Duration(seconds: 8),
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(() => _listening = false);
        toast(context, 'Could not start listening.');
      }
    }
  }

  void _onSpeech(SpeechRecognitionResult r) {
    if (!mounted) return;
    setState(() => _live = r.recognizedWords);
    if (r.finalResult) _final = r.recognizedWords;
  }

  Future<void> _finishSpeak() async {
    if (!_listening) return;
    final text = (_final.isNotEmpty ? _final : _live).trim();
    if (mounted) setState(() => _listening = false);
    if (text.isEmpty) return;
    await svc.store.create(RecType.voice, {'title': 'Spoken · ${fmtWhen(DateTime.now())}', 'text': text, 'tags': <String>[], 'spoken': true});
    if (mounted) {
      setState(() => _live = '');
      toast(context, 'Voice note saved.');
    }
  }

  Future<void> _play(Rec r) async {
    if (_playing == r.id) {
      await _player.stop();
      setState(() => _playing = null);
      return;
    }
    try {
      final f = await svc.sync.fetchMedia(r);
      if (f == null) {
        if (mounted) toast(context, 'This recording is not on this device yet.');
        return;
      }
      await _player.setFilePath(f.path);
      setState(() => _playing = r.id);
      _player.play();
    } catch (e) {
      if (mounted) toast(context, 'Cannot play this recording.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return StoreBuilder(builder: (c) {
      final list = svc.store.list(RecType.voice)..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      final active = _recording ? (_paused ? cs.secondary : cs.error) : cs.primary;
      return ListView(padding: const EdgeInsets.only(bottom: 40), children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Panel(
            child: Column(children: [
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Pressable(
                  key: const Key('voice-record'),
                  label: _recording ? 'Stop recording' : 'Start recording',
                  scale: 0.92,
                  onTap: _toggleRecord,
                  child: AnimatedContainer(
                    duration: kCalm,
                    curve: kEase,
                    width: 88,
                    height: 88,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: active.withValues(alpha: 0.16),
                      boxShadow: [BoxShadow(color: active.withValues(alpha: 0.10), spreadRadius: _recording && !_paused ? 4 + _level * 12 : 0)],
                    ),
                    child: Icon(_recording ? Icons.stop_rounded : Icons.mic_none_rounded, size: 38, color: active),
                  ),
                ),
                AnimatedSize(
                  duration: kCalm,
                  curve: kEase,
                  child: _recording
                      ? Padding(
                          padding: const EdgeInsets.only(left: 18),
                          child: Pressable(
                            label: _paused ? 'Resume' : 'Pause',
                            onTap: _togglePause,
                            child: Container(
                              width: 56,
                              height: 56,
                              decoration: BoxDecoration(shape: BoxShape.circle, color: cs.surfaceContainerHighest),
                              child: Icon(_paused ? Icons.play_arrow_rounded : Icons.pause_rounded, color: cs.onSurface),
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ]),
              const SizedBox(height: 14),
              Text(
                _recording ? '${_paused ? 'Paused · ' : ''}${fmtDuration(_elapsed)}' : (_listening ? 'Listening…' : 'Tap to record'),
                style: Theme.of(c).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              if (_listening || _live.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(_live.isEmpty ? '…' : _live, style: const TextStyle(fontSize: 17, height: 1.5)),
                ),
              const SizedBox(height: 8),
              TextButton.icon(
                key: const Key('voice-speak'),
                onPressed: _recording ? null : _toggleSpeak,
                icon: Icon(_listening ? Icons.stop_rounded : Icons.record_voice_over_outlined, size: 18),
                label: Text(_listening ? 'Stop and save' : 'Speak a note instead'),
              ),
              Text(
                'Recordings are AAC (.m4a) and play on iPhone and Android alike. Spoken notes are transcribed by your phone\'s '
                'own speech service and keep only the text.',
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5, height: 1.4),
              ),
            ]),
          ),
        ),
        if (list.isEmpty) const EmptyHint(icon: Icons.graphic_eq, title: 'No voice notes yet', text: 'Narrations, ideas, hums. Say it before it is gone.'),
        for (final r in list)
          RecTile(
            rec: r,
            leading: r.media == null
                ? const Icon(Icons.notes)
                : IconButton(
                    tooltip: _playing == r.id ? 'Stop' : 'Play',
                    icon: Icon(_playing == r.id ? Icons.stop_circle_outlined : Icons.play_circle_outline),
                    onPressed: () => _play(r),
                  ),
            subtitle: [
              if (r.media != null) fmtDuration((r.data['durationMs'] as num?)?.toInt() ?? 0) else 'Spoken',
              fmtWhen(r.created),
              if ('${r.data['text'] ?? ''}'.trim().isNotEmpty) '${r.data['text']}'.trim(),
            ].join(' · '),
          ),
      ]);
    });
  }
}

/// One voice note: playback, transcript, summary and tasks.
class VoiceEditor extends StatefulWidget {
  const VoiceEditor({super.key, required this.id});
  final String id;

  @override
  State<VoiceEditor> createState() => _VoiceEditorState();
}

class _VoiceEditorState extends State<VoiceEditor> {
  late final TextEditingController _title;
  late final TextEditingController _text;
  late final MetaController _meta;
  final AudioPlayer _player = AudioPlayer();
  StreamSubscription<PlayerState>? _state;
  Timer? _debounce;
  bool _playing = false;

  @override
  void initState() {
    super.initState();
    keepSaving(this, _saveNow);
    final r = svc.store.get(widget.id)!;
    _title = TextEditingController(text: r.title);
    _text = TextEditingController(text: '${r.data['text'] ?? ''}');
    _meta = MetaController(r);
    editorOpened(widget.id);
    _state = _player.playerStateStream.listen((s) {
      if (!mounted) return;
      if (s.processingState == ProcessingState.completed) _player.stop();
      setState(() => _playing = s.playing && s.processingState != ProcessingState.completed);
    });
  }

  Map<String, dynamic> _collect() => {...?svc.store.get(widget.id)?.data, 'title': _title.text, 'text': _text.text, ..._meta.collect()};

  Future<void> _save(Map<String, dynamic> d) async {
    final cur = svc.store.get(widget.id);
    if (cur == null || cur.deleted) return;
    await svc.store.edit(widget.id, d);
  }

  void _changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 900), () => _save(_collect()));
  }

  /// Saves at once (the app is leaving the screen or being closed).
  Future<void> _saveNow() async {
    _debounce?.cancel();
    await _save(_collect());
  }

  @override
  void dispose() {
    stopSaving(this);
    _debounce?.cancel();
    _save(_collect());
    editorClosed(widget.id);
    _state?.cancel();
    _player.dispose();
    _title.dispose();
    _text.dispose();
    _meta.dispose();
    super.dispose();
  }

  Future<void> _togglePlay() async {
    if (_playing) {
      await _player.pause();
      return;
    }
    final r = svc.store.get(widget.id);
    if (r == null) return;
    try {
      if (_player.audioSource == null) {
        final f = await svc.sync.fetchMedia(r);
        if (f == null) {
          if (mounted) toast(context, 'This recording is not on this device yet.');
          return;
        }
        await _player.setFilePath(f.path);
      }
      _player.play();
    } catch (_) {
      if (mounted) toast(context, 'Cannot play this recording.');
    }
  }

  Future<void> _addToJournal() async {
    await _save(_collect());
    final key = dayKey(DateTime.now());
    final existing = svc.store.list(RecType.journal).where((r) => r.data['date'] == key);
    final j = existing.isNotEmpty ? existing.first : await svc.store.create(RecType.journal, newJournalData(key));
    final att = <String>{...((j.data['attachments'] as List?) ?? const []).map((e) => '$e'), widget.id}.toList();
    await svc.store.patch(j.id, {'attachments': att}, reason: 'attach');
    if (mounted) toast(context, "Attached to today's journal page.");
  }

  Future<void> _addTasks(String t) async {
    final project = svc.store.get(widget.id)?.project;
    var n = 0;
    for (final line in t.split('\n')) {
      final m = RegExp(r'^\s*[-•*]\s+(.+)$').firstMatch(line);
      if (m == null) continue;
      final title = m.group(1)!.trim();
      await svc.store.create(RecType.task, {
        'title': title.length > 140 ? title.substring(0, 140) : title,
        'notes': '',
        'due': null,
        'remind': false,
        'priority': 'normal',
        'repeat': 'none',
        'subtasks': <Map<String, dynamic>>[],
        'project': project,
        'done': false,
        'source': {'from': widget.id, 'by': 'claude'},
      });
      n++;
    }
    if (mounted) toast(context, n == 0 ? 'No lines starting with "-" to add.' : 'Added $n ${n == 1 ? 'task' : 'tasks'}.');
  }

  void _askClaude() {
    if (_text.text.trim().isEmpty) {
      toast(context, 'Add a transcript first.');
      return;
    }
    askClaudeAbout(
      context,
      title: 'Ask Claude about this voice note',
      material: _text.text,
      uses: [('Add lines starting with "-" as tasks', _addTasks)],
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = svc.store.get(widget.id);
    final cs = Theme.of(context).colorScheme;
    final hasAudio = r?.media != null || r?.remoteMedia != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Voice note'), actions: editorActions(context, widget.id)),
      body: SafeArea(
        top: false,
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 40), children: [
          TextField(
            controller: _title,
            onChanged: (_) => _changed(),
            style: Theme.of(context).textTheme.headlineSmall,
            decoration: const InputDecoration(hintText: 'Title', filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none),
          ),
          Text(
            [if (r != null) fmtWhen(r.created), hasAudio ? 'original recording kept' : 'spoken note'].join(' · '),
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13.5),
          ),
          if (hasAudio) ...[
            const SizedBox(height: 12),
            Row(children: [
              Pressable(
                label: _playing ? 'Pause' : 'Play',
                onTap: _togglePlay,
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: cs.primary.withValues(alpha: 0.16)),
                  child: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: cs.primary),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: StreamBuilder<Duration>(
                  stream: _player.positionStream,
                  builder: (c, snap) {
                    final pos = snap.data ?? Duration.zero;
                    final dur = _player.duration ?? Duration(milliseconds: ((r?.data['durationMs'] as num?) ?? 0).toInt());
                    final max = dur.inMilliseconds <= 0 ? 1.0 : dur.inMilliseconds.toDouble();
                    return Slider(
                      value: pos.inMilliseconds.clamp(0, max.toInt()).toDouble(),
                      max: max,
                      onChanged: (v) => _player.seek(Duration(milliseconds: v.round())),
                    );
                  },
                ),
              ),
            ]),
          ],
          const SizedBox(height: 14),
          Text('Transcript', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13.5)),
          TextField(
            controller: _text,
            onChanged: (_) => _changed(),
            maxLines: null,
            minLines: 5,
            keyboardType: TextInputType.multiline,
            style: const TextStyle(fontSize: 17, height: 1.55),
            decoration: InputDecoration(
              hintText: hasAudio ? 'Type it, or use your keyboard\'s microphone while it plays.' : '',
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
            ),
          ),
          Wrap(spacing: 10, runSpacing: 10, children: [
            OutlinedButton.icon(onPressed: _askClaude, icon: const Icon(Icons.auto_awesome_outlined, size: 18), label: const Text('Ask Claude')),
            OutlinedButton.icon(onPressed: _addToJournal, icon: const Icon(Icons.menu_book_outlined, size: 18), label: const Text("Add to today's journal")),
          ]),
          MetaFields(controller: _meta, onChanged: _changed),
          ConnectionsSection(id: widget.id),
        ]),
      ),
    );
  }
}

// ===================================================================== SOUND

/// One player for SOUND, shared by the library and playlists, so music keeps
/// going while the person moves around EIDOS.
class SoundPlayer extends ChangeNotifier {
  SoundPlayer._() {
    _sub = player.playerStateStream.listen((s) {
      if (s.processingState == ProcessingState.completed) _ended();
      notifyListeners();
    });
  }

  static SoundPlayer? _i;
  static SoundPlayer get I => _i ??= SoundPlayer._();

  final AudioPlayer player = AudioPlayer();
  // ignore: unused_field
  StreamSubscription<PlayerState>? _sub;
  String? current;
  List<String> queue = <String>[];
  bool shuffle = false;

  /// off | all | one
  String repeat = 'off';

  bool get playing => player.playing;

  /// Plays a track. Returns a message for the person when it cannot.
  Future<String?> play(String id, {List<String>? queue}) async {
    if (queue != null) this.queue = queue;
    final r = svc.store.get(id);
    if (r == null) return 'That track is gone.';
    try {
      final f = await svc.sync.fetchMedia(r);
      if (f == null) return 'This track is not on this device yet.';
      await player.setFilePath(f.path);
      current = id;
      notifyListeners();
      player.play();
      await svc.store.patch(
        id,
        {'plays': ((r.data['plays'] as num?) ?? 0).toInt() + 1, 'lastPlayed': DateTime.now().millisecondsSinceEpoch},
        reason: 'meta',
        keepHistory: false,
      );
      return null;
    } catch (_) {
      return 'Cannot play this file.';
    }
  }

  Future<void> toggle() async => player.playing ? player.pause() : player.play();

  Future<void> next() async {
    if (current == null || queue.isEmpty) return;
    var i = queue.indexOf(current!);
    if (shuffle && queue.length > 1) {
      var j = i;
      final rnd = math.Random();
      while (j == i) {
        j = rnd.nextInt(queue.length);
      }
      i = j;
    } else {
      i++;
    }
    if (i >= queue.length) {
      if (repeat != 'all') {
        await player.stop();
        notifyListeners();
        return;
      }
      i = 0;
    }
    await play(queue[i]);
  }

  Future<void> previous() async {
    if (player.position > const Duration(seconds: 3) || current == null) {
      await player.seek(Duration.zero);
      return;
    }
    final i = queue.indexOf(current!);
    if (i > 0) await play(queue[i - 1]);
  }

  void _ended() {
    if (repeat == 'one') {
      player.seek(Duration.zero);
      player.play();
    } else {
      next();
    }
  }

  void cycleRepeat() {
    repeat = switch (repeat) { 'off' => 'all', 'all' => 'one', _ => 'off' };
    notifyListeners();
  }

  void toggleShuffle() {
    shuffle = !shuffle;
    notifyListeners();
  }
}

const _soundSegments = ['Tracks', 'Artists', 'Albums', 'Playlists', 'Favorites', 'Recent'];

class SoundBody extends StatefulWidget {
  const SoundBody({super.key});

  @override
  State<SoundBody> createState() => _SoundBodyState();
}

class _SoundBodyState extends State<SoundBody> {
  int _seg = 0;
  (String, String)? _group;

  SoundPlayer get _p => SoundPlayer.I;

  Future<void> _import() async {
    try {
      final res = await FilePicker.platform.pickFiles(type: FileType.audio, allowMultiple: true);
      if (res == null) return;
      var n = 0;
      for (final f in res.files) {
        final path = f.path;
        if (path == null) continue;
        final name = await Media.adopt(path);
        final base = p.basenameWithoutExtension(f.name);
        final parts = base.split(' - ');
        await svc.store.create(
          RecType.track,
          {
            'title': (parts.length > 1 ? parts.sublist(1).join(' - ') : base).trim(),
            'artist': parts.length > 1 ? parts.first.trim() : '',
            'album': '',
            'mood': '',
            'favorite': false,
            'plays': 0,
            'ext': Media.extOf(name),
          },
          media: name,
        );
        n++;
      }
      if (mounted && n > 0) toast(context, 'Added $n ${n == 1 ? 'track' : 'tracks'}.');
    } catch (e) {
      if (mounted) toast(context, 'Could not import audio.');
    }
  }

  Future<void> _play(String id, List<Rec> list) async {
    final msg = await _p.play(id, queue: list.map((r) => r.id).toList());
    if (msg != null && mounted) toast(context, msg);
  }

  Future<void> _aiPlaylist() async {
    final tracks = svc.store.list(RecType.track);
    if (tracks.length < 3) {
      toast(context, 'Add a few tracks first. Claude only uses music you actually have.');
      return;
    }
    final want = await askText(context, 'What kind of playlist?', hint: 'Rain and late-night writing');
    if (want == null || !mounted) return;
    final catalog = [
      for (final t in tracks.take(200))
        {'id': t.id, 'title': t.title, 'artist': '${t.data['artist'] ?? ''}', 'mood': '${t.data['mood'] ?? ''}', 'plays': t.data['plays'] ?? 0},
    ];
    toast(context, 'Asking Claude…');
    try {
      final raw = await svc.claude.ask(
        system: 'Build a playlist ONLY from tracks in CATALOG. Return ONLY JSON: {"title": "...", "note": one sentence, '
            '"tracks": [ids in order]}. Never add anything that is not in CATALOG.',
        turns: [ChatTurn('user', 'REQUEST: ${want.trim().isEmpty ? 'something for tonight' : want}\nCATALOG: ${jsonEncode(catalog)}')],
        maxTokens: 600,
        withIdentity: false,
      );
      final a = raw.indexOf('{');
      final b = raw.lastIndexOf('}');
      final j = a < 0 || b <= a ? null : jsonDecode(raw.substring(a, b + 1));
      final ids = tracks.map((t) => t.id).toSet();
      final picked = j is Map && j['tracks'] is List ? [for (final x in j['tracks'] as List) if (ids.contains('$x')) '$x'] : <String>[];
      if (picked.isEmpty) {
        if (mounted) toast(context, 'Claude could not match your library.');
        return;
      }
      final title = j is Map && j['title'] is String ? j['title'] as String : 'For you';
      final r = await svc.store.create(RecType.playlist, {
        'title': title.length > 60 ? title.substring(0, 60) : title,
        'note': j is Map && j['note'] is String ? j['note'] : '',
        'tracks': picked,
        'byClaude': true,
      });
      if (mounted) await openRec(context, r);
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
  }

  Future<void> _edit(Rec r) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _TrackSheet(rec: r),
      );

  Widget _trackRow(Rec r, List<Rec> list) {
    final cs = Theme.of(context).colorScheme;
    final now = _p.current == r.id;
    return QuietTile(
      leading: Icon(now && _p.playing ? Icons.graphic_eq : Icons.music_note_outlined, color: now ? cs.primary : null),
      title: r.displayTitle,
      subtitle: [
        if ('${r.data['artist'] ?? ''}'.isNotEmpty) '${r.data['artist']}',
        if ('${r.data['album'] ?? ''}'.isNotEmpty) '${r.data['album']}',
        if (r.favorite) '★',
        if (r.media == null || !File(Media.file(r.media!).path).existsSync()) 'in the cloud',
      ].join(' · '),
      onTap: () => _play(r.id, list),
      trailing: IconButton(tooltip: 'Track details', icon: const Icon(Icons.more_horiz), onPressed: () => _edit(r)),
    );
  }

  Widget _nowPlaying(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    final now = _p.current == null ? null : svc.store.get(_p.current!);
    if (now == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Now playing', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5)),
          const SizedBox(height: 4),
          Text(now.displayTitle, style: Theme.of(c).textTheme.titleLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
          if ('${now.data['artist'] ?? ''}'.isNotEmpty) Text('${now.data['artist']}', style: TextStyle(color: cs.onSurfaceVariant)),
          StreamBuilder<Duration>(
            stream: _p.player.positionStream,
            builder: (c, snap) {
              final pos = snap.data ?? Duration.zero;
              final dur = _p.player.duration ?? Duration.zero;
              final max = dur.inMilliseconds <= 0 ? 1.0 : dur.inMilliseconds.toDouble();
              return Column(children: [
                Slider(value: pos.inMilliseconds.clamp(0, max.toInt()).toDouble(), max: max, onChanged: (v) => _p.player.seek(Duration(milliseconds: v.round()))),
                Row(children: [
                  Text(fmtDuration(pos.inMilliseconds), style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5)),
                  const Spacer(),
                  Text(fmtDuration(dur.inMilliseconds), style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5)),
                ]),
              ]);
            },
          ),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconButton(tooltip: 'Shuffle', icon: Icon(Icons.shuffle, color: _p.shuffle ? cs.primary : cs.onSurfaceVariant), onPressed: _p.toggleShuffle),
            IconButton(tooltip: 'Previous', icon: const Icon(Icons.skip_previous_rounded), onPressed: _p.previous),
            Pressable(
              label: _p.playing ? 'Pause' : 'Play',
              onTap: _p.toggle,
              child: Container(
                width: 60,
                height: 60,
                margin: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(shape: BoxShape.circle, color: cs.primary.withValues(alpha: 0.16)),
                child: Icon(_p.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 32, color: cs.primary),
              ),
            ),
            IconButton(tooltip: 'Next', icon: const Icon(Icons.skip_next_rounded), onPressed: _p.next),
            IconButton(
              tooltip: 'Repeat: ${_p.repeat}',
              icon: Icon(_p.repeat == 'one' ? Icons.repeat_one : Icons.repeat, color: _p.repeat == 'off' ? cs.onSurfaceVariant : cs.primary),
              onPressed: _p.cycleRepeat,
            ),
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([svc.store, _p]),
      builder: (c, _) {
        final tracks = svc.store.list(RecType.track)..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
        final seg = _soundSegments[_seg];
        final children = <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: DotTabs(
              labels: _soundSegments,
              selected: _seg,
              keyPrefix: 'seg-SOUND',
              onChanged: (i) => setState(() {
                _seg = i;
                _group = null;
              }),
            ),
          ),
          ActionRow(children: [
              FilledButton.icon(onPressed: _import, icon: const Icon(Icons.add, size: 20), label: const Text('Add music')),
              if (seg == 'Playlists') ...[
                OutlinedButton(
                  onPressed: () async {
                    final r = await svc.store.create(RecType.playlist, {'title': 'New playlist', 'tracks': <String>[], 'note': ''});
                    if (c.mounted) await openRec(c, r);
                  },
                  child: const Text('New playlist'),
                ),
                OutlinedButton(onPressed: _aiPlaylist, child: const Text('Ask Claude')),
              ],
            ]),
          _nowPlaying(c),
        ];
        switch (seg) {
          case 'Artists':
          case 'Albums':
            final key = seg == 'Artists' ? 'artist' : 'album';
            if (_group != null && _group!.$1 == key) {
              final l = tracks.where((t) => ('${t.data[key] ?? ''}'.isEmpty ? 'Unknown' : '${t.data[key]}') == _group!.$2).toList();
              children
                ..add(QuietTile(leading: const Icon(Icons.chevron_left), title: _group!.$2, subtitle: seg, onTap: () => setState(() => _group = null)))
                ..addAll(l.map((t) => _trackRow(t, l)));
            } else {
              final groups = <String, int>{};
              for (final t in tracks) {
                final g = '${t.data[key] ?? ''}'.isEmpty ? 'Unknown' : '${t.data[key]}';
                groups[g] = (groups[g] ?? 0) + 1;
              }
              final names = groups.keys.toList()..sort();
              for (final g in names) {
                children.add(QuietTile(
                  leading: Icon(seg == 'Artists' ? Icons.person_outline : Icons.album_outlined),
                  title: g,
                  subtitle: '${groups[g]} tracks',
                  onTap: () => setState(() => _group = (key, g)),
                ));
              }
            }
          case 'Playlists':
            final pls = svc.store.list(RecType.playlist);
            if (pls.isEmpty) {
              children.add(const EmptyHint(icon: Icons.queue_music, title: 'No playlists yet', text: 'Make one, or ask Claude to build one from your own library.'));
            }
            for (final pl in pls) {
              final n = ((pl.data['tracks'] as List?) ?? const []).where((id) => svc.store.get('$id') != null).length;
              children.add(RecTile(rec: pl, leading: const Icon(Icons.queue_music), subtitle: '$n tracks${pl.data['byClaude'] == true ? ' · by Claude' : ''}'));
            }
          case 'Favorites':
            final l = tracks.where((t) => t.favorite).toList();
            if (l.isEmpty) children.add(const EmptyHint(icon: Icons.star_outline_rounded, title: 'No favorites yet', text: 'Star a track from its details.'));
            children.addAll(l.map((t) => _trackRow(t, l)));
          case 'Recent':
            final l = tracks.where((t) => t.data['lastPlayed'] is num).toList()
              ..sort((a, b) => (b.data['lastPlayed'] as num).compareTo(a.data['lastPlayed'] as num));
            if (l.isEmpty) children.add(const EmptyHint(icon: Icons.history, title: 'Nothing played yet', text: 'What you play here shows up here.'));
            children.addAll(l.take(40).map((t) => _trackRow(t, l)));
          default:
            if (tracks.isEmpty) {
              children.add(const EmptyHint(
                icon: Icons.album_outlined,
                title: 'SOUND',
                text: 'Your own music files, on this phone and synced to your other devices. Name files "Artist - Title" to fill in the artist.',
              ));
            }
            children.addAll(tracks.map((t) => _trackRow(t, tracks)));
        }
        return ListView(padding: const EdgeInsets.only(bottom: 40), children: children);
      },
    );
  }
}

class _TrackSheet extends StatefulWidget {
  const _TrackSheet({required this.rec});
  final Rec rec;

  @override
  State<_TrackSheet> createState() => _TrackSheetState();
}

class _TrackSheetState extends State<_TrackSheet> {
  late final _title = TextEditingController(text: widget.rec.title);
  late final _artist = TextEditingController(text: '${widget.rec.data['artist'] ?? ''}');
  late final _album = TextEditingController(text: '${widget.rec.data['album'] ?? ''}');
  late final _mood = TextEditingController(text: '${widget.rec.data['mood'] ?? ''}');
  late bool _fav = widget.rec.favorite;

  @override
  void dispose() {
    _title.dispose();
    _artist.dispose();
    _album.dispose();
    _mood.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.rec;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
        Text('Track', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        TextField(controller: _title, decoration: const InputDecoration(hintText: 'Title')),
        const SizedBox(height: 8),
        TextField(controller: _artist, decoration: const InputDecoration(hintText: 'Artist')),
        const SizedBox(height: 8),
        TextField(controller: _album, decoration: const InputDecoration(hintText: 'Album')),
        const SizedBox(height: 8),
        TextField(controller: _mood, decoration: const InputDecoration(hintText: 'Mood (rain, focus, late night…)')),
        const SizedBox(height: 6),
        DotToggle(label: 'Favorite', value: _fav, onChanged: (v) => setState(() => _fav = v)),
        Text(
          '${((r.data['plays'] as num?) ?? 0).toInt()} plays${r.data['lastPlayed'] is num ? ' · last ${fmtWhen(DateTime.fromMillisecondsSinceEpoch((r.data['lastPlayed'] as num).toInt()))}' : ''}',
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
        ),
        const SizedBox(height: 8),
        Row(children: [
          TextButton(
            onPressed: () async {
              if (!await confirm(context, 'Move this track to trash?', 'You can restore it from You › Recovery.')) return;
              await svc.store.delete(r.id);
              if (context.mounted) Navigator.pop(context);
            },
            child: Text('Delete', style: TextStyle(color: cs.error)),
          ),
          const Spacer(),
          FilledButton(
            onPressed: () async {
              await svc.store.patch(r.id, {
                'title': _title.text.trim(),
                'artist': _artist.text.trim(),
                'album': _album.text.trim(),
                'mood': _mood.text.trim(),
                'favorite': _fav,
              });
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Save'),
          ),
        ]),
      ]),
    );
  }
}

class PlaylistPage extends StatefulWidget {
  const PlaylistPage({super.key, required this.id});
  final String id;

  @override
  State<PlaylistPage> createState() => _PlaylistPageState();
}

class _PlaylistPageState extends State<PlaylistPage> {
  late final TextEditingController _title = TextEditingController(text: svc.store.get(widget.id)?.title ?? '');

  @override
  void dispose() {
    final t = _title.text.trim();
    final cur = svc.store.get(widget.id);
    if (cur != null && !cur.deleted && t.isNotEmpty && t != cur.title) svc.store.patch(widget.id, {'title': t});
    _title.dispose();
    super.dispose();
  }

  List<String> _ids() => [for (final x in (svc.store.get(widget.id)?.data['tracks'] as List?) ?? const []) '$x'];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Playlist'), actions: editorActions(context, widget.id)),
      body: ListenableBuilder(
        listenable: Listenable.merge([svc.store, SoundPlayer.I]),
        builder: (c, _) {
          final r = svc.store.get(widget.id);
          final cs = Theme.of(c).colorScheme;
          final tracks = [for (final id in _ids()) if (svc.store.get(id) case final t? when !t.deleted) t];
          return ListView(padding: const EdgeInsets.only(bottom: 40), children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: TextField(
                controller: _title,
                style: Theme.of(c).textTheme.headlineSmall,
                decoration: const InputDecoration(hintText: 'Playlist name', filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none),
              ),
            ),
            if ('${r?.data['note'] ?? ''}'.isNotEmpty)
              Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: Text('${r!.data['note']}', style: TextStyle(color: cs.onSurfaceVariant))),
            ActionRow(children: [
              FilledButton.icon(
                onPressed: tracks.isEmpty
                    ? null
                    : () async {
                        final msg = await SoundPlayer.I.play(tracks.first.id, queue: tracks.map((t) => t.id).toList());
                        if (msg != null && c.mounted) toast(c, msg);
                      },
                icon: const Icon(Icons.play_arrow_rounded, size: 20),
                label: const Text('Play'),
              ),
              OutlinedButton(
                onPressed: () async {
                  final t = await pickItem(c, 'Add a track', types: {RecType.track});
                  if (t == null) return;
                  await svc.store.patch(widget.id, {'tracks': <String>{..._ids(), t.id}.toList()});
                },
                child: const Text('Add tracks'),
              ),
            ]),
            for (final t in tracks)
              QuietTile(
                leading: Icon(SoundPlayer.I.current == t.id && SoundPlayer.I.playing ? Icons.graphic_eq : Icons.music_note_outlined),
                title: t.displayTitle,
                subtitle: '${t.data['artist'] ?? ''}',
                onTap: () async {
                  final msg = await SoundPlayer.I.play(t.id, queue: tracks.map((x) => x.id).toList());
                  if (msg != null && c.mounted) toast(c, msg);
                },
                trailing: IconButton(
                  tooltip: 'Remove from playlist',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => svc.store.patch(widget.id, {'tracks': _ids()..remove(t.id)}),
                ),
              ),
          ]);
        },
      ),
    );
  }
}

/// Voice notes that were still recording when EIDOS was closed: keep the
/// audio that was saved, and drop entries whose file never got written.
Future<int> finishInterruptedRecordings() async {
  var kept = 0;
  for (final r in svc.store.list(RecType.voice).where((r) => r.data['recording'] == true)) {
    final f = r.media == null ? null : Media.file(r.media!);
    if (f != null && f.existsSync() && f.lengthSync() > 0) {
      await svc.store.patch(r.id, {'recording': false, 'interrupted': true});
      kept++;
    } else {
      await svc.store.purge(r.id);
    }
  }
  return kept;
}
