import 'package:chorezilla/components/leveling.dart';
import 'package:chorezilla/logic/free_tier_counts.dart';
import 'package:chorezilla/logic/streak_badges.dart';
import 'package:chorezilla/models/chore.dart';
import 'package:chorezilla/models/common.dart';
import 'package:chorezilla/models/member.dart';
import 'package:chorezilla/models/recurrance.dart';
import 'package:chorezilla/models/reward.dart';
import 'package:chorezilla/models/undo_ledger.dart';
import 'package:flutter_test/flutter_test.dart';

Member _kid({
  DateTime? awayStart,
  DateTime? awayUntil,
  bool recurring = false,
  int? intervalDays,
}) {
  return Member(
    id: 'kid',
    displayName: 'Sam',
    role: FamilyRole.child,
    awayStartDate: awayStart,
    awayUntil: awayUntil,
    awayRecurring: recurring,
    awayIntervalDays: intervalDays,
  );
}

Chore _chore({
  required String id,
  required String title,
  required bool isCustom,
  required bool active,
}) {
  return Chore(
    id: id,
    title: title,
    difficulty: 1,
    points: 10,
    active: active,
    isCustom: isCustom,
  );
}

Reward _reward({
  required String id,
  required String title,
  required bool isCustom,
  required bool active,
}) {
  return Reward(
    id: id,
    title: title,
    coinCost: 5,
    category: RewardCategory.other,
    isCustom: isCustom,
    active: active,
  );
}

void main() {
  group('away days', () {
    final start = DateTime(2026, 12, 7);
    final until = DateTime(2026, 12, 10);

    test('a one-shot away range excuses the inclusive dates only', () {
      final kid = _kid(awayStart: start, awayUntil: until);
      expect(kid.isAwayOnDate(DateTime(2026, 12, 6)), isFalse);
      expect(kid.isAwayOnDate(DateTime(2026, 12, 7, 18)), isTrue);
      expect(kid.isAwayOnDate(DateTime(2026, 12, 10)), isTrue);
      expect(kid.isAwayOnDate(DateTime(2026, 12, 11)), isFalse);
    });

    test('away days create no assignment and pay no coins', () {
      expect(
        shouldCreateAssignmentOnDate(occursOnDate: true, memberIsAway: true),
        isFalse,
      );
      expect(
        shouldCreateAssignmentOnDate(occursOnDate: true, memberIsAway: false),
        isTrue,
      );
      expect(
        shouldCreateAssignmentOnDate(occursOnDate: false, memberIsAway: false),
        isFalse,
      );

      final away = _kid(awayStart: start, awayUntil: until);
      expect(
        memberRecordIsAwayOn({
          'awayStartDate': away.awayStartDate,
          'awayUntil': away.awayUntil,
          'awayRecurring': false,
        }, DateTime(2026, 12, 8)),
        isTrue,
      );
    });

    test('spring-forward does not shorten a recurring away block', () {
      // US spring-forward is 2026-03-08. A 24-hour Duration span of those
      // midnights is 167 hours, so inDays would be 6 instead of 7.
      final kid = _kid(
        awayStart: DateTime(2026, 3, 1),
        awayUntil: DateTime(2026, 3, 3),
        recurring: true,
        intervalDays: 14,
      );
      expect(kid.isAwayOnDate(DateTime(2026, 3, 1)), isTrue);
      expect(kid.isAwayOnDate(DateTime(2026, 3, 3)), isTrue);
      expect(kid.isAwayOnDate(DateTime(2026, 3, 4)), isFalse);
      // Next cycle, 14 calendar days later, is still the away block.
      expect(kid.isAwayOnDate(DateTime(2026, 3, 15)), isTrue);
      expect(kid.isAwayOnDate(DateTime(2026, 3, 17)), isTrue);
      expect(kid.isAwayOnDate(DateTime(2026, 3, 18)), isFalse);
    });
  });

  group('badge coins on reject', () {
    test('reject takes the granted coins back and leaves the badge', () {
      expect(
        coinsAfterBadgeReject(
          currentCoins: 12,
          ledger: {'badgeCoins': 3, 'badgeCoinsReversed': false},
        ),
        9,
      );
    });

    test('a second reject does not take the coins again', () {
      expect(
        coinsAfterBadgeReject(
          currentCoins: 9,
          ledger: {'badgeCoins': 3, 'badgeCoinsReversed': true},
        ),
        9,
      );
    });

    test('coins clamp at zero', () {
      expect(
        coinsAfterBadgeReject(currentCoins: 1, ledger: {'badgeCoins': 5}),
        0,
      );
    });

    test('a redo after reject pays the coins that were taken back', () {
      const ledger = {
        'badgeCoins': 3,
        'badgeCoinsReversed': true,
      };
      expect(
        badgeCoinsToGrant(newlyEarnedCoins: 0, existingLedger: ledger),
        3,
      );
      expect(
        badgeCoinsToGrant(newlyEarnedCoins: 5, existingLedger: ledger),
        5,
      );
      expect(
        badgeCoinsToGrant(
          newlyEarnedCoins: 0,
          existingLedger: {'badgeCoins': 3, 'badgeCoinsReversed': false},
        ),
        0,
      );
    });
  });

  group('level on undo and multi-level jumps', () {
    test('every level between the old and new level is rewarded', () {
      expect(levelsCrossed(fromLevel: 1, toLevel: 4), [2, 3, 4]);
      expect(levelsCrossed(fromLevel: 4, toLevel: 4), isEmpty);
      expect(levelsCrossed(fromLevel: 5, toLevel: 2), isEmpty);
    });

    test('undo recomputes level from the xp that remains', () {
      // 700 XP is level 5. Removing 600 leaves 100, which is level 2.
      final undo = memberFieldsForUndo(
        member: {
          'xp': 700,
          'level': 5,
          'coins': 10,
          'totalChoresCompleted': 3,
        },
        xpToRevert: 600,
        choreCoinsToRevert: 0,
        ledger: {
          'v': 1,
          'reversed': false,
          'totalChoresCompleted': 1,
          'badgeCoins': 0,
          'streak': {'applied': false},
        },
      );
      expect(undo.fields['xp'], 100);
      expect(undo.fields['level'], 2);
      expect(undo.fields['level'], levelInfoForXp(100).level);
    });
  });

  group('streak badges', () {
    final today = DateTime(2026, 6, 4);
    final yesterday = DateTime(2026, 6, 3);

    test('the completion that reaches the streak counts immediately', () {
      expect(
        streakAfterThisCompletion(
          currentStreak: 2,
          lastActiveDate: yesterday,
          today: today,
          allRequiredDone: true,
        ),
        3,
      );
    });

    test('a streak already stored for today is not incremented again', () {
      expect(
        streakAfterThisCompletion(
          currentStreak: 3,
          lastActiveDate: today,
          today: today,
          allRequiredDone: true,
        ),
        3,
      );
    });

    test('an unfinished day does not move the streak', () {
      expect(
        streakAfterThisCompletion(
          currentStreak: 2,
          lastActiveDate: yesterday,
          today: today,
          allRequiredDone: false,
        ),
        2,
      );
    });

    test('a gap resets the counted streak to 1', () {
      expect(
        streakAfterThisCompletion(
          currentStreak: 6,
          lastActiveDate: DateTime(2026, 6, 1),
          today: today,
          allRequiredDone: true,
        ),
        1,
      );
    });

    test('pending photo-proof does not count as the streak completion', () {
      expect(
        countsTowardStoredStreak(
          isCurrentCompletion: true,
          requiresApproval: true,
          isCompleted: false,
        ),
        isFalse,
      );
      expect(
        countsTowardStoredStreak(
          isCurrentCompletion: true,
          requiresApproval: false,
          isCompleted: false,
        ),
        isTrue,
      );
      expect(
        countsTowardStoredStreak(
          isCurrentCompletion: false,
          requiresApproval: true,
          isCompleted: false,
        ),
        isFalse,
      );
      expect(
        countsTowardStoredStreak(
          isCurrentCompletion: false,
          requiresApproval: false,
          isCompleted: true,
        ),
        isTrue,
      );
    });
  });

  group('alternating weeks across daylight saving', () {
    // 2026-03-02 is a Monday. US clocks spring forward on 2026-03-08.
    final anchor = DateTime(2026, 3, 2);
    final rule = Recurrence(type: 'alternating_weeks', startDate: anchor);

    test('the week after spring-forward is the away week', () {
      expect(calendarMonday(DateTime(2026, 3, 8)), DateTime(2026, 3, 2));
      expect(alternatingWeekIndex(rule, DateTime(2026, 3, 2)), 0);
      expect(alternatingWeekIndex(rule, DateTime(2026, 3, 9)), 1);
      expect(alternatingWeekIndex(rule, DateTime(2026, 3, 16)), 2);

      expect(scheduleOccursOnDate(rule, DateTime(2026, 3, 2)), isTrue);
      expect(scheduleOccursOnDate(rule, DateTime(2026, 3, 9)), isFalse);
      expect(scheduleOccursOnDate(rule, DateTime(2026, 3, 16)), isTrue);
    });

    test('week index stays on calendar days when local hours are short', () {
      // What Duration/inDays does to a 7-calendar-day spring-forward span.
      const shortHours = 167;
      final buggyWeeks = (shortHours ~/ 24) ~/ 7;
      expect(buggyWeeks, 0);
      expect(alternatingWeekIndex(rule, DateTime(2026, 3, 9)), 1);
    });
  });

  group('free-tier counts', () {
    test('inactive chores and rewards count, built-in titles do not', () {
      final chores = [
        _chore(id: '1', title: 'Do the Dishes', isCustom: false, active: true),
        _chore(id: '2', title: 'Robot dusting', isCustom: true, active: false),
        _chore(id: '3', title: 'Invented', isCustom: false, active: true),
        _chore(id: '4', title: 'Visible custom', isCustom: true, active: true),
      ];
      expect(freeTierCustomChoreCount(chores), 3);

      final rewards = [
        _reward(id: '1', title: 'Candy', isCustom: false, active: true),
        _reward(id: '2', title: 'Hidden toy', isCustom: true, active: false),
        _reward(id: '3', title: r'$5 Cash', isCustom: false, active: true),
        _reward(id: '4', title: 'Made up', isCustom: false, active: false),
      ];
      // Candy is a server built-in. Hidden custom, the cash title the server
      // does not exclude, and the forged isCustom:false title all count.
      expect(freeTierCustomRewardCount(rewards), 3);
    });
  });
}
