// lib/state/app_state_badges.dart
part of 'app_state.dart';

const _badgeCoinBonuses = <String, int>{
  'streak_1': 1,
  'streak_3': 2,
  'streak_7': 5,
  'streak_15': 10,
  'streak_30': 20,
  'streak_60': 35,
  'first_win': 1,
  'fast_finisher': 2,
  'early_bird': 3,
  'all_done': 3,
  'bonus_boss': 2,
  'weekend_warrior': 3,
  'sunrise_starter': 1,
  'night_owl': 1,
  'perfect_day': 5,
  'mix_master': 3,
  'overachiever': 3,
  'trash_trooper_daily': 2,
  'task_crusher': 5,
};

const _tieredBadgeCoinBonuses = <BadgeTier, int>{
  BadgeTier.bronze: 3,
  BadgeTier.silver: 5,
  BadgeTier.gold: 10,
};

extension BadgeStateAuth on AppState {
  // ---------------------------------------------------------------------------
  // Helper: build today's full assignment list for a member
  // ---------------------------------------------------------------------------

  /// Returns today's snapshot of assignments for [memberId]: in-progress
  /// (assigned/pending) + completed today from the kid's completed cache.
  List<Assignment> getTodaysAssignmentsForMember(String memberId) {
    final today = DateTime.now();
    final dayStart = DateTime(today.year, today.month, today.day);
    final dayEnd = dayStart.add(const Duration(days: 1));

    bool isToday(DateTime? dt) =>
        dt != null && !dt.isBefore(dayStart) && dt.isBefore(dayEnd);

    final assigned = _kidAssigned[memberId] ?? const <Assignment>[];
    final pending = _kidPending[memberId] ?? const <Assignment>[];
    final completedToday = (_kidCompleted[memberId] ?? const <Assignment>[])
        .where((a) => isToday(a.completedAt ?? a.approvedAt))
        .toList();

    final seen = <String>{};
    final all = <Assignment>[];
    for (final a in [...assigned, ...pending, ...completedToday]) {
      if (seen.add(a.id)) all.add(a);
    }
    return all;
  }

  // ---------------------------------------------------------------------------
  // Main badge check — call after every assignment completion
  // ---------------------------------------------------------------------------

  /// Checks all badge conditions and updates member counters + badges.
  /// Returns a [BadgeEvent] for each badge that was newly unlocked or upgraded.
  Future<List<BadgeEvent>> checkAndAwardBadgesForKid(
    String memberId, {
    required Assignment completedAssignment,
    required List<Assignment> todaysAssignments,
  }) async {
    final member = members.firstWhere(
      (m) => m.id == memberId,
      orElse: () => throw Exception('Member not found: $memberId'),
    );

    final now = completedAssignment.completedAt ?? DateTime.now();
    final todayDate = DateTime(now.year, now.month, now.day);

    // ── Counter increments ───────────────────────────────────────────────────
    final cat = completedAssignment.choreCategory;
    final newRoom =
        member.roomChoresCompleted + (cat == ChoreCategory.cleaning ? 1 : 0);
    final newLaundry =
        member.laundryChoresCompleted + (cat == ChoreCategory.laundry ? 1 : 0);
    final newDish =
        member.dishChoresCompleted + (cat == ChoreCategory.dishes ? 1 : 0);
    final newTrash =
        member.trashChoresCompleted + (cat == ChoreCategory.trash ? 1 : 0);
    final newPet =
        member.petChoresCompleted + (cat == ChoreCategory.petCare ? 1 : 0);

    final lastActive = member.lastActiveDate;
    final lastActiveDay = lastActive == null
        ? null
        : DateTime(lastActive.year, lastActive.month, lastActive.day);
    final isNewDay = lastActiveDay == null || lastActiveDay != todayDate;
    final newActiveDays = member.activeDays + (isNewDay ? 1 : 0);

    final projectedCoins = member.coins + completedAssignment.coinAward;
    final newPeakCoins =
        projectedCoins > member.peakCoins ? projectedCoins : member.peakCoins;

    DateTime? newLastSat = member.lastSatCompleted;
    DateTime? newLastSun = member.lastSunCompleted;
    if (now.weekday == DateTime.saturday) newLastSat = todayDate;
    if (now.weekday == DateTime.sunday) newLastSun = todayDate;

    // ── Day-completion state ─────────────────────────────────────────────────
    // Treat the just-completed assignment as done when evaluating conditions.
    bool isEffectivelyDone(Assignment a) {
      if (a.id == completedAssignment.id) return true;
      return a.status == AssignmentStatus.completed ||
          a.status == AssignmentStatus.pending;
    }

    final requiredToday =
        todaysAssignments.where((a) => !a.bonus).toList();
    final bonusToday = todaysAssignments.where((a) => a.bonus).toList();

    final allRequiredDone =
        requiredToday.isNotEmpty && requiredToday.every(isEffectivelyDone);

    final completedBonusToday =
        bonusToday.where(isEffectivelyDone).toList();
    final completedRequiredToday =
        requiredToday.where(isEffectivelyDone).toList();

    final newAllTaskDays =
        member.allTaskDaysCompleted + (allRequiredDone && isNewDay ? 1 : 0);

    final categoriesCompletedToday = {
      ...completedRequiredToday.map((a) => a.choreCategory),
      ...completedBonusToday.map((a) => a.choreCategory),
    };

    // ── Patch map and badge list ─────────────────────────────────────────────
    final updatedTotalChores = member.totalChoresCompleted + 1;
    final newCurrentBadges = [...member.badges];
    final badgeEvents = <BadgeEvent>[];
    final patchMap = <String, dynamic>{
      'roomChoresCompleted': newRoom,
      'laundryChoresCompleted': newLaundry,
      'dishChoresCompleted': newDish,
      'trashChoresCompleted': newTrash,
      'petChoresCompleted': newPet,
      'activeDays': newActiveDays,
      'allTaskDaysCompleted': newAllTaskDays,
      'peakCoins': newPeakCoins,
      if (isNewDay) 'lastActiveDate': Timestamp.fromDate(todayDate),
      if (newLastSat != member.lastSatCompleted && newLastSat != null)
        'lastSatCompleted': Timestamp.fromDate(newLastSat),
      if (newLastSun != member.lastSunCompleted && newLastSun != null)
        'lastSunCompleted': Timestamp.fromDate(newLastSun),
    };

    // ── One-time badge helper ─────────────────────────────────────────────────
    void maybeUnlock(String badgeId, bool condition) {
      if (!condition) return;
      if (newCurrentBadges.contains(badgeId)) return;
      final def = BadgeCatalog.byId(badgeId);
      if (def == null) return;
      newCurrentBadges.add(badgeId);
      final bonus = _badgeCoinBonuses[badgeId] ?? 0;
      badgeEvents.add(BadgeEvent(badge: def, coinBonus: bonus));
    }

    // ── Streak badges ─────────────────────────────────────────────────────────
    // Same rule as the streak write: pending photo-proof does not finish the
    // day. The chore just submitted is often already gone from the local
    // assigned list and not yet in the completed cache, so it is added back
    // here. A real completion counts immediately; a pending proof does not.
    final streakById = <String, Assignment>{
      for (final a in requiredToday) a.id: a,
      if (!completedAssignment.bonus) completedAssignment.id: completedAssignment,
    };
    final streakDayDone = streakById.isNotEmpty &&
        streakById.values.every(
          (a) => countsTowardStoredStreak(
            isCurrentCompletion: a.id == completedAssignment.id,
            requiresApproval: a.id == completedAssignment.id
                ? completedAssignment.requiresApproval
                : a.requiresApproval,
            isCompleted: a.status == AssignmentStatus.completed,
          ),
        );
    final streak = streakAfterThisCompletion(
      currentStreak: member.currentStreak,
      lastActiveDate: member.lastActiveDate,
      today: todayDate,
      allRequiredDone: streakDayDone,
    );
    maybeUnlock('streak_1', streak >= 1);
    maybeUnlock('streak_3', streak >= 3);
    maybeUnlock('streak_7', streak >= 7);
    maybeUnlock('streak_15', streak >= 15);
    maybeUnlock('streak_30', streak >= 30);
    maybeUnlock('streak_60', streak >= 60);

    // ── New one-time badges ──────────────────────────────────────────────────
    maybeUnlock('first_win', updatedTotalChores == 1);

    final assignedAt = completedAssignment.assignedAt;
    final completedAt = completedAssignment.completedAt;
    if (assignedAt != null && completedAt != null) {
      maybeUnlock('fast_finisher',
          completedAt.difference(assignedAt).inMinutes < 10);
    }

    if (allRequiredDone) {
      final allBeforeNoon = completedRequiredToday.every(
        (a) => (a.completedAt?.hour ?? 12) < 12,
      );
      maybeUnlock('early_bird', allBeforeNoon);
      maybeUnlock('all_done', true);
      maybeUnlock('perfect_day', completedBonusToday.isNotEmpty);
    }

    maybeUnlock('bonus_boss', completedAssignment.bonus);

    if (newLastSat != null && newLastSun != null) {
      final diff = newLastSun.difference(newLastSat).inDays;
      maybeUnlock('weekend_warrior', diff >= 0 && diff <= 1);
    }

    if (completedAt != null) {
      maybeUnlock('sunrise_starter', completedAt.hour < 9);
      maybeUnlock('night_owl', completedAt.hour >= 20);
    }

    maybeUnlock('mix_master', categoriesCompletedToday.length >= 3);
    maybeUnlock('overachiever', completedBonusToday.length >= 2);

    final trashDoneToday = todaysAssignments
        .where((a) =>
            a.choreCategory == ChoreCategory.trash && isEffectivelyDone(a))
        .length;
    maybeUnlock('trash_trooper_daily', trashDoneToday >= 3);

    final totalDoneToday = todaysAssignments.where(isEffectivelyDone).length;
    maybeUnlock('task_crusher', totalDoneToday >= 10);

    // ── Tiered badge upgrades ─────────────────────────────────────────────────
    void maybeUpgradeTier(String baseId, int value,
        {List<int> thresholds = const [5, 15, 30]}) {
      final def = BadgeCatalog.byId(baseId);
      if (def == null) return;

      final tierList = [BadgeTier.bronze, BadgeTier.silver, BadgeTier.gold];
      BadgeTier? highestEarned;
      for (var i = 0; i < tierList.length; i++) {
        if (value >= thresholds[i]) highestEarned = tierList[i];
      }
      if (highestEarned == null) return;

      final currentTier = def.currentTierForMember(newCurrentBadges);
      if (currentTier == highestEarned) return;

      newCurrentBadges.removeWhere((id) =>
          id == '${baseId}_bronze' ||
          id == '${baseId}_silver' ||
          id == '${baseId}_gold');

      final tierLabel = BadgeCatalog.tierName(highestEarned).toLowerCase();
      newCurrentBadges.add('${baseId}_$tierLabel');
      final bonus = baseId == 'coin_collector'
          ? 0
          : (_tieredBadgeCoinBonuses[highestEarned] ?? 0);
      badgeEvents.add(BadgeEvent(badge: def, newTier: highestEarned, coinBonus: bonus));
    }

    maybeUpgradeTier('task_master', updatedTotalChores, thresholds: [25, 75, 150]);
    maybeUpgradeTier('room_rescuer', newRoom, thresholds: [25, 75, 150]);
    maybeUpgradeTier('laundry_legend', newLaundry, thresholds: [25, 75, 150]);
    maybeUpgradeTier('dish_destroyer', newDish, thresholds: [25, 75, 150]);
    maybeUpgradeTier('trash_trooper', newTrash, thresholds: [25, 75, 150]);
    maybeUpgradeTier('pet_pal', newPet, thresholds: [25, 75, 150]);
    maybeUpgradeTier('clean_sweep', newAllTaskDays, thresholds: [25, 75, 150]);
    maybeUpgradeTier('daily_helper', newActiveDays, thresholds: [25, 75, 150]);
    maybeUpgradeTier('coin_collector', newPeakCoins,
        thresholds: [50, 100, 200]);

    // ── Persist in one write ─────────────────────────────────────────────────
    final totalBonusCoins = badgeEvents.fold(0, (acc, e) => acc + e.coinBonus);
    if (totalBonusCoins > 0) {
      patchMap['coins'] = FieldValue.increment(totalBonusCoins);
    }
    patchMap['badges'] = newCurrentBadges;

    final famId = _familyId;
    if (famId == null) {
      await updateMember(memberId, patchMap);
      return badgeEvents;
    }

    final db = FirebaseFirestore.instance;
    final asnRef = db
        .collection('families')
        .doc(famId)
        .collection('assignments')
        .doc(completedAssignment.id);
    final memberRef =
        db.collection('families').doc(famId).collection('members').doc(memberId);

    // Bind this pass to the completion that is on the assignment now. A new
    // submit writes a new badgeGrantSeq, so this pass will not grant against it.
    final boundSnap = await asnRef.get();
    final boundData = boundSnap.data();
    final boundStatus =
        boundData == null ? '' : (boundData['status'] as String? ?? '');
    final boundSeq = (boundData?['badgeGrantSeq'] as num?)?.toInt();
    if (!badgePassStillOwnsGrant(
      status: boundStatus,
      boundSeq: boundSeq,
      currentSeq: boundSeq,
    )) {
      return [];
    }

    var applied = false;
    await db.runTransaction((tx) async {
      // Reset on every attempt. A skip that then retries and writes must
      // still report the grants.
      applied = false;
      final asnSnap = await tx.get(asnRef);
      final memSnap = await tx.get(memberRef);
      final data = asnSnap.data();
      final status = data == null ? '' : (data['status'] as String? ?? '');
      final currentSeq = (data?['badgeGrantSeq'] as num?)?.toInt();
      if (!badgePassStillOwnsGrant(
        status: status,
        boundSeq: boundSeq,
        currentSeq: currentSeq,
      )) {
        return;
      }

      final mem = memSnap.data() ?? <String, dynamic>{};
      final streakLedger = data?['undoLedger'] is Map
          ? (data?['undoLedger'] as Map)['streak']
          : null;
      // The streak update may already have written lastActiveDate for the
      // chore that finishes the day. That still counts as this completion's day.
      final freshNewDay = completionCountsActiveDay(
        today: todayDate,
        memberLastActive: mem['lastActiveDate'],
        streakLedger: streakLedger,
      );
      final write = Map<String, dynamic>.from(patchMap);
      final counters = <String, int>{};
      final counterField = categoryCounterField(cat);
      const categoryFields = [
        'roomChoresCompleted',
        'laundryChoresCompleted',
        'dishChoresCompleted',
        'trashChoresCompleted',
        'petChoresCompleted',
      ];
      for (final key in categoryFields) {
        if (key == counterField) {
          final current = (mem[key] as num?)?.toInt() ?? 0;
          write[key] = current + 1;
          counters[key] = 1;
        } else {
          // Do not overwrite a counter this completion did not change.
          write.remove(key);
        }
      }
      if (freshNewDay) {
        final currentDays = (mem['activeDays'] as num?)?.toInt() ?? 0;
        write['activeDays'] = currentDays + 1;
        write['lastActiveDate'] = Timestamp.fromDate(todayDate);
        counters['activeDays'] = 1;
        if (allRequiredDone) {
          final currentAllTask =
              (mem['allTaskDaysCompleted'] as num?)?.toInt() ?? 0;
          write['allTaskDaysCompleted'] = currentAllTask + 1;
        } else {
          write.remove('allTaskDaysCompleted');
        }
      } else {
        write.remove('activeDays');
        write.remove('lastActiveDate');
        write.remove('allTaskDaysCompleted');
      }

      final existingLedger = data?['undoLedger'];
      final grantCoins = badgeCoinsToGrant(
        newlyEarnedCoins: totalBonusCoins,
        existingLedger: existingLedger,
      );
      if (grantCoins > 0) {
        write['coins'] = FieldValue.increment(grantCoins);
      } else {
        write.remove('coins');
      }
      final ledgerPatch = <String, dynamic>{
        'v': 1,
        'reversed': false,
        'badgeCoins': grantCoins,
        'badgeCoinsReversed': false,
        'counters': counters,
        'dayMarker': freshNewDay
            ? {
                'applied': true,
                'prevMs': activeDayPreviousMs(
                  today: todayDate,
                  memberLastActive: mem['lastActiveDate'],
                  streakLedger: streakLedger,
                ),
                'wroteMs': todayDate.millisecondsSinceEpoch,
              }
            : {'applied': false},
      };

      tx.update(memberRef, write);
      tx.update(asnRef, {
        'undoLedger': mergeUndoLedger(data?['undoLedger'], ledgerPatch),
      });
      applied = true;
    });
    if (!applied) return [];

    return badgeEvents;
  }

  /// Kept for backwards compatibility.
  Future<List<BadgeDefinition>> checkAndAwardStreakBadgesForKid(
    String memberId,
  ) async =>
      const [];
}
