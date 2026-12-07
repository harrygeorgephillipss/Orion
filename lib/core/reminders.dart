import 'dart:math' as math;

import 'notify.dart';
import 'record.dart';
import 'store.dart';

/// The first time a reminder set for [first] (repeating [repeat]: none,
/// daily, weekly, monthly) rings after [now], or null when it has passed.
DateTime? nextOccurrence(DateTime first, String repeat, DateTime now) {
  if (first.isAfter(now)) return first;
  DateTime at(int y, int m, int d) => DateTime(y, m, d, first.hour, first.minute);
  switch (repeat) {
    case 'daily':
      final today = at(now.year, now.month, now.day);
      return today.isAfter(now) ? today : at(now.year, now.month, now.day + 1);
    case 'weekly':
      var d = at(now.year, now.month, now.day);
      while (d.weekday != first.weekday || !d.isAfter(now)) {
        d = at(d.year, d.month, d.day + 1);
      }
      return d;
    case 'monthly':
      for (var i = 0; i < 14; i++) {
        final y = now.year + (now.month - 1 + i) ~/ 12;
        final m = (now.month - 1 + i) % 12 + 1;
        final days = DateTime(y, m + 1, 0).day;
        if (first.day > days) continue; // The system skips months without that day.
        final d = at(y, m, math.min(first.day, days));
        if (d.isAfter(now)) return d;
      }
      return null;
    default:
      return null;
  }
}

DateTime? dueOf(Rec r) {
  final v = r.data['due'];
  return v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
}

bool wantsReminder(Rec r) => r.type == RecType.task && !r.deleted && r.data['remind'] == true && r.data['done'] != true && dueOf(r) != null;

/// The reminders still to come, soonest first.
List<(Rec, DateTime)> upcomingReminders(Store store, {DateTime? now}) {
  final t = now ?? DateTime.now();
  final out = <(Rec, DateTime)>[];
  for (final r in store.list(RecType.task)) {
    if (!wantsReminder(r)) continue;
    final next = nextOccurrence(dueOf(r)!, '${r.data['repeat'] ?? 'none'}', t);
    if (next != null) out.add((r, next));
  }
  out.sort((a, b) => a.$2.compareTo(b.$2));
  return out;
}

String reminderBody(Rec r) {
  final notes = '${r.data['notes'] ?? ''}'.trim();
  if (notes.isNotEmpty) return notes.length > 120 ? '${notes.substring(0, 118)}…' : notes;
  return r.data['kind'] == 'reminder' ? 'Reminder from EIDOS' : 'Task due in EIDOS';
}

/// Makes the reminders the phone holds match the stored ones. Runs when the
/// app starts or comes back, after sync, and in the background task, so a
/// reminder the phone dropped (for example after the app was force-closed)
/// is put back.
Future<int> reconcileReminders(Store store) async {
  if (!Notifier.ready) return 0;
  final now = DateTime.now();
  var scheduled = 0;
  for (final r in store.list(RecType.task)) {
    final due = dueOf(r);
    final repeat = '${r.data['repeat'] ?? 'none'}';
    if (wantsReminder(r) && nextOccurrence(due!, repeat, now) != null) {
      if (await Notifier.schedule(r.id, r.displayTitle, reminderBody(r), due, repeat: repeat)) scheduled++;
    } else {
      await Notifier.cancel(r.id);
    }
  }
  for (final r in store.trash.where((r) => r.type == RecType.task)) {
    await Notifier.cancel(r.id);
  }
  return scheduled;
}
