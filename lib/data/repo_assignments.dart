// lib/data/repo_assignments.dart
part of 'chorezilla_repo.dart';

class _BonusClaimWrite {
  const _BonusClaimWrite(this.decision, this.created);

  final BonusClaimDecision decision;
  final bool created;
}

extension AssignmentRepo on ChorezillaRepo {
  // Watchers (assignments)
  Stream<List<Assignment>> watchAssignmentsForMember(
    String familyId, {
    required String memberId,
    List<AssignmentStatus>? statuses,
  }) {
    Query q = assignmentsColl(
      firebaseDB,
      familyId,
    ).where('memberId', isEqualTo: memberId);
    if (statuses != null && statuses.isNotEmpty) {
      q = q.where('status', whereIn: statuses.map(statusToString).toList());
    }
    q = q.orderBy('due');
    return q.snapshots().map((s) => s.docs.map(Assignment.fromDoc).toList());
  }

  // Watch assignments due in [start, end). Filter status in memory to avoid composite indexes.
  Stream<List<Assignment>> watchAssignmentsDueRange(
    String familyId, {
    required DateTime start,
    required DateTime end,
  }) {
  final q = assignmentsColl(firebaseDB, familyId)
        .where('due', isGreaterThanOrEqualTo: Timestamp.fromDate(start))
        .where('due', isLessThan: Timestamp.fromDate(end))
        .orderBy('due');

    return q.snapshots().map((s) => s.docs.map(Assignment.fromDoc).toList());
  }

  Stream<List<Assignment>> watchAssignmentsDueToday(String familyId) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dayKey = _dayKeyFor(today);

    // Super simple query: equality on dayKey only.
    // No orderBy → no composite index required, avoids subtle index/remote issues.
    final q = assignmentsColl(
      firebaseDB,
      familyId,
    ).where('dayKey', isEqualTo: dayKey);

    return q.snapshots().map((s) {
      final list = s.docs.map(Assignment.fromDoc).toList()
        ..sort((a, b) {
          final ad = a.due;
          final bd = b.due;
          if (ad == null && bd == null) {
            return a.choreTitle.compareTo(b.choreTitle);
          } else if (ad == null) {
            return 1;
          } else if (bd == null) {
            return -1;
          } else {
            final cmp = ad.compareTo(bd);
            return cmp != 0 ? cmp : a.choreTitle.compareTo(b.choreTitle);
          }
        });

      debugPrint(
        'watchAssignmentsDueToday: fam=$familyId dayKey=$dayKey count=${list.length}',
      );
      return list;
    });
  }

  Stream<List<ChoreMemberSchedule>> watchAllChoreMemberSchedules(
    String familyId,
  ) {
    return choreMemberSchedulesColl(firebaseDB, familyId)
        .where('active', isEqualTo: true)
        .snapshots()
        .map((s) => s.docs.map(ChoreMemberSchedule.fromDoc).toList());
  }

  Stream<List<Assignment>> watchReviewQueue(String familyId) {
    final pending = statusToString(AssignmentStatus.pending);

    return assignmentsColl(firebaseDB, familyId)
        .where('requiresApproval', isEqualTo: true)
        .where('status', isEqualTo: pending)
        .orderBy('due')
        .snapshots()
        .map((s) => s.docs.map(Assignment.fromDoc).toList());
  }

Future<List<String>> assignChoreToMembers(
    String familyId, {
    required Chore chore,
    required List<Member> members,
    required DateTime due,
    required FamilySettings settings,
  }) async {
    final batch = firebaseDB.batch();
    final createdIds = <String>[];

    // Normalize to calendar day and build a stable dayKey
    final normalizedDue = DateTime(due.year, due.month, due.day);
    final dayKey = _dayKeyFor(normalizedDue);

    for (final m in members) {
      final ref = assignmentsColl(firebaseDB, familyId).doc();
      final awards = calcAwards(
        difficulty: chore.difficulty,
        settings: settings,
      );

      createdIds.add(ref.id);

      batch.set(ref, {
        'familyId': familyId,
        'memberId': m.id,
        'memberName': m.displayName,
        'choreId': chore.id,
        'choreTitle': chore.title,
        'choreIcon': chore.icon,
        'difficulty': chore.difficulty,
        'xp': awards.xp,
        'coinAward': awards.coins,
        'requiresApproval': chore.requiresApproval,
        'requirePhoto': chore.requirePhoto,
        'status': 'assigned',
        'assignedAt': FieldValue.serverTimestamp(),
        'createdAt': FieldValue.serverTimestamp(),
        'due': Timestamp.fromDate(normalizedDue),
        'dayKey': dayKey,
        'proof': null,
        'bonus': false,
      });
    }

    await batch.commit();
    return createdIds;
  }

  // Helper in this file (private to the library)
  String _dayKeyFor(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  /// Claims a bonus chore for [member] today.
  ///
  /// The lock is one events document per chore per day, created in the same
  /// transaction as the assignment. Events is an existing family collection:
  /// parents and kids can already read and create those docs, 1.0.6 never
  /// lists them, and a get-by-id does not need a composite index. A missing
  /// lock means nobody has claimed it yet, which is how older data behaves.
  ///
  /// [familyMemberIds] is used only to read the deterministic assignment ids
  /// 1.0.6 already writes, so a new client will not take a job an older
  /// client already holds. Throws [BonusAlreadyClaimedException] when
  /// another kid owns the lock.
  Future<BonusClaimResult> createBonusAssignment(
    String familyId, {
    required Chore chore,
    required Member member,
    required FamilySettings settings,
    Iterable<String> familyMemberIds = const [],
  }) async {
    final db = firebaseDB;
    final assignmentsRef = assignmentsColl(db, familyId);

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dayKey = _dayKeyFor(today);
    final assignmentId = bonusAssignmentDocId(
      choreId: chore.id,
      memberId: member.id,
      dayKey: dayKey,
    );
    // families/{familyId}/events/bonus_claim_{choreId}_{dayKey}
    final claimRef = eventsColl(db, familyId).doc(
      bonusClaimDocId(choreId: chore.id, dayKey: dayKey),
    );
    final assignmentRef = assignmentsRef.doc(assignmentId);
    final memberIds = <String>{
      if (member.id.isNotEmpty) member.id,
      for (final id in familyMemberIds)
        if (id.isNotEmpty) id,
    };
    final awards = calcAwards(difficulty: chore.difficulty, settings: settings);

    final written = await db.runTransaction((tx) async {
      // Reads first. The claim doc is the atomic lock; assignment reads
      // notice a job that 1.0.6 already handed out.
      final claimSnap = await tx.get(claimRef);
      final claimData = claimSnap.data() as Map<String, dynamic>?;

      final existing = <BonusAssignmentClaim>[];
      for (final id in memberIds) {
        final ref = assignmentsRef.doc(
          bonusAssignmentDocId(
            choreId: chore.id,
            memberId: id,
            dayKey: dayKey,
          ),
        );
        final snap = await tx.get(ref);
        if (!snap.exists) continue;
        final data = snap.data() as Map<String, dynamic>? ?? {};
        final storedMemberId = (data['memberId'] as String?)?.trim();
        existing.add(
          BonusAssignmentClaim(
            memberId: storedMemberId != null && storedMemberId.isNotEmpty
                ? storedMemberId
                : id,
            memberName: data['memberName'] as String?,
            status: (data['status'] as String?) ?? 'assigned',
          ),
        );
      }

      final decision = BonusClaimDecision.evaluate(
        memberId: member.id,
        claimExists: claimSnap.exists,
        claimMemberId: claimData?['memberId'] as String?,
        claimMemberName: claimData?['memberName'] as String?,
        assignments: existing,
      );
      if (decision.denied) {
        return _BonusClaimWrite(decision, false);
      }

      // grantNew also reopens a rejected assignment and replaces a stale
      // claim. alreadyMine must not touch an active assignment.
      final freshClaim = decision.outcome == BonusClaimOutcome.grantNew;
      if (freshClaim || !claimSnap.exists) {
        tx.set(claimRef, {
          'type': 'bonus_claim',
          'familyId': familyId,
          'choreId': chore.id,
          'dayKey': dayKey,
          'memberId': member.id,
          'memberName': member.displayName,
          'assignmentId': assignmentId,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
      if (freshClaim) {
        tx.set(assignmentRef, {
          'familyId': familyId,
          'memberId': member.id,
          'memberName': member.displayName,
          'choreId': chore.id,
          'choreTitle': chore.title,
          'choreIcon': chore.icon,
          'difficulty': chore.difficulty,
          'xp': awards.xp,
          'coinAward': awards.coins,
          'requiresApproval': chore.requiresApproval,
          'requirePhoto': chore.requirePhoto,
          'status': 'assigned',
          'assignedAt': FieldValue.serverTimestamp(),
          'createdAt': FieldValue.serverTimestamp(),
          'due': Timestamp.fromDate(today),
          'dayKey': dayKey,
          'bonus': true,
        });
      }
      return _BonusClaimWrite(decision, freshClaim);
    });

    if (written.decision.denied) {
      final message =
          written.decision.message ?? bonusClaimTakenMessage(null);
      debugPrint(
        'createBonusAssignment: chore=${chore.id} dayKey=$dayKey '
        'denied for member=${member.id}: $message',
      );
      throw BonusAlreadyClaimedException(message);
    }

    return BonusClaimResult(
      assignmentId: assignmentId,
      created: written.created,
    );
  }

    /// When a bonus assignment for a chore is completed (or marked pending),
  /// we auto-reject other kids' bonus assignments for the same chore + day.
  Future<void> expireSiblingBonusAssignments({
    required String familyId,
    required String choreId,
    required DateTime? due,
    required String winningAssignmentId,
  }) async {
    final db = firebaseDB;
    final assignmentsRef = assignmentsColl(db, familyId);

    // If due is missing for some reason, we still do a best-effort shrink
    // by just choreId + bonus + status.
    Query q = assignmentsRef
        .where('choreId', isEqualTo: choreId)
        .where('bonus', isEqualTo: true)
        .where('status', whereIn: ['assigned', 'pending']);

    if (due != null) {
      // Normalize to date (midnight) to match how you write `due`.
      final normalized = DateTime(due.year, due.month, due.day);
      q = q.where('due', isEqualTo: Timestamp.fromDate(normalized));
    }

    final snap = await q.get();
    if (snap.docs.isEmpty) return;

    final batch = db.batch();
    final now = FieldValue.serverTimestamp();

    for (final doc in snap.docs) {
      if (doc.id == winningAssignmentId) continue; // keep the winner

      batch.update(doc.reference, {
        'status': 'rejected',
        'rejectedReason': 'bonus_taken_by_other_kid',
        'updatedAt': now,
      });
    }

    await batch.commit();
  }

/// Completes [assignmentId].
///
/// Returns false when nothing was earned: the chore was already finished, or
/// the kid is away on the due date. Away days are marked completed with no
/// XP, coins, streak, or chore count so the row leaves the to-do list and a
/// later undo does not take rewards that were never given. Kids can update
/// assignments but cannot delete them, so the row stays with a zero grant.
Future<bool> completeAssignment(
    String familyId,
    String assignmentId, {
    String? note,
  }) async {
    final db = firebaseDB;
    final assignRef = assignmentsColl(db, familyId).doc(assignmentId);

    return db.runTransaction<bool>((tx) async {
      final snap = await tx.get(assignRef);
      if (!snap.exists) {
        throw Exception('Assignment not found');
      }

      final data = snap.data() as Map<String, dynamic>;

      final String status = (data['status'] as String?) ?? 'assigned';
      final bool requiresApproval =
          (data['requiresApproval'] as bool?) ?? false;
      final String? memberId = data['memberId'] as String?;
      final int xp = (data['xp'] as num?)?.toInt() ?? 0;
      final int coins = (data['coinAward'] as num?)?.toInt() ?? 0;

      if (memberId == null || memberId.isEmpty) {
        throw Exception('Assignment missing memberId');
      }

      // If it's already pending or completed, do nothing.
      if (status == 'pending' || status == 'completed') {
        return false;
      }

      // Read member before any writes (Firestore transaction rule).
      final memberRef = membersColl(db, familyId).doc(memberId);
      final memSnap = await tx.get(memberRef);
      final memData =
          memSnap.exists
              ? (memSnap.data() as Map<String, dynamic>)
              : <String, dynamic>{};

      final dueRaw = data['due'];
      final dueDate = dueRaw is Timestamp ? dueRaw.toDate() : DateTime.now();
      if (memberRecordIsAwayOn(memData, dueDate)) {
        // Excused. Zero the stored award so undo cannot claw back coins or
        // XP the kid never received, and record an empty ledger.
        tx.update(assignRef, {
          'status': 'completed',
          'completedAt': FieldValue.serverTimestamp(),
          'xp': 0,
          'coinAward': 0,
          'undoLedger': freshUndoLedger(
            totalChoresCompleted: 0,
            streak: const {'applied': false},
          ),
        });
        return false;
      }

      final now = FieldValue.serverTimestamp();
      final updates = <String, dynamic>{'completedAt': now};

      // Optional: attach / merge note into proof
      if (note != null && note.isNotEmpty) {
        final existingProof =
            (data['proof'] as Map<String, dynamic>?) ?? <String, dynamic>{};
        updates['proof'] = {...existingProof, 'note': note};
      }

      if (requiresApproval) {
        // No XP/coins yet — parent approval will handle rewards.
        // A new seq so an in-flight badge pass cannot attach to a later submit.
        updates['status'] = 'pending';
        updates['badgeGrantSeq'] = DateTime.now().microsecondsSinceEpoch;
        tx.update(assignRef, updates);
        return true;
      }

      updates['status'] = 'completed';
      updates['badgeGrantSeq'] = DateTime.now().microsecondsSinceEpoch;

      final String? dayKey = data['dayKey'] as String?;
      final bool allDone =
          dayKey != null
              ? await _allNonBonusChoresDone(
                familyId,
                memberId,
                dayKey,
                assignmentId,
              )
              : false;

      final streakFields =
          allDone ? _streakUpdate(memData, DateTime.now()) : <String, dynamic>{};
      // Replace any ledger left by an earlier undo. The badge pass merges
      // category, activeDays, and badge coins onto this map afterward.
      updates['undoLedger'] = freshUndoLedger(
        totalChoresCompleted: 1,
        streak: streakLedgerFromWrite(
          memberBefore: memData,
          streakFields: streakFields,
        ),
      );
      tx.update(assignRef, updates);

      tx.update(memberRef, {
        'xp': FieldValue.increment(xp),
        'coins': FieldValue.increment(coins),
        'totalChoresCompleted': FieldValue.increment(1),
        ...streakFields,
      });
      return true;
    });
  }

  // Parent approves: update assignment + increment kid xp/coins + add event
  Future<void> approveAssignment(
    String familyId,
    String assignmentId, {
    String? parentMemberId,
  }) async {
    final asnRef = assignmentsColl(firebaseDB, familyId).doc(assignmentId);

    await firebaseDB.runTransaction((tx) async {
      final asnSnap = await tx.get(asnRef);
      if (!asnSnap.exists) throw Exception('Assignment not found');

      final asn = Assignment.fromDoc(asnSnap);

      debugPrint('APPROVING: chore ${asn.choreTitle} - ${asn.status}');
      debugPrint('APPROVING: requires approval? ${asn.requiresApproval}');

      if (asn.requiresApproval == false || asn.status != AssignmentStatus.pending) {
        throw Exception('Only pending assignments can be approved');
      }

      final memberRef = membersColl(firebaseDB, familyId).doc(asn.memberId);
      final memSnap = await tx.get(memberRef);
      if (!memSnap.exists) throw Exception('Member not found');

      // Use the coin award stored on the assignment at creation time so the
      // kid always gets exactly what was shown to them, regardless of any
      // subsequent changes to family settings.
      final coins = asn.coinAward;

      final memData = memSnap.data() as Map<String, dynamic>;

      final String? dayKey = asn.due != null ? _dayKeyFor(asn.due!) : null;
      final bool allDone =
          dayKey != null
              ? await _allNonBonusChoresDone(
                familyId,
                asn.memberId,
                dayKey,
                assignmentId,
              )
              : false;

      final streakFields =
          allDone ? _streakUpdate(memData, DateTime.now()) : <String, dynamic>{};
      final raw = asnSnap.data() as Map<String, dynamic>? ?? {};
      // Keep category / badge-coin grants the kid's submit already recorded.
      tx.update(asnRef, {
        'status': 'completed',
        'approvedAt': FieldValue.serverTimestamp(),
        'undoLedger': mergeUndoLedger(raw['undoLedger'], {
          'v': 1,
          'reversed': false,
          'totalChoresCompleted': 1,
          'streak': streakLedgerFromWrite(
            memberBefore: memData,
            streakFields: streakFields,
          ),
        }),
      });

      tx.update(memberRef, {
        'xp': FieldValue.increment(asn.xp),
        'coins': FieldValue.increment(coins),
        'totalChoresCompleted': FieldValue.increment(1),
        ...streakFields,
      });

      final evRef = eventsColl(firebaseDB, familyId).doc();
      tx.set(evRef, {
        'type': 'assignment_approved',
        'actorMemberId': parentMemberId,
        'targetMemberId': asn.memberId,
        'payload': {'assignmentId': asn.id, 'xp': asn.xp, 'coins': coins},
        'createdAt': FieldValue.serverTimestamp(),
      });
    });
  }

Future<void> undoAssignmentCompletion(
    String familyId,
    String assignmentId, {
    String? parentMemberId,
  }) async {
    final famRef = familyDoc(firebaseDB, familyId);
    final asnRef = assignmentsColl(firebaseDB, familyId).doc(assignmentId);

    await firebaseDB.runTransaction((tx) async {
      // 1) READ: assignment
      final asnSnap = await tx.get(asnRef);
      if (!asnSnap.exists) throw Exception('Assignment not found');

      final asn = Assignment.fromDoc(asnSnap);

      // Only completed assignments can be undone
      if (asn.status != AssignmentStatus.completed) {
        return;
      }

      // 2) READ: family only for old approved docs that have no coinAward.
      // Reverse the amount stored on the assignment. Falling back to the
      // current rate * xp would take a different number of coins than the
      // kid was given whenever coin-per-point changed after the assignment
      // was created.
      final raw = asnSnap.data() as Map<String, dynamic>? ?? {};
      final int xpToRevert = asn.xp;
      double coinPerPoint = 0;
      final storedCoinAward = raw['coinAward'];
      if (storedCoinAward is! num && asn.requiresApproval) {
        final famSnap = await tx.get(famRef);
        if (!famSnap.exists) throw Exception('Family not found');
        final family = Family.fromDoc(famSnap);
        coinPerPoint = family.settings.coinPerPoint;
      }
      final int coinsToRevert = coinsToRevertOnUndo(
        storedCoinAward: storedCoinAward,
        requiresApproval: asn.requiresApproval,
        xp: xpToRevert,
        coinPerPoint: coinPerPoint,
      );

      // 3) READ: member (before any writes)
      final memberRef = membersColl(firebaseDB, familyId).doc(asn.memberId);
      final memSnap = await tx.get(memberRef);
      if (!memSnap.exists) {
        // If the member was deleted, just bail out
        return;
      }

      final memData = memSnap.data() as Map<String, dynamic>;
      final subtract = shouldSubtractUndoRewards(
        statusToString(asn.status),
        raw['undoLedger'],
      );
      final undo = memberFieldsForUndo(
        member: memData,
        xpToRevert: xpToRevert,
        choreCoinsToRevert: coinsToRevert,
        ledger: raw['undoLedger'],
      );

      // 4) WRITES: now that all reads are done.
      // Status goes back to assigned either way. A ledger already marked
      // reversed does not subtract again.
      tx.update(asnRef, {
        'status': 'assigned',
        'completedAt': null,
        'approvedAt': null,
        'undoLedger': markUndoLedgerReversed(raw['undoLedger']),
      });

      if (subtract && undo.apply) {
        final memberUpdate = <String, dynamic>{...undo.fields};
        if (undo.restoreLastActive) {
          final ms = undo.lastActiveMs;
          memberUpdate['lastActiveDate'] =
              ms == null ? null : Timestamp.fromMillisecondsSinceEpoch(ms);
        }
        tx.update(memberRef, memberUpdate);
      }

      final evRef = eventsColl(firebaseDB, familyId).doc();
      tx.set(evRef, {
        'type': 'assignment_undone',
        'actorMemberId': parentMemberId,
        'targetMemberId': asn.memberId,
        'payload': {
          'assignmentId': asn.id,
          'xp': xpToRevert,
          'coins': coinsToRevert,
          'badgeCoins': undo.badgeCoins,
          'totalChoresCompleted': undo.totalChoresDelta,
          'rewardsReversed': subtract && undo.apply,
        },
        'createdAt': FieldValue.serverTimestamp(),
      });
    });
  }


  Future<void> rejectAssignment(
    String familyId,
    String assignmentId, {
    String? parentMemberId,
    String? reason,
  }) async {
    final asnRef = assignmentsColl(firebaseDB, familyId).doc(assignmentId);
    await firebaseDB.runTransaction((tx) async {
      final asnSnap = await tx.get(asnRef);
      if (!asnSnap.exists) throw Exception('Assignment not found');
      final asn = Assignment.fromDoc(asnSnap);

      if (asn.status != AssignmentStatus.pending) {
        throw Exception('Only pending assignments can be rejected');
      }

      final raw = asnSnap.data() as Map<String, dynamic>? ?? {};
      final memberRef = membersColl(firebaseDB, familyId).doc(asn.memberId);
      final memSnap = await tx.get(memberRef);
      final memData = memSnap.data() as Map<String, dynamic>? ?? {};
      final coinsAfterReject = coinsAfterBadgeReject(
        currentCoins: (memData['coins'] as num?)?.toInt() ?? 0,
        ledger: raw['undoLedger'],
      );
      final coinsBefore = (memData['coins'] as num?)?.toInt() ?? 0;

      // Parents may delete events. Releasing the claim here lets another kid
      // pick the bonus up again. A claim for a different assignment is left
      // alone so a retry cannot clear a newer winner.
      DocumentReference? claimToRelease;
      if (asn.bonus) {
        final data = asnSnap.data() as Map<String, dynamic>? ?? {};
        final storedDay = data['dayKey'] as String?;
        final dayKey = (storedDay != null && storedDay.isNotEmpty)
            ? storedDay
            : (asn.due != null ? _dayKeyFor(asn.due!) : null);
        if (dayKey != null) {
          final ref = eventsColl(firebaseDB, familyId).doc(
            bonusClaimDocId(choreId: asn.choreId, dayKey: dayKey),
          );
          final claimSnap = await tx.get(ref);
          if (claimSnap.exists) {
            final claim = claimSnap.data() as Map<String, dynamic>? ?? {};
            final claimAssignmentId = claim['assignmentId'] as String?;
            final claimMemberId = (claim['memberId'] as String?)?.trim();
            final holdsThis = claimAssignmentId == assignmentId ||
                (claimMemberId != null && claimMemberId == asn.memberId);
            if (holdsThis) claimToRelease = ref;
          }
        }
      }

      tx.update(asnRef, {
        'status': 'rejected',
        // A redo without a new photo must not send the rejected one again.
        'proof': null,
        'undoLedger': mergeUndoLedger(raw['undoLedger'], {
          'v': 1,
          'badgeCoinsReversed': true,
        }),
      });
      if (memSnap.exists && coinsAfterReject != coinsBefore) {
        tx.update(memberRef, {'coins': coinsAfterReject});
      }
      if (claimToRelease != null) tx.delete(claimToRelease);
      final evRef = eventsColl(firebaseDB, familyId).doc();
      tx.set(evRef, {
        'type': 'assignment_rejected',
        'actorMemberId': parentMemberId,
        'targetMemberId': asn.memberId,
        'payload': {'assignmentId': asn.id, 'reason': reason},
        'createdAt': FieldValue.serverTimestamp(),
      });
    });
  }

  /// Removes today's still-open chores for a kid who was just marked away.
  ///
  /// Only `assigned` rows are deleted. A chore the kid already submitted stays
  /// so a parent can approve work that was actually done. Pending and
  /// completed rows are unchanged. Parents are allowed to delete assignments;
  /// this runs from Set away, which is a parent action.
  Future<void> deleteAssignedChoresForMemberOnDate(
    String familyId, {
    required String memberId,
    required DateTime date,
  }) async {
    final day = DateTime(date.year, date.month, date.day);
    final next = DateTime(day.year, day.month, day.day + 1);
    final dayKey = _dayKeyFor(day);
    final snap = await assignmentsColl(firebaseDB, familyId)
        .where('due', isGreaterThanOrEqualTo: Timestamp.fromDate(day))
        .where('due', isLessThan: Timestamp.fromDate(next))
        .get();
    if (snap.docs.isEmpty) return;

    final batch = firebaseDB.batch();
    var deleting = 0;
    for (final doc in snap.docs) {
      final data = doc.data() as Map<String, dynamic>? ?? {};
      if (data['memberId'] != memberId) continue;
      final status = (data['status'] as String?) ?? 'assigned';
      if (status != 'assigned') continue;
      final storedDay = data['dayKey'] as String?;
      if (storedDay != null && storedDay.isNotEmpty && storedDay != dayKey) {
        continue;
      }
      batch.delete(doc.reference);
      deleting++;
    }
    if (deleting > 0) await batch.commit();
  }

  /// Returns true if every non-bonus assignment for [memberId] on [dayKey]
  /// is completed — treating [completingAssignmentId] as completed regardless
  /// of its current Firestore status (it is being completed right now).
  /// A kid's chores for [day], read from the server so a chore saved a
  /// moment ago is included. Throws when the server cannot be reached.
  Future<List<Assignment>> fetchChoresForDay(
    String familyId,
    String memberId,
    DateTime day,
  ) async {
    // No filter on `bonus`: chores a parent assigns by hand are stored
    // without that field, and a filter would leave them out.
    final snap = await assignmentsColl(firebaseDB, familyId)
        .where('memberId', isEqualTo: memberId)
        .where('dayKey', isEqualTo: _dayKeyFor(day))
        .get(const GetOptions(source: Source.server));
    return snap.docs.map(Assignment.fromDoc).toList();
  }

  Future<bool> _allNonBonusChoresDone(
    String familyId,
    String memberId,
    String dayKey,
    String completingAssignmentId,
  ) async {
    final snap =
        await assignmentsColl(firebaseDB, familyId)
            .where('memberId', isEqualTo: memberId)
            .where('dayKey', isEqualTo: dayKey)
            .where('bonus', isEqualTo: false)
            .get();

    if (snap.docs.isEmpty) return false;

    for (final doc in snap.docs) {
      if (doc.id == completingAssignmentId) continue;
      final s = (doc.data() as Map<String, dynamic>)['status'] as String?;
      if (s != 'completed') return false;
    }

    return true;
  }

  /// Returns Firestore field updates for streak progression.
  /// Pass the member's current Firestore data and today's local date.
  /// Returns an empty map if a chore was already completed today (idempotent).
  Map<String, dynamic> _streakUpdate(
    Map<String, dynamic> memData,
    DateTime now,
  ) {
    final Timestamp? lastTs = memData['lastActiveDate'] as Timestamp?;
    final DateTime? lastActive = lastTs?.toDate();
    final int currentStreak = (memData['currentStreak'] as num?)?.toInt() ?? 0;
    final int longestStreak = (memData['longestStreak'] as num?)?.toInt() ?? 0;

    final today = DateTime(now.year, now.month, now.day);

    int newStreak;
    if (lastActive != null) {
      final lastDay = DateTime(
        lastActive.year,
        lastActive.month,
        lastActive.day,
      );
      if (lastDay == today) {
        // Already counted a chore today — don't double-increment.
        return {};
      }
      final yesterday = today.subtract(const Duration(days: 1));
      newStreak = (lastDay == yesterday) ? currentStreak + 1 : 1;
    } else {
      newStreak = 1;
    }

    return {
      'currentStreak': newStreak,
      'longestStreak': newStreak > longestStreak ? newStreak : longestStreak,
      'lastActiveDate': Timestamp.fromDate(today),
    };
  }
}


