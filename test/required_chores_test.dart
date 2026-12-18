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
    bool earned(List<Assignment> todays, Assignment done) =>
        isSilentNinjaEarned(todays: todays, justCompleted: done);

    test('chores that load after the first one still have to be done', () {
      final a = _chore('a');
      expect(earned([a, _chore('b'), _chore('c'), _chore('d')], a), isFalse);
      expect(
        earned([
          _chore('a', completed),
          _chore('b', pending),
          _chore('c', completed),
          _chore('d'),
        ], _chore('d')),
        isTrue,
      );
    });

    test('the only chore counts before its new status arrives', () {
      expect(earned([_chore('a')], _chore('a')), isTrue);
    });

    test('a chore that was undone or rejected is still required', () {
      final b = _chore('b');
      expect(earned([_chore('a', assigned), b], b), isFalse);
      expect(earned([_chore('a', rejected), b], b), isFalse);
      // Redoing the rejected one last finishes the day.
      expect(
        earned([_chore('a', rejected), _chore('b', pending)], _chore('a')),
        isTrue,
      );
    });

    test(
      'a chore submitted a moment ago counts before the list catches up',
      () {
        final list = [_chore('a'), _chore('b')];
        expect(earned(list, _chore('b')), isFalse);
        expect(
          isSilentNinjaEarned(
            todays: list,
            justCompleted: _chore('b'),
            submittedIds: {'a'},
          ),
          isTrue,
        );
      },
    );

    test('bonus chores never count toward it or against it', () {
      final bonus = _chore('x', assigned, true);
      expect(earned([_chore('a', completed), bonus], bonus), isFalse);
      expect(earned([_chore('a'), bonus], _chore('a')), isTrue);
    });

    test('a list that is empty or for another kid earns nothing', () {
      expect(earned([], _chore('a')), isFalse);
      expect(earned([_chore('z', completed)], _chore('a')), isFalse);
    });
  });
}
