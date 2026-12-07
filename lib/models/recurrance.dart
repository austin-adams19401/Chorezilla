import 'package:cloud_firestore/cloud_firestore.dart';

class Recurrence {
  /// 'once' | 'daily' | 'weekly' | 'custom' | 'alternating_weeks'
  ///
  /// - 'daily'             → every day
  /// - 'weekly'            → use [daysOfWeek] (1 = Mon ... 7 = Sun)
  /// - 'custom'            → use [intervalDays] + [startDate]
  /// - 'alternating_weeks' → every other week; [startDate] anchors the first
  ///                         "home" week (any day in that week works — it is
  ///                         internally normalised to Monday). Optionally use
  ///                         [daysOfWeek] to restrict to specific days within
  ///                         the home week.
  final String type;

  /// 1 = Monday ... 7 = Sunday (same as DateTime.weekday)
  final List<int>? daysOfWeek;

  /// 'HH:mm' – not heavily used yet, but kept for future.
  final String? timeOfDay;

  /// For 'custom' (e.g. every 2 days).
  final int? intervalDays;

  /// When this recurrence starts. Used especially for 'custom'.
  final DateTime? startDate;

  const Recurrence({
    required this.type,
    this.daysOfWeek,
    this.timeOfDay,
    this.intervalDays,
    this.startDate,
  });

  Map<String, dynamic> toMap() => {
    'type': type,
    'daysOfWeek': daysOfWeek,
    'timeOfDay': timeOfDay,
    'intervalDays': intervalDays,
    'startDate': startDate == null ? null : Timestamp.fromDate(startDate!),
  };

  factory Recurrence.fromMap(Map<String, dynamic>? data) {
    if (data == null) return const Recurrence(type: 'daily');

    final rawStart = data['startDate'];
    DateTime? startDate;
    if (rawStart is Timestamp) {
      startDate = rawStart.toDate();
    }

    return Recurrence(
      type: data['type'] as String? ?? 'daily',
      daysOfWeek: (data['daysOfWeek'] as List?)
          ?.map((e) => (e as num).toInt())
          .toList(),
      timeOfDay: data['timeOfDay'] as String?,
      intervalDays: (data['intervalDays'] as num?)?.toInt(),
      startDate: startDate,
    );
  }
}

/// Whether a `custom` recurrence occurs on [date].
///
/// The schedule create/edit UI ("Every X days") stores [Recurrence.intervalDays]
/// and [Recurrence.startDate]. That is the meaning both occurrence checks use.
///
/// Chores saved by the older chore editor stored `custom` as a weekday set
/// ([Recurrence.daysOfWeek]) and no interval. Those still occur on the saved
/// weekdays so existing chore documents keep their schedule.
///
/// A positive interval with no start date keeps the previous schedule-helper
/// behavior (`startDate ?? date`), so the day being tested is its own anchor
/// and the rule matches that day. A custom rule with neither a usable interval
/// nor any weekdays does not occur.
bool customRecurrenceOccursOnDate(Recurrence r, DateTime date) {
  final n = r.intervalDays;
  if (n != null && n > 0) {
    final start = r.startDate ?? date;
    final startDay = DateTime(start.year, start.month, start.day);
    final thisDay = DateTime(date.year, date.month, date.day);
    final diff = thisDay.difference(startDay).inDays;
    return diff >= 0 && diff % n == 0;
  }

  final days = r.daysOfWeek;
  if (days != null && days.isNotEmpty) {
    return days.contains(date.weekday);
  }
  return false;
}

/// Whether a chore schedule occurs on [date].
///
/// Assignment generation and the parent week grid both use this. The week
/// grid used to omit `alternating_weeks`, so those schedules never appeared
/// there even though assignments were created for them.
///
/// `alternating_weeks` is every other week. [Recurrence.startDate] anchors
/// the first home week (any day in that week; it is normalised to Monday).
/// A non-empty [Recurrence.daysOfWeek] limits the home week to those days.
/// A missing start date does not occur. Weeks before the anchor do not occur.
bool scheduleOccursOnDate(Recurrence r, DateTime date) {
  switch (r.type) {
    case 'daily':
      return true;

    case 'weekly':
      final days = r.daysOfWeek ?? const [];
      return days.contains(date.weekday);

    case 'custom':
      return customRecurrenceOccursOnDate(r, date);

    case 'once':
      final start = r.startDate;
      if (start == null) return false;
      final startDay = DateTime(start.year, start.month, start.day);
      final thisDay = DateTime(date.year, date.month, date.day);
      return startDay == thisDay;

    case 'alternating_weeks':
      final weeksDiff = alternatingWeekIndex(r, date);
      if (weeksDiff == null) return false;
      final isHomeWeek = weeksDiff >= 0 && weeksDiff % 2 == 0;
      if (!isHomeWeek) return false;
      return _alternatingDaySelected(r, date);

    default:
      return false;
  }
}

/// Whether an `alternating_weeks` fallback sibling should receive the chore
/// on [date].
///
/// The primary kid's schedule does not occur on an away week, on home-week
/// days outside [Recurrence.daysOfWeek], or before the anchor. Only the away
/// week is a substitution: the same weekdays the primary kid would do on a
/// home week. A missing start date does not substitute.
bool alternatingWeeksFallbackOccursOnDate(Recurrence r, DateTime date) {
  if (r.type != 'alternating_weeks') return false;
  final weeksDiff = alternatingWeekIndex(r, date);
  if (weeksDiff == null) return false;
  final isOffWeek = weeksDiff >= 0 && weeksDiff % 2 == 1;
  if (!isOffWeek) return false;
  return _alternatingDaySelected(r, date);
}

/// Week index of [date] relative to an alternating-weeks anchor.
///
/// 0 is the anchor's home week. Odd indexes at or after the anchor are away
/// weeks. Null when [r] has no start date. Weeks before the anchor are negative.
///
/// Parity uses calendar dates in UTC. Subtracting a [Duration] of 24-hour days
/// and then taking [DateTime.difference] in local time loses an hour across
/// the spring daylight-saving change, so a 7-day span becomes 6 and the away
/// week is treated as a home week until the fall change.
int? alternatingWeekIndex(Recurrence r, DateTime date) {
  final start = r.startDate;
  if (start == null) return null;
  final days = calendarMondayUtc(date).difference(calendarMondayUtc(start)).inDays;
  return days ~/ 7;
}

/// Monday of the calendar week containing [date], as a UTC date-only value.
DateTime calendarMondayUtc(DateTime date) {
  final day = DateTime.utc(date.year, date.month, date.day);
  return DateTime.utc(day.year, day.month, day.day - (day.weekday - 1));
}

/// Monday of the calendar week containing [date], as a local date-only value.
DateTime calendarMonday(DateTime date) {
  final monday = calendarMondayUtc(date);
  return DateTime(monday.year, monday.month, monday.day);
}

/// Home-week weekday filter. An empty or missing list means every day.
bool _alternatingDaySelected(Recurrence r, DateTime date) {
  final days = r.daysOfWeek;
  if (days != null && days.isNotEmpty) return days.contains(date.weekday);
  return true;
}
