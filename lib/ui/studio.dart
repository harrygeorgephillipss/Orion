import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:record/record.dart';

import '../core/beats.dart';
import '../core/claude.dart';
import '../core/media.dart';
import '../core/record.dart';
import 'common.dart';
import 'settings.dart';

// ========================================================== Creative Studio

const kinds = <String>['Poem', 'Story', 'Lyrics', 'Script'];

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
            text: 'Poems, stories, lyrics and reel scripts, with Claude as an honest second reader.',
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
  String _kind = 'Poem';
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    final r = svc.store.get(widget.id)!;
    _title = TextEditingController(text: r.title);
    _body = TextEditingController(text: r.body);
    _kind = '${r.data['kind'] ?? 'Poem'}';
  }

  Map<String, dynamic> _collect() => {...?svc.store.get(widget.id)?.data, 'title': _title.text, 'body': _body.text, 'kind': _kind};

  Future<void> _save(Map<String, dynamic> d) async {
    final cur = svc.store.get(widget.id);
    if (cur == null || cur.deleted) return;
    await svc.store.edit(widget.id, d);
  }

  void _changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 900), () => _save(_collect()));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    final d = _collect();
    final id = widget.id;
    _save(d).then((_) => svc.store.discardIfEmpty(id));
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  void _reader(String action) {
    if (_body.text.trim().isEmpty) {
      toast(context, 'Write something for the reader first.');
      return;
    }
    final tighten = action == 'Tighten';
    showClaudeSheet(
      context,
      title: action,
      run: () => svc.claude.ask(
        system: '${Prompts.reader}\n\n${Prompts.actions[action]}',
        turns: [ChatTurn('user', 'Kind: $_kind\n\n${_body.text}')],
      ),
      useLabel: tighten ? 'Use this version (the old one stays in history)' : null,
      onUse: tighten
          ? (t) {
              setState(() => _body.text = t);
              _save(_collect());
            }
          : null,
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
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final k in kinds)
              ChoiceChip(
                label: Text(k),
                selected: _kind == k,
                onSelected: (_) {
                  setState(() => _kind = k);
                  _changed();
                },
              ),
          ]),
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
          const SectionTitle('Second reader'),
          Wrap(spacing: 10, runSpacing: 10, children: [
            for (final a in Prompts.actions.keys) OutlinedButton(onPressed: () => _reader(a), child: Text(a)),
          ]),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => BeatsPage(text: _body.text))),
            icon: const Icon(Icons.movie_outlined),
            label: const Text('Reel beats and teleprompter'),
          ),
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

class VoiceBody extends StatefulWidget {
  const VoiceBody({super.key});

  @override
  State<VoiceBody> createState() => _VoiceBodyState();
}

class _VoiceBodyState extends State<VoiceBody> {
  final AudioRecorder _rec = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();
  bool _recording = false;
  DateTime? _startedAt;
  String? _name;
  Timer? _tick;
  double _level = 0;
  StreamSubscription<Amplitude>? _amp;
  StreamSubscription<PlayerState>? _state;
  String? _playing;

  @override
  void initState() {
    super.initState();
    _state = _player.playerStateStream.listen((s) {
      if (s.processingState == ProcessingState.completed && mounted) {
        setState(() => _playing = null);
        _player.stop();
      }
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _amp?.cancel();
    _state?.cancel();
    _rec.dispose();
    _player.dispose();
    super.dispose();
  }

  Future<void> _toggleRecord() async {
    if (_recording) return _stop();
    try {
      if (!await _rec.hasPermission()) {
        if (mounted) toast(context, 'Microphone access is off. Turn it on for EIDOS in Settings.');
        return;
      }
      await _player.stop();
      _name = Media.newName('m4a');
      await _rec.start(
        const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 128000, sampleRate: 44100),
        path: Media.file(_name!).path,
      );
      _amp = _rec.onAmplitudeChanged(const Duration(milliseconds: 120)).listen((a) {
        if (mounted) setState(() => _level = ((a.current + 50) / 50).clamp(0.0, 1.0));
      });
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
      setState(() {
        _recording = true;
        _playing = null;
        _startedAt = DateTime.now();
      });
    } catch (e) {
      if (mounted) toast(context, 'Could not start recording.');
    }
  }

  Future<void> _stop() async {
    _tick?.cancel();
    await _amp?.cancel();
    _amp = null;
    String? out;
    try {
      out = await _rec.stop();
    } catch (_) {}
    final ms = _startedAt == null ? 0 : DateTime.now().difference(_startedAt!).inMilliseconds;
    setState(() {
      _recording = false;
      _level = 0;
    });
    final name = out != null ? p.basename(out) : _name;
    if (name == null || !Media.file(name).existsSync()) return;
    await svc.store.create(
      RecType.voice,
      {'title': 'Voice · ${fmtWhen(DateTime.now())}', 'durationMs': ms, 'ext': 'm4a', 'tags': <String>[]},
      media: name,
    );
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
    final elapsed = _startedAt == null ? 0 : DateTime.now().difference(_startedAt!).inMilliseconds;
    return StoreBuilder(builder: (c) {
      final list = svc.store.list(RecType.voice);
      return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Panel(
            child: Column(children: [
              Semantics(
                button: true,
                label: _recording ? 'Stop recording' : 'Start recording',
                child: GestureDetector(
                  onTap: _toggleRecord,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    width: 96,
                    height: 96,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _recording ? cs.error : cs.primary,
                      boxShadow: [BoxShadow(color: (_recording ? cs.error : cs.primary).withValues(alpha: 0.35), blurRadius: 10 + _level * 30)],
                    ),
                    child: Icon(_recording ? Icons.stop_rounded : Icons.mic_none_rounded, size: 44, color: cs.onPrimary),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(_recording ? fmtDuration(elapsed) : 'Tap to record', style: Theme.of(c).textTheme.titleLarge),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: _recording ? _level : 0, minHeight: 6, backgroundColor: cs.surfaceContainerHighest),
              ),
              const SizedBox(height: 8),
              Text('AAC (.m4a): plays on iPhone and Android alike.', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
            ]),
          ),
        ),
        if (list.isEmpty)
          const EmptyHint(icon: Icons.graphic_eq, title: 'No recordings yet', text: 'Narrations, ideas, hums. Say it before it is gone.'),
        for (final r in list)
          RecTile(
            rec: r,
            leading: IconButton(
              tooltip: _playing == r.id ? 'Stop' : 'Play',
              icon: Icon(_playing == r.id ? Icons.stop_circle_outlined : Icons.play_circle_outline),
              onPressed: () => _play(r),
            ),
            subtitle: '${fmtDuration((r.data['durationMs'] as num?)?.toInt() ?? 0)} · ${fmtDay(r.created)}',
            onTap: () => _play(r),
            trailing: _RecMenu(rec: r),
          ),
      ]);
    });
  }
}

/// Rename / history / delete menu for media records.
class _RecMenu extends StatelessWidget {
  const _RecMenu({required this.rec});
  final Rec rec;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      icon: Icon(isCupertino(context) ? CupertinoIcons.ellipsis : Icons.more_vert),
      onSelected: (v) async {
        if (v == 'rename') {
          final t = await askText(context, 'Rename', initial: rec.displayTitle);
          if (t != null && t.trim().isNotEmpty) await svc.store.patch(rec.id, {'title': t.trim()});
        } else if (v == 'history') {
          await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => HistoryPage(id: rec.id)));
        } else if (v == 'delete') {
          if (await confirm(context, 'Move to trash?', 'You can restore it from You › Recovery.')) {
            await svc.store.delete(rec.id);
          }
        }
      },
      itemBuilder: (_) => const [
        PopupMenuItem(value: 'rename', child: Text('Rename')),
        PopupMenuItem(value: 'history', child: Text('Version history')),
        PopupMenuItem(value: 'delete', child: Text('Move to trash')),
      ],
    );
  }
}

// ===================================================================== SOUND

class SoundBody extends StatefulWidget {
  const SoundBody({super.key});

  @override
  State<SoundBody> createState() => _SoundBodyState();
}

class _SoundBodyState extends State<SoundBody> {
  final AudioPlayer _player = AudioPlayer();
  StreamSubscription<PlayerState>? _state;
  String? _current;
  List<String> _queue = <String>[];

  @override
  void initState() {
    super.initState();
    _state = _player.playerStateStream.listen((s) {
      if (s.processingState == ProcessingState.completed) _next();
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _state?.cancel();
    _player.dispose();
    super.dispose();
  }

  Future<void> _import() async {
    try {
      final res = await FilePicker.platform.pickFiles(type: FileType.audio, allowMultiple: true);
      if (res == null) return;
      var n = 0;
      for (final f in res.files) {
        final path = f.path;
        if (path == null) continue;
        final name = await Media.adopt(path);
        await svc.store.create(
          RecType.track,
          {'title': p.basenameWithoutExtension(f.name), 'artist': '', 'mood': '', 'ext': Media.extOf(name)},
          media: name,
        );
        n++;
      }
      if (mounted && n > 0) toast(context, 'Added $n ${n == 1 ? 'track' : 'tracks'}.');
    } catch (e) {
      if (mounted) toast(context, 'Could not import audio.');
    }
  }

  Future<void> _playId(String id) async {
    final r = svc.store.get(id);
    if (r == null) return;
    try {
      final f = await svc.sync.fetchMedia(r);
      if (f == null) {
        if (mounted) toast(context, 'This track is not on this device yet.');
        return;
      }
      await _player.setFilePath(f.path);
      setState(() => _current = id);
      _player.play();
    } catch (e) {
      if (mounted) toast(context, 'Cannot play this file.');
    }
  }

  void _next() {
    if (_current == null || _queue.isEmpty) return;
    final i = _queue.indexOf(_current!);
    if (i >= 0 && i + 1 < _queue.length) {
      _playId(_queue[i + 1]);
    } else {
      _player.stop();
      if (mounted) setState(() => _current = null);
    }
  }

  Future<void> _edit(Rec r) async {
    final t = await askText(context, 'Title', initial: r.title);
    if (t == null) return;
    if (!mounted) return;
    final a = await askText(context, 'Artist', initial: '${r.data['artist'] ?? ''}');
    if (!mounted) return;
    final m = await askText(context, 'Mood (rain, focus, late night…)', initial: '${r.data['mood'] ?? ''}');
    await svc.store.patch(r.id, {'title': t.trim(), 'artist': (a ?? '').trim(), 'mood': (m ?? '').trim()});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return StoreBuilder(builder: (c) {
      final list = svc.store.list(RecType.track)..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      _queue = list.map((r) => r.id).toList();
      final now = _current == null ? null : svc.store.get(_current!);
      return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
        ActionRow(children: [
          FilledButton.icon(onPressed: _import, icon: const Icon(Icons.library_music_outlined), label: const Text('Import audio')),
        ]),
        if (now != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Now playing', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
                const SizedBox(height: 4),
                Text(now.displayTitle, style: Theme.of(c).textTheme.titleLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
                if ('${now.data['artist'] ?? ''}'.isNotEmpty) Text('${now.data['artist']}', style: TextStyle(color: cs.onSurfaceVariant)),
                StreamBuilder<Duration>(
                  stream: _player.positionStream,
                  builder: (c, snap) {
                    final pos = snap.data ?? Duration.zero;
                    final dur = _player.duration ?? Duration.zero;
                    final max = dur.inMilliseconds <= 0 ? 1.0 : dur.inMilliseconds.toDouble();
                    final val = pos.inMilliseconds.clamp(0, max.toInt()).toDouble();
                    return Column(children: [
                      Slider.adaptive(value: val, max: max, onChanged: (v) => _player.seek(Duration(milliseconds: v.round()))),
                      Row(children: [
                        Text(fmtDuration(pos.inMilliseconds), style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
                        const Spacer(),
                        Text(fmtDuration(dur.inMilliseconds), style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
                      ]),
                    ]);
                  },
                ),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  IconButton.filled(
                    iconSize: 32,
                    onPressed: () => _player.playing ? _player.pause() : _player.play(),
                    icon: Icon(_player.playing ? Icons.pause : Icons.play_arrow),
                  ),
                  const SizedBox(width: 12),
                  IconButton(onPressed: _next, icon: const Icon(Icons.skip_next)),
                ]),
              ]),
            ),
          ),
        if (list.isEmpty)
          const EmptyHint(
            icon: Icons.album_outlined,
            title: 'SOUND',
            text: 'Import your own audio files to build a library that follows you to every device. '
                'Streaming services connect in a later phase.',
          ),
        for (final r in list)
          RecTile(
            rec: r,
            leading: Icon(_current == r.id ? Icons.equalizer : Icons.music_note_outlined, color: _current == r.id ? cs.primary : null),
            subtitle: [
              if ('${r.data['artist'] ?? ''}'.isNotEmpty) '${r.data['artist']}',
              if ('${r.data['mood'] ?? ''}'.isNotEmpty) '${r.data['mood']}',
              if (r.media == null || !File(Media.file(r.media!).path).existsSync()) 'in the cloud',
            ].join(' · '),
            onTap: () => _playId(r.id),
            trailing: IconButton(icon: const Icon(Icons.edit_outlined), onPressed: () => _edit(r)),
          ),
      ]);
    });
  }
}
