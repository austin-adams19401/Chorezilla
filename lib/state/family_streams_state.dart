part of 'app_state.dart';

extension AppStateFamilyStreams on AppState {
  // ───────────────────────────────────────────────────────────────────────────
  // Family streams (bind once per family)
  // ───────────────────────────────────────────────────────────────────────────
  Future<void> _startFamilyStreams(String familyId) async {
    debugPrint(
      'STARTING FAMILY STREAMS: famName: ${family?.name} - famId: $familyId',
    );

    _familyLoaded = false;
    _membersLoaded = false;
    _parentPinHash = null;
    _parentPinSet = false;
    _parentPinKnown = false;
    _rewards = const [];
    _rewardsBootstrapped = false;
    rewardsVN.value = const [];
    _unlockedKidIds.clear();

    // Hydrate from cache
    await _loadCachedFamilyData(familyId);

    _familySub?.cancel();
    _subscriptionSynced = false;
    _parentNameRepaired = false;
    _familySub = repo.watchFamily(familyId).listen((fam) {
      _family = fam;
      _cache.saveFamily(fam);

      // Keep parent PIN state in sync with the Family doc.
      // The hash is legacy; parentPinSet is the server-side flag.
      _parentPinHash = fam.parentPinHash;
      _parentPinSet = fam.parentPinSet;
      _parentPinKnown = true;

      if (!_familyLoaded) {
        _familyLoaded = true;
      }

      // Sync subscription status with RevenueCat once per session,
      // including free families so a new purchase is picked up.
      if (!_subscriptionSynced) {
        _subscriptionSynced = true;
        _syncSubscription(familyId, fam);
      }

      _repairParentName(fam);

      _notifyStateChanged();

      refreshAssignmentsForToday();
    });

    _membersSub?.cancel();
    _membersSub = repo.watchMembers(familyId).listen((list) {
      membersVN.value = list;

      _allowanceByMemberId.clear();
      for (final m in list) {
        _allowanceByMemberId[m.id] = AllowanceConfig(
          enabled: m.allowanceEnabled,
          fullAmountCents: m.allowanceFullAmountCents,
          daysRequiredForFull: m.allowanceDaysRequired,
          payDay: m.allowancePayDay,
        );
      }

      _cache.saveMembers(familyId, list);

      if (!_membersLoaded) {
        _membersLoaded = true;
        checkAndRestoreReturningKids();
      }
      _notifyStateChanged();
    });

    // Chores (hot list)
    _choresSub?.cancel();
    // Include inactive chores. The free-tier cap counts every custom chore,
    // and the server does too. Screens that list chores filter on active.
    _choresSub = repo.watchChores(familyId, activeOnly: false).listen((list) {
      choresVN.value = list;
      _cache.saveChores(familyId, list);

      _notifyStateChanged();
    });

    // Rewards (store catalog)
    _rewardsSub?.cancel();
    // Include hidden rewards so the free-tier count matches the server,
    // which does not filter on active. The kid store still shows active only.
    _rewardsSub = repo.watchRewards(familyId, activeOnly: false).listen((list) {
      _applyRewardsSnapshot(list);
    });

    // Review queue (completed awaiting approval)
    _reviewSub?.cancel();
    _reviewSub = _watchReviewQueue(familyId).listen((list) {
      reviewQueueVN.value = list;
      _notifyStateChanged();
    });

    // Family-level "assigned" assignments (for avatars + assign sheet)
    _watchFamilyAssigned(familyId);
    _startDayWatch();

    _schedulesSub?.cancel();
    _schedulesSub = repo.watchAllChoreMemberSchedules(familyId).listen((list) {
      choreSchedulesVN.value = list;
      _notifyStateChanged();
    });

    // Pending reward redemptions → grouped by memberId
    _pendingRewardsSub?.cancel();
    _pendingRewardsSub = repo.watchPendingRewardRedemptions(familyId).listen((
      list,
    ) {
      final map = <String, List<RewardRedemption>>{};
      for (final r in list) {
        map.putIfAbsent(r.memberId, () => <RewardRedemption>[]).add(r);
      }
      _pendingRewardsByMemberId
        ..clear()
        ..addAll(map);
      _notifyStateChanged();
    });
  }

  void _watchFamilyAssigned(String familyId) {
    _familyAssignedSub?.cancel();
    _familyAssignedSub =
        _watchAssignmentsForFamily(familyId, AssignmentStatus.assigned).listen((
          list,
        ) {
          familyAssignedVN.value = list;
        });
  }

  // ───────────────────────────────────────────────────────────────────────────
  // Day rollover: "today" streams filter on the day they were started with.
  // ───────────────────────────────────────────────────────────────────────────
  void _startDayWatch() {
    _todayKey = _dateKey(DateTime.now());
    // A phone pauses timers in the background, so also check on resume.
    _resumeListener ??= AppLifecycleListener(onResume: checkDayRollover);
    _armMidnightTimer();
  }

  void _stopDayWatch() {
    _midnightTimer?.cancel();
    _midnightTimer = null;
    _resumeListener?.dispose();
    _resumeListener = null;
  }

  void _armMidnightTimer() {
    _midnightTimer?.cancel();
    // A little past midnight, so the clock is surely on the new day.
    _midnightTimer = Timer(
      untilNextLocalMidnight(DateTime.now()) + const Duration(seconds: 2),
      checkDayRollover,
    );
  }

  /// Moves every "today" view to the current day if the date has changed, and
  /// makes sure today's chores exist. Safe to call at any time.
  Future<void> checkDayRollover() async {
    final famId = _familyId;
    if (famId == null) return;
    _armMidnightTimer();

    final key = _dateKey(DateTime.now());
    if (key != _todayKey) {
      _todayKey = key;
      _watchFamilyAssigned(famId);
      for (final memberId in _kidAssignedSubs.keys.toList()) {
        startKidStreams(memberId);
      }
      _notifyStateChanged();
    }

    // Kids back from a trip first, so they get chores for the new day. A
    // failure there must not stop the day's chores from being created.
    try {
      await checkAndRestoreReturningKids();
    } catch (e) {
      debugPrint('checkDayRollover: restoring away kids failed: $e');
    }
    try {
      await ensureAssignmentsForTodayCached();
    } catch (e) {
      debugPrint('checkDayRollover: creating chores failed: $e');
    }
  }

  Stream<List<Assignment>> _watchReviewQueue(String familyId) {
    final db = FirebaseFirestore.instance;

    final q = db
        .collection('families')
        .doc(familyId)
        .collection('assignments')
        .where('requiresApproval', isEqualTo: true)
        .where('status', isEqualTo: 'pending')
        .orderBy('due');

    return q.snapshots().map((s) => s.docs.map(Assignment.fromDoc).toList());
  }

  Stream<List<Assignment>> _watchAssignmentsForFamily(
    String familyId,
    AssignmentStatus status,
  ) {
    final db = FirebaseFirestore.instance;
    final statusWire = statusToString(status);

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dayKey = _dateKey(
      today,
    ); 

    Query q = db
        .collection('families')
        .doc(familyId)
        .collection('assignments')
        .where('status', isEqualTo: statusWire)
        .where('dayKey', isEqualTo: dayKey)
        // pick an order field that you *know* exists; 'assignedAt' is good if you set it
        .orderBy('assignedAt', descending: false);

    return q.snapshots().map((s) {
      final list = s.docs.map(Assignment.fromDoc).toList();
      debugPrint(
        '_watchAssignmentsForFamily($statusWire): got ${list.length} docs for dayKey=$dayKey',
      );
      return list;
    });
  }

  Future<void> _loadCachedFamilyData(String familyId) async {
    try {
      final cachedFamily = await _cache.loadFamily(familyId);
      final cachedMembers = await _cache.loadMembers(familyId);
      final cachedChores = await _cache.loadChores(familyId);

      bool changed = false;

      if (cachedFamily != null) {
        _family = cachedFamily;
        _familyLoaded = true;
        // Restore PIN state from cache so Gate 3.5 doesn't block on Firestore
        _parentPinHash = cachedFamily.parentPinHash;
        _parentPinSet = cachedFamily.parentPinSet;
        _parentPinKnown = true;
        changed = true;
      }

      if (cachedMembers != null) {
        membersVN.value = cachedMembers;

        _allowanceByMemberId.clear();
        for (final m in cachedMembers) {
          _allowanceByMemberId[m.id] = AllowanceConfig(
            enabled: m.allowanceEnabled,
            fullAmountCents: m.allowanceFullAmountCents,
            daysRequiredForFull: m.allowanceDaysRequired,
            payDay: m.allowancePayDay,
          );
        }

        _membersLoaded = true;
        changed = true;
      }

      if (cachedChores != null) {
        choresVN.value = cachedChores;
        changed = true;
      }

      if (changed) {
        debugPrint('Loaded family data from local cache for $familyId');
        _notifyStateChanged();
      }
    } catch (e) {
      debugPrint('Failed to load local cache for family $familyId: $e');
    }
  }

  /// Fixes accounts an earlier sign-up left as "Parent" or "Parent's Family".
  /// Runs at most once per session, and only when the real name is known.
  void _repairParentName(Family fam) {
    final authUser = auth.currentUser;
    if (_parentNameRepaired ||
        authUser == null ||
        fam.ownerUid != authUser.uid ||
        isPlaceholderParentName(authUser.displayName)) {
      return;
    }
    if (!isPlaceholderFamilyName(fam.name) &&
        !isPlaceholderParentName(_user?.displayName)) {
      return;
    }
    _parentNameRepaired = true;
    applyParentName(authUser.displayName!);
  }

  /// Asks Cloud Functions to refresh subscription fields from RevenueCat.
  /// The client never writes those fields.
  Future<void> _syncSubscription(String familyId, Family fam) async {
    try {
      await BackendFunctions.refreshSubscription(familyId);
      debugPrint('Subscription refresh requested for ${fam.subscriptionTier.name}');
    } catch (e) {
      debugPrint('Failed to sync subscription with RevenueCat: $e');
    }
  }
}
