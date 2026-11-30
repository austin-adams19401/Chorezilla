import 'package:chorezilla/models/chore.dart';
import 'package:chorezilla/models/undo_ledger.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final today = DateTime(2026, 1, 5);
  final yesterday = DateTime(2026, 1, 4);

  Map<String, dynamic> member() => {
    'xp': 100,
    'coins': 40,
    'totalChoresCompleted': 8,
    'roomChoresCompleted': 3,
    'laundryChoresCompleted': 1,
    'activeDays': 4,
    'currentStreak': 5,
    'longestStreak': 5,
    'lastActiveDate': today.millisecondsSinceEpoch,
  };

  Map<String, dynamic> ledger() => {
    'v': 1,
    'reversed': false,
    'totalChoresCompleted': 1,
    'badgeCoins': 5,
    'counters': {'roomChoresCompleted': 1, 'activeDays': 1},
    'streak': {
      'applied': true,
      'prevCurrent': 4,
      'prevLongest': 4,
      'prevLastActiveMs': yesterday.millisecondsSinceEpoch,
      'wroteCurrent': 5,
      'wroteLongest': 5,
      'wroteLastActiveMs': today.millisecondsSinceEpoch,
    },
  };

  Map<String, dynamic> apply(Map<String, dynamic> before, CompletionUndo undo) {
    final next = Map<String, dynamic>.from(before);
    if (!undo.apply) return next;
    next.addAll(undo.fields);
    if (undo.restoreLastActive) next['lastActiveDate'] = undo.lastActiveMs;
    return next;
  }

  test(
    'undo reverses counters, badge coins, and a streak that is still current',
    () {
      final undo = memberFieldsForUndo(
        member: member(),
        xpToRevert: 40,
        choreCoinsToRevert: 20,
        ledger: ledger(),
      );

      expect(undo.apply, isTrue);
      expect(undo.fields['xp'], 60);
      expect(undo.fields['coins'], 15); // 40 - 20 chore - 5 badge
      expect(undo.fields['totalChoresCompleted'], 7);
      expect(undo.fields['roomChoresCompleted'], 2);
      expect(undo.fields['activeDays'], 3);
      expect(undo.fields.containsKey('laundryChoresCompleted'), isFalse);
      expect(undo.fields['currentStreak'], 4);
      expect(undo.fields['longestStreak'], 4);
      expect(undo.restoreLastActive, isTrue);
      expect(undo.lastActiveMs, yesterday.millisecondsSinceEpoch);
      expect(undo.badgeCoins, 5);
    },
  );

  test('undo clamps xp, coins, and counters at 0', () {
    final broke = member()
      ..['xp'] = 5
      ..['coins'] = 2
      ..['totalChoresCompleted'] = 0
      ..['roomChoresCompleted'] = 0
      ..['activeDays'] = 0;

    final undo = memberFieldsForUndo(
      member: broke,
      xpToRevert: 40,
      choreCoinsToRevert: 20,
      ledger: ledger(),
    );

    expect(undo.fields['xp'], 0);
    expect(undo.fields['coins'], 0);
    expect(undo.fields['totalChoresCompleted'], 0);
    expect(undo.fields['roomChoresCompleted'], 0);
    expect(undo.fields['activeDays'], 0);
  });

  test('undo twice does not double-subtract', () {
    final original = member();
    final firstLedger = ledger();
    expect(shouldSubtractUndoRewards('completed', firstLedger), isTrue);

    final first = memberFieldsForUndo(
      member: original,
      xpToRevert: 40,
      choreCoinsToRevert: 20,
      ledger: firstLedger,
    );
    final after = apply(original, first);
    final reversed = markUndoLedgerReversed(firstLedger);

    expect(shouldSubtractUndoRewards('assigned', reversed), isFalse);
    expect(shouldSubtractUndoRewards('completed', reversed), isFalse);

    final second = memberFieldsForUndo(
      member: after,
      xpToRevert: 40,
      choreCoinsToRevert: 20,
      ledger: reversed,
    );
    expect(second.apply, isFalse);
    expect(apply(after, second)['xp'], after['xp']);
    expect(apply(after, second)['coins'], after['coins']);
    expect(apply(after, second)['totalChoresCompleted'], 7);
    expect(apply(after, second)['roomChoresCompleted'], 2);
    expect(reversed['reversed'], isTrue);
    expect(reversed['badgeCoins'], 5);
  });

  test('a later streak is left alone while counters still reverse', () {
    final moved = member()
      ..['currentStreak'] = 6
      ..['longestStreak'] = 6
      ..['lastActiveDate'] = DateTime(2026, 1, 6).millisecondsSinceEpoch;

    final undo = memberFieldsForUndo(
      member: moved,
      xpToRevert: 10,
      choreCoinsToRevert: 4,
      ledger: ledger(),
    );

    expect(undo.fields.containsKey('currentStreak'), isFalse);
    expect(undo.fields.containsKey('longestStreak'), isFalse);
    expect(undo.restoreLastActive, isFalse);
    expect(undo.fields['totalChoresCompleted'], 7);
    expect(undo.fields['roomChoresCompleted'], 2);
    expect(undo.fields['activeDays'], 3);
    expect(undo.fields['coins'], 40 - 4 - 5);
  });

  test('legacy completions reverse total chores only, not unstored grants', () {
    final undo = memberFieldsForUndo(
      member: member(),
      xpToRevert: 10,
      choreCoinsToRevert: 4,
      ledger: null,
    );

    expect(undo.fields['xp'], 90);
    expect(undo.fields['coins'], 36);
    expect(undo.fields['totalChoresCompleted'], 7);
    expect(undo.fields.containsKey('roomChoresCompleted'), isFalse);
    expect(undo.fields.containsKey('activeDays'), isFalse);
    expect(undo.fields.containsKey('currentStreak'), isFalse);
    expect(undo.restoreLastActive, isFalse);
    expect(undo.badgeCoins, 0);
    expect(shouldSubtractUndoRewards('completed', null), isTrue);
  });

  test(
    'day marker restores lastActiveDate when the streak update did not run',
    () {
      final stored = {
        'v': 1,
        'reversed': false,
        'totalChoresCompleted': 1,
        'badgeCoins': 0,
        'counters': {'activeDays': 1},
        'streak': {'applied': false},
        'dayMarker': {
          'applied': true,
          'prevMs': yesterday.millisecondsSinceEpoch,
          'wroteMs': today.millisecondsSinceEpoch,
        },
      };

      final undo = memberFieldsForUndo(
        member: member(),
        xpToRevert: 0,
        choreCoinsToRevert: 0,
        ledger: stored,
      );

      expect(undo.restoreLastActive, isTrue);
      expect(undo.lastActiveMs, yesterday.millisecondsSinceEpoch);
      expect(undo.fields.containsKey('currentStreak'), isFalse);
      expect(undo.fields['activeDays'], 3);
      expect(undo.fields['xp'], 100);
      expect(undo.fields['coins'], 40);
    },
  );

  test('unknown counter keys in a ledger are ignored', () {
    final stored = ledger()
      ..['counters'] = {'coins': 100, 'xp': 100, 'roomChoresCompleted': 1};

    final undo = memberFieldsForUndo(
      member: member(),
      xpToRevert: 10,
      choreCoinsToRevert: 4,
      ledger: stored,
    );

    expect(undo.fields['xp'], 90);
    expect(
      undo.fields['coins'],
      31,
    ); // badge coins still apply, not the fake key
    expect(undo.fields['roomChoresCompleted'], 2);
  });

  test('badge pass replaces the previous completion counters', () {
    final previous = markUndoLedgerReversed(ledger());
    final merged = mergeUndoLedger(previous, {
      'v': 1,
      'reversed': false,
      'badgeCoins': 2,
      'counters': {'laundryChoresCompleted': 1},
      'dayMarker': {'applied': false},
    });

    expect(merged['reversed'], isFalse);
    expect(merged['totalChoresCompleted'], 1);
    expect(merged['counters'], {'laundryChoresCompleted': 1});
    expect(merged['badgeCoins'], 2);
    expect((merged['streak'] as Map)['applied'], isTrue);

    final undo = memberFieldsForUndo(
      member: member(),
      xpToRevert: 10,
      choreCoinsToRevert: 4,
      ledger: merged,
    );
    expect(undo.fields.containsKey('roomChoresCompleted'), isFalse);
    expect(undo.fields['laundryChoresCompleted'], 0);
    expect(undo.fields['coins'], 40 - 4 - 2);
  });

  test('streak ledger records previous values only when the update ran', () {
    final idle = streakLedgerFromWrite(
      memberBefore: member(),
      streakFields: const {},
    );
    expect(idle, {'applied': false});

    final wrote = streakLedgerFromWrite(
      memberBefore: {
        'currentStreak': 4,
        'longestStreak': 9,
        'lastActiveDate': yesterday.millisecondsSinceEpoch,
      },
      streakFields: {
        'currentStreak': 5,
        'longestStreak': 9,
        'lastActiveDate': today.millisecondsSinceEpoch,
      },
    );
    expect(wrote['applied'], isTrue);
    expect(wrote['prevCurrent'], 4);
    expect(wrote['prevLongest'], 9);
    expect(wrote['wroteCurrent'], 5);
    expect(wrote['wroteLastActiveMs'], today.millisecondsSinceEpoch);

    final fresh = freshUndoLedger(totalChoresCompleted: 1, streak: wrote);
    expect(fresh['reversed'], isFalse);
    expect(fresh['totalChoresCompleted'], 1);
  });

  test('a badge pass does not attach to a later completion of the same chore', () {
    expect(
      badgePassStillOwnsGrant(status: 'completed', boundSeq: 10, currentSeq: 10),
      isTrue,
    );
    expect(
      badgePassStillOwnsGrant(status: 'pending', boundSeq: 10, currentSeq: 10),
      isTrue,
    );
    expect(
      badgePassStillOwnsGrant(status: 'completed', boundSeq: 10, currentSeq: 11),
      isFalse,
    );
    expect(
      badgePassStillOwnsGrant(status: 'assigned', boundSeq: 10, currentSeq: 10),
      isFalse,
    );
    expect(
      badgePassStillOwnsGrant(status: 'completed', boundSeq: null, currentSeq: null),
      isFalse,
    );
  });

  test('finishing the day still counts activeDays after the streak write', () {
    final today = DateTime(2026, 1, 5, 18);
    final yesterday = DateTime(2026, 1, 4);
    final streak = {
      'applied': true,
      'prevLastActiveMs': yesterday.millisecondsSinceEpoch,
      'wroteLastActiveMs': DateTime(2026, 1, 5).millisecondsSinceEpoch,
    };

    expect(
      completionCountsActiveDay(
        today: today,
        memberLastActive: DateTime(2026, 1, 5),
        streakLedger: streak,
      ),
      isTrue,
    );
    expect(
      activeDayPreviousMs(
        today: today,
        memberLastActive: DateTime(2026, 1, 5),
        streakLedger: streak,
      ),
      yesterday.millisecondsSinceEpoch,
    );

    expect(
      completionCountsActiveDay(
        today: today,
        memberLastActive: null,
        streakLedger: {
          'applied': true,
          'prevLastActiveMs': null,
          'wroteLastActiveMs': DateTime(2026, 1, 5).millisecondsSinceEpoch,
        },
      ),
      isTrue,
    );
  });

  test('a later chore the same day does not count another active day', () {
    final today = DateTime(2026, 1, 5, 18);
    expect(
      completionCountsActiveDay(
        today: today,
        memberLastActive: DateTime(2026, 1, 5),
        streakLedger: {'applied': false},
      ),
      isFalse,
    );
    expect(
      completionCountsActiveDay(
        today: today,
        memberLastActive: DateTime(2026, 1, 4),
        streakLedger: {'applied': false},
      ),
      isTrue,
    );
  });

  test('a later chore the same day does not count as a new active day', () {
    final today = DateTime(2026, 1, 5, 18);
    expect(isNewActiveDay(today: today, lastActive: null), isTrue);
    expect(
      isNewActiveDay(today: today, lastActive: DateTime(2026, 1, 4)),
      isTrue,
    );
    expect(
      isNewActiveDay(today: today, lastActive: DateTime(2026, 1, 5)),
      isFalse,
    );
    expect(
      isNewActiveDay(
        today: today,
        lastActive: DateTime(2026, 1, 5).millisecondsSinceEpoch,
      ),
      isFalse,
    );
  });

  test('category counters match the badge pass field names', () {
    expect(categoryCounterField(ChoreCategory.cleaning), 'roomChoresCompleted');
    expect(
      categoryCounterField(ChoreCategory.laundry),
      'laundryChoresCompleted',
    );
    expect(categoryCounterField(ChoreCategory.dishes), 'dishChoresCompleted');
    expect(categoryCounterField(ChoreCategory.trash), 'trashChoresCompleted');
    expect(categoryCounterField(ChoreCategory.petCare), 'petChoresCompleted');
    expect(categoryCounterField(ChoreCategory.other), isNull);
  });
}
