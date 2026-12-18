/// Time left until the next local midnight after [now].
///
/// Built from calendar fields, so a 23 or 25 hour day (clock change) still
/// lands on midnight.
Duration untilNextLocalMidnight(DateTime now) =>
    DateTime(now.year, now.month, now.day + 1).difference(now);
