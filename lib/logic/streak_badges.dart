/// Streak value to use when checking streak badges for the completion in hand.
///
/// [currentStreak] and [lastActiveDate] are whatever the client has loaded.
/// The completion that finishes the day's required chores increments the
/// streak in the same moment, but that write is often not in memory yet.
/// Checking [currentStreak] alone is one completion late: a new 3-day streak
/// still sees 2 and the badge waits until the next day.
///
/// When [lastActiveDate] is already today, the loaded streak includes this
/// completion (or an earlier one today) and is used as-is.
///
/// [allRequiredDone] must mean the stored streak is moving now: every
/// required chore is `completed`. A photo-proof row that is only `pending`
/// does not count. Rejecting that proof must not leave a streak badge behind.
int streakAfterThisCompletion({
  required int currentStreak,
  required DateTime? lastActiveDate,
  required DateTime today,
  required bool allRequiredDone,
}) {
  final todayDay = DateTime(today.year, today.month, today.day);
  final lastDay = lastActiveDate == null
      ? null
      : DateTime(
          lastActiveDate.year,
          lastActiveDate.month,
          lastActiveDate.day,
        );
  if (lastDay == todayDay) return currentStreak;
  if (!allRequiredDone) return currentStreak;
  // Same yesterday as the streak write in complete/approve, so the badge
  // check and the stored streak agree.
  final yesterday = todayDay.subtract(const Duration(days: 1));
  if (lastDay == yesterday) return currentStreak + 1;
  return 1;
}

/// Whether one required chore counts toward the stored streak.
///
/// The streak write marks a row done only when its status is `completed`.
/// The chore being finished in this same write counts too, unless it still
/// needs approval: that submit stays `pending` until a parent accepts it.
bool countsTowardStoredStreak({
  required bool isCurrentCompletion,
  required bool requiresApproval,
  required bool isCompleted,
}) {
  if (isCurrentCompletion) {
    return isCompleted || !requiresApproval;
  }
  return isCompleted;
}
