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
