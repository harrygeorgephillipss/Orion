import 'package:eidos/core/reminders.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 7, 10, 0); // Monday

  test('a one-off reminder rings once, and not after its time', () {
    expect(nextOccurrence(DateTime(2026, 12, 7, 18, 30), 'none', now), DateTime(2026, 12, 7, 18, 30));
    expect(nextOccurrence(DateTime(2026, 12, 7, 9, 0), 'none', now), isNull);
  });

  test('daily reminders come back at the same time', () {
    expect(nextOccurrence(DateTime(2026, 12, 1, 21, 0), 'daily', now), DateTime(2026, 12, 7, 21, 0));
    expect(nextOccurrence(DateTime(2026, 12, 1, 8, 0), 'daily', now), DateTime(2026, 12, 8, 8, 0));
  });

  test('weekly reminders keep their weekday', () {
    final fri = nextOccurrence(DateTime(2026, 11, 27, 17, 0), 'weekly', now)!; // a Friday
    expect(fri, DateTime(2026, 12, 11, 17, 0));
    expect(fri.weekday, DateTime.friday);
    expect(nextOccurrence(DateTime(2026, 11, 30, 9, 0), 'weekly', now), DateTime(2026, 12, 14, 9, 0));
  });

  test('monthly reminders keep their day, and skip months without it', () {
    expect(nextOccurrence(DateTime(2026, 10, 15, 9, 0), 'monthly', now), DateTime(2026, 12, 15, 9, 0));
    expect(nextOccurrence(DateTime(2026, 10, 31, 9, 0), 'monthly', now), DateTime(2026, 12, 31, 9, 0));
    expect(nextOccurrence(DateTime(2026, 10, 31, 9, 0), 'monthly', DateTime(2027, 1, 31, 10, 0)), DateTime(2027, 3, 31, 9, 0));
  });
}
