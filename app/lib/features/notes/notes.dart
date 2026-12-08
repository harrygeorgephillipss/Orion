import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../design/async_view.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';

/// Compact horizontal Notes row shown at the top of Chats.
class NotesTray extends StatelessWidget {
  const NotesTray({super.key, required this.notes, required this.presence, required this.onChanged});
  final List<NoteItem> notes;
  final Map<String, bool> presence;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final me = state.me;
    final mine = notes.where((n) => n.isMe).toList();
    final others = notes.where((n) => !n.isMe).toList();
    return SizedBox(
      height: 132,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: EpSpace.l),
        children: [
          if (me != null)
            _NoteBubble(
              account: me.account,
              text: mine.isEmpty ? '+ Note' : mine.first.note.text,
              muted: mine.isEmpty,
              label: 'Your note',
              presence: Presence.hidden,
              onTap: () async {
                await showNoteComposer(context, existing: mine.isEmpty ? null : mine.first.note);
                onChanged();
              },
            ),
          for (final n in others)
            _NoteBubble(
              account: n.owner,
              text: n.note.text,
              label: n.owner.displayName.split(' ').first,
              presence: presence[n.owner.id] == null ? Presence.hidden : (presence[n.owner.id]! ? Presence.online : Presence.offline),
              onTap: () => _showNote(context, n),
            ),
        ],
      ),
    );
  }

  void _showNote(BuildContext context, NoteItem n) {
    final p = EpPalette.of(context);
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(EpSpace.xxl, 0, EpSpace.xxl, EpSpace.xxl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                EpAvatar(id: n.owner.id, name: n.owner.displayName, size: EpSize.avatarM),
                const SizedBox(width: EpSpace.m),
                Expanded(child: Text(n.owner.displayName, style: EpType.name.copyWith(color: p.ink))),
                Text(shortTime(n.note.createdAt), style: EpType.footnote.copyWith(color: p.secondary)),
              ]),
              const SizedBox(height: EpSpace.l),
              if (n.note.prompt != null) Text(_promptLabel(n.note.prompt!), style: EpType.caption.copyWith(color: p.secondary)),
              Text(n.note.text, style: EpType.title.copyWith(color: p.ink)),
              const SizedBox(height: EpSpace.xl),
              FilledButton.icon(
                onPressed: () async {
                  final router = GoRouter.of(context);
                  Navigator.of(sheetContext).pop();
                  try {
                    final convId = await AppScope.read(context).repo.noteReply(n.note.id);
                    router.push('/chat/$convId');
                  } catch (e) {
                    if (context.mounted) showToast(context, describeError(e));
                  }
                },
                icon: const Icon(Icons.reply_rounded),
                label: const Text('Reply privately'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _promptLabel(String prompt) => switch (prompt) {
      'listening' => 'Listening to',
      'reading' => 'Reading',
      'watching' => 'Watching',
      'working_on' => 'Working on',
      'feeling' => 'Feeling',
      'thinking' => 'Thinking about',
      _ => '',
    };

class _NoteBubble extends StatelessWidget {
  const _NoteBubble({required this.account, required this.text, required this.label, required this.presence, required this.onTap, this.muted = false});
  final PublicAccount account;
  final String text;
  final String label;
  final Presence presence;
  final VoidCallback onTap;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    return Semantics(
      button: true,
      label: '$label: $text',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(EpRadius.medium),
        child: ExcludeSemantics(
          child: SizedBox(
            width: 78,
            child: Column(
              children: [
                const SizedBox(height: 4),
                Container(
                  constraints: const BoxConstraints(minHeight: 30, maxWidth: 76),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  decoration: BoxDecoration(color: p.raised, borderRadius: BorderRadius.circular(12)),
                  child: Text(
                    text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: EpType.caption.copyWith(color: muted ? p.secondary : p.ink, fontWeight: FontWeight.w500),
                  ),
                ),
                const SizedBox(height: 5),
                EpAvatar(id: account.id, name: account.displayName, size: 56, presence: presence),
                const SizedBox(height: 5),
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: EpType.caption.copyWith(color: p.secondary, fontWeight: FontWeight.w400)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Bottom sheet to post (or remove) a Note.
Future<void> showNoteComposer(BuildContext context, {Note? existing}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _NoteComposer(existing: existing),
  );
}

class _NoteComposer extends StatefulWidget {
  const _NoteComposer({this.existing});
  final Note? existing;

  @override
  State<_NoteComposer> createState() => _NoteComposerState();
}

class _NoteComposerState extends State<_NoteComposer> {
  final _text = TextEditingController();
  String _audience = 'connections';
  String? _prompt;
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _post() async {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    setState(() => _busy = true);
    try {
      await AppScope.read(context).repo.postNote(t, audience: _audience, prompt: _prompt);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final e = widget.existing;
    if (e == null) return;
    try {
      await AppScope.read(context).repo.deleteNote(e.id);
      if (mounted) Navigator.of(context).pop();
    } catch (err) {
      if (mounted) showToast(context, describeError(err));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    const prompts = [('reading', 'Reading'), ('listening', 'Listening'), ('watching', 'Watching'), ('working_on', 'Working on'), ('feeling', 'Feeling')];
    return Padding(
      padding: EdgeInsets.fromLTRB(EpSpace.xxl, 0, EpSpace.xxl, MediaQuery.viewInsetsOf(context).bottom + EpSpace.xxl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('New Note', style: EpType.title.copyWith(color: p.ink)),
          const SizedBox(height: 4),
          Text('A short line for the top of your friends’ Chats. Disappears after 24 hours.', style: EpType.footnote.copyWith(color: p.secondary)),
          if (widget.existing != null) ...[
            const SizedBox(height: EpSpace.l),
            EpNotice(icon: Icons.sticky_note_2_outlined, text: 'Current note: ${widget.existing!.text}'),
          ],
          const SizedBox(height: EpSpace.l),
          TextField(
            controller: _text,
            autofocus: true,
            maxLength: 120,
            maxLines: 2,
            minLines: 1,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'What’s on your mind?'),
          ),
          Wrap(spacing: EpSpace.s, runSpacing: EpSpace.s, children: [
            for (final (id, label) in prompts)
              EpChip(label: label, selected: _prompt == id, outlined: true, onTap: () => setState(() => _prompt = _prompt == id ? null : id)),
          ]),
          const SizedBox(height: EpSpace.l),
          Text('Who can see it', style: EpType.footnote.copyWith(color: p.secondary, fontWeight: FontWeight.w500)),
          const SizedBox(height: EpSpace.s),
          Wrap(spacing: EpSpace.s, children: [
            for (final (id, label) in const [('connections', 'Connections'), ('close_friends', 'Close Friends'), ('everyone', 'Everyone')])
              EpChip(label: label, selected: _audience == id, onTap: () => setState(() => _audience = id)),
          ]),
          const SizedBox(height: EpSpace.xl),
          Row(children: [
            if (widget.existing != null) TextButton(onPressed: _delete, child: Text('Remove note', style: TextStyle(color: p.danger))),
            const Spacer(),
            FilledButton(onPressed: _busy ? null : _post, child: const Text('Share')),
          ]),
        ],
      ),
    );
  }
}
