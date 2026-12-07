import 'package:chorezilla/models/award.dart';
import 'package:chorezilla/models/recurrance.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('coinsToRevertOnUndo', () {
    test(
      'approved undo reverses the stored coinAward, not the current rate',
      () {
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
      },
    );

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

      expect(
        customRecurrenceOccursOnDate(everyTwo, DateTime(2026, 1, 5)),
        isTrue,
      );
      expect(
        customRecurrenceOccursOnDate(everyTwo, DateTime(2026, 1, 6)),
        isFalse,
      );
      expect(
        customRecurrenceOccursOnDate(everyTwo, DateTime(2026, 1, 7)),
        isTrue,
      );
      expect(
        customRecurrenceOccursOnDate(everyTwo, DateTime(2026, 1, 4)),
        isFalse,
      );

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
      final rule = Recurrence(type: 'custom', daysOfWeek: const [1, 3, 5]);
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

  group('scheduleOccursOnDate', () {
    // 2026-01-05 is a Monday. Home weeks are Jan 5 and Jan 19.
    final anchor = DateTime(2026, 1, 5, 15, 30);

    test(
      'alternating weeks show on the home week the assignment generator uses',
      () {
        final rule = Recurrence(
          type: 'alternating_weeks',
          startDate: anchor,
          daysOfWeek: const [1, 3, 5],
        );

        expect(scheduleOccursOnDate(rule, DateTime(2026, 1, 5)), isTrue);
        expect(scheduleOccursOnDate(rule, DateTime(2026, 1, 6)), isFalse);
        expect(scheduleOccursOnDate(rule, DateTime(2026, 1, 7)), isTrue);
        expect(scheduleOccursOnDate(rule, DateTime(2026, 1, 12)), isFalse);
        expect(scheduleOccursOnDate(rule, DateTime(2026, 1, 19)), isTrue);
      },
    );

    test('alternating weeks without weekdays fill the home week only', () {
      final rule = Recurrence(type: 'alternating_weeks', startDate: anchor);

      expect(scheduleOccursOnDate(rule, DateTime(2026, 1, 6)), isTrue);
      expect(scheduleOccursOnDate(rule, DateTime(2026, 1, 11)), isTrue);
      expect(scheduleOccursOnDate(rule, DateTime(2026, 1, 13)), isFalse);
    });

    test('a time of day on the anchor does not move the home week', () {
      final rule = Recurrence(type: 'alternating_weeks', startDate: anchor);
      expect(scheduleOccursOnDate(rule, DateTime(2026, 1, 5, 1)), isTrue);
    });

    test(
      'alternating weeks before the anchor or without a start do not occur',
      () {
        final rule = Recurrence(
          type: 'alternating_weeks',
          startDate: DateTime(2026, 1, 11), // Sunday of the anchor week
        );
        expect(scheduleOccursOnDate(rule, DateTime(2026, 1, 5)), isTrue);
        expect(scheduleOccursOnDate(rule, DateTime(2026, 1, 12)), isFalse);
        expect(scheduleOccursOnDate(rule, DateTime(2025, 12, 29)), isFalse);

        const missing = Recurrence(type: 'alternating_weeks');
        expect(scheduleOccursOnDate(missing, DateTime(2026, 1, 5)), isFalse);
      },
    );

    test('daily, weekly, once, and custom stay on the shared helper', () {
      expect(
        scheduleOccursOnDate(
          const Recurrence(type: 'daily'),
          DateTime(2026, 1, 6),
        ),
        isTrue,
      );
      expect(
        scheduleOccursOnDate(
          const Recurrence(type: 'weekly', daysOfWeek: [2]),
          DateTime(2026, 1, 6),
        ),
        isTrue,
      );
      expect(
        scheduleOccursOnDate(
          const Recurrence(type: 'weekly', daysOfWeek: [2]),
          DateTime(2026, 1, 5),
        ),
        isFalse,
      );
      expect(
        scheduleOccursOnDate(
          Recurrence(type: 'once', startDate: DateTime(2026, 1, 5)),
          DateTime(2026, 1, 5),
        ),
        isTrue,
      );
      expect(
        scheduleOccursOnDate(
          Recurrence(type: 'once', startDate: DateTime(2026, 1, 5)),
          DateTime(2026, 1, 6),
        ),
        isFalse,
      );
      expect(
        scheduleOccursOnDate(
          Recurrence(type: 'custom', intervalDays: 2, startDate: anchor),
          DateTime(2026, 1, 7),
        ),
        isTrue,
      );
      expect(
        scheduleOccursOnDate(
          const Recurrence(type: 'custom'),
          DateTime(2026, 1, 5),
        ),
        isFalse,
      );
    });
  });

  group('alternatingWeeksFallbackOccursOnDate', () {
    // 2026-01-05 is a Monday. The following week (Jan 12) is the away week.
    final anchor = DateTime(2026, 1, 5, 15, 30);

    test('substitutes only on the scheduled days of the away week', () {
      final rule = Recurrence(
        type: 'alternating_weeks',
        startDate: anchor,
        daysOfWeek: const [1, 3, 5],
      );

      // Home week, including a day the primary kid does not do.
      expect(
        alternatingWeeksFallbackOccursOnDate(rule, DateTime(2026, 1, 5)),
        isFalse,
      );
      expect(
        alternatingWeeksFallbackOccursOnDate(rule, DateTime(2026, 1, 6)),
        isFalse,
      );

      // Away week: Monday, Wednesday, Friday only.
      expect(
        alternatingWeeksFallbackOccursOnDate(rule, DateTime(2026, 1, 12)),
        isTrue,
      );
      expect(
        alternatingWeeksFallbackOccursOnDate(rule, DateTime(2026, 1, 13)),
        isFalse,
      );
      expect(
        alternatingWeeksFallbackOccursOnDate(rule, DateTime(2026, 1, 14)),
        isTrue,
      );
      expect(
        alternatingWeeksFallbackOccursOnDate(rule, DateTime(2026, 1, 16)),
        isTrue,
      );

      // Next home week.
      expect(
        alternatingWeeksFallbackOccursOnDate(rule, DateTime(2026, 1, 19)),
        isFalse,
      );
    });

    test('no weekday filter fills every day of the away week', () {
      final rule = Recurrence(type: 'alternating_weeks', startDate: anchor);

      expect(
        alternatingWeeksFallbackOccursOnDate(rule, DateTime(2026, 1, 11)),
        isFalse,
      );
      expect(
        alternatingWeeksFallbackOccursOnDate(rule, DateTime(2026, 1, 12)),
        isTrue,
      );
      expect(
        alternatingWeeksFallbackOccursOnDate(rule, DateTime(2026, 1, 18)),
        isTrue,
      );
      expect(
        alternatingWeeksFallbackOccursOnDate(rule, DateTime(2026, 1, 19)),
        isFalse,
      );
    });

    test('weeks before the anchor and a missing start do not substitute', () {
      final rule = Recurrence(
        type: 'alternating_weeks',
        startDate: DateTime(2026, 1, 11), // Sunday of the anchor week
      );
      expect(
        alternatingWeeksFallbackOccursOnDate(rule, DateTime(2025, 12, 29)),
        isFalse,
      );
      expect(
        alternatingWeeksFallbackOccursOnDate(rule, DateTime(2026, 1, 5)),
        isFalse,
      );
      expect(
        alternatingWeeksFallbackOccursOnDate(rule, DateTime(2026, 1, 12)),
        isTrue,
      );

      const missing = Recurrence(type: 'alternating_weeks');
      expect(
        alternatingWeeksFallbackOccursOnDate(missing, DateTime(2026, 1, 12)),
        isFalse,
      );
    });

    test('other recurrence types never substitute', () {
      expect(
        alternatingWeeksFallbackOccursOnDate(
          const Recurrence(type: 'daily'),
          DateTime(2026, 1, 12),
        ),
        isFalse,
      );
      expect(
        alternatingWeeksFallbackOccursOnDate(
          const Recurrence(type: 'weekly', daysOfWeek: [1]),
          DateTime(2026, 1, 12),
        ),
        isFalse,
      );
    });
  });
}
