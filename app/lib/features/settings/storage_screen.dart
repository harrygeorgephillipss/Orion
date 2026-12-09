import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';

/// How much space EPISTO uses on this phone, and where it goes.
class StorageScreen extends StatefulWidget {
  const StorageScreen({super.key});

  @override
  State<StorageScreen> createState() => _StorageScreenState();
}

class _StorageScreenState extends State<StorageScreen> {
  Map<String, int>? _usage;
  int _database = 0;
  String? _error;

  static const _labels = {
    'photos': ('Photos', Icons.photo_outlined),
    'videos': ('Videos', Icons.videocam_outlined),
    'voice': ('Voice messages', Icons.mic_none_rounded),
    'files': ('Documents', Icons.description_outlined),
    'stories': ('Story photos', Icons.auto_stories_outlined),
    'stickers': ('Stickers', Icons.emoji_emotions_outlined),
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final media = AppScope.read(context).repo.media;
    try {
      final usage = media == null ? <String, int>{} : await media.usage();
      var db = 0;
      try {
        final dir = await getDatabasesPath();
        for (final name in const ['episto.db', 'episto.db-journal', 'episto.db-wal']) {
          final f = File(p.join(dir, name));
          if (await f.exists()) db += await f.length();
        }
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _usage = usage;
        _database = db;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = EpPalette.of(context);
    final usage = _usage;
    return Scaffold(
      appBar: AppBar(title: const Text('Storage')),
      body: _error != null
          ? EpError(message: _error!, onRetry: _load)
          : usage == null
              ? const EpLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(EpSpace.l, EpSpace.s, EpSpace.l, EpSpace.huge),
                    children: _content(pal, usage),
                  ),
                ),
    );
  }

  List<Widget> _content(EpPalette pal, Map<String, int> usage) {
    final total = usage.values.fold<int>(0, (a, b) => a + b) + _database;
    final shades = [pal.ink, pal.ink.withValues(alpha: 0.7), pal.ink.withValues(alpha: 0.48), pal.secondary, pal.border, pal.raised];
    final parts = [
      for (final e in _labels.entries) (label: e.value.$1, icon: e.value.$2, bytes: usage[e.key] ?? 0),
      (label: 'Chats, Notes and settings', icon: Icons.chat_bubble_outline_rounded, bytes: _database),
    ];
    return [
      Text(formatBytes(total), style: EpType.largeTitle.copyWith(color: pal.ink)),
      const SizedBox(height: 4),
      Text('used by EPISTO on this phone', style: EpType.callout.copyWith(color: pal.secondary)),
      const SizedBox(height: EpSpace.l),
      ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          height: 12,
          child: total == 0
              ? Container(color: pal.surface)
              : Row(
                  children: [
                    for (var i = 0; i < parts.length; i++)
                      if (parts[i].bytes > 0)
                        Expanded(
                          flex: (parts[i].bytes * 1000 / total).ceil().clamp(1, 1000),
                          child: Container(color: shades[i % shades.length], margin: const EdgeInsets.only(right: 2)),
                        ),
                  ],
                ),
        ),
      ),
      const SizedBox(height: EpSpace.l),
      for (var i = 0; i < parts.length; i++)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: pal.surface, shape: BoxShape.circle),
            child: Icon(parts[i].icon, size: 19, color: pal.ink),
          ),
          title: Text(parts[i].label, style: EpType.callout.copyWith(color: pal.ink)),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 10, height: 10, decoration: BoxDecoration(color: shades[i % shades.length], borderRadius: BorderRadius.circular(3))),
            const SizedBox(width: 8),
            Text(formatBytes(parts[i].bytes), style: EpType.footnote.copyWith(color: pal.secondary)),
          ]),
        ),
      const SizedBox(height: EpSpace.l),
      Container(
        padding: const EdgeInsets.all(EpSpace.l),
        decoration: BoxDecoration(color: pal.surface, borderRadius: BorderRadius.circular(EpRadius.medium)),
        child: Text(
          'Everything is kept in EPISTO’s private storage: other apps can’t read it, it isn’t copied to cloud backups, '
          'and it is removed if you uninstall EPISTO. Deleting a message deletes its file. View-once photos and videos are deleted as soon as they’re opened. '
          'Stories are deleted when they expire.',
          style: EpType.footnote.copyWith(color: pal.secondary),
        ),
      ),
    ];
  }
}
