import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:chorezilla/components/leveling.dart';
import 'package:chorezilla/models/chore.dart';

/// Member fields a completion may increment by a stored delta.
///
/// Anything else in a ledger `counters` map is ignored so undo cannot write
/// arbitrary member fields from a client-supplied map.
const reversibleCounterFields = <String>{
  'roomChoresCompleted',
  'laundryChoresCompleted',
  'dishChoresCompleted',
  'trashChoresCompleted',
  'petChoresCompleted',
  'activeDays',
};

/// Category counter incremented by the badge pass, or null for `other`.
String? categoryCounterField(ChoreCategory category) {
  switch (category) {
    case ChoreCategory.cleaning:
      return 'roomChoresCompleted';
    case ChoreCategory.laundry:
      return 'laundryChoresCompleted';
    case ChoreCategory.dishes:
      return 'dishChoresCompleted';
    case ChoreCategory.trash:
      return 'trashChoresCompleted';
    case ChoreCategory.petCare:
      return 'petChoresCompleted';
    case ChoreCategory.other:
      return null;
  }
}

/// What an undo can put back, and what it cannot.
///
/// Completions written by this version store an `undoLedger` on the
/// assignment as the grants happen:
///
/// * `totalChoresCompleted` — 1 on the write that marks the chore completed.
/// * `counters` — the category counter and `activeDays` the badge pass
///   actually incremented. The completion transaction does not touch those.
/// * `badgeCoins` — the coin bonus granted with badges for this completion.
/// * `streak` — the previous and written `currentStreak`, `longestStreak`,
///   and `lastActiveDate` when this completion's all-done streak update ran.
/// * `dayMarker` — the previous and written `lastActiveDate` when the badge
///   pass moved the active day and the streak update did not.
///
/// Undo subtracts those counter deltas and the badge coins, clamping at 0.
/// Streak numbers and `lastActiveDate` are restored only while the member
/// still holds the values this completion wrote. A later completion moves
/// those fields, and the snapshot is no longer the current streak, so they
/// are left alone.
///
/// Same-day limit: `activeDays` and `lastActiveDate` are recorded on the
/// first completion that counted that day. The badge pass reads the member
/// inside its transaction, so a stale cache does not record a second day.
/// Undoing the chore that counted the day still removes it even if another
/// chore was also completed that day, because the later chore stored a zero
/// delta. Category counters, `totalChoresCompleted`, and badge coins are one
/// grant per completion and reverse exactly.
///
/// Each submit writes `badgeGrantSeq`. The badge pass keeps that value and
/// writes only while it still matches, so a pass still running after undo
/// and a new completion does not add its coins to the later grant.
///
/// Assignments completed before the ledger existed have no record of the
/// category, `activeDays`, streak, or badge-coin grant. Undo still reverses
/// XP, the stored coin award, and `totalChoresCompleted` (that counter goes
/// up by exactly one in the same transaction that marks the chore completed).
/// The other fields are not guessed.
///
/// The badge stays unlocked. Only its coin bonus is taken back, so doing the
/// chore again does not pay that bonus a second time. `allTaskDaysCompleted`,
/// `peakCoins`, and the weekend dates are not in the ledger; they are not
/// reversed.
///
/// A second undo sees `status != completed` and returns. The ledger is also
/// marked `reversed`, so putting the status back to completed without a new
/// grant does not subtract again.
int? epochMillis(Object? value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is DateTime) return value.millisecondsSinceEpoch;
  if (value is Timestamp) return value.millisecondsSinceEpoch;
  return null;
}

int _nonNeg(Object? value) {
  if (value is! num) return 0;
  final n = value.toInt();
  return n < 0 ? 0 : n;
}

int _clamp0(int value) => value < 0 ? 0 : value;

int _intField(Map<String, dynamic> member, String key) {
  final value = member[key];
  if (value is num) return value.toInt();
  return 0;
}

/// Ledger written by the completion transaction, before the badge pass merges
/// category, active-day, and badge-coin grants.
Map<String, dynamic> freshUndoLedger({
  required int totalChoresCompleted,
  required Map<String, dynamic> streak,
}) {
  return {
    'v': 1,
    'reversed': false,
    'totalChoresCompleted': totalChoresCompleted,
    'streak': streak,
  };
}

/// Previous and written streak values for [streakFields] from `_streakUpdate`.
///
/// An empty [streakFields] means this completion did not change the streak
/// (the day was already counted, or the day was not finished).
Map<String, dynamic> streakLedgerFromWrite({
  required Map<String, dynamic> memberBefore,
  required Map<String, dynamic> streakFields,
}) {
  if (streakFields.isEmpty) return {'applied': false};
  return {
    'applied': true,
    'prevCurrent': _intField(memberBefore, 'currentStreak'),
    'prevLongest': _intField(memberBefore, 'longestStreak'),
    'prevLastActiveMs': epochMillis(memberBefore['lastActiveDate']),
    'wroteCurrent': _nonNeg(streakFields['currentStreak']),
    'wroteLongest': _nonNeg(streakFields['longestStreak']),
    'wroteLastActiveMs': epochMillis(streakFields['lastActiveDate']),
  };
}

/// Overlay [patch] onto [existing]. Counter, streak, and day-marker keys in
/// [patch] replace the previous completion's values so a re-done chore does
/// not undo both grants.
Map<String, dynamic> mergeUndoLedger(
  Object? existing,
  Map<String, dynamic> patch,
) {
  final base = <String, dynamic>{'v': 1, 'reversed': false};
  if (existing is Map) {
    for (final entry in existing.entries) {
      base[entry.key.toString()] = entry.value;
    }
  }
  for (final key in [
    'v',
    'reversed',
    'totalChoresCompleted',
    'badgeCoins',
    'badgeCoinsReversed',
    'streak',
    'dayMarker',
    'counters',
  ]) {
    if (patch.containsKey(key)) base[key] = patch[key];
  }
  return base;
}

/// Copy [ledger] with `reversed: true`. A missing ledger still records that
/// the rewards were taken back.
Map<String, dynamic> markUndoLedgerReversed(Object? ledger) {
  final next = mergeUndoLedger(ledger, {'reversed': true, 'v': 1});
  next['reversed'] = true;
  return next;
}

bool undoLedgerReversed(Object? ledger) {
  return ledger is Map && ledger['reversed'] == true;
}

/// False when undo must not subtract. A second undo is `assigned` (the first
/// undo already reopened the chore) or the ledger is marked reversed.
bool shouldSubtractUndoRewards(String status, Object? ledger) {
  if (status != 'completed') return false;
  if (undoLedgerReversed(ledger)) return false;
  return true;
}

/// Whether this badge pass is still the completion it started on.
///
/// Each submit writes a new `badgeGrantSeq`. After an undo, a new completion
/// of the same assignment gets a new seq. An in-flight pass must not merge
/// its old patch, or add its badge coins again, onto that later completion.
/// A missing seq does not match, including null with null.
bool badgePassStillOwnsGrant({
  required String status,
  required int? boundSeq,
  required int? currentSeq,
}) {
  if (status != 'pending' && status != 'completed') return false;
  if (boundSeq == null || currentSeq == null) return false;
  return boundSeq == currentSeq;
}

/// True when [lastActive] is not already on [today]'s calendar day.
bool isNewActiveDay({
  required DateTime today,
  required Object? lastActive,
}) {
  final ms = epochMillis(lastActive);
  if (ms == null) return true;
  final last = DateTime.fromMillisecondsSinceEpoch(ms);
  final lastDay = DateTime(last.year, last.month, last.day);
  final todayDay = DateTime(today.year, today.month, today.day);
  return lastDay != todayDay;
}

/// Whether this completion should add one `activeDays`.
///
/// A member `lastActiveDate` of today usually means an earlier chore already
/// counted the day. The exception is the chore that finishes the day: its
/// streak update writes `lastActiveDate` before the badge pass runs. That
/// write is recorded on [streakLedger] (`applied`, previous, and written).
/// When the previous date was not today, this completion is the one that
/// counted the day, including a day with only one required chore.
bool completionCountsActiveDay({
  required DateTime today,
  required Object? memberLastActive,
  required Object? streakLedger,
}) {
  if (isNewActiveDay(today: today, lastActive: memberLastActive)) return true;
  if (streakLedger is! Map || streakLedger['applied'] != true) return false;
  final wrote = streakLedger['wroteLastActiveMs'];
  if (epochMillis(wrote) == null) return false;
  if (isNewActiveDay(today: today, lastActive: wrote)) return false;
  return isNewActiveDay(
    today: today,
    lastActive: streakLedger['prevLastActiveMs'],
  );
}

/// Previous `lastActiveDate` to store when this completion counts the day.
///
/// If the streak update already moved the member to today, the previous date
/// is the one in [streakLedger], not the member's current value.
int? activeDayPreviousMs({
  required DateTime today,
  required Object? memberLastActive,
  required Object? streakLedger,
}) {
  if (streakLedger is Map &&
      streakLedger['applied'] == true &&
      epochMillis(streakLedger['wroteLastActiveMs']) != null &&
      !isNewActiveDay(
        today: today,
        lastActive: streakLedger['wroteLastActiveMs'],
      )) {
    return epochMillis(streakLedger['prevLastActiveMs']);
  }
  return epochMillis(memberLastActive);
}

/// Member-field changes for one undo. [apply] is false when this ledger was
/// already reversed, so calling undo again does not subtract twice.
class CompletionUndo {
  const CompletionUndo({
    required this.apply,
    this.fields = const {},
    this.restoreLastActive = false,
    this.lastActiveMs,
    this.badgeCoins = 0,
    this.totalChoresDelta = 0,
  });

  final bool apply;
  final Map<String, int> fields;
  final bool restoreLastActive;

  /// Previous `lastActiveDate` in epoch millis. Null with
  /// [restoreLastActive] clears the field.
  final int? lastActiveMs;
  final int badgeCoins;
  final int totalChoresDelta;

  static const skipped = CompletionUndo(apply: false);
}

/// Rewards to take back for a completed assignment.
///
/// [xpToRevert] and [choreCoinsToRevert] are the chore grant (see
/// `coinsToRevertOnUndo`). Badge coins come from [ledger] when it has them.
/// [ledger] null is a completion from before the ledger existed.
CompletionUndo memberFieldsForUndo({
  required Map<String, dynamic> member,
  required int xpToRevert,
  required int choreCoinsToRevert,
  required Object? ledger,
}) {
  if (undoLedgerReversed(ledger)) return CompletionUndo.skipped;

  final ledgerMap = ledger is Map
      ? Map<String, dynamic>.from(
          ledger.map((k, v) => MapEntry(k.toString(), v)),
        )
      : null;

  final totalDelta = ledgerMap == null
      ? 1
      : (ledgerMap.containsKey('totalChoresCompleted')
            ? _nonNeg(ledgerMap['totalChoresCompleted'])
            : 1);
  final badgeCoins = ledgerMap == null ? 0 : _nonNeg(ledgerMap['badgeCoins']);

  final xpAfter = _clamp0(_intField(member, 'xp') - _nonNeg(xpToRevert));
  final fields = <String, int>{
    'xp': xpAfter,
    // Stored level follows XP. Leaving the old level in place means an undone
    // level-up never crosses that level again, so it does not celebrate.
    'level': levelInfoForXp(xpAfter).level,
    'coins': _clamp0(
      _intField(member, 'coins') - _nonNeg(choreCoinsToRevert) - badgeCoins,
    ),
    'totalChoresCompleted': _clamp0(
      _intField(member, 'totalChoresCompleted') - totalDelta,
    ),
  };

  var restoreLastActive = false;
  int? lastActiveMs;

  if (ledgerMap != null) {
    final counters = ledgerMap['counters'];
    if (counters is Map) {
      for (final entry in counters.entries) {
        final key = entry.key.toString();
        if (!reversibleCounterFields.contains(key)) continue;
        final delta = _nonNeg(entry.value);
        if (delta == 0) continue;
        fields[key] = _clamp0(_intField(member, key) - delta);
      }
    }

    final streak = ledgerMap['streak'];
    final streakApplied = streak is Map && streak['applied'] == true;
    if (streakApplied) {
      if (_sameInt(member['currentStreak'], streak['wroteCurrent'])) {
        fields['currentStreak'] = _nonNeg(streak['prevCurrent']);
      }
      if (_sameInt(member['longestStreak'], streak['wroteLongest'])) {
        fields['longestStreak'] = _nonNeg(streak['prevLongest']);
      }
      if (_sameMillis(member['lastActiveDate'], streak['wroteLastActiveMs'])) {
        restoreLastActive = true;
        lastActiveMs = epochMillis(streak['prevLastActiveMs']);
      }
    } else {
      final day = ledgerMap['dayMarker'];
      if (day is Map &&
          day['applied'] == true &&
          _sameMillis(member['lastActiveDate'], day['wroteMs'])) {
        restoreLastActive = true;
        lastActiveMs = epochMillis(day['prevMs']);
      }
    }
  }

  return CompletionUndo(
    apply: true,
    fields: fields,
    restoreLastActive: restoreLastActive,
    lastActiveMs: lastActiveMs,
    badgeCoins: badgeCoins,
    totalChoresDelta: totalDelta,
  );
}

/// Coins left after rejecting a photo-proof chore.
///
/// The badge pass grants coins when the kid submits and records the amount
/// on the assignment. Reject subtracts that amount. The badge stays unlocked,
/// so a later redo does not pay it a second time unless [badgeCoinsToGrant]
/// restores a grant that reject already took back. A ledger already marked
/// `badgeCoinsReversed` is left alone.
int coinsAfterBadgeReject({
  required int currentCoins,
  required Object? ledger,
}) {
  if (ledger is! Map || ledger['badgeCoinsReversed'] == true) {
    return currentCoins;
  }
  return _clamp0(currentCoins - _nonNeg(ledger['badgeCoins']));
}

/// Coins this badge pass should add.
///
/// New unlocks pay their bonus. A redo after reject also pays the amount
/// reject took back, including when this pass unlocks a different badge.
/// Those coins are not part of [newlyEarnedCoins], because the earlier badge
/// is already owned.
int badgeCoinsToGrant({
  required int newlyEarnedCoins,
  required Object? existingLedger,
}) {
  var restored = 0;
  if (existingLedger is Map && existingLedger['badgeCoinsReversed'] == true) {
    restored = _nonNeg(existingLedger['badgeCoins']);
  }
  final earned = newlyEarnedCoins < 0 ? 0 : newlyEarnedCoins;
  return earned + restored;
}

bool _sameInt(Object? memberValue, Object? wrote) {
  if (wrote is! num) return false;
  final current = memberValue is num ? memberValue.toInt() : 0;
  return current == wrote.toInt();
}

bool _sameMillis(Object? memberValue, Object? wroteMs) {
  // A missing "wrote" value means this completion did not record the date it
  // stored. Matching null to null would otherwise write the previous date
  // back onto a member who has none.
  if (wroteMs is! num) return false;
  return epochMillis(memberValue) == epochMillis(wroteMs);
}
