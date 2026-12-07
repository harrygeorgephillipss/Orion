import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../core/backup.dart';
import '../core/claude.dart';
import '../core/datakey.dart';
import '../core/cloud.dart';
import '../core/record.dart';
import '../core/store.dart';
import '../core/sync.dart';
import 'common.dart';
import 'home.dart';
import 'intelligence.dart';
import 'library.dart';
import 'minimal.dart';
import 'plan.dart';
import 'shell.dart';
import 'vault.dart';

const kAppVersion = '0.3.0';

// ============================================================ Ask Claude

/// What Claude sees from EIDOS for this message: matching items (never
/// Private, Identity or Wellbeing), active projects and open tasks. Journal
/// and Wellbeing only when switched on for this conversation.
String eidosContext(String q, {bool journal = false, bool wellbeing = false}) {
  final now = DateTime.now();
  final words = q.split(RegExp(r'\s+')).where((w) => w.length > 3).join(' ');
  final hits = <Rec>[];
  final seen = <String>{};
  for (final w in words.split(' ')) {
    if (w.isEmpty) continue;
    for (final h in svc.store.search(w)) {
      if (h.rec.type == RecType.chat || (!journal && h.rec.type == RecType.journal) || !seen.add(h.rec.id)) continue;
      hits.add(h.rec);
      if (hits.length >= 6) break;
    }
    if (hits.length >= 6) break;
  }
  String clip(String s, int n) => s.length > n ? '${s.substring(0, n)}…' : s;
  final projects = svc.store
      .list(RecType.project)
      .where((p) => const {'active', 'idea'}.contains(p.data['status']))
      .map((p) => '- ${p.displayTitle} (${p.data['status']}, ${(progressOf(p) * 100).round()}% of milestones): ${clip('${p.data['description'] ?? ''}', 200)}')
      .join('\n');
  final open = svc.store.list(RecType.task).where((t) => t.data['done'] != true).take(12).map((t) {
    final d = taskDue(t);
    return '- ${t.displayTitle}${d == null ? '' : ' (due ${dayKey(d)})'}';
  }).join('\n');
  final b = StringBuffer()
    ..writeln('EIDOS CONTEXT (today ${dayKey(now)})')
    ..writeln('PROJECTS:\n$projects')
    ..writeln('OPEN TASKS:\n$open')
    ..writeln('RELEVANT ITEMS:')
    ..writeln(hits.map((r) => '[${RecType.label(r.type)}] ${r.displayTitle}: ${clip(r.searchText.replaceAll(RegExp(r'\s+'), ' '), 500)}').join('\n'));
  if (wellbeing && svc.lock.vaultOpen) {
    final w = svc.store.get(kWellbeingId);
    final text = '${w?.data['body'] ?? ''}'.trim();
    if (text.isNotEmpty) {
      b.writeln('WELLBEING NOTES (shared by the owner for this conversation only; do not diagnose, label or infer beyond them):\n${clip(text, 1500)}');
    }
  }
  return b.toString();
}

class AskPage extends StatefulWidget {
  const AskPage({super.key, this.chatId});
  final String? chatId;

  @override
  State<AskPage> createState() => _AskPageState();
}

class _AskPageState extends State<AskPage> {

  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  String? _id;
  List<Map<String, dynamic>> _turns = [];
  bool _busy = false;
  bool _withIdentity = true;
  bool _withJournal = false;
  bool _withWellbeing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load(widget.chatId);
  }

  void _load(String? id) {
    final r = id == null ? null : svc.store.get(id);
    _id = r?.id;
    _turns = ((r?.data['turns'] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    _withIdentity = r?.data['withIdentity'] != false;
    _withJournal = false;
    _withWellbeing = false;
    _error = null;
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _persist() async {
    final title = _turns.isEmpty ? 'Conversation' : '${_turns.first['text']}';
    final data = {
      'title': title.length > 60 ? '${title.substring(0, 58)}…' : title,
      'turns': _turns,
      'withIdentity': _withIdentity,
    };
    if (_id == null) {
      _id = (await svc.store.create(RecType.chat, data)).id;
    } else {
      await svc.store.edit(_id!, data);
    }
  }

  Future<void> _send() async {
    final t = _input.text.trim();
    if (t.isEmpty || _busy) return;
    _input.clear();
    setState(() {
      _turns.add({'role': 'user', 'text': t, 'at': DateTime.now().millisecondsSinceEpoch});
      _busy = true;
      _error = null;
    });
    _toEnd();
    await _persist();
    try {
      final reply = await svc.claude.ask(
        system: '${Prompts.base}\n\n${eidosContext(t, journal: _withJournal, wellbeing: _withWellbeing)}',
        turns: _turns.map((m) => ChatTurn('${m['role']}', '${m['text']}')).toList(),
        withIdentity: _withIdentity,
      );
      _turns.add({'role': 'assistant', 'text': reply, 'at': DateTime.now().millisecondsSinceEpoch});
      await _persist();
    } catch (e) {
      _error = '$e';
    }
    if (mounted) setState(() => _busy = false);
    _toEnd();
  }

  Future<void> _toggleWellbeing(bool v) async {
    if (v && !svc.lock.vaultOpen) {
      final ok = await svc.lock.openVault();
      if (!ok) {
        if (mounted) toast(context, 'Wellbeing stays off until you unlock it.');
        return;
      }
    }
    if (mounted) setState(() => _withWellbeing = v);
  }

  void _toEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    });
  }

  void _pickConversation() {
    final chats = svc.store.list(RecType.chat);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) => ListView(shrinkWrap: true, children: [
        ListTile(
          leading: const Icon(Icons.add),
          title: const Text('New conversation'),
          onTap: () {
            Navigator.pop(ctx);
            setState(() => _load(null));
          },
        ),
        for (final c in chats)
          ListTile(
            title: Text(c.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(fmtWhen(c.updated)),
            onTap: () {
              Navigator.pop(ctx);
              setState(() => _load(c.id));
              _toEnd();
            },
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Claude'), actions: [
        IconButton(tooltip: 'Conversations', icon: Icon(isCupertino(context) ? CupertinoIcons.chat_bubble_2 : Icons.forum_outlined), onPressed: _pickConversation),
      ]),
      body: SafeArea(
        top: false,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Wrap(spacing: 18, children: [
              DotToggle(label: 'My identity', value: _withIdentity, onChanged: (v) => setState(() => _withIdentity = v)),
              DotToggle(label: 'Journal', value: _withJournal, onChanged: (v) => setState(() => _withJournal = v)),
              DotToggle(label: 'Wellbeing', value: _withWellbeing, onChanged: _toggleWellbeing),
            ]),
          ),
          Expanded(
            child: _turns.isEmpty
                ? const EmptyHint(
                    icon: Icons.auto_awesome_outlined,
                    title: 'Ask about anything in EIDOS',
                    text: 'Projects, notes, plans, music, ideas. Claude sees matching items for each message; Private notes never.',
                  )
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    itemCount: _turns.length + (_busy ? 1 : 0) + (_error != null ? 1 : 0),
                    itemBuilder: (c, i) {
                      if (i >= _turns.length) {
                        if (_busy && i == _turns.length) {
                          return const Padding(padding: EdgeInsets.all(12), child: Align(alignment: Alignment.centerLeft, child: CircularProgressIndicator.adaptive()));
                        }
                        return Padding(padding: const EdgeInsets.all(8), child: Text(_error ?? '', style: TextStyle(color: cs.error)));
                      }
                      final m = _turns[i];
                      final mine = m['role'] == 'user';
                      return Align(
                        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.symmetric(vertical: 5),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          constraints: BoxConstraints(maxWidth: MediaQuery.of(c).size.width * 0.8),
                          decoration: BoxDecoration(
                            color: mine ? cs.primary.withValues(alpha: 0.16) : cs.surface,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: SelectableText('${m['text']}', style: TextStyle(color: cs.onSurface, height: 1.45, fontSize: 16)),
                        ),
                      );
                    },
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  minLines: 1,
                  maxLines: 5,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  decoration: const InputDecoration(hintText: 'Message Claude'),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Send',
                onPressed: _busy ? null : _send,
                icon: Icon(isCupertino(context) ? CupertinoIcons.arrow_up_circle_fill : Icons.arrow_upward_rounded, color: cs.primary),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

// ============================================================== Identity

class IdentityPage extends StatefulWidget {
  const IdentityPage({super.key});

  @override
  State<IdentityPage> createState() => _IdentityPageState();
}

class _IdentityPageState extends State<IdentityPage> {
  /// Sections, each with its own "Claude may use this" switch.
  static const _sections = <(String, String, bool, List<(String, String, bool)>)>[
    ('Basics', 'shareBasics', true, [
      ('name', 'Preferred name', false),
      ('about', 'About me', true),
      ('region', 'Region', false),
      ('languages', 'Languages', false),
      ('preferredLanguage', 'Preferred app language', false),
      ('communication', 'How I like to be spoken to', true),
    ]),
    ('Interests', 'shareInterests', true, [
      ('interests', 'Intellectual interests', true),
      ('creative', 'Creative interests', true),
      ('music', 'Music I love (in my words; never guessed)', true),
    ]),
    ('Growth', 'shareGoals', true, [
      ('values', 'What I value', true),
      ('goals', 'What I want to develop', true),
      ('ambitions', 'Ambitions', true),
      ('workingOn', 'Working on now', true),
    ]),
    ('Background', 'shareBackground', false, [
      ('otherNames', 'Other names', false),
      ('birth', 'Birth details', false),
      ('background', 'Places lived', true),
      ('education', 'Schools and studies', true),
    ]),
    ('Family', 'shareFamily', false, [
      ('family', 'Family', true),
    ]),
  ];

  final Map<String, TextEditingController> _c = {};
  final Map<String, bool> _share = {};

  @override
  void initState() {
    super.initState();
    final d = svc.store.get(kIdentityId)?.data ?? const <String, dynamic>{};
    final legacy = d['shareWithClaude'] == true;
    for (final sec in _sections) {
      final v = d[sec.$2];
      _share[sec.$2] = v is bool ? v : (sec.$3 ? (d['v2'] == true || legacy) : false);
      for (final f in sec.$4) {
        final x = d[f.$1];
        _c[f.$1] = TextEditingController(text: x is List ? x.join(', ') : '${x ?? ''}');
      }
    }
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// Your photo: choose one you have or take one. The previous photo goes to trash.
  Future<void> _changePhoto() async {
    final v = await addPicture(context, owner: kIdentityId);
    if (v == null) return;
    final cur = svc.store.get(kIdentityId);
    final old = cur?.data['photo'];
    if (cur == null) {
      await svc.store.create(RecType.identity, {'photo': v.id}, id: kIdentityId);
    } else {
      await svc.store.patch(kIdentityId, {'photo': v.id}, reason: 'photo');
    }
    if (old is String && old != v.id) await svc.store.delete(old);
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    final cur = svc.store.get(kIdentityId);
    final data = <String, dynamic>{
      ...?cur?.data,
      'v2': true,
      for (final e in _c.entries) e.key: e.value.text.trim(),
      ..._share,
    }..remove('shareWithClaude');
    if (cur == null) {
      await svc.store.create(RecType.identity, data, id: kIdentityId);
    } else {
      await svc.store.edit(kIdentityId, data, deleted: false);
    }
    if (mounted) {
      toast(context, 'Saved. It syncs to your other devices.');
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Identity'), actions: [TextButton(onPressed: _save, child: const Text('Save'))]),
      body: SafeArea(
        top: false,
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 40), children: [
          Row(children: [
            const ProfileAvatar(radius: 34),
            const SizedBox(width: 16),
            TextButton.icon(
              onPressed: _changePhoto,
              icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
              label: Text(svc.store.get(kIdentityId)?.data['photo'] is String ? 'Change photo' : 'Add your photo'),
            ),
          ]),
          const SizedBox(height: 14),
          Text(
            'Your private context, in your words. Each section has its own switch for whether Claude may use it. '
            'Nothing here is a label or a diagnosis, and nothing is assumed beyond what you write.',
            style: TextStyle(color: cs.onSurfaceVariant, height: 1.4),
          ),
          for (final sec in _sections) ...[
            const SizedBox(height: 22),
            Row(children: [
              Expanded(child: Text(sec.$1, style: Theme.of(context).textTheme.titleMedium)),
              DotToggle(label: 'Claude may use this', value: _share[sec.$2] ?? false, onChanged: (v) => setState(() => _share[sec.$2] = v)),
            ]),
            const SizedBox(height: 6),
            for (final f in sec.$4) ...[
              Text(f.$2, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13.5)),
              const SizedBox(height: 6),
              TextField(controller: _c[f.$1], minLines: 1, maxLines: f.$3 ? 5 : 1),
              const SizedBox(height: 12),
            ],
          ],
          const SizedBox(height: 10),
          QuietTile(
            leading: const Icon(Icons.favorite_border),
            title: 'Wellbeing',
            subtitle: 'Restricted. Behind Face ID or fingerprint, never sent to Claude unless you switch it on in one conversation.',
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const VaultGate(child: WellbeingPage()))),
          ),
        ]),
      ),
    );
  }
}

/// Restricted health and wellbeing notes. Opened only through [VaultGate];
/// hidden from search; never organized; never part of identity context.
class WellbeingPage extends StatefulWidget {
  const WellbeingPage({super.key});

  @override
  State<WellbeingPage> createState() => _WellbeingPageState();
}

class _WellbeingPageState extends State<WellbeingPage> {
  late final TextEditingController _body = TextEditingController(text: '${svc.store.get(kWellbeingId)?.data['body'] ?? ''}');

  @override
  void dispose() {
    final text = _body.text;
    final cur = svc.store.get(kWellbeingId);
    if (cur == null) {
      if (text.trim().isNotEmpty) svc.store.create(RecType.wellbeing, {'body': text}, id: kWellbeingId);
    } else if ('${cur.data['body'] ?? ''}' != text || cur.deleted) {
      svc.store.edit(kWellbeingId, {...cur.data, 'body': text}, deleted: false);
    }
    _body.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Wellbeing')),
      body: SafeArea(
        top: false,
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 40), children: [
          Text(
            'Restricted. Write only what you choose, in your words. It is encrypted, hidden from search, never organized by '
            'Claude, and used in a conversation only when you switch on Wellbeing there.',
            style: TextStyle(color: cs.onSurfaceVariant, height: 1.4),
          ),
          TextField(
            controller: _body,
            maxLines: null,
            minLines: 16,
            keyboardType: TextInputType.multiline,
            style: const TextStyle(fontSize: 17, height: 1.6),
            decoration: const InputDecoration(filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none),
          ),
        ]),
      ),
    );
  }
}

// =============================================================== History

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key, required this.id});
  final String id;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  late Future<List<Revision>> _revs = svc.store.history(widget.id);

  String _preview(Map<String, dynamic> d) {
    final r = Rec(id: '', type: '', data: d, createdAt: 0, updatedAt: 0, version: 0, deviceId: '');
    final t = r.searchText.trim();
    return t.length > 600 ? '${t.substring(0, 600)}…' : t;
  }

  @override
  Widget build(BuildContext context) {
    final cur = svc.store.get(widget.id);
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Version history')),
      body: FutureBuilder<List<Revision>>(
        future: _revs,
        builder: (c, snap) {
          final list = snap.data ?? const <Revision>[];
          return ListView(children: [
            if (cur != null)
              ListTile(
                title: Text('Current · version ${cur.version}'),
                subtitle: Text('${fmtWhen(cur.updated)} · ${cur.deviceId == svc.store.deviceId ? 'this device' : 'another device'}${cur.deleted ? ' · in trash' : ''}'),
              ),
            const Divider(),
            if (snap.connectionState != ConnectionState.done) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator.adaptive())),
            if (snap.connectionState == ConnectionState.done && list.isEmpty)
              const EmptyHint(icon: Icons.history, title: 'No earlier versions', text: 'Every edit from now on is kept here.'),
            for (final r in list)
              ListTile(
                title: Text('Version ${r.version} · ${r.reason}'),
                subtitle: Text(
                  '${fmtWhen(DateTime.fromMillisecondsSinceEpoch(r.updatedAt))} · ${r.deviceId == svc.store.deviceId ? 'this device' : 'another device'}\n${_preview(r.data)}',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
                isThreeLine: true,
                onTap: () async {
                  if (!await confirm(c, 'Restore version ${r.version}?', 'The current version is kept in history too.', yes: 'Restore', destructive: false)) return;
                  await svc.store.restoreRevision(widget.id, r);
                  setState(() => _revs = svc.store.history(widget.id));
                  if (c.mounted) toast(c, 'Restored.');
                },
              ),
          ]);
        },
      ),
    );
  }
}

// ================================================================== Sync

class SyncPage extends StatefulWidget {
  const SyncPage({super.key});

  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  final _url = TextEditingController(text: CloudConfig.url);
  final _key = TextEditingController(text: CloudConfig.anonKey);
  final _email = TextEditingController();
  final _code = TextEditingController();
  final _pass = TextEditingController();
  final _pass2 = TextEditingController();
  bool _codeSent = false;
  bool _working = false;
  String? _msg;
  Future<bool>? _keyring;

  @override
  void dispose() {
    for (final c in [_url, _key, _email, _code, _pass, _pass2]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() {
      _working = true;
      _msg = null;
    });
    try {
      await f();
    } catch (e) {
      _msg = SyncService.describe(e);
    }
    if (mounted) setState(() => _working = false);
  }

  Widget _field(TextEditingController c, String hint, {bool obscure = false, TextInputType? type}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(controller: c, obscureText: obscure, keyboardType: type, autocorrect: false, decoration: InputDecoration(hintText: hint)),
      );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Cloud sync')),
      body: ListenableBuilder(
        listenable: svc.sync,
        builder: (c, _) {
          final s = svc.sync;
          final children = <Widget>[];
          switch (s.phase) {
            case SyncPhase.off:
              children.addAll([
                const Text('EIDOS syncs through your own Supabase project, end-to-end encrypted. Create the project once '
                    '(docs/SETUP_CLOUD.md), then paste its URL and anon key here on each device.'),
                const SizedBox(height: 16),
                _field(_url, 'Project URL (https://….supabase.co)', type: TextInputType.url),
                _field(_key, 'Anon public key'),
                FilledButton(
                  onPressed: _working
                      ? null
                      : () => _run(() async {
                            final ok = await CloudConfig.configure(svc.keys, _url.text, _key.text);
                            _msg = ok ? null : 'Saved. Close and reopen EIDOS to connect.';
                            svc.sync.attach();
                          }),
                  child: const Text('Connect'),
                ),
              ]);
              break;
            case SyncPhase.signedOut:
              children.addAll([
                const Text('Sign in with a one-time code sent to your email. Use the same email on every device.'),
                const SizedBox(height: 16),
                _field(_email, 'Email', type: TextInputType.emailAddress),
                if (_codeSent) _field(_code, '6-digit code', type: TextInputType.number),
                FilledButton(
                  onPressed: _working
                      ? null
                      : () => _run(() async {
                            if (!_codeSent) {
                              await s.sendCode(_email.text);
                              setState(() => _codeSent = true);
                            } else {
                              await s.verifyCode(_email.text, _code.text);
                            }
                          }),
                  child: Text(_codeSent ? 'Verify code' : 'Send code'),
                ),
              ]);
              break;
            case SyncPhase.needsKey:
              _keyring ??= s.hasKeyring();
              children.add(FutureBuilder<bool>(
                future: _keyring,
                builder: (c, snap) {
                  if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator.adaptive());
                  if (snap.hasError) return Text(SyncService.describe(snap.error!), style: TextStyle(color: cs.error));
                  final exists = snap.data == true;
                  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text(exists
                        ? 'This account already has a sync passphrase. Enter it to unlock your data on this device.'
                        : 'Choose a sync passphrase. It encrypts everything before it leaves this device. '
                            'Nobody can recover it for you, so write it down somewhere safe.'),
                    const SizedBox(height: 16),
                    _field(_pass, 'Sync passphrase', obscure: true),
                    if (!exists) _field(_pass2, 'Repeat passphrase', obscure: true),
                    FilledButton(
                      onPressed: _working
                          ? null
                          : () => _run(() async {
                                if (_pass.text.length < 10) throw Exception('Use at least 10 characters.');
                                if (exists) {
                                  await s.unlockKeyring(_pass.text);
                                } else {
                                  if (_pass.text != _pass2.text) throw Exception('The passphrases do not match.');
                                  await s.createKeyring(_pass.text);
                                }
                              }),
                      child: Text(exists ? 'Unlock' : 'Set passphrase'),
                    ),
                  ]);
                },
              ));
              break;
            case SyncPhase.ready:
            case SyncPhase.syncing:
            case SyncPhase.error:
              children.addAll([
                Text(s.statusText, style: Theme.of(c).textTheme.headlineSmall),
                const SizedBox(height: 6),
                Text('Signed in as ${s.email ?? 'unknown'}', style: TextStyle(color: cs.onSurfaceVariant)),
                if (s.lastSync != null) Text('Last sync ${fmtWhen(s.lastSync!)}', style: TextStyle(color: cs.onSurfaceVariant)),
                if (s.lastResult.isNotEmpty) Text(s.lastResult, style: TextStyle(color: cs.onSurfaceVariant)),
                if (s.lastError != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(s.lastError!, style: TextStyle(color: cs.error))),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: s.busy ? null : () => s.syncNow(),
                  icon: s.busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator.adaptive(strokeWidth: 2)) : const Icon(Icons.sync),
                  label: const Text('Sync now'),
                ),
                const SizedBox(height: 10),
                OutlinedButton(onPressed: () => _run(s.signOut), child: const Text('Sign out')),
                const SizedBox(height: 20),
                Text(
                  'Notes, journal, voice, photos and everything else travel encrypted with AES-256-GCM. '
                  'Edits made on two devices at once are both kept: the newer wins and the other becomes a conflict copy '
                  '(see You › Recovery). Media over 45 MB stays on the device that made it.',
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                ),
              ]);
              break;
          }
          return ListView(padding: const EdgeInsets.all(20), children: [
            ...children,
            if (_working) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator.adaptive())),
            if (_msg != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_msg!, style: TextStyle(color: cs.error))),
          ]);
        },
      ),
    );
  }
}

// ============================================================== Security

class SecurityPage extends StatelessWidget {
  const SecurityPage({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Security')),
      body: ListenableBuilder(
        listenable: svc.lock,
        builder: (c, _) => ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
          FutureBuilder<String>(
            future: svc.lock.methodName(),
            builder: (c, snap) => SwitchListTile.adaptive(
              value: svc.lock.enabled,
              onChanged: (v) async {
                final ok = await svc.lock.setEnabled(v);
                if (!ok && c.mounted) toast(c, 'Could not verify. App lock stays off.');
              },
              title: const Text('App lock'),
              subtitle: Text('Ask for ${snap.data ?? 'biometrics'} when EIDOS opens or returns after a minute away.'),
            ),
          ),
          ListTile(leading: const Icon(Icons.lock_outline), title: const Text('Lock now'), onTap: svc.lock.lockNow, enabled: svc.lock.enabled),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              'Everything you write is stored encrypted (AES-256-GCM) on this device, with the key in the '
              '${Platform.isIOS ? 'iOS Keychain' : 'Android Keystore-backed secure storage'}. Vault notes also need '
              'biometrics or your passcode to open and never show in search.',
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ),
        ]),
      ),
    );
  }
}

// ================================================================ Claude

class ClaudeSettingsPage extends StatefulWidget {
  const ClaudeSettingsPage({super.key});

  @override
  State<ClaudeSettingsPage> createState() => _ClaudeSettingsPageState();
}

class _ClaudeSettingsPageState extends State<ClaudeSettingsPage> {
  final _key = TextEditingController();
  late final _model = TextEditingController(text: svc.prefs.get('claude_model'));
  bool _hasKey = false;
  String? _test;

  @override
  void initState() {
    super.initState();
    svc.claude.hasDirectKey().then((v) {
      if (mounted) setState(() => _hasKey = v);
    });
  }

  @override
  void dispose() {
    _key.dispose();
    _model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final mode = svc.claude.mode;
    return Scaffold(
      appBar: AppBar(title: const Text('Claude')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        const Text('How EIDOS reaches Claude'),
        const SizedBox(height: 10),
        DotChoice<String>(
          options: const ['auto', 'cloud', 'direct'],
          labelOf: (v) => switch (v) { 'cloud' => 'Cloud', 'direct' => 'Direct', _ => 'Auto' },
          selected: mode,
          onChanged: (v) async {
            if (v == null) return;
            await svc.prefs.set('claude_mode', v);
            setState(() {});
          },
        ),
        const SizedBox(height: 8),
        Text(
          'Cloud keeps the API key on your Supabase project (safest). Direct uses your own key from this device. '
          'Auto uses Cloud when you are signed in, otherwise Direct.',
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
        ),
        const SectionTitle('Anthropic API key'),
        TextField(controller: _key, obscureText: true, autocorrect: false, decoration: InputDecoration(hintText: _hasKey ? 'Saved. Paste a new key to replace it.' : 'sk-ant-…')),
        const SizedBox(height: 10),
        Row(children: [
          FilledButton(
            onPressed: () async {
              await svc.keys.write('anthropic_key', _key.text.trim());
              _key.clear();
              final has = await svc.claude.hasDirectKey();
              if (!mounted) return;
              setState(() => _hasKey = has);
              toast(context, has ? 'Key saved in secure storage.' : 'Key removed.');
            },
            child: const Text('Save key'),
          ),
          const SizedBox(width: 10),
          if (_hasKey)
            TextButton(
              onPressed: () async {
                await svc.keys.write('anthropic_key', null);
                if (mounted) setState(() => _hasKey = false);
              },
              child: const Text('Remove'),
            ),
        ]),
        const SectionTitle('Model'),
        TextField(
          controller: _model,
          autocorrect: false,
          decoration: InputDecoration(hintText: 'Default: ${ClaudeService.defaultModel}'),
          onChanged: (v) => svc.prefs.set('claude_model', v.trim()),
        ),
        const SizedBox(height: 20),
        OutlinedButton(
          onPressed: () async {
            setState(() => _test = 'Testing…');
            try {
              final r = await svc.claude.ask(system: 'Reply with one short sentence.', turns: const [ChatTurn('user', 'Say hello to EIDOS.')], maxTokens: 60, withIdentity: false);
              if (mounted) setState(() => _test = r);
            } catch (e) {
              if (mounted) setState(() => _test = '$e');
            }
          },
          child: const Text('Test connection'),
        ),
        if (_test != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_test!)),
      ]),
    );
  }
}

// ============================================================== Recovery

class RecoveryPage extends StatelessWidget {
  const RecoveryPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Recovery')),
      body: StoreBuilder(builder: (c) {
        final trash = svc.store.trash;
        final conflicts = svc.store.conflictCopies;
        final cs = Theme.of(c).colorScheme;
        return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
          const SectionTitle('Conflict copies'),
          if (conflicts.isEmpty)
            Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: Text('None. When two devices edit the same thing before syncing, the other version appears here.', style: TextStyle(color: cs.onSurfaceVariant))),
          for (final r in conflicts)
            RecTile(
              rec: r,
              subtitle: '${RecType.label(r.type)} · from another device',
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: 'Keep as its own item',
                  icon: const Icon(Icons.check),
                  onPressed: () {
                    final d = Map<String, dynamic>.of(r.data)
                      ..remove('conflictOf')
                      ..remove('conflictDevice')
                      ..remove('conflictAt');
                    svc.store.edit(r.id, d);
                  },
                ),
                IconButton(tooltip: 'Move to trash', icon: const Icon(Icons.delete_outline), onPressed: () => svc.store.delete(r.id)),
              ]),
            ),
          const SectionTitle('Trash'),
          if (trash.isEmpty) Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: Text('Empty.', style: TextStyle(color: cs.onSurfaceVariant))),
          for (final r in trash)
            ListTile(
              title: Text(r.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('${RecType.label(r.type)} · deleted ${fmtDay(r.updated)}'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(tooltip: 'Restore', icon: const Icon(Icons.restore), onPressed: () => svc.store.restore(r.id)),
                IconButton(
                  tooltip: 'Delete from this device',
                  icon: const Icon(Icons.delete_forever_outlined),
                  onPressed: () async {
                    if (r.dirty && svc.sync.keyReady) {
                      toast(c, 'Sync first, so other devices learn it was deleted.');
                      return;
                    }
                    if (await confirm(c, 'Delete for good?', 'It will be gone from this device and its history.')) await svc.store.purge(r.id);
                  },
                ),
              ]),
            ),
        ]);
      }),
    );
  }
}

// ================================================================ Search

class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _q = TextEditingController();
  String? _type;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final types = RecType.all.where((t) => !RecType.restricted.contains(t)).toList();
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _q,
          autofocus: true,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(hintText: 'Search everything  ·  #tag  ·  in:journal'),
        ),
      ),
      body: StoreBuilder(builder: (c) {
        final hits = svc.store.search(_q.text, type: _type);
        return ListView(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
            child: DotChoice<String>(
              options: ['', ...types],
              selected: _type ?? '',
              labelOf: (t) => t.isEmpty ? 'All' : RecType.label(t),
              onChanged: (v) => setState(() => _type = (v == null || v.isEmpty) ? null : v),
            ),
          ),
          if (_q.text.trim().isEmpty && _type == null)
            const EmptyHint(
              icon: Icons.search,
              title: 'Search all of EIDOS',
              text: 'Notes, files, links, journal, tasks, projects, transcripts, music and conversations. Private items stay hidden.',
            ),
          if ((_q.text.trim().isNotEmpty || _type != null) && hits.isEmpty)
            const EmptyHint(icon: Icons.search_off, title: 'Nothing found', text: 'Try fewer words, or a tag like #school.'),
          for (final h in hits)
            RecTile(rec: h.rec, leading: Icon(iconFor(h.rec.type)), subtitle: '${RecType.label(h.rec.type)} · ${h.snippet.isEmpty ? fmtDay(h.rec.updated) : h.snippet}'),
          if (hits.isNotEmpty) Padding(padding: const EdgeInsets.all(16), child: Text('${hits.length} results', style: TextStyle(color: cs.onSurfaceVariant))),
        ]);
      }),
    );
  }
}

// ================================================================= About

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final counts = <String, int>{for (final t in RecType.all) t: svc.store.list(t).length};
    return Scaffold(
      appBar: AppBar(title: const Text('About EIDOS')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        const Center(child: EidosMark(size: 56)),
        const SizedBox(height: 12),
        Center(child: Text('EIDOS $kAppVersion', style: Theme.of(context).textTheme.titleLarge)),
        const SizedBox(height: 20),
        _row(context, 'Platform', '${Platform.operatingSystem} ${Platform.operatingSystemVersion}'),
        _row(context, 'Device id', svc.store.deviceId),
        _row(context, 'Items', '${svc.store.total}'),
        _row(context, 'Storage key', switch (svc.keySource) {
          KeySource.secure => 'In secure storage',
          KeySource.backupCopy => 'Restored from its backup copy',
          KeySource.created => 'New on this phone',
          KeySource.startedFresh => 'New (started fresh)',
        }),
        for (final e in counts.entries.where((e) => e.value > 0)) _row(context, RecType.label(e.key), '${e.value}'),
        if (svc.store.unreadable > 0) _row(context, 'Unreadable items', '${svc.store.unreadable}'),
        const SizedBox(height: 20),
        Text(
          'One Flutter codebase for Android and iOS. What has and has not been verified on each platform is listed '
          'in docs/TESTING.md in the EIDOS repository.',
          style: TextStyle(color: cs.onSurfaceVariant),
        ),
      ]),
    );
  }

  Widget _row(BuildContext c, String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 130, child: Text(k, style: TextStyle(color: Theme.of(c).colorScheme.onSurfaceVariant))),
          Expanded(child: SelectableText(v)),
        ]),
      );
}

// ============================================================== You tab

class YouBody extends StatelessWidget {
  const YouBody({super.key});

  Future<void> _importWeb(BuildContext c) async {
    try {
      final res = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['json'], withData: true);
      if (res == null || res.files.isEmpty) return;
      final f = res.files.single;
      final text = f.bytes != null ? utf8.decode(f.bytes!) : (f.path != null ? await File(f.path!).readAsString() : '');
      final report = await importWebBackup(svc.store, text);
      if (c.mounted) toast(c, '$report');
    } on FormatException catch (e) {
      if (c.mounted) toast(c, e.message);
    } catch (_) {
      if (c.mounted) toast(c, 'Could not import that file.');
    }
  }

  void _go(BuildContext c, Widget page) => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final ios = isCupertino(context);
    return ListenableBuilder(
      listenable: Listenable.merge([svc.store, svc.sync, svc.prefs, svc.organizer]),
      builder: (c, _) {
        final id = svc.store.get(kIdentityId);
        final name = '${id?.data['name'] ?? ''}'.trim();
        final about = '${id?.data['about'] ?? ''}'.trim();
        final cs = Theme.of(c).colorScheme;
        return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Panel(
              onTap: () => _go(c, const IdentityPage()),
              child: Row(children: [
                const ProfileAvatar(radius: 28),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(name.isEmpty ? 'Set up your identity' : name, style: Theme.of(c).textTheme.titleLarge),
                    Text(about.isEmpty ? 'Who you are, in your words' : about, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant)),
                  ]),
                ),
              ]),
            ),
          ),
          QuietTile(leading: const Icon(Icons.auto_awesome_outlined), title: 'Intelligence', subtitle: svc.organizer.statusText, onTap: () => _go(c, const IntelligencePage())),
          QuietTile(leading: Icon(ios ? CupertinoIcons.cloud : Icons.cloud_outlined), title: 'Cloud sync', subtitle: svc.sync.statusText, onTap: () => _go(c, const SyncPage())),
          QuietTile(leading: Icon(ios ? CupertinoIcons.lock : Icons.lock_outline), title: 'Security', subtitle: svc.lock.enabled ? 'App lock on' : 'App lock off', onTap: () => _go(c, const SecurityPage())),
          QuietTile(leading: const Icon(Icons.key_outlined), title: 'Claude access', subtitle: 'Mode: ${svc.claude.mode}', onTap: () => _go(c, const ClaudeSettingsPage())),
          QuietTile(
            leading: Icon(ios ? CupertinoIcons.arrow_counterclockwise : Icons.restore),
            title: 'Recovery',
            subtitle: '${svc.store.trash.length} in trash · ${svc.store.conflictCopies.length} conflict copies',
            onTap: () => _go(c, const RecoveryPage()),
          ),
          QuietTile(
            leading: const Icon(Icons.lock_outline),
            title: 'Private and Wellbeing',
            onTap: () {
              Navigator.of(c).popUntil((r) => r.isFirst);
              goTo(1, segment: 4);
            },
          ),
          QuietTile(leading: const Icon(Icons.dashboard_customize_outlined), title: 'Customize Home', onTap: () => _go(c, const HomeCustomizePage())),
          QuietTile(
            leading: Icon(ios ? CupertinoIcons.cloud_download : Icons.download_outlined),
            title: 'Import from the web edition',
            subtitle: 'Bring in a backup file from EIDOS on Claude',
            onTap: () => _importWeb(c),
          ),
          const QuietHeader('Journal'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: DotToggle(label: 'Ask about mood', value: svc.organizer.trackMood, onChanged: (v) => svc.organizer.setSetting('trackMood', v)),
          ),
          const QuietHeader('Appearance'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: DotChoice<String>(
              options: const ['system', 'dark', 'light'],
              labelOf: (v) => switch (v) { 'dark' => 'Dark', 'light' => 'Light', _ => 'System' },
              selected: svc.prefs.get('theme', 'system'),
              onChanged: (v) {
                if (v != null) svc.prefs.set('theme', v);
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: DotToggle(
              key: const Key('intro-toggle'),
              label: 'Play the intro when EIDOS opens',
              value: svc.prefs.get('intro', '1') == '1',
              onChanged: (v) => svc.prefs.set('intro', v ? '1' : '0'),
            ),
          ),
          const SizedBox(height: 12),
          QuietTile(leading: Icon(ios ? CupertinoIcons.info : Icons.info_outline), title: 'About EIDOS', onTap: () => _go(c, const AboutPage())),
        ]);
      },
    );
  }
}
