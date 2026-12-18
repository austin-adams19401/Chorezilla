import 'package:chorezilla/logic/required_chores.dart';
import 'package:chorezilla/models/assignment.dart';
import 'package:chorezilla/models/common.dart';
import 'package:flutter_test/flutter_test.dart';

Assignment _chore(
  String id, [
  AssignmentStatus status = AssignmentStatus.assigned,
  bool bonus = false,
]) => Assignment(
  id: id,
  familyId: 'f1',
  memberId: 'kid1',
  memberName: 'Sam',
  choreId: 'chore-$id',
  choreTitle: id,
  difficulty: 1,
  xp: 10,
  coinAward: 1,
  status: status,
  bonus: bonus,
);

void main() {
  const assigned = AssignmentStatus.assigned;
  const pending = AssignmentStatus.pending;
  const completed = AssignmentStatus.completed;
  const rejected = AssignmentStatus.rejected;

  test('the to do list has assigned and rejected required chores only', () {
    expect(isRequiredTodo(_chore('a', assigned)), isTrue);
    expect(isRequiredTodo(_chore('a', rejected)), isTrue);
    expect(isRequiredTodo(_chore('a', pending)), isFalse);
    expect(isRequiredTodo(_chore('a', completed)), isFalse);
    expect(isRequiredTodo(_chore('a', assigned, true)), isFalse);
    expect(isRequiredTodo(_chore('a', rejected, true)), isFalse);
  });

  group('Silent Ninja', () {
    test('every required chore has to be submitted or completed', () {
      expect(
        isSilentNinjaEarned([_chore('a', completed), _chore('b', pending)]),
        isTrue,
      );
      expect(
        isSilentNinjaEarned([
          _chore('a', completed),
          _chore('b', pending),
          _chore('c'),
        ]),
        isFalse,
      );
    });

    test('a chore that was undone or rejected is still required', () {
      expect(
        isSilentNinjaEarned([_chore('a', rejected), _chore('b', pending)]),
        isFalse,
      );
      expect(
        isSilentNinjaEarned([_chore('a', assigned), _chore('b', completed)]),
        isFalse,
      );
    });

    test('bonus chores never count toward it or against it', () {
      expect(
        isSilentNinjaEarned([
          _chore('a', completed),
          _chore('x', assigned, true),
        ]),
        isTrue,
      );
      expect(isSilentNinjaEarned([_chore('x', completed, true)]), isFalse);
    });

    test('a day with no chores earns nothing', () {
      expect(isSilentNinjaEarned([]), isFalse);
    });
  });
}
