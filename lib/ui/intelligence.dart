import 'dart:async';

import 'package:flutter/material.dart';

import '../core/organizer.dart';
import '../core/record.dart';
import 'common.dart';
import 'minimal.dart';
import 'settings.dart';
import 'vault.dart';
import 'voice_chat.dart';

const _modeText = <OrgMode, String>{
  OrgMode.read: 'Read: Claude summarizes new items and changes nothing.',
  OrgMode.suggest: 'Suggest: Claude proposes tags, collections, links and tasks. You apply them here.',
  OrgMode.auto:
      'Automatic (default): Claude tags, files, links and adds tasks on its own. Every step is logged below and can be undone. '
          'Deleting, overwriting, sharing and security changes always ask you first.',
  OrgMode.execute: 'Execute: like Automatic, and Claude may also re-file items that already have a collection or project.',
};

String _modeLabel(OrgMode m) => switch (m) {
      OrgMode.read => 'Read',
      OrgMode.suggest => 'Suggest',
      OrgMode.auto => 'Automatic',
      OrgMode.execute => 'Execute',
    };

/// Claude inside EIDOS: status, permissions, suggestions, conversation and
/// the activity log with undo.
class IntelligencePage extends StatelessWidget {
  const IntelligencePage({super.key});

  @override
  Widget build(BuildContext context) {
    final org = svc.organizer;
    return Scaffold(
      appBar: AppBar(title: const Text('Intelligence')),
      body: ListenableBuilder(
        listenable: Listenable.merge([svc.store, org]),
        builder: (c, _) {
          final cs = Theme.of(c).colorScheme;
          final pending = org.activity.where((a) => a.data['status'] == 'suggested').toList();
          final log = org.activity.where((a) => a.data['status'] != 'suggested').take(60).toList();
          return ListView(padding: const EdgeInsets.only(bottom: 48), children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Panel(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(org.statusText, style: Theme.of(c).textTheme.titleMedium),
                  if (org.lastError != null && !org.paused) ...[
                    const SizedBox(height: 4),
                    Text('Last attempt: ${org.lastError}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
                  ],
                  const SizedBox(height: 12),
                  Wrap(spacing: 10, runSpacing: 10, children: [
                    FilledButton.icon(
                      onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => const AskPage())),
                      icon: const Icon(Icons.chat_bubble_outline, size: 18),
                      label: const Text('Write to Claude'),
                    ),
                    FilledButton.icon(
                      key: const Key('talk-to-claude'),
                      onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => const VoiceChatPage())),
                      icon: const Icon(Icons.mic_none_rounded, size: 18),
                      label: const Text('Talk with Claude'),
                    ),
                  ]),
                ]),
              ),
            ),
            const QuietHeader('Your instructions for Claude'),
            const Padding(padding: EdgeInsets.symmetric(horizontal: 20), child: _InstructionsField()),
            const QuietHeader('How Claude organizes new things'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                DotChoice<OrgMode>(
                  options: OrgMode.values,
                  selected: org.mode,
                  labelOf: _modeLabel,
                  onChanged: (m) {
                    if (m != null) org.setSetting('aiMode', orgModeName(m));
                  },
                ),
                const SizedBox(height: 6),
                Text(_modeText[org.mode]!, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13.5, height: 1.4)),
                const SizedBox(height: 10),
                Wrap(spacing: 18, children: [
                  DotToggle(label: 'Pause Claude', value: org.paused, onChanged: (v) => org.setSetting('aiPaused', v)),
                  DotToggle(label: 'Organize journal entries', value: org.organizeJournal, onChanged: (v) => org.setSetting('organizeJournal', v)),
                ]),
                const SizedBox(height: 6),
                Text(
                  'Private notes, Wellbeing and Identity are never sent for organizing. Journal entries are sent only if you switch that on. '
                  'Organizing runs on this device, through your own Claude access, because your synced data is end-to-end encrypted.',
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13.5, height: 1.4),
                ),
              ]),
            ),
            if (pending.isNotEmpty) ...[
              QuietHeader('Suggestions · ${pending.length}'),
              for (final a in pending.take(20)) _SuggestionRow(activity: a),
            ],
            const QuietHeader('Activity'),
            if (log.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text('When Claude organizes something it appears here, with an undo.', style: TextStyle(color: cs.onSurfaceVariant)),
              ),
            for (final a in log) _ActivityRow(activity: a),
          ]);
        },
      ),
    );
  }
}

String _describe(Map<String, dynamic> s) {
  final parts = <String>[
    if (s['tags'] is List && (s['tags'] as List).isNotEmpty) (s['tags'] as List).map((t) => '#$t').join(' '),
    if (s['collection'] is String) '${s['collection']}',
    if (s['project'] is String) svc.store.get(s['project'] as String)?.displayTitle ?? '',
    if (s['tasks'] is List && (s['tasks'] as List).isNotEmpty) '${(s['tasks'] as List).length} tasks',
  ];
  return parts.where((p) => p.isNotEmpty).join(' · ');
}

class _SuggestionRow extends StatelessWidget {
  const _SuggestionRow({required this.activity});
  final Rec activity;

  @override
  Widget build(BuildContext context) {
    final target = svc.store.get('${activity.data['target']}');
    final s = activity.data['suggestion'] is Map ? (activity.data['suggestion'] as Map).cast<String, dynamic>() : const <String, dynamic>{};
    return QuietTile(
      leading: Icon(iconFor(target?.type ?? '')),
      title: target?.displayTitle ?? 'Removed item',
      subtitle: [if ('${activity.data['summary'] ?? ''}'.isNotEmpty) '${activity.data['summary']}', _describe(s)].where((x) => x.isNotEmpty).join('\n'),
      onTap: target == null ? null : () => openRec(context, target),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        TextButton(onPressed: () => svc.organizer.dismiss(activity.id), child: const Text('Dismiss')),
        FilledButton(onPressed: () => svc.organizer.approve(activity.id), child: const Text('Apply')),
      ]),
    );
  }
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({required this.activity});
  final Rec activity;

  @override
  Widget build(BuildContext context) {
    final target = svc.store.get('${activity.data['target']}');
    final status = '${activity.data['status']}';
    final at = DateTime.fromMillisecondsSinceEpoch(((activity.data['at'] as num?) ?? activity.createdAt).toInt());
    final label = switch (status) {
      'done' => 'organized',
      'undone' => 'undone',
      'failed' => 'failed',
      'applied' => 'applied',
      'dismissed' => 'dismissed',
      _ => 'read',
    };
    return QuietTile(
      leading: Icon(iconFor(target?.type ?? '')),
      title: target?.displayTitle ?? 'Removed item',
      subtitle: '${fmtWhen(at)} · $label${'${activity.data['summary'] ?? ''}'.isEmpty ? '' : ' · ${activity.data['summary']}'}',
      onTap: target == null ? null : () => openRec(context, target),
      trailing: status == 'done' ? TextButton(onPressed: () => svc.organizer.undo(activity.id), child: const Text('Undo')) : null,
    );
  }
}

/// Harry's own standing instructions for Claude. Empty unless he writes some;
/// EIDOS adds no instructions of its own about what Claude should do.
class _InstructionsField extends StatefulWidget {
  const _InstructionsField();

  @override
  State<_InstructionsField> createState() => _InstructionsFieldState();
}

class _InstructionsFieldState extends State<_InstructionsField> {
  late final TextEditingController _c = TextEditingController(text: svc.claude.instructions);
  Timer? _t;

  @override
  void dispose() {
    _t?.cancel();
    _saveNow();
    _c.dispose();
    super.dispose();
  }

  void _saveNow() {
    if (_c.text.trim() != svc.claude.instructions) svc.organizer.setSetting('instructions', _c.text.trim());
  }

  @override
  Widget build(BuildContext context) => TextField(
        controller: _c,
        minLines: 2,
        maxLines: 6,
        onChanged: (_) {
          _t?.cancel();
          _t = Timer(const Duration(milliseconds: 900), _saveNow);
        },
        decoration: const InputDecoration(hintText: 'Empty by default. Write how you want Claude to answer you, if you want to.'),
      );
}
