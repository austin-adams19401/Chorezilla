import 'package:chorezilla/logic/bonus_claim.dart';
import 'package:flutter_test/flutter_test.dart';

BonusAssignmentClaim _row(String memberId, String status, {String? name}) {
  return BonusAssignmentClaim(
    memberId: memberId,
    status: status,
    memberName: name,
  );
}

void main() {
  test('the first claimer is granted', () {
    final decision = BonusClaimDecision.evaluate(
      memberId: 'kid-a',
      claimExists: false,
    );
    expect(decision.outcome, BonusClaimOutcome.grantNew);
    expect(decision.denied, isFalse);
  });

  test('the same kid claiming again keeps the job', () {
    final decision = BonusClaimDecision.evaluate(
      memberId: 'kid-a',
      claimExists: true,
      claimMemberId: 'kid-a',
      claimMemberName: 'Alex',
    );
    expect(decision.outcome, BonusClaimOutcome.alreadyMine);
  });

  test('a second kid is denied with the first kid\'s name', () {
    final decision = BonusClaimDecision.evaluate(
      memberId: 'kid-b',
      claimExists: true,
      claimMemberId: 'kid-a',
      claimMemberName: 'Alex',
    );
    expect(decision.denied, isTrue);
    expect(decision.message, 'Alex already grabbed this bonus chore today.');
    final error = BonusAlreadyClaimedException(decision.message!);
    expect(error.toString(), decision.message);
    expect(error.toString().toLowerCase(), isNot(contains('exception')));
  });

  test('a claim with no name still gets a friendly denial', () {
    final decision = BonusClaimDecision.evaluate(
      memberId: 'kid-b',
      claimExists: true,
      claimMemberId: '  ',
      claimMemberName: ' ',
    );
    expect(
      decision.message,
      'Someone else already grabbed this bonus chore today.',
    );
  });

  test('an active 1.0.6 assignment blocks a different kid', () {
    final decision = BonusClaimDecision.evaluate(
      memberId: 'kid-b',
      claimExists: false,
      assignments: [_row('kid-a', 'assigned', name: 'Sam')],
    );
    expect(decision.denied, isTrue);
    expect(decision.message, 'Sam already grabbed this bonus chore today.');
  });

  test('pending and completed assignments block a different kid', () {
    for (final status in ['pending', 'completed']) {
      final decision = BonusClaimDecision.evaluate(
        memberId: 'kid-b',
        claimExists: false,
        assignments: [_row('kid-a', status, name: 'Sam')],
      );
      expect(decision.denied, isTrue, reason: status);
    }
  });

  test('a rejected assignment does not block a new claim', () {
    final decision = BonusClaimDecision.evaluate(
      memberId: 'kid-b',
      claimExists: false,
      assignments: [_row('kid-a', 'rejected', name: 'Sam')],
    );
    expect(decision.outcome, BonusClaimOutcome.grantNew);
  });

  test('a rejected claim holder does not block the next kid', () {
    final decision = BonusClaimDecision.evaluate(
      memberId: 'kid-b',
      claimExists: true,
      claimMemberId: 'kid-a',
      claimMemberName: 'Alex',
      assignments: [_row('kid-a', 'rejected', name: 'Alex')],
    );
    expect(decision.outcome, BonusClaimOutcome.grantNew);
  });

  test('the same kid can reclaim after their bonus was rejected', () {
    final decision = BonusClaimDecision.evaluate(
      memberId: 'kid-a',
      claimExists: true,
      claimMemberId: 'kid-a',
      claimMemberName: 'Alex',
      assignments: [_row('kid-a', 'rejected', name: 'Alex')],
    );
    expect(decision.outcome, BonusClaimOutcome.grantNew);
  });

  test('an active claim is kept when the holder also has a rejected row', () {
    final decision = BonusClaimDecision.evaluate(
      memberId: 'kid-b',
      claimExists: true,
      claimMemberId: 'kid-a',
      claimMemberName: 'Alex',
      assignments: [
        _row('kid-a', 'rejected', name: 'Alex'),
        _row('kid-a', 'pending', name: 'Alex'),
      ],
    );
    expect(decision.denied, isTrue);
  });

  test('this kid\'s existing assignment is not created again', () {
    final decision = BonusClaimDecision.evaluate(
      memberId: 'kid-a',
      claimExists: false,
      assignments: [_row('kid-a', 'assigned', name: 'Alex')],
    );
    expect(decision.outcome, BonusClaimOutcome.alreadyMine);
  });

  test('the holder is not denied by a leftover assignment', () {
    final decision = BonusClaimDecision.evaluate(
      memberId: 'kid-a',
      claimExists: true,
      claimMemberId: 'kid-a',
      claimMemberName: 'Alex',
      assignments: [_row('kid-b', 'assigned', name: 'Sam')],
    );
    expect(decision.outcome, BonusClaimOutcome.alreadyMine);
  });

  test('claim document id is one per chore per day', () {
    const day = '2026-11-30';
    final id = bonusClaimDocId(choreId: 'chore1', dayKey: day);
    expect(id, bonusClaimDocId(choreId: 'chore1', dayKey: day));
    expect(id, isNot(bonusClaimDocId(choreId: 'chore1', dayKey: '2026-12-01')));
    expect(id, isNot(bonusClaimDocId(choreId: 'chore2', dayKey: day)));
    expect(id.contains('kid'), isFalse);
    expect(id, 'bonus_claim_chore1_$day');
  });

  test('assignment ids stay compatible with 1.0.6', () {
    expect(
      bonusAssignmentDocId(
        choreId: 'chore1',
        memberId: 'kid-a',
        dayKey: '2026-11-30',
      ),
      'bonus_chore1_kid-a_2026-11-30',
    );
  });
}
