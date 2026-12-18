import 'package:chorezilla/models/assignment.dart';
import 'package:chorezilla/models/common.dart';

/// A required chore the kid still has to do. A rejected one comes back so the
/// kid can try again.
bool isRequiredTodo(Assignment a) =>
    !a.bonus &&
    (a.status == AssignmentStatus.assigned ||
        a.status == AssignmentStatus.rejected);

/// Whether the day counts toward the streak: every required chore in
/// [todays] is completed, counting [completingId] (being completed right
/// now) as done. Bonus chores are ignored, and a day with no required chores
/// does not count.
bool allRequiredChoresDone(List<Assignment> todays, String completingId) {
  final required = todays.where((a) => !a.bonus);
  return required.isNotEmpty &&
      required.every(
        (a) => a.id == completingId || a.status == AssignmentStatus.completed,
      );
}

/// Whether every required chore in [todays] is submitted or completed.
///
/// [todays] must be a fresh read of the kid's day, taken after the chore
/// that was just finished is saved. Bonus chores are ignored.
bool isSilentNinjaEarned(List<Assignment> todays) =>
    todays.any((a) => !a.bonus) && !todays.any(isRequiredTodo);
