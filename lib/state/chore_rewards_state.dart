// lib/state/app_state_writes.dart
part of 'app_state.dart';

const _stateKeep = Object();

extension AppStateWrites on AppState {
  // ───────────────────────────────────────────────────────────────────────────
  // Writes
  // ───────────────────────────────────────────────────────────────────────────

  Future<void> addChild({
    required String name,
    String? avatarKey,
    String? pin,
  }) async {
    final famId = _familyId!;
    debugPrint('ADDING CHILD');

    if (pin != null && pin.isNotEmpty && !_isValidPin(pin)) {
      throw ArgumentError('PIN must be exactly 4 digits (0–9).');
    }

    final memberId = await repo.addChild(
      famId,
      displayName: name,
      avatarKey: avatarKey,
      pinHash: null,
    );
    if (pin != null && pin.isNotEmpty) {
      await BackendFunctions.setKidPin(
        familyId: famId,
        memberId: memberId,
        pin: pin.trim(),
      );
    }
  }

  Future<void> updateMember(String memberId, Map<String, dynamic> patch) async {
    final famId = _familyId!;
    await repo.updateMember(famId, memberId, patch);
  }

  Future<void> removeMember(String memberId) async {
    final famId = _familyId!;
    await repo.removeMember(famId, memberId);
  }

  Future<void> createChore({
    required String title,
    String? description,
    String? iconKey,
    required int difficulty,
    Recurrence? recurrence,
    bool requiresApproval = true,
    bool requirePhoto = false,
    bool bonusOnly = false,
    bool isCustom = true,
    ChoreCategory category = ChoreCategory.other,
  }) async {
    final famId = _familyId!;
    final db = FirebaseFirestore.instance;
    final choresRef = db
        .collection('families')
        .doc(famId)
        .collection('chores')
        .doc();

    final points =
        _family?.settings.difficultyToXP[difficulty] ??
        (difficulty.clamp(1, 5) * 10);

    await choresRef.set({
      'title': title,
      'description': description,
      'icon': iconKey,
      'difficulty': difficulty,
      'points': points,
      'active': true,
      'recurrence': recurrence?.toMap(),
      'requiresApproval': requiresApproval,
      'requirePhoto': requirePhoto,
      'bonusOnly': bonusOnly,
      'isCustom': isCustom,
      'category': choreCategoryToString(category),
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> updateChore({
    required String choreId,
    required String title,
    String? description,
    String? iconKey,
    required int difficulty,
    Recurrence? recurrence,
    bool requiresApproval = true,
    bool requirePhoto = false,
    bool bonusOnly = false,
    ChoreCategory category = ChoreCategory.other,
  }) async {
    final fam = family!;
    await repo.updateChoreTemplate(
      fam.id,
      choreId: choreId,
      title: title,
      description: description,
      iconKey: iconKey,
      difficulty: difficulty,
      settings: fam.settings,
      recurrence: recurrence,
      requiresApproval: requiresApproval,
      requirePhoto: requirePhoto,
      bonusOnly: bonusOnly,
      category: category,
    );
  }

  /// Delete a chore template and all its assignments (no orphan docs).
  Future<void> deleteChore(String choreId) async {
    final famId = _familyId;
    if (famId == null) {
      throw StateError('No family selected when calling deleteChore');
    }

    final db = FirebaseFirestore.instance;
    final famRef = db.collection('families').doc(famId);
    final choreRef = famRef.collection('chores').doc(choreId);
    final assignmentsRef = famRef.collection('assignments');

    debugPrint('DELETE_CHORE: famId=$famId choreId=$choreId');

    // Delete all assignments for this chore in batches to be safe
    const batchSize = 200;
    while (true) {
      final snap = await assignmentsRef
          .where('choreId', isEqualTo: choreId)
          .limit(batchSize)
          .get();

      if (snap.docs.isEmpty) {
        break;
      }

      final batch = db.batch();
      for (final doc in snap.docs) {
        debugPrint('DELETE_CHORE: deleting assignment ${doc.id}');
        batch.delete(doc.reference);
      }
      await batch.commit();
    }

    // Finally delete the chore doc itself
    await choreRef.delete();
    debugPrint('DELETE_CHORE: chore $choreId deleted.');
  }

    // ───────────────────────────────────────────────────────────────────────────
  // Per-kid chore schedules (for rotation / weekly patterns)
  // ───────────────────────────────────────────────────────────────────────────

  /// Stream schedules for a single chore (all kids).
  /// Used by the ChoreSchedulePage.
  Stream<List<ChoreMemberSchedule>> watchChoreSchedulesForChore(
    String choreId,
  ) {
    final famId = _familyId;
    if (famId == null) {
      // No family loaded yet → empty stream so the UI has something to listen to
      return const Stream<List<ChoreMemberSchedule>>.empty();
    }

    return repo.watchChoreMemberSchedulesForChore(famId, choreId: choreId);
  }

    Stream<List<ChoreMemberSchedule>> watchAllChoreSchedules() {
    final famId = _familyId;
    if (famId == null) {
      return const Stream.empty();
    }
    return repo.watchAllChoreMemberSchedules(famId);
  }

  /// Create or update a per-kid schedule for a given chore.
  ///
  /// If [scheduleId] is null, this creates a new schedule.
  /// Otherwise it updates the existing row.
  Future<void> saveChoreMemberSchedule({
    String? scheduleId,
    required String choreId,
    required String memberId,
    required Recurrence recurrence,
    bool active = true,
    // null means "clear the fallback"; omit the named arg to leave unchanged
    // on updates (create always writes it explicitly).
    Object? fallbackMemberId = _stateKeep,
  }) async {
    final famId = _familyId;
    if (famId == null) {
      throw StateError(
        'No family selected when calling saveChoreMemberSchedule',
      );
    }

    if (scheduleId == null) {
      await repo.createChoreMemberSchedule(
        famId,
        choreId: choreId,
        memberId: memberId,
        recurrence: recurrence,
        active: active,
        fallbackMemberId:
            fallbackMemberId == _stateKeep ? null : fallbackMemberId as String?,
      );
    } else {
      await repo.updateChoreMemberSchedule(
        famId,
        scheduleId: scheduleId,
        recurrence: recurrence,
        active: active,
        fallbackMemberId: fallbackMemberId,
      );
    }

    // Re-generate today's assignments so the parent today page reflects
    // the new/updated schedule immediately.
    await ensureAssignmentsForTodayCached(force: true);
  }

  /// Hard-delete a schedule row (used by the “Remove” button
  /// in the kid schedule editor sheet).
  Future<void> deleteChoreMemberSchedule(String scheduleId) async {
    final famId = _familyId;
    if (famId == null) {
      throw StateError(
        'No family selected when calling deleteChoreMemberSchedule',
      );
    }

    // Capture memberId + choreId before deleting the schedule.
    final scheduleMatches = choreSchedulesVN.value
        .where((s) => s.id == scheduleId)
        .toList();
    final schedule = scheduleMatches.isNotEmpty ? scheduleMatches.first : null;

    await repo.deleteChoreMemberSchedule(famId, scheduleId: scheduleId);

    // Also delete any open (not yet completed/pending) assignments for this
    // kid+chore so they disappear immediately from the kid's dashboard.
    if (schedule != null) {
      final db = FirebaseFirestore.instance;
      final assignmentsRef = db
          .collection('families')
          .doc(famId)
          .collection('assignments');

      final snap = await assignmentsRef
          .where('choreId', isEqualTo: schedule.choreId)
          .where('memberId', isEqualTo: schedule.memberId)
          .where('status', isEqualTo: 'assigned')
          .get();

      if (snap.docs.isNotEmpty) {
        final batch = db.batch();
        for (final doc in snap.docs) {
          batch.delete(doc.reference);
        }
        await batch.commit();
      }
    }
  }


  /// This uses the `defaultAssignees` list stored on the Chore template,
  /// not the per-day Assignment docs. That way avatars stay stable even
  /// when today's instance moves from assigned → pending → approved.
  Set<String> assignedMemberIdsForChore(String choreId) {
    return choreSchedulesVN.value
        .where((s) => s.choreId == choreId && s.active)
        .map((s) => s.memberId)
        .toSet();
  }

  /// Return the Member objects corresponding to this chore's default assignees.
  List<Member> assignedMembersForChore(String choreId) {
    final ids = assignedMemberIdsForChore(choreId);
    if (ids.isEmpty) return const <Member>[];

    return members.where((m) => ids.contains(m.id)).toList();
  }

  Future<void> unassignChore({
    required String choreId,
    required Set<String> memberIds,
  }) async {
    if (memberIds.isEmpty) return;

    final famId = _familyId;
    if (famId == null) {
      throw StateError('No family selected when calling unassignChore');
    }

    final db = FirebaseFirestore.instance;
    final famRef = db.collection('families').doc(famId);
    final assignmentsRef = famRef.collection('assignments');

    // 1) Delete currently "assigned" docs for these kids (for today)
    final toDelete = familyAssignedVN.value
        .where((a) => a.choreId == choreId && memberIds.contains(a.memberId))
        .toList();

    if (toDelete.isNotEmpty) {
      final batch = db.batch();
      for (final a in toDelete) {
        batch.delete(assignmentsRef.doc(a.id));
      }
      await batch.commit();
    }

    // 2) Remove them from defaultAssignees on the chore template
    try {
      final choreRef = famRef.collection('chores').doc(choreId);
      final snap = await choreRef.get();
      final data = snap.data();

      final existing = ((data?['defaultAssignees'] as List?) ?? const [])
          .cast<String>()
          .toSet();

      // subtract the given memberIds
      final updated = existing.difference(memberIds);

      if (updated.length == existing.length) {
        // nothing changed
        return;
      }

      await updateChoreDefaultAssignees(
        choreId: choreId,
        memberIds: updated.toList(),
      );
    } catch (e) {
      debugPrint('unassignChore: failed to update defaultAssignees: $e');
    }
  }

    /// Claims today's bonus chore for [memberId].
    ///
    /// Returns true when a new assignment was created, false when this kid
    /// already holds it. Throws when another kid claimed it first. The
    /// message on that error is safe to show to the kid.
    Future<bool> pickupBonusChore({
    required String memberId,
    required String choreId,
  }) async {
    final famId = _familyId;
    final fam = _family;

    if (famId == null || fam == null) {
      debugPrint('pickupBonusChore: no family loaded, skipping');
      throw StateError('No family selected when calling pickupBonusChore');
    }

    // Find the chore + kid models
    final chore = chores.firstWhere(
      (c) => c.id == choreId,
      orElse: () {
        throw StateError(
          'pickupBonusChore: chore $choreId not found in app.chores',
        );
      },
    );

    final member = members.firstWhere(
      (m) => m.id == memberId,
      orElse: () {
        throw StateError(
          'pickupBonusChore: member $memberId not found in app.members',
        );
      },
    );
    if (member.isAwayOnDate(DateTime.now())) {
      return false;
    }

    // Bonus chores should usually be marked bonusOnly in the template,
    // but we don't strictly require it here.
    final result = await repo.createBonusAssignment(
      famId,
      chore: chore,
      member: member,
      settings: fam.settings,
      familyMemberIds: members.map((m) => m.id),
    );

    debugPrint(
      result.created
          ? 'pickupBonusChore: created bonus assignment for '
              '${member.displayName} → ${chore.title}'
          : 'pickupBonusChore: ${member.displayName} already has '
              '${chore.title}',
    );
    return result.created;
  }

    Future<void> claimBonusChore({
    required Chore chore,
    required Member kid,
    DateTime? due, // currently unused with the new helper
  }) async {
    final fam = _family;
    final famId = _familyId;

    if (fam == null || famId == null) {
      throw StateError('No family selected when calling claimBonusChore');
    }

    // Only use this for bonus chores (safety check)
    if (!chore.bonusOnly) {
      debugPrint(
        'claimBonusChore called on non-bonus chore ${chore.id} – proceeding anyway, but you may want to guard this in UI.',
      );
    }
    if (kid.isAwayOnDate(DateTime.now())) return;

    await repo.createBonusAssignment(
      famId,
      chore: chore,
      member: kid,
      settings: fam.settings,
      familyMemberIds: members.map((m) => m.id),
    );
  }


  Future<void> assignChore({
    required String choreId,
    required Iterable<String> memberIds,
    required DateTime due,
  }) async {
    final famId = _familyId;
    if (famId == null) {
      debugPrint('ASSIGN_CHORE: no familyId set!');
      throw StateError('No family selected when calling assignChore');
    }

    debugPrint(
      'ASSIGN_CHORE: famId=$famId choreId=$choreId memberIds=$memberIds',
    );

    final fam = family!;
    final db = FirebaseFirestore.instance;
    final famRef = db.collection('families').doc(famId);
    final assignmentsRef = famRef.collection('assignments');

    // Find the chore template
    final chore = chores.firstWhere(
      (c) => c.id == choreId,
      orElse: () {
        debugPrint('ASSIGN_CHORE: chore $choreId not found in chores list!');
        throw Exception('Chore not found');
      },
    );

    // Avoid duplicate assignments for same chore/kid combo
    final ids = memberIds.toSet();
    debugPrint('ASSIGN_CHORE: unique memberIds=$ids');

    final alreadyAssigned = assignedMemberIdsForChore(choreId);
    debugPrint('ASSIGN_CHORE: alreadyAssignedIdsForChore=$alreadyAssigned');

    final targetIds = ids.difference(alreadyAssigned);
    debugPrint('ASSIGN_CHORE: targetIds(after diff)=$targetIds');

    if (targetIds.isEmpty) {
      debugPrint('ASSIGN_CHORE: nothing new to assign, returning early.');
      return;
    }

    final mems = members.where((m) => targetIds.contains(m.id)).toList();
    debugPrint(
      'ASSIGN_CHORE: resolved mems=${mems.map((m) => '${m.id}:${m.displayName}').toList()}',
    );

    if (mems.isEmpty) {
      debugPrint('ASSIGN_CHORE: no valid members found, throwing.');
      throw Exception('No valid members selected');
    }

    debugPrint(
      'FAM_SETTINGS: difficultyToXP=${fam.settings.difficultyToXP} coinPerPoint=${fam.settings.coinPerPoint}',
    );

    // Use your award helper
    final award = calcAwards(
      difficulty: chore.difficulty,
      settings: fam.settings,
    );
    debugPrint('ASSIGN_CHORE: award xp=${award.xp} coins=${award.coins}');

    final normalizedDue = DateTime(due.year, due.month, due.day);
    final dayKey = _dateKey(normalizedDue);

    final batch = db.batch();
    for (final m in mems) {
      final aRef = assignmentsRef.doc();
      debugPrint(
        'ASSIGN_CHORE: creating doc=${aRef.id} for member=${m.id} (${m.displayName})',
      );

      batch.set(aRef, {
        'familyId': famId,
        'choreId': chore.id,
        'choreTitle': chore.title,
        'choreIcon': chore.icon,
        'choreCategory': choreCategoryToString(chore.category),
        'memberId': m.id,
        'memberName': m.displayName,
        'difficulty': chore.difficulty,
        'xp': award.xp,
        'coinAward': award.coins,
        'requiresApproval': chore.requiresApproval,
        'requirePhoto': chore.requirePhoto,
        'status': 'assigned',
        'due': Timestamp.fromDate(normalizedDue),
        'dayKey': dayKey,
        'bonus': chore.bonusOnly,
        'assignedAt': FieldValue.serverTimestamp(),
        'createdAt': FieldValue.serverTimestamp(),
      });
    }

    await batch.commit();
    AnalyticsService.logChoreAssigned();
    debugPrint('ASSIGN_CHORE: batch committed ${mems.length} docs.');

    // Keep defaultAssignees in sync: read latest from Firestore, then union.
    try {
      final famIdNonNull = famId;
      final db2 = FirebaseFirestore.instance;
      final famRef2 = db2.collection('families').doc(famIdNonNull);
      final choreRef = famRef2.collection('chores').doc(choreId);

      final snap = await choreRef.get();
      final data = snap.data();

      final existingDefaults =
          ((data?['defaultAssignees'] as List?) ?? const [])
              .cast<String>()
              .toSet();

      final updatedDefaults = {...existingDefaults, ...ids};

      if (updatedDefaults.length == existingDefaults.length) {
        // no new defaults added
        return;
      }

      await updateChoreDefaultAssignees(
        choreId: choreId,
        memberIds: updatedDefaults.toList(),
      );
    } catch (e) {
      debugPrint('ASSIGN_CHORE: failed to update defaultAssignees: $e');
    }
  }

  Future<void> updateChoreDefaultAssignees({
    required String choreId,
    required List<String> memberIds,
  }) async {
    await repo.updateChoreDefaultAssignees(
      familyId!,
      choreId: choreId,
      memberIds: memberIds,
    );
    // Optional: refresh caches if you keep a local chores list
  }

    /// True when this completion earned XP or became a photo-proof submission.
    /// False when the kid is away (excused, nothing paid) or it was already done.
    Future<bool> completeAssignment(String assignmentId) async {
    final famId = _familyId;
    if (famId == null) {
      throw StateError('No family selected when calling completeAssignment');
    }

    final db = FirebaseFirestore.instance;
    final famRef = db.collection('families').doc(famId);
    final aRef = famRef.collection('assignments').doc(assignmentId);

    // 1) Load the assignment so we can get choreId + memberId, requiresApproval, etc.
    final snap = await aRef.get();
    if (!snap.exists) {
      throw StateError('Assignment $assignmentId not found');
    }

    final assignment = Assignment.fromDoc(snap);

    // 2) Let the repo handle status + XP/coins (and pending vs completed)
    final earned = await repo.completeAssignment(famId, assignmentId);
    if (!earned) {
      _notifyStateChanged();
      return false;
    }

    // 3) If this is a bonus assignment, expire other kids' bonus assignments
    //    for the same chore + day.
    if (assignment.bonus) {
      await repo.expireSiblingBonusAssignments(
        familyId: famId,
        choreId: assignment.choreId,
        due: assignment.due,
        winningAssignmentId: assignment.id,
      );
    }

    // 4) Optimistically update local kid cache so the To Do list updates immediately
    final memberId = assignment.memberId;
    final existingAssigned = _kidAssigned[memberId];

    if (existingAssigned != null && existingAssigned.isNotEmpty) {
      _kidAssigned[memberId] = existingAssigned
          .where((a) => a.id != assignmentId)
          .toList();
    }

    AnalyticsService.logChoreCompleted();
    ReviewService.trackCompletionAndMaybePrompt();
    _notifyStateChanged();
    return true;
  }


  Future<void> approveAssignment(
    String assignmentId, {
    String? parentMemberId,
  }) async {
    final famId = _familyId!;
    await repo.approveAssignment(
      famId,
      assignmentId,
      parentMemberId: parentMemberId,
    );
  }

  Future<void> rejectAssignment(
    String assignmentId, {
    String reason = '',
  }) async {
    final famId = _familyId!;
    await repo.rejectAssignment(famId, assignmentId, reason: reason);
  }

  Future<void> purchaseReward(String memberId, Reward reward) async {
    final famId = _familyId;
    if (famId == null) {
      throw StateError('No family selected when calling purchaseReward');
    }

    await repo.purchaseReward(famId, memberId: memberId, reward: reward);
    AnalyticsService.logRewardRedeemed();
  }

  Future<void> createLevelUpRewardRedemptionForKid({
    required String memberId,
    required int level,
    required String rewardTitle,
  }) async {
    final fam = family;
    if (fam == null) {
      return;
    }

    await repo.createLevelUpRewardRedemption(
      fam.id,
      memberId: memberId,
      level: level,
      rewardTitle: rewardTitle,
    );
  }

  // ───────────────────────────────────────────────────────────────────────────
  // Recurring Assignment Creation Helpers
  // ───────────────────────────────────────────────────────────────────────────

  Member? _findMemberById(String id) {
    for (final m in members) {
      if (m.id == id) return m;
    }
    return null;
  }

  bool _choreOccursOnDate(Chore chore, DateTime date) {
    final r = chore.recurrence;
    if (r == null) {
      // No recurrence → we won't auto-generate; assignments must be manual.
      return false;
    }

    switch (r.type) {
      case 'daily':
        return true;

      case 'weekly':
        final days = r.daysOfWeek;
        if (days == null || days.isEmpty) return false;
        // DateTime.weekday: 1=Mon .. 7=Sun (Mon=1)
        return days.contains(date.weekday);

      case 'custom':
        return customRecurrenceOccursOnDate(r, date);

      case 'alternating_weeks':
        return _scheduleOccursOnDate(r, date);

      case 'once':
      default:
        // For now we don't auto-generate "once" chores;
        // you can add date-based logic later.
        return false;
    }
  }

  Future<void> ensureAssignmentsForTodayCached({bool force = false}) async {
    final famId = _familyId;
    final fam = _family;

    if (famId == null || fam == null) {
      debugPrint(
        'ensureAssignmentsForTodayCached: no family loaded, skipping.',
      );
      return;
    }

    // IMPORTANT: dayKey generator must match repo/watchAssignmentsDueToday
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dayKey = _dateKey(today);

    if (!force && _ensuredAssignmentsDayKey == dayKey) {
      debugPrint(
        'ensureAssignmentsForTodayCached: already ensured dayKey=$dayKey',
      );
      return;
    }

    // If another call is already running, await it instead of duplicating work.
    final inflight = _ensureAssignmentsInFlight;
    if (inflight != null) {
      debugPrint(
        'ensureAssignmentsForTodayCached: awaiting in-flight ensure...',
      );
      var succeeded = true;
      try {
        await inflight;
      } catch (_) {
        succeeded = false;
      }
      // Try again here if that run failed, or if it started just before
      // midnight and so was for yesterday.
      if (succeeded && _ensuredAssignmentsDayKey == dayKey) return;
      return ensureAssignmentsForTodayCached(force: force);
    }

    final future = refreshAssignmentsForToday().then((_) {
      _ensuredAssignmentsDayKey = dayKey; // only mark after success
      debugPrint('ensureAssignmentsForTodayCached: ensured dayKey=$dayKey');
    });

    _ensureAssignmentsInFlight = future;

    try {
      await future;
    } finally {
      _ensureAssignmentsInFlight = null;
    }
  }

  void clearEnsuredAssignmentsCache() {
    _ensuredAssignmentsDayKey = null;
  }


  Future<void> refreshAssignmentsForToday() async {
    debugPrint('refreshAssignmentsForToday: start');
    await ensureAssignmentsForTodayFromSchedules();
    debugPrint('refreshAssignmentsForToday: done');
  }

  Future<void> ensureAssignmentsForToday() async {
    final famId = _familyId;
    final fam = _family;

    if (famId == null || fam == null) {
      debugPrint(
        'ensureAssignmentsForToday: no family loaded (famId=$famId, fam=$_family), skipping.',
      );
      return;
    }

    // If you have a getter `chores` that might be null, guard it.
    if (chores.isEmpty) {
      debugPrint(
        'ensureAssignmentsForToday: chores list is empty, nothing to auto-assign.',
      );
      return;
    }

    final db = FirebaseFirestore.instance;
    final famRef = db.collection('families').doc(famId);
    final assignmentsRef = famRef.collection('assignments');

    // Normalize "today" to calendar day (midnight local time)
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final todayTs = Timestamp.fromDate(today);

    // Stable string key for the calendar day, independent of timezone internals.
    final dayKey = _dateKey(today);

    debugPrint(
      'ensureAssignmentsForToday: famId=$famId date=$today dayKey=$dayKey (chores=${chores.length})',
    );

    // 1) Load all assignments that are already for this dayKey (any status).
    final existingSnap = await assignmentsRef
        .where('dayKey', isEqualTo: dayKey)
        .get();

    debugPrint(
      'ensureAssignmentsForToday: found ${existingSnap.docs.length} existing assignments for dayKey=$dayKey',
    );

    // Map: choreId -> set of memberIds that already have an assignment today.
    final Map<String, Set<String>> existingByChore = {};
    for (final doc in existingSnap.docs) {
      final data = doc.data();
      final choreId = data['choreId'] as String? ?? '';
      final memberId = data['memberId'] as String? ?? '';
      if (choreId.isEmpty || memberId.isEmpty) continue;
      existingByChore.putIfAbsent(choreId, () => <String>{}).add(memberId);
    }

    int createdCount = 0;
    final batch = db.batch();

    for (final chore in chores) {
      if (!chore.active) continue;
      if (chore.bonusOnly) continue;
      if (!_choreOccursOnDate(chore, today)) continue;
      if (chore.defaultAssignees.isEmpty) continue;

      final alreadyForChore = existingByChore[chore.id] ?? const <String>{};

      debugPrint(
        'ensureAssignmentsForToday: evaluating chore=${chore.title} '
        '(id=${chore.id}), defaultAssignees=${chore.defaultAssignees}, '
        'already=${alreadyForChore.toList()}',
      );

      for (final memberId in chore.defaultAssignees) {
        if (alreadyForChore.contains(memberId)) {
          // This kid already has today's assignment for this chore.
          continue;
        }

        final member = _findMemberById(memberId);
        if (member == null) {
          debugPrint(
            'ensureAssignmentsForToday: member $memberId not found, skipping.',
          );
          continue;
        }
        if (!shouldCreateAssignmentOnDate(
          occursOnDate: true,
          memberIsAway: member.isAwayOnDate(today),
        )) {
          debugPrint(
            'ensureAssignmentsForToday: ${member.displayName} is away, skipping.',
          );
          continue;
        }

        final award = calcAwards(
          difficulty: chore.difficulty,
          settings: fam.settings,
        );

        // Deterministic doc ID per (chore, member, day)
        final docId = 'asg_${chore.id}_${member.id}_$dayKey';
        final aRef = assignmentsRef.doc(docId);

        debugPrint(
          'ensureAssignmentsForToday: creating assignment docId=$docId '
          'for member=${member.displayName} chore=${chore.title}',
        );

        batch.set(aRef, {
          'familyId': famId,
          'choreId': chore.id,
          'choreTitle': chore.title,
          'choreIcon': chore.icon,
          'choreCategory': choreCategoryToString(chore.category),
          'memberId': member.id,
          'memberName': member.displayName,
          'difficulty': chore.difficulty,
          'xp': award.xp,
          'coinAward': award.coins,
          'requiresApproval': chore.requiresApproval,
          'requirePhoto': chore.requirePhoto,
          'status': 'assigned',
          'due': todayTs, // still useful for ordering / UI
          'dayKey': dayKey, // logical calendar day, used for idempotence
          'assignedAt': FieldValue.serverTimestamp(),
          'createdAt': FieldValue.serverTimestamp(),
          'bonus': chore.bonusOnly,
        }, SetOptions(merge: true)); // merge for safety

        createdCount++;
      }
    }

    if (createdCount == 0) {
      debugPrint(
        'ensureAssignmentsForToday: no new assignments needed for $dayKey.',
      );
      return;
    }

    await batch.commit();
    debugPrint(
      'ensureAssignmentsForToday: created $createdCount new assignments for $today (dayKey=$dayKey).',
    );
  }

  Future<void> ensureAssignmentsForTodayFromSchedules() async {
    final famId = _familyId;
    final fam = _family;

    if (famId == null || fam == null) {
      debugPrint(
        'ensureAssignmentsForTodayFromSchedules: no family loaded (famId=$famId fam=$fam), skipping.',
      );
      return;
    }

    final db = FirebaseFirestore.instance;
    final famRef = db.collection('families').doc(famId);
    final assignmentsRef = famRef.collection('assignments');
    final schedulesRef = famRef.collection('choreMemberSchedules');

    // Normalize today
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dayKey = _dateKey(today);

    debugPrint(
      'ensureAssignmentsForTodayFromSchedules: famId=$famId dayKey=$dayKey',
    );

    // 1) Existing assignments for today (for dedupe)
    final existingSnap = await assignmentsRef
        .where('dayKey', isEqualTo: dayKey)
        .get();

    final existingByChoreMember = <String, bool>{};
    for (final doc in existingSnap.docs) {
      final data = doc.data();
      final choreId = data['choreId'] as String? ?? '';
      final memberId = data['memberId'] as String? ?? '';
      if (choreId.isEmpty || memberId.isEmpty) continue;
      final key = '$choreId|$memberId';
      existingByChoreMember[key] = true;
    }

    debugPrint(
      'ensureAssignmentsForTodayFromSchedules: existing assignments today = ${existingByChoreMember.length}',
    );

    // 2) Active schedules
    final schedSnap = await schedulesRef.where('active', isEqualTo: true).get();
    debugPrint(
      'ensureAssignmentsForTodayFromSchedules: active schedules = ${schedSnap.docs.length}',
    );

    if (schedSnap.docs.isEmpty) return;

    // We already have an in-memory list of chores; use that
    final choreById = {for (final c in chores) c.id: c};

    final batch = db.batch();
    var createdCount = 0;

    for (final sDoc in schedSnap.docs) {
      final schedule = ChoreMemberSchedule.fromDoc(sDoc);

      final chore = choreById[schedule.choreId];
      if (chore == null) {
        debugPrint(
          'schedule ${schedule.id}: chore not found (choreId=${schedule.choreId}), skipping.',
        );
        continue;
      }
      if (!chore.active) {
        debugPrint(
          'schedule ${schedule.id}: chore ${chore.id} inactive, skipping.',
        );
        continue;
      }
      if (chore.bonusOnly) {
        debugPrint(
          'schedule ${schedule.id}: chore ${chore.id} is bonusOnly, skipping auto-assign.',
        );
        continue;
      }

      final occurs = _scheduleOccursOnDate(schedule.recurrence, today);
      // Away-week substitution only. `!occurs` is also true for home-week
      // days outside daysOfWeek and for dates before the anchor.
      final fallbackOccurs = alternatingWeeksFallbackOccursOnDate(
        schedule.recurrence,
        today,
      );
      debugPrint(
        'schedule ${schedule.id}: member=${schedule.memberId} type=${schedule.recurrence.type} occursToday=$occurs fallbackToday=$fallbackOccurs',
      );

      if (!occurs) {
        if (fallbackOccurs && schedule.fallbackMemberId != null) {
          final fallbackId = schedule.fallbackMemberId!;
          final fallbackKey = '${schedule.choreId}|$fallbackId';
          if (!existingByChoreMember.containsKey(fallbackKey)) {
            final fallbackMember = _findMemberById(fallbackId);
            if (fallbackMember != null &&
                shouldCreateAssignmentOnDate(
                  occursOnDate: true,
                  memberIsAway: fallbackMember.isAwayOnDate(today),
                )) {
              final award = calcAwards(
                difficulty: chore.difficulty,
                settings: fam.settings,
              );
              final subId = 'sub_${chore.id}_${fallbackMember.id}_$dayKey';
              final subRef = assignmentsRef.doc(subId);
              debugPrint(
                'schedule ${schedule.id}: away week — creating fallback assignment $subId for ${fallbackMember.displayName}',
              );
              batch.set(subRef, {
                'familyId': famId,
                'choreId': chore.id,
                'choreTitle': chore.title,
                'choreIcon': chore.icon,
                'choreCategory': choreCategoryToString(chore.category),
                'memberId': fallbackMember.id,
                'memberName': fallbackMember.displayName,
                'difficulty': chore.difficulty,
                'xp': award.xp,
                'coinAward': award.coins,
                'requiresApproval': chore.requiresApproval,
                'requirePhoto': chore.requirePhoto,
                'status': 'assigned',
                'due': Timestamp.fromDate(today),
                'dayKey': dayKey,
                'assignedAt': FieldValue.serverTimestamp(),
                'createdAt': FieldValue.serverTimestamp(),
                'bonus': false,
              }, SetOptions(merge: true));
              existingByChoreMember[fallbackKey] = true;
              createdCount++;
            }
          }
        }
        continue;
      }

      final key = '${schedule.choreId}|${schedule.memberId}';
      if (existingByChoreMember.containsKey(key)) {
        debugPrint(
          'schedule ${schedule.id}: assignment already exists for today, skipping.',
        );
        continue;
      }

      final member = _findMemberById(schedule.memberId);
      if (member == null) {
        debugPrint(
          'schedule ${schedule.id}: member ${schedule.memberId} not found, skipping.',
        );
        continue;
      }
      if (!shouldCreateAssignmentOnDate(
        occursOnDate: true,
        memberIsAway: member.isAwayOnDate(today),
      )) {
        debugPrint(
          'schedule ${schedule.id}: ${member.displayName} is away, skipping.',
        );
        continue;
      }

      final award = calcAwards(
        difficulty: chore.difficulty,
        settings: fam.settings,
      );

      final asgId = 'asg_${chore.id}_${member.id}_$dayKey';
      final asgRef = assignmentsRef.doc(asgId);

      debugPrint(
        'schedule ${schedule.id}: creating assignment $asgId for member=${member.displayName} chore=${chore.title}',
      );

      batch.set(asgRef, {
        'familyId': famId,
        'choreId': chore.id,
        'choreTitle': chore.title,
        'choreIcon': chore.icon,
        'choreCategory': choreCategoryToString(chore.category),
        'memberId': member.id,
        'memberName': member.displayName,
        'difficulty': chore.difficulty,
        'xp': award.xp,
        'coinAward': award.coins,
        'requiresApproval': chore.requiresApproval,
        'requirePhoto': chore.requirePhoto,
        'status': 'assigned',
        'due': Timestamp.fromDate(today),
        'dayKey': dayKey,
        'assignedAt': FieldValue.serverTimestamp(),
        'createdAt': FieldValue.serverTimestamp(),
        'bonus': chore.bonusOnly,
      }, SetOptions(merge: true));

      createdCount++;
    }

    if (createdCount > 0) {
      await batch.commit();
      debugPrint(
        'ensureAssignmentsForTodayFromSchedules: created $createdCount assignments for $dayKey',
      );
    } else {
      debugPrint(
        'ensureAssignmentsForTodayFromSchedules: no new assignments needed for $dayKey',
      );
    }
  }

  bool isDayCompleteForKid(String memberId) {
    final todaysAssignments = _kidAssigned[memberId] ?? const <Assignment>[];

    // Only required chores count for "day complete"
    final required = todaysAssignments.where((a) => !a.bonus).toList();
    if (required.isEmpty) {
      // No required chores today ⇒ we treat as not complete
      // (you can change this to true if you want "no chores" to show as done).
      return false;
    }

    bool isDone(Assignment a) {
      if (a.requiresApproval) {
        // Kid has done their part once it's pending or completed
        return a.status == AssignmentStatus.pending ||
            a.status == AssignmentStatus.completed;
      } else {
        return a.status == AssignmentStatus.completed;
      }
    }

    return required.every(isDone);
  }

  bool _scheduleOccursOnDate(Recurrence r, DateTime date) {
    return scheduleOccursOnDate(r, date);
  }
}
