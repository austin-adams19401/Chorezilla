/// Atomic bonus-job claim decisions.
///
/// The claim document id is one per chore per day and does not include the
/// kid, so two devices contend for the same Firestore document. Assignment
/// ids stay `bonus_{chore}_{member}_{day}` so 1.0.6 clients still recognize
/// the assignment the winner creates.
library;

class BonusAssignmentClaim {
  const BonusAssignmentClaim({
    required this.memberId,
    required this.status,
    this.memberName,
  });

  final String memberId;
  final String status;
  final String? memberName;

  /// Rejected rows do not hold the job. Every other status does.
  bool get blocksOthers => status != 'rejected';
}

enum BonusClaimOutcome { grantNew, alreadyMine, denied }

class BonusClaimDecision {
  const BonusClaimDecision._({required this.outcome, this.message});

  final BonusClaimOutcome outcome;
  final String? message;

  bool get denied => outcome == BonusClaimOutcome.denied;

  /// [claimExists] is the lock document for this chore and day.
  /// [assignments] are bonus assignments already stored for that day.
  static BonusClaimDecision evaluate({
    required String memberId,
    required bool claimExists,
    String? claimMemberId,
    String? claimMemberName,
    List<BonusAssignmentClaim> assignments = const [],
  }) {
    final owner = _clean(claimMemberId);
    // A rejected assignment releases the job. The claim doc can still be
    // sitting there until the next claim overwrites it.
    if (claimExists && _claimStillHeld(owner, assignments)) {
      if (owner != null && owner == memberId) {
        return const BonusClaimDecision._(
          outcome: BonusClaimOutcome.alreadyMine,
        );
      }
      return BonusClaimDecision._(
        outcome: BonusClaimOutcome.denied,
        message: bonusClaimTakenMessage(
          _clean(claimMemberName) ?? _nameFor(assignments, owner),
        ),
      );
    }

    final others = assignments.where(
      (a) => a.memberId.isNotEmpty && a.memberId != memberId && a.blocksOthers,
    );
    if (others.isNotEmpty) {
      return BonusClaimDecision._(
        outcome: BonusClaimOutcome.denied,
        message: bonusClaimTakenMessage(_clean(others.first.memberName)),
      );
    }

    final mineActive = assignments.any(
      (a) => a.memberId == memberId && a.blocksOthers,
    );
    if (mineActive) {
      return const BonusClaimDecision._(outcome: BonusClaimOutcome.alreadyMine);
    }
    return const BonusClaimDecision._(outcome: BonusClaimOutcome.grantNew);
  }
}

/// True when [owner] still has the job. No assignment row means the claim
/// stands. A row counts only while it is not rejected.
bool _claimStillHeld(String? owner, List<BonusAssignmentClaim> assignments) {
  if (owner == null) return true;
  final rows = assignments.where((a) => a.memberId == owner).toList();
  if (rows.isEmpty) return true;
  return rows.any((a) => a.blocksOthers);
}

String bonusClaimTakenMessage(String? memberName) {
  final name = _clean(memberName);
  if (name == null) {
    return 'Someone else already grabbed this bonus chore today.';
  }
  return '$name already grabbed this bonus chore today.';
}

class BonusAlreadyClaimedException implements Exception {
  const BonusAlreadyClaimedException(this.message);

  final String message;

  @override
  String toString() => message;
}

class BonusClaimResult {
  const BonusClaimResult({required this.assignmentId, required this.created});

  final String assignmentId;

  /// False when this kid already held the job. The assignment is not rewritten.
  final bool created;
}

/// One events document per chore per day. No member id, so every claimer
/// reads and writes the same path inside the transaction.
String bonusClaimDocId({required String choreId, required String dayKey}) {
  return 'bonus_claim_${choreId}_$dayKey';
}

/// Same id 1.0.6 writes when a kid picks up a bonus chore.
String bonusAssignmentDocId({
  required String choreId,
  required String memberId,
  required String dayKey,
}) {
  return 'bonus_${choreId}_${memberId}_$dayKey';
}

String? _clean(String? raw) {
  final trimmed = raw?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  return trimmed;
}

String? _nameFor(List<BonusAssignmentClaim> assignments, String? memberId) {
  if (memberId == null) return null;
  for (final assignment in assignments) {
    if (assignment.memberId == memberId) return _clean(assignment.memberName);
  }
  return null;
}
