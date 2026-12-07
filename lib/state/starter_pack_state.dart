part of 'app_state.dart';

extension StarterPackWrites on AppState {
  /// Creates the selected starter chores and assigns them to [memberId].
  ///
  /// New chores use the same document shape as [AppState.createChore].
  /// `isCustom` is false for catalog titles, which is how the chore editor
  /// already saves built-in templates, so they do not spend a free custom slot.
  /// Each chore also gets a [ChoreMemberSchedule] (what today's assignment
  /// generator reads) and, when that schedule includes today, today's
  /// assignment, using the same id
  /// and fields as `ensureAssignmentsForTodayFromSchedules`. `defaultAssignees`
  /// is set too, so a client that still reads that list sees the kid.
  ///
  /// No new Firestore fields are written. Version 1.0.6 already reads every
  /// field on these documents.
  Future<StarterPackApplyResult> applyStarterPack({
    required String memberId,
    required String memberName,
    required StarterPackPlan plan,
  }) async {
    if (plan.exceedsCustomLimit) {
      throw StateError(
        'Starter pack includes more custom chores than the free plan allows.',
      );
    }

    final famId = _familyId;
    final fam = _family;
    if (famId == null || fam == null) {
      throw StateError('No family selected when applying a starter pack');
    }

    final name = memberName.trim().isEmpty ? 'Kid' : memberName.trim();
    final kidId = memberId.trim();
    final actionable = plan.toApply;
    if (actionable.isEmpty || kidId.isEmpty) {
      return StarterPackApplyResult(
        memberName: name,
        created: 0,
        assignedExisting: 0,
      );
    }

    final db = FirebaseFirestore.instance;
    final famRef = db.collection('families').doc(famId);
    final choresRef = famRef.collection('chores');
    final schedulesRef = famRef.collection('choreMemberSchedules');
    final assignmentsRef = famRef.collection('assignments');

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dayKey = _dateKey(today);
    final liveById = {for (final chore in chores) chore.id: chore};

    // Same dedupe the daily generator uses: any assignment already stored
    // for this chore and kid today is left alone, including pending and
    // completed ones. Merging `status: assigned` over that doc would put a
    // finished chore back on the list.
    final existingToday = await assignmentsRef
        .where('dayKey', isEqualTo: dayKey)
        .get();
    final takenToday = <String>{};
    for (final doc in existingToday.docs) {
      final data = doc.data() as Map<String, dynamic>? ?? {};
      final choreId = (data['choreId'] as String?) ?? '';
      final memberId = (data['memberId'] as String?) ?? '';
      if (choreId.isEmpty || memberId.isEmpty) continue;
      takenToday.add(starterAssignmentKey(choreId, memberId));
    }

    final batch = db.batch();
    var created = 0;
    var assignedExisting = 0;

    for (final item in actionable) {
      final existingId = item.existingChoreId;
      final live = existingId == null ? null : liveById[existingId];
      if (existingId != null && (live == null || live.bonusOnly)) {
        continue;
      }

      final String choreId;
      final String title;
      final String? icon;
      final int difficulty;
      final ChoreCategory category;
      final bool requiresApproval;
      final bool requirePhoto;
      final bool bonusOnly;

      if (live != null) {
        choreId = live.id;
        title = live.title;
        icon = live.icon;
        difficulty = live.difficulty;
        category = live.category;
        requiresApproval = live.requiresApproval;
        requirePhoto = live.requirePhoto;
        bonusOnly = live.bonusOnly;
        batch.update(choresRef.doc(choreId), {
          'defaultAssignees': FieldValue.arrayUnion([kidId]),
        });
        assignedExisting++;
      } else {
        final ref = choresRef.doc();
        choreId = ref.id;
        title = item.title;
        icon = item.icon;
        difficulty = item.difficulty;
        category = item.category;
        requiresApproval = false;
        requirePhoto = false;
        bonusOnly = false;
        batch.set(ref, {
          'title': title,
          'description': item.description,
          'icon': icon,
          'difficulty': difficulty,
          'points': starterChorePoints(
            difficulty,
            difficultyToXp: fam.settings.difficultyToXP,
          ),
          'active': true,
          'recurrence': (item.weeklyDays == null || item.weeklyDays!.isEmpty)
              ? const Recurrence(type: 'daily').toMap()
              : Recurrence(
                  type: 'weekly',
                  daysOfWeek: item.weeklyDays,
                ).toMap(),
          'defaultAssignees': [kidId],
          'requiresApproval': requiresApproval,
          'bonusOnly': bonusOnly,
          // Catalog titles are templates. Only a renamed title is custom.
          'isCustom': item.countsAsCustom,
          'category': choreCategoryToString(category),
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
        created++;
      }

      // Most starter chores are daily. A few (mowing) are weekly so they
      // don't land on the kid's list every day. The schedule is what the
      // existing assignment generator reads later in the week.
      final days = item.weeklyDays;
      final recurrence = (days == null || days.isEmpty)
          ? const Recurrence(type: 'daily')
          : Recurrence(type: 'weekly', daysOfWeek: days);
      final recurrenceMap = recurrence.toMap();

      final scheduleRef = schedulesRef.doc();
      batch.set(scheduleRef, {
        'familyId': famId,
        'choreId': choreId,
        'memberId': kidId,
        'recurrence': recurrenceMap,
        'active': true,
        'fallbackMemberId': null,
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });

      if (!shouldCreateStarterAssignment(
        weeklyDays: days,
        date: today,
        alreadyAssignedToday: takenToday.contains(
          starterAssignmentKey(choreId, kidId),
        ),
      )) {
        continue;
      }
      takenToday.add(starterAssignmentKey(choreId, kidId));

      final award = calcAwards(difficulty: difficulty, settings: fam.settings);
      final asgId = 'asg_${choreId}_${kidId}_$dayKey';
      batch.set(assignmentsRef.doc(asgId), {
        'familyId': famId,
        'choreId': choreId,
        'choreTitle': title,
        'choreIcon': icon,
        'choreCategory': choreCategoryToString(category),
        'memberId': kidId,
        'memberName': name,
        'difficulty': difficulty,
        'xp': award.xp,
        'coinAward': award.coins,
        'requiresApproval': requiresApproval,
        'requirePhoto': requirePhoto,
        'status': 'assigned',
        'due': Timestamp.fromDate(today),
        'dayKey': dayKey,
        'assignedAt': FieldValue.serverTimestamp(),
        'createdAt': FieldValue.serverTimestamp(),
        'bonus': bonusOnly,
      }, SetOptions(merge: true));
    }

    if (created == 0 && assignedExisting == 0) {
      return StarterPackApplyResult(
        memberName: name,
        created: 0,
        assignedExisting: 0,
      );
    }

    await batch.commit();
    AnalyticsService.logChoreAssigned();
    return StarterPackApplyResult(
      memberName: name,
      created: created,
      assignedExisting: assignedExisting,
    );
  }
}
