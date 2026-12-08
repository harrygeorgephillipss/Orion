import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/tokens.dart';
import '../notes/notes.dart';

/// The central Create action: message, Story, Note or Circle.
Future<void> showCreateSheet(BuildContext context) {
  final router = GoRouter.of(context);
  return showModalBottomSheet<void>(
    context: context,
    builder: (sheetContext) {
      final p = EpPalette.of(sheetContext);
      Widget item(IconData icon, String title, String subtitle, VoidCallback onTap) => ListTile(
            leading: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: p.raised, shape: BoxShape.circle),
              child: Icon(icon, color: p.ink),
            ),
            title: Text(title, style: EpType.name.copyWith(color: p.ink)),
            subtitle: Text(subtitle, style: EpType.footnote.copyWith(color: p.secondary)),
            onTap: () {
              Navigator.of(sheetContext).pop();
              onTap();
            },
          );
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: EpSpace.m),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              item(Icons.chat_bubble_outline_rounded, 'New message', 'Chat with a connection or start a group', () => router.push('/new-chat')),
              item(Icons.data_usage_rounded, 'New Story', 'A photo or words for up to 48 hours', () => router.push('/story-new')),
              item(Icons.sticky_note_2_outlined, 'New Note', 'One short line at the top of Chats', () => showNoteComposer(context)),
              item(Icons.group_work_outlined, 'New Circle', 'A community with channels and events', () => router.push('/circle-new')),
            ],
          ),
        ),
      );
    },
  );
}
