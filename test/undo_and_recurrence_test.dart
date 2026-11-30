import 'package:chorezilla/models/award.dart';
import 'package:chorezilla/models/recurrance.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('coinsToRevertOnUndo', () {
    test('approved undo reverses the stored coinAward, not the current rate', () {
      // 40 XP at the old 0.5 rate was 20 coins. The family rate is now 0.1,
      // which would only reverse 4 if undo recomputed.
      expect(
        coinsToRevertOnUndo(
          storedCoinAward: 20,
          requiresApproval: true,
          xp: 40,
          coinPerPoint: 0.1,
        ),
        20,
      );
    });

    test('a stored coinAward of 0 is reversed as 0', () {
      expect(
        coinsToRevertOnUndo(
          storedCoinAward: 0,
          requiresApproval: true,
          xp: 40,
          coinPerPoint: 0.5,
        ),
        0,
      );
    });

    test('old approved docs with no coinAward fall back to rate times xp', () {
      expect(
        coinsToRevertOnUndo(
          storedCoinAward: null,
          requiresApproval: true,
          xp: 40,
          coinPerPoint: 0.25,
        ),
        10,
      );
    });

    test('old self-completed docs with no coinAward reverse 0', () {
      expect(
        coinsToRevertOnUndo(
          storedCoinAward: null,
          requiresApproval: false,
          xp: 40,
          coinPerPoint: 0.25,
        ),
        0,
      );
    });

    test('self-completed undo still uses the stored coinAward', () {
      expect(
        coinsToRevertOnUndo(
          storedCoinAward: 7,
          requiresApproval: false,
          xp: 40,
          coinPerPoint: 0.25,
        ),
        7,
      );
    });
  });

  group('customRecurrenceOccursOnDate', () {
    // 2026-01-05 is a Monday.
    final start = DateTime(2026, 1, 5, 15, 30);

    test('every N days follows intervalDays and startDate', () {
      final everyTwo = Recurrence(
        type: 'custom',
        intervalDays: 2,
        startDate: start,
      );

      expect(customRecurrenceOccursOnDate(everyTwo, DateTime(2026, 1, 5)), isTrue);
      expect(customRecurrenceOccursOnDate(everyTwo, DateTime(2026, 1, 6)), isFalse);
      expect(customRecurrenceOccursOnDate(everyTwo, DateTime(2026, 1, 7)), isTrue);
      expect(customRecurrenceOccursOnDate(everyTwo, DateTime(2026, 1, 4)), isFalse);

      final everyThree = Recurrence(
        type: 'custom',
        intervalDays: 3,
        startDate: start,
      );
      expect(
        customRecurrenceOccursOnDate(everyThree, DateTime(2026, 1, 8)),
        isTrue,
      );
      expect(
        customRecurrenceOccursOnDate(everyThree, DateTime(2026, 1, 7)),
        isFalse,
      );
    });

    test('a time-of-day on the anchor does not shift the calendar day', () {
      final rule = Recurrence(
        type: 'custom',
        intervalDays: 2,
        startDate: start,
      );
      expect(
        customRecurrenceOccursOnDate(rule, DateTime(2026, 1, 5, 1)),
        isTrue,
      );
    });

    test('interval wins when a weekday set is also stored', () {
      final rule = Recurrence(
        type: 'custom',
        intervalDays: 2,
        startDate: start,
        daysOfWeek: const [2], // Tuesday only — must not override the interval
      );
      expect(customRecurrenceOccursOnDate(rule, DateTime(2026, 1, 5)), isTrue);
      expect(customRecurrenceOccursOnDate(rule, DateTime(2026, 1, 6)), isFalse);
    });

    test('missing startDate still matches the day being tested', () {
      final rule = Recurrence(type: 'custom', intervalDays: 3);
      expect(customRecurrenceOccursOnDate(rule, DateTime(2026, 3, 1)), isTrue);
      expect(customRecurrenceOccursOnDate(rule, DateTime(2026, 3, 2)), isTrue);
    });

    test('legacy custom chores with only weekdays stay on those weekdays', () {
      final rule = Recurrence(
        type: 'custom',
        daysOfWeek: const [1, 3, 5],
      );
      expect(customRecurrenceOccursOnDate(rule, DateTime(2026, 1, 5)), isTrue);
      expect(customRecurrenceOccursOnDate(rule, DateTime(2026, 1, 6)), isFalse);
      expect(customRecurrenceOccursOnDate(rule, DateTime(2026, 1, 7)), isTrue);
      expect(customRecurrenceOccursOnDate(rule, DateTime(2026, 1, 9)), isTrue);
    });

    test('legacy custom with an empty weekday list does not occur', () {
      final rule = Recurrence(type: 'custom', daysOfWeek: const []);
      expect(customRecurrenceOccursOnDate(rule, DateTime(2026, 1, 5)), isFalse);
    });

    test('custom with neither interval nor weekdays does not occur', () {
      const rule = Recurrence(type: 'custom');
      expect(customRecurrenceOccursOnDate(rule, DateTime(2026, 1, 5)), isFalse);
    });
  });
}
