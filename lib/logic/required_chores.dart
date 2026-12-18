import 'package:chorezilla/models/assignment.dart';
import 'package:chorezilla/models/common.dart';

/// A required chore the kid still has to do. A rejected one comes back so the
/// kid can try again.
bool isRequiredTodo(Assignment a) =>
    !a.bonus &&
    (a.status == AssignmentStatus.assigned ||
        a.status == AssignmentStatus.rejected);

/// Whether finishing [justCompleted] finished every required chore today.
///
/// [todays] is the kid's live list, so chores that loaded late or were added
/// since count too. Chores done before this session do not need redoing.
/// [justCompleted] and [submittedIds] count as done: those were submitted
/// here, and their new status may not be in the list yet.
bool isSilentNinjaEarned({
  required List<Assignment> todays,
  required Assignment justCompleted,
  Set<String> submittedIds = const {},
}) {
  if (justCompleted.bonus) return false;
  bool stillTodo(Assignment a) =>
      a.id != justCompleted.id &&
      !submittedIds.contains(a.id) &&
      isRequiredTodo(a);
  return todays.any((a) => a.id == justCompleted.id) && !todays.any(stillTodo);
}
