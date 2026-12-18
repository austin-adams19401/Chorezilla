import 'dart:async';
import 'dart:io';

import 'package:chorezilla/components/badge_unlock_dialog.dart';
import 'package:chorezilla/components/kiosk_idle_guard.dart';
import 'package:chorezilla/components/leveling.dart';
import 'package:chorezilla/components/title_unlock_dialog.dart';
import 'package:chorezilla/models/zilla_animations.dart';
import 'package:chorezilla/components/profile_header.dart';
import 'package:chorezilla/components/zilla_level_up_hero.dart';
import 'package:chorezilla/models/badge.dart';
import 'package:chorezilla/models/chore.dart';
import 'package:chorezilla/pages/kid_pages/kid_badges_page.dart';
import 'package:chorezilla/pages/kid_pages/kid_edit_profile_page.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:confetti/confetti.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import 'package:chorezilla/data/chorezilla_repo.dart';
import 'package:chorezilla/logic/bonus_claim.dart';
import 'package:chorezilla/logic/kiosk_idle.dart';
import 'package:chorezilla/logic/photo_proof.dart';
import 'package:chorezilla/logic/required_chores.dart';
import 'package:chorezilla/services/subscription_service.dart';

import 'package:chorezilla/state/app_state.dart';
import 'package:chorezilla/models/member.dart';
import 'package:chorezilla/models/assignment.dart';
import 'package:chorezilla/models/common.dart';
import 'package:chorezilla/models/cosmetics.dart';

import 'package:chorezilla/pages/kid_pages/kid_rewards_page.dart';
import 'package:chorezilla/pages/kid_pages/kid_activity_page.dart';
import 'package:chorezilla/pages/kid_pages/kid_level_rewards_page.dart';

class KidDashboardPage extends StatefulWidget {
  const KidDashboardPage({super.key, this.memberId});

  /// If omitted, we’ll fall back to AppState.currentMember.
  final String? memberId;

  @override
  State<KidDashboardPage> createState() => _KidDashboardPageState();
}

class _KidDashboardPageState extends State<KidDashboardPage>
    with AutomaticKeepAliveClientMixin {
  final Set<String> _busyIds = {}; // assignmentIds being completed
  String? _watchingMemberId;
  int? _lastSeenLevel;

  late final AppState _app;

  late final ConfettiController _confettiController;
  bool _celebrationActive = false;
  bool _showConfetti = false;

  late final ConfettiController _choreConfettiController;
  bool _showChoreConfetti = false;

  bool _showRewardBurst = false;
  int _burstCoins = 0;
  int _burstXp = 0;

  /// Idle-clock releases for photos taken here. Two chores can overlap, so each
  /// one releases only its own. Calling a used release does nothing.
  final List<void Function()> _captureReleases = [];

  bool get _rewardAnimPlaying =>
      _showConfetti || _showChoreConfetti || _showRewardBurst;

  // image picker for photo proof
  final ImagePicker _imagePicker = ImagePicker();

  // NEW: local "today" stream, same as ParentTodayTab → filtered per kid
  StreamSubscription<List<Assignment>>? _todayAssignmentsSub;
  List<Assignment> _todayAssignmentsForKid = [];
  List<Assignment> _todayAllFamilyAssignments = [];
  bool _todayAssignmentsBootstrapped = false;
  String? _boundDayKey;

  // Chores this screen is submitting right now. The stream may not show
  // them as done yet.
  final _submittedIds = <String>{};
  // Two chores finished together must not both unlock Silent Ninja.
  bool _silentNinjaRequested = false;

  @override
  void initState() {
    super.initState();

    _app = context.read<AppState>();

    _confettiController = ConfettiController(
      duration: const Duration(seconds: 5),
    );
    _choreConfettiController = ConfettiController(
      duration: const Duration(seconds: 2),
    );

    // Bind streams once the widget is in the tree
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final member = _resolveMember(_app);
      if (member != null) {
        _bindStreamsForMember(member);
      }
    });
  }

  @override
  void didUpdateWidget(covariant KidDashboardPage oldWidget) {
    super.didUpdateWidget(oldWidget);

    // If the widget was rebuilt with a different explicit memberId, re-bind.
    if (oldWidget.memberId != widget.memberId) {
      final member = _resolveMember(_app);
      if (member != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _bindStreamsForMember(member);
        });
      }
    }
  }

  @override
  void dispose() {
    for (final release in _captureReleases) {
      release();
    }
    _todayAssignmentsSub?.cancel();
    if (_watchingMemberId != null) {
      _app.stopKidStreams(_watchingMemberId!);
    }
    _confettiController.dispose();
    _choreConfettiController.dispose();
    super.dispose();
  }

  /// Bind both:
  ///  - AppState's kid streams (for rewards, etc.)
  ///  - Local "today" assignments stream filtered for this kid
  void _bindStreamsForMember(Member member) {
    final familyId = _app.familyId;
    if (familyId == null) {
      debugPrint('ChildDashboardPage: no familyId; cannot bind kid streams.');
      return;
    }

    // Avoid rebinding if we're already watching this kid, today.
    if (_watchingMemberId == member.id &&
        _todayAssignmentsSub != null &&
        _boundDayKey == _app.todayKey) {
      return;
    }
    _boundDayKey = _app.todayKey;

    // Stop previous AppState kid streams when switching kids
    if (_watchingMemberId != null && _watchingMemberId != member.id) {
      _app.stopKidStreams(_watchingMemberId!);
    }

    _watchingMemberId = member.id;
    _lastSeenLevel = null;

    // Start AppState-level kid streams (for rewards, etc.)
    _app.startKidStreams(member.id);

    // Local "today" stream – same as ParentTodayTab, filtered by memberId
    _todayAssignmentsSub?.cancel();
    _todayAssignmentsBootstrapped = false;
    _submittedIds.clear();
    _silentNinjaRequested = false;
    _todayAssignmentsForKid = [];
    _todayAllFamilyAssignments = [];

    debugPrint(
      'ChildDashboardPage: binding today stream for kid=${member.displayName} '
      '(${member.id}) family=$familyId',
    );

    _todayAssignmentsSub = _app.repo.watchAssignmentsDueToday(familyId).listen((
      all,
    ) {
      final filtered = all.where((a) => a.memberId == member.id).toList();

      debugPrint(
        'ChildDashboardPage[todayStream]: kid=${member.displayName} total=${filtered.length}',
      );

      if (!mounted) return;
      // Once the stream shows a submitted chore as done, trust the stream, so
      // a later rejection counts again.
      _submittedIds.removeWhere(
        (id) => !filtered.any((a) => a.id == id && isRequiredTodo(a)),
      );
      setState(() {
        _todayAllFamilyAssignments = all;
        _todayAssignmentsForKid = filtered;
        _todayAssignmentsBootstrapped = true;
      });
    });
  }

  Member? _resolveMember(AppState app) {
    if (!app.isReady) return null;
    if (widget.memberId != null) {
      return app.members
          .where((m) => m.id == widget.memberId)
          .cast<Member?>()
          .firstOrNull;
    }
    return app.currentMember ?? app.members.firstOrNull;
  }

  Future<void> _showBadgeUnlockDialogs(List<BadgeEvent> events) async {
    for (final event in events) {
      if (!mounted) return;

      await showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (_) => KioskIdleHold(
          child: BadgeUnlockDialog(event: event),
        ),
      );
    }
  }

  Future<void> _showTitleUnlockDialogs(List<CosmeticItem> titles) async {
    for (final title in titles) {
      if (!mounted) return;

      await showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (_) => KioskIdleHold(
          child: TitleUnlockDialog(title: title),
        ),
      );
    }
  }


  @override
  Widget build(BuildContext context) {
    super.build(context);
    final app = context.watch<AppState>();

    if (!app.isReady) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final member = _resolveMember(app);
    if (member == null) {
      return const Scaffold(body: Center(child: Text('No kid selected')));
    }
    if (member.role != FamilyRole.child) {
      return const Scaffold(
        body: Center(child: Text('This dashboard is for child accounts.')),
      );
    }

        // If currentMember changed under us (via profile switcher), re-bind streams.
    // The same after midnight: the today stream filters on the day it started.
    if (_watchingMemberId != member.id || _boundDayKey != app.todayKey) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _bindStreamsForMember(member);
      });
    }

    _handleLevelChange(member);

    final allowBonusChores = (member.allowBonusChores);

    final choresLoaded = _todayAssignmentsBootstrapped;

    // Kid background cosmetic
    final backgroundId = member.equippedBackgroundId ?? 'bg_default';
    final backgroundItem = CosmeticCatalog.byId(backgroundId);
    final String? backgroundAsset =
        backgroundItem.type == CosmeticType.background &&
                backgroundItem.assetKey.isNotEmpty
            ? backgroundItem.assetKey
            : null;

    // "Today" window (local time)
    final now = DateTime.now();

    final todayStart = DateTime(now.year, now.month, now.day);
    final tomorrowStart = todayStart.add(const Duration(days: 1));

    bool isToday(DateTime? t) {
      if (t == null) return false;
      return !t.isBefore(todayStart) && t.isBefore(tomorrowStart);
    }

    final allForKid = _todayAssignmentsForKid;

    final requiredTodos =
        allForKid.where(isRequiredTodo).toList()
          ..sort(_byDueThenTitle);

    final bonusTodos =
        allForKid
            .where(
              (a) => a.bonus == true && a.status == AssignmentStatus.assigned,
            )
            .toList()
          ..sort(_byDueThenTitle);


    final submitted =
        allForKid.where((a) => a.status == AssignmentStatus.pending).toList()
          ..sort(_byDueThenTitle);


    final completedToday =
        allForKid
            .where(
              (a) =>
                  a.status == AssignmentStatus.completed &&
                  isToday(a.completedAt),
            )
            .toList()
          ..sort(_byCompletedAtDescThenTitle);

      // 🔹 BONUS CHORES: which bonus chores are still available for this kid today?
      final allChores = app.chores;
      final allBonusChores = member.isAwayOnDate(DateTime.now())
          ? const Iterable<Chore>.empty()
          : allChores.where((c) => c.active && (c.bonusOnly == true));

  // Chores this kid already has today. A rejected bonus can be claimed again.
  final takenChoreIds = allForKid
    .where((a) => !(a.bonus && a.status == AssignmentStatus.rejected))
    .map((a) => a.choreId)
    .where((id) => id.isNotEmpty)
    .toSet();

  // Another kid already holds this bonus today (picked up, submitted, or done).
  // Rejected rows stay off this list. The claim transaction is what stops a
  // second tap that lands before this stream updates.
  final familyClaimedBonusIds = _todayAllFamilyAssignments
    .where((a) =>
        a.bonus &&
        a.memberId != member.id &&
        a.status != AssignmentStatus.rejected)
    .map((a) => a.choreId)
    .toSet();

  // If this kid is not allowed, there are *no* available bonus chores to pick.
  final availableBonusChores = allowBonusChores
      ? (allBonusChores.where((c) =>
            !takenChoreIds.contains(c.id) &&
            !familyClaimedBonusIds.contains(c.id)).toList()
          ..sort((a, b) => a.title.compareTo(b.title)))
      : <Chore>[];


    debugPrint(
      'ChildDashboardPage: kid=${member.displayName} '
      'todos=${requiredTodos.length} submitted=${submitted.length} '
      'completedToday=${completedToday.length} (loaded=$choresLoaded)',
    );

    final pendingRewards = app.pendingRewardsForKid(member.id);

    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    final dayComplete = app.isDayCompleteForKid(member.id);
    final bool compact = MediaQuery.of(context).size.height < 680;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: cs.secondary,
        foregroundColor: cs.onSecondary,
        elevation: 0,
        title: const Text("Today's Chores"),
        actions: [
          IconButton(
            icon: const Icon(Icons.history_rounded, size: 28),
            tooltip: 'Activity',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => KidActivityPage(memberId: member.id),
                ),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.emoji_events_rounded, size: 28),
            tooltip: 'Achievements',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => KidBadgesPage(memberId: member.id),
                ),
              );
            },
          ),

          IconButton(
            icon: const Icon(Icons.card_giftcard, size: 28),
            tooltip: 'Rewards',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => KidRewardsPage(memberId: member.id),
                ),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.military_tech_rounded, size: 28),
            tooltip: 'Level Rewards',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => KidLevelRewardsPage(memberId: member.id),
                ),
              );
            },
          ),
        ],
      ),
            body: SafeArea(
        top: false,
        child: Stack(
        children: [
          if (_rewardAnimPlaying)
            const Positioned(
              left: 0,
              top: 0,
              width: 0,
              height: 0,
              child: KioskIdleHold(child: SizedBox.shrink()),
            ),
          // Background layer: either equipped image or fallback gradient
          Container(
            decoration: backgroundAsset != null
                ? BoxDecoration(
                    image: DecorationImage(
                      image: AssetImage(backgroundAsset),
                      fit: BoxFit.cover,
                    ),
                  )
                : BoxDecoration(
                    gradient: LinearGradient(
                      colors: [cs.secondary, cs.primary],
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                    ),
                  ),
          ),


          // Main content
          Column(
            children: [
              SizedBox(height: compact ? 2 : 4),

                            // Profile header inside a tappable rounded hero card
              Container(
                margin: EdgeInsets.fromLTRB(compact ? 8 : 12, compact ? 4 : 8, compact ? 8 : 12, compact ? 2 : 4),
                child: InkWell(
                  borderRadius: BorderRadius.circular(24),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => KidEditProfilePage(memberId: member.id),
                      ),
                    );
                  },
                  child: Container(
                    decoration: BoxDecoration(
                      color: cs.surface,
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: .08),
                          blurRadius: 12,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: ProfileHeader(
                      member: member,
                      showInviteButton: false,
                      showSwitchButton: false,
                    ),
                  ),
                ),
              ),

              Padding(
                padding: EdgeInsets.fromLTRB(compact ? 12 : 16, compact ? 2 : 4, compact ? 12 : 16, compact ? 2 : 4),
                child: _KidStatsBar(member: member),
              ),

              if (pendingRewards.isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(compact ? 12 : 16, compact ? 2 : 4, compact ? 12 : 16, compact ? 2 : 4),
                  child: _PendingRewardsBanner(
                    count: pendingRewards.length,
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => KidRewardsPage(
                            memberId: member.id,
                            initialTabIndex: 2,
                          ),
                        ),
                      );
                    },
                  ),
                ),

              if (dayComplete)
                Padding(
                  padding: EdgeInsets.fromLTRB(compact ? 12 : 16, 0, compact ? 12 : 16, compact ? 2 : 4),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        const Text('🎉', style: TextStyle(fontSize: 24)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'You finished all your main chores for today! Bonus chores are extra if you want more coins and XP.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cs.onPrimaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              SizedBox(height: compact ? 4 : 8),

              // Tabs + lists on a rounded “sheet”
              Expanded(
                child: Padding(
                  padding: EdgeInsets.all(compact ? 8.0 : 16.0),
                  child: Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: cs.secondaryContainer,
                      borderRadius: const BorderRadius.all(Radius.circular(24)
                      ),
                    ),
                    child: DefaultTabController(
                      length: 2,
                      child: Column(
                        children: [
                          const TabBar(
                            tabs: [
                              Tab(text: 'To Do'),
                              Tab(text: 'Submitted'),
                            ],
                          ),
                          Expanded(
                            child: TabBarView(
                              children: [
                                // Tab 1: To Do
                                if (!choresLoaded)
                                  const Center(
                                    child: CircularProgressIndicator(),
                                  )
                                else
                                  _TodoList(
                                    memberId: member.id,
                                    kid: member,
                                    items: requiredTodos,
                                    bonusItems: bonusTodos,
                                    availableBonusChores: availableBonusChores,
                                    busyIds: _busyIds,
                                    onComplete: _completeAssignment,
                                    completedToday: completedToday,
                                  ),

                                // Tab 2: Submitted
                                if (!choresLoaded)
                                  const Center(
                                    child: CircularProgressIndicator(),
                                  )
                                else
                                  _SubmittedList(items: submitted),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              _EarnedBadgesStrip(member: member),
            ],
          ),

          // Chore completion confetti
          if (_showChoreConfetti)
            Positioned.fill(
              child: IgnorePointer(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConfettiWidget(
                    confettiController: _choreConfettiController,
                    blastDirectionality: BlastDirectionality.explosive,
                    shouldLoop: false,
                    emissionFrequency: 0.04,
                    numberOfParticles: 10,
                    gravity: 0.5,
                  ),
                ),
              ),
            ),

          // Reward burst overlay (coins + XP earned)
          if (_showRewardBurst)
            Positioned.fill(
              child: IgnorePointer(
                child: _RewardBurst(coins: _burstCoins, xp: _burstXp),
              ),
            ),

          // Confetti overlay on top of everything
          if (_showConfetti)
            Positioned.fill(
              child: IgnorePointer(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConfettiWidget(
                    confettiController: _confettiController,
                    blastDirectionality: BlastDirectionality.explosive,
                    shouldLoop: false,
                    emissionFrequency: 0.05,
                    numberOfParticles: 15,
                    gravity: 0.35,
                  ),
                ),
              ),
            ),
        ],
      ),
      ),
    );
  }

  // ---- Actions --------------------------------------------------------------

  Future<void> _completeAssignment(Assignment a) async {
    final app = context.read<AppState>();

    // Check if this kid is in limited mode (3rd+ kid on a lapsed subscription).
    final member = app.members.where((m) => m.id == a.memberId).firstOrNull;
    if (member != null &&
        SubscriptionService.isKidLimited(
          app.family,
          member,
          app.members,
        )) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Ask your parent to renew the subscription to complete chores.',
          ),
        ),
      );
      return;
    }

    // Check if this chore is a locked custom chore (4th+ by creation date).
    final chore = app.chores.where((c) => c.id == a.choreId).firstOrNull;
    if (chore != null &&
        !SubscriptionService.isCustomChoreActive(
          app.family,
          chore,
          app.chores,
        )) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'This chore is locked. Ask your parent to renew premium.',
          ),
        ),
      );
      return;
    }

    setState(() => _busyIds.add(a.id));
    void Function()? releaseCapture;
    var requestedNinja = false;

    try {
      File? file;

      // The live chore wins so editing "Require photo" applies before the
      // next assignment is generated. An assignment written by an older
      // client omits the field, which reads as false.
      final photoPolicy = photoProofPolicy(
        requiresApproval: a.requiresApproval,
        choreLoaded: chore != null,
        choreRequirePhoto: chore?.requirePhoto ?? false,
        assignmentRequirePhoto: a.requirePhoto,
      );

      if (photoPolicy.showPrompt) {
        final choice = await _askForProofPhoto(
          allowSkip: photoPolicy.allowSkip,
        );

        // Cancel, or a skip that this chore does not allow.
        if (choice == null ||
            (choice == ProofChoice.skip && photoPolicy.requirePhoto)) {
          return; // finally will still clear _busyIds
        }

        if (choice == ProofChoice.skip) {
          file = null;
        } else {
          final source = choice == ProofChoice.camera
              ? ImageSource.camera
              : ImageSource.gallery;

          // The camera, gallery, and upload sit with no touches. Freeze the
          // kiosk clock until they finish, or the cap if the picker hangs.
          if (!mounted) return;
          releaseCapture = KioskIdleScope.maybeOf(
            context,
          )?.hold(KioskIdleController.defaultTimeout);
          if (releaseCapture != null) _captureReleases.add(releaseCapture);
          final picked = await _imagePicker.pickImage(
            source: source,
            imageQuality: 75,
          );

          // If they backed out of camera/gallery, treat that as cancel.
          if (picked == null) {
            return;
          }

          file = File(picked.path);
        }
      }

      // If we got a file, upload & attach proof.
      if (file != null) {
        try {
          final url = await _uploadProofPhoto(a, file);
          await _attachProofToAssignment(a, url);
        } catch (e, st) {
          debugPrint('Error uploading proof photo: $e\n$st');

          if (!mounted) return;
          final blocked = photoPolicy.blockCompletionWithoutPhoto;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                blocked
                    ? 'Couldn\'t upload the photo, so this chore wasn\'t marked done.'
                    : 'Couldn\'t upload the photo. Completing the chore without it.',
              ),
            ),
          );
          if (blocked) return;
        }
      } else if (photoPolicy.blockCompletionWithoutPhoto) {
        return;
      }

      // Drop the capture hold before completion and unlock dialogs. Those
      // dialogs pause on their own, and only for [KioskIdleHold.defaultMaxPause].
      releaseCapture?.call();

      // Existing completion logic (status, XP, coins, streaks, etc.)
      // Before the write, so the snapshot that shows it done can clear it.
      if (!a.bonus) _submittedIds.add(a.id);
      final earned = await app.completeAssignment(a.id);
      if (!earned) {
        if (!mounted) return;
        if (app.members
            .where((m) => m.id == a.memberId)
            .any((m) => m.isAwayOnDate(a.due ?? DateTime.now()))) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Chores are excused while you\'re away.'),
            ),
          );
        }
        return;
      }

      // Check now: a parent could reject this chore while a badge dialog is up.
      final silentNinja =
          !_silentNinjaRequested &&
          isSilentNinjaEarned(
            todays: _todayAssignmentsForKid,
            justCompleted: a,
            submittedIds: _submittedIds,
          );
      if (silentNinja) _silentNinjaRequested = requestedNinja = true;

      final todaysAssignments = app.getTodaysAssignmentsForMember(a.memberId);
      final badgeEvents = await app.checkAndAwardBadgesForKid(
        a.memberId,
        completedAssignment: a,
        todaysAssignments: todaysAssignments,
      );

      if (!mounted) return;

      if (badgeEvents.isNotEmpty) {
        await _showBadgeUnlockDialogs(badgeEvents);
      }

      if (!mounted) return;

      final newTitles = await app.checkAndAwardAchievementTitlesForKid(
        a.memberId,
        silentNinja: silentNinja,
      );

      if (!mounted) return;

      if (newTitles.isNotEmpty) {
        await _showTitleUnlockDialogs(newTitles);
      }

      if (mounted) {
        setState(() => _showChoreConfetti = true);
        _choreConfettiController.play();
        Future.delayed(const Duration(milliseconds: 2500), () {
          if (mounted) setState(() => _showChoreConfetti = false);
        });

        if (!a.requiresApproval) {
          setState(() {
            _showRewardBurst = true;
            _burstCoins = a.coinAward;
            _burstXp = a.xp;
          });
          Future.delayed(const Duration(milliseconds: 2200), () {
            if (mounted) setState(() => _showRewardBurst = false);
          });
        }
      }
    } catch (e) {
      // The title may not have been saved, so let a later chore ask again.
      if (requestedNinja) _silentNinjaRequested = false;
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error: $e')));
    } finally {
      // From here the stream is the only word on this chore, so a later
      // rejection is never hidden.
      _submittedIds.remove(a.id);
      releaseCapture?.call();
      if (mounted) setState(() => _busyIds.remove(a.id));
    }
  }

  /// Camera, gallery, or — when the chore does not require a photo — skip.
  Future<ProofChoice?> _askForProofPhoto({required bool allowSkip}) {
    return showDialog<ProofChoice>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return AlertDialog(
          title: Text(allowSkip ? 'Add a photo?' : 'Photo required'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!allowSkip) ...[
                const Text(
                  'This chore needs a photo before it can be marked done.',
                ),
                const SizedBox(height: 8),
              ],
              ListTile(
                leading: const Icon(Icons.camera_alt),
                title: const Text('Take photo'),
                onTap: () => Navigator.of(ctx).pop(ProofChoice.camera),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library),
                title: const Text('Choose from gallery'),
                onTap: () => Navigator.of(ctx).pop(ProofChoice.gallery),
              ),
              if (allowSkip) ...[
                const Divider(height: 16),
                ListTile(
                  leading: const Icon(Icons.check_circle_outline),
                  title: const Text('Mark done without photo'),
                  onTap: () => Navigator.of(ctx).pop(ProofChoice.skip),
                ),
              ],
              const SizedBox(height: 4),
              TextButton.icon(
                onPressed: () => Navigator.of(ctx).pop(null),
                icon: const Icon(Icons.close),
                label: const Text('Cancel'),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Upload the proof photo to Firebase Storage and return the download URL.
  Future<String> _uploadProofPhoto(Assignment a, File file) async {
    final storage = FirebaseStorage.instance;
    final ts = DateTime.now().millisecondsSinceEpoch;
    final ref = storage.ref().child(
      'families/${a.familyId}/proofs/${a.id}_$ts.jpg',
    );

    final uploadTask = await ref.putFile(file);
    return await uploadTask.ref.getDownloadURL();
  }

  /// Attach the proof to the assignment document in Firestore.
  Future<void> _attachProofToAssignment(Assignment a, String photoUrl) async {
    final db = FirebaseFirestore.instance;
    final doc = db
        .collection('families')
        .doc(a.familyId)
        .collection('assignments')
        .doc(a.id);

    await doc.update({
      'proof': {'photoUrl': photoUrl, 'note': null},
    });
  }

  void _handleLevelChange(Member member) {
    final info = levelInfoForXp(member.xp);
    final currentLevel = info.level;

    final storedLevel = member.level; // from your Member model
    final baseline = _lastSeenLevel ?? storedLevel;

    if (currentLevel > baseline) {
      _lastSeenLevel = currentLevel;
      final crossed = levelsCrossed(fromLevel: baseline, toLevel: currentLevel);

      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        for (final level in crossed) {
          if (!mounted) return;
          final shown = level == currentLevel
              ? info
              : levelInfoForXp(xpForLevel(level));
          await _triggerLevelUpCelebration(member, shown);
        }
      });
    } else if (currentLevel < baseline) {
      // Undo lowered XP. Remember the lower level so the next climb
      // celebrates again, including a level that was already celebrated.
      _lastSeenLevel = currentLevel;
    } else {
      _lastSeenLevel = baseline;
    }
  }

  Future<void> _triggerLevelUpCelebration(
    Member member,
    LevelInfo info, {
    bool simulate = false,
  }) async {
    if (!mounted) return;
    if (_celebrationActive) return;

    _celebrationActive = true;

    // 1) START CONFETTI FIRST
    setState(() {
      _showConfetti = true;
    });
    _confettiController.play();

    final app = context.read<AppState>();
    final customRewards = (app.family?.isPremium ?? false)
        ? app.family?.settings.customLevelRewards
        : null;
    final lvlReward = levelRewardForLevel(info.level, customRewards: customRewards);
    final lvlTitle = titleForLevel(info.level);
    CosmeticItem? grantedCosmetic;

    try {
    if (!simulate) {
      await app.updateMember(member.id, {'level': info.level});

      // Titles are the only cosmetics the client may add. arrayUnion adds
      // this level's title without replacing the list, so a server-granted
      // cosmetic or an earlier level in this jump is not dropped.
      if (lvlTitle != null && !member.ownedCosmetics.contains(lvlTitle.id)) {
        await app.updateMember(member.id, {
          'ownedCosmetics': FieldValue.arrayUnion([lvlTitle.id]),
        });
      }

      // Paid cosmetics are granted by the server so the client cannot pick them.
      if (lvlReward?.cosmeticId != null) {
        try {
          final grantId = await app.grantLevelCosmetic(member.id, info.level);
          if (grantId != null) {
            grantedCosmetic = CosmeticCatalog.items
                .where((c) => c.id == grantId)
                .firstOrNull;
          }
        } catch (e) {
          debugPrint('grantLevelCosmetic failed: $e');
        }
      }

      // Unlock a Zilla animation for premium families at this level.
      final animUnlock = ZillaAnimations.unlockForLevel(info.level);
      if (animUnlock != null &&
          (app.family?.isPremium ?? false) &&
          !member.unlockedAnimations.contains(animUnlock)) {
        try {
          await app.updateMember(member.id, {
            'unlockedAnimations': FieldValue.arrayUnion([animUnlock]),
          });
        } catch (_) {
          // ignore
        }
      }

      if (lvlReward != null && lvlReward.cosmeticId == null) {
        try {
          await app.createLevelUpRewardRedemptionForKid(
            memberId: member.id,
            level: info.level,
            rewardTitle: lvlReward.title,
          );
        } catch (_) {
          // ignore
        }
      }
    }

    if (!mounted) return;

    // 2) WHILE CONFETTI IS RUNNING, SHOW THE DIALOG (Zilla animates here)
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final cs = theme.colorScheme;

        return Center(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.9, end: 1.0),
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutBack,
            builder: (context, dialogScale, _) {
              return Transform.scale(
                scale: dialogScale,
                child: AlertDialog(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24),
                  ),
                  backgroundColor: cs.surface,
                  titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
                  contentPadding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                  title: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Level up!',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  content: SingleChildScrollView(
                    child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(height: 8),
                      // Zilla + sparkles animating while confetti runs
                      ZillaLevelUpHero(size: 96),
                      const SizedBox(height: 16),
                      Text(
                        '${member.kidName} reached Level ${info.level}!',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${info.xpIntoLevel} / ${info.xpNeededThisLevel} XP for this level',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      if (lvlTitle != null) ...[
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: cs.primaryContainer,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            lvlTitle.name,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: cs.onPrimaryContainer,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'New title unlocked!',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      if (lvlReward != null) ...[
                        const SizedBox(height: 16),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    lvlReward.emoji,
                                    style: const TextStyle(fontSize: 28),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          lvlReward.title,
                                          style: theme.textTheme.titleSmall
                                              ?.copyWith(
                                                  fontWeight:
                                                      FontWeight.w700),
                                        ),
                                        if (lvlReward.description
                                            .isNotEmpty)
                                          Text(
                                            lvlReward.description,
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                    color: cs
                                                        .onSurfaceVariant),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              if (grantedCosmetic != null) ...[
                                const SizedBox(height: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: cs.primaryContainer,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.lock_open_rounded,
                                          size: 14,
                                          color: cs.onPrimaryContainer),
                                      const SizedBox(width: 5),
                                      Text(
                                        '${grantedCosmetic.name} unlocked!',
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                          color: cs.onPrimaryContainer,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Text(
                        'Keep going to earn more coins and unlock rewards!',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                  ),
                  actions: [
                    if (lvlTitle != null && !simulate)
                      TextButton(
                        onPressed: () {
                          ctx.read<AppState>().updateMember(member.id, {
                            'equippedTitleId': lvlTitle.id,
                          });
                          Navigator.of(ctx).pop();
                        },
                        child: const Text('Equip Title'),
                      ),
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: Text(
                        simulate
                            ? 'Close'
                            : (lvlTitle != null ? 'Maybe Later' : 'Awesome!'),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );

    } finally {
      // Clear even when this level returns early, so the next level in a
      // jump is not skipped.
      _celebrationActive = false;
      _confettiController.stop();
      if (mounted) {
        setState(() {
          _showConfetti = false;
        });
      }
    }
  }

  // ---- Helpers --------------------------------------------------------------

  int _byDueThenTitle(Assignment a, Assignment b) {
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
  }

  int _byCompletedAtDescThenTitle(Assignment a, Assignment b) {
    final ad = a.completedAt;
    final bd = b.completedAt;
    if (ad == null && bd == null) {
      return a.choreTitle.compareTo(b.choreTitle);
    } else if (ad == null) {
      return 1;
    } else if (bd == null) {
      return -1;
    } else {
      final cmp = bd.compareTo(ad); // newest first
      return cmp != 0 ? cmp : a.choreTitle.compareTo(b.choreTitle);
    }
  }

  @override
  bool get wantKeepAlive => true;
}

// ============================================================================
// Widgets
// ============================================================================

class _TodoList extends StatelessWidget {
  const _TodoList({
    required this.memberId,
    required this.kid,
    required this.items,
    required this.bonusItems,
    required this.availableBonusChores,
    required this.completedToday,
    required this.busyIds,
    required this.onComplete,
  });

  final String memberId;
  final Member kid;
  final List<Assignment> items;
  final List<Assignment> bonusItems;
  final List<Chore> availableBonusChores;
  final Set<String> busyIds;
  final Future<void> Function(Assignment) onComplete;
  final List<Assignment> completedToday;

  @override
  Widget build(BuildContext context) {
    final hasTodos = items.isNotEmpty;
    final hasCompleted = completedToday.isNotEmpty;
    final hasBonus = bonusItems.isNotEmpty;
    final hasAvailableBonus = availableBonusChores.isNotEmpty;

    if (!hasTodos && !hasCompleted && !hasBonus && !hasAvailableBonus) {
      return const _EmptyState(
        emoji: '🎉',
        title: 'All caught up!',
        subtitle: 'No chores to do right now.',
      );
    }


    final ts = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;

        int crossAxisCount;
        if (width < 480) {
          crossAxisCount = 1; // narrow phones → full-width
        } else if (width < 800) {
          crossAxisCount = 2; // larger phones / small tablets
        } else {
          crossAxisCount = 3; // big tablets
        }

        const gridSpacing = 12.0;
        const tileHeight = 120.0;

        return CustomScrollView(
          slivers: [
            if (hasAvailableBonus)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                  child: _BonusChoresSection(
                    kid: kid,
                    chores: availableBonusChores,
                  ),
                ),
              ),
            if (hasTodos) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(
                    'To do',
                    style: ts.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: crossAxisCount,
                    crossAxisSpacing: gridSpacing,
                    mainAxisSpacing: gridSpacing,
                    mainAxisExtent: tileHeight,
                  ),
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final a = items[index];
                    final busy = busyIds.contains(a.id);
                    final isRejected = a.status == AssignmentStatus.rejected;

                    // Check if this chore or kid is locked due to lapsed premium.
                    final app = context.read<AppState>();
                    final member = app.members
                        .where((m) => m.id == memberId)
                        .firstOrNull;
                    final chore = app.chores
                        .where((c) => c.id == a.choreId)
                        .firstOrNull;
                    final isKidLocked = member != null &&
                        SubscriptionService.isKidLimited(
                          app.family, member, app.members);
                    final isChoreLocked = chore != null &&
                        !SubscriptionService.isCustomChoreActive(
                          app.family, chore, app.chores);
                    final isLocked = isKidLocked || isChoreLocked;

                    return _AssignmentTile(
                      assignment: a,
                      completed: false,
                      rejected: isRejected,
                      locked: isLocked,
                      trailing: isLocked
                          ? const _LockIndicator()
                          : FilledButton(
                              onPressed: busy ? null : () => onComplete(a),
                              child: busy
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : Text(isRejected ? 'Try again' : 'Mark done'),
                            ),
                    );
                  }, childCount: items.length),
                ),
              ),
            ],

            if (hasBonus) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text(
                    'Bonus chores (extra coins!)',
                    style: ts.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: crossAxisCount,
                    crossAxisSpacing: gridSpacing,
                    mainAxisSpacing: gridSpacing,
                    mainAxisExtent: tileHeight,
                  ),
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final a = bonusItems[index];
                    final busy = busyIds.contains(a.id);

                    final app = context.read<AppState>();
                    final member = app.members
                        .where((m) => m.id == memberId)
                        .firstOrNull;
                    final chore = app.chores
                        .where((c) => c.id == a.choreId)
                        .firstOrNull;
                    final isKidLocked = member != null &&
                        SubscriptionService.isKidLimited(
                          app.family, member, app.members);
                    final isChoreLocked = chore != null &&
                        !SubscriptionService.isCustomChoreActive(
                          app.family, chore, app.chores);
                    final isLocked = isKidLocked || isChoreLocked;

                    return _AssignmentTile(
                      assignment: a,
                      completed: false,
                      rejected: false,
                      locked: isLocked,
                      trailing: isLocked
                          ? const _LockIndicator()
                          : FilledButton(
                              onPressed: busy ? null : () => onComplete(a),
                              child: busy
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Text('Do this'),
                            ),
                    );
                  }, childCount: bonusItems.length),
                ),
              ),
            ],

            if (hasCompleted) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text(
                    'Done today',
                    style: ts.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: crossAxisCount,
                    crossAxisSpacing: gridSpacing,
                    mainAxisSpacing: gridSpacing,
                    mainAxisExtent: tileHeight,
                  ),
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final a = completedToday[index];
                    return _AssignmentTile(
                      assignment: a,
                      completed: true,
                      trailing: Icon(
                        Icons.check_circle_rounded,
                        color: cs.primary,
                      ),
                    );
                  }, childCount: completedToday.length),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _SubmittedList extends StatelessWidget {
  const _SubmittedList({required this.items});
  final List<Assignment> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return const _EmptyState(
        emoji: '⌛',
        title: 'Nothing submitted yet',
        subtitle:
            'Pending chores will show up here until a parent reviews them.',
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final a = items[i];
        return _AssignmentTile(
          assignment: a,
          trailing: const _StatusPill(text: 'Pending review'),
        );
      },
    );
  }
}

class _AssignmentTile extends StatelessWidget {
  const _AssignmentTile({
    required this.assignment,
    required this.trailing,
    this.completed = false,
    this.rejected = false,
    this.locked = false,
  });

  final Assignment assignment;
  final Widget trailing;
  final bool completed;
  final bool rejected;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ts = Theme.of(context).textTheme;

    final icon = assignment.choreIcon?.trim();

    const double iconBoxSize = 50;
    final double emojiSize = iconBoxSize * 0.65;

    final baseTitleStyle = ts.titleMedium?.copyWith(
      fontWeight: FontWeight.w600,
    );

    TextStyle? titleStyle;
    if (completed) {
      titleStyle = baseTitleStyle?.copyWith(
        decoration: TextDecoration.lineThrough,
        color: cs.onSurfaceVariant,
      );
    } else if (rejected) {
      titleStyle = baseTitleStyle?.copyWith(color: cs.error);
    } else {
      titleStyle = baseTitleStyle;
    }

    final xpStyle = completed
        ? ts.bodyMedium?.copyWith(color: cs.onSurfaceVariant)
        : ts.bodyMedium;

    return Card(
      elevation: 0,
      color: locked
          ? cs.surfaceContainerHighest.withAlpha(180)
          : completed
          ? cs.surfaceContainerHighest
          : rejected
          ? cs.errorContainer
          : cs.surfaceContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: iconBoxSize,
              height: iconBoxSize,
              decoration: BoxDecoration(
                color: cs.primaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(2.0),
                  child: Text(
                    icon == null || icon.isEmpty ? '🧩' : icon,
                    style: TextStyle(fontSize: emojiSize),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    assignment.choreTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: titleStyle,
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Icon(Icons.add, size: 16, color: cs.secondary),
                      const SizedBox(width: 1),
                      Text('${assignment.xp} pts', style: xpStyle),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            trailing,
          ],
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: cs.secondaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: cs.onSecondaryContainer,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Small lock icon + "Premium" label shown on chore/reward tiles that are
/// locked because the family's subscription lapsed.
class _LockIndicator extends StatelessWidget {
  const _LockIndicator();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.lock_rounded, size: 14, color: cs.onSurfaceVariant),
          const SizedBox(width: 4),
          Text(
            'Locked',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: cs.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

// Simple empty-state widget
class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.emoji,
    required this.title,
    required this.subtitle,
  });
  final String emoji;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final ts = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(emoji, style: const TextStyle(fontSize: 42)),
            const SizedBox(height: 8),
            Text(title, style: ts.titleMedium),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: ts.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _PendingRewardsBanner extends StatelessWidget {
  const _PendingRewardsBanner({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ts = Theme.of(context).textTheme;

    final text = count == 1
        ? 'You have 1 reward waiting'
        : 'You have $count rewards waiting';

    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: cs.secondaryContainer,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Text('🎁', style: ts.titleLarge),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: ts.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: cs.onSecondaryContainer,
                ),
              ),
            ),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      ),
    );
  }
}

class _BonusChoresSection extends StatefulWidget {
  const _BonusChoresSection({required this.kid, required this.chores});

  final Member kid;
  final List<Chore> chores;

  @override
  State<_BonusChoresSection> createState() => _BonusChoresSectionState();
}

class _BonusChoresSectionState extends State<_BonusChoresSection> {
  final Set<String> _claiming = {};

  Future<void> _claim(Chore chore) async {
    if (_claiming.contains(chore.id)) return;
    setState(() => _claiming.add(chore.id));
    final messenger = ScaffoldMessenger.of(context);
    final app = context.read<AppState>();
    try {
      final created = await app.pickupBonusChore(
        memberId: widget.kid.id,
        choreId: chore.id,
      );
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            created
                ? '"${chore.title}" was added to your list for today!'
                : '"${chore.title}" is already on your list today.',
          ),
        ),
      );
    } on BonusAlreadyClaimedException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not add chore: $e')),
      );
    } finally {
      if (mounted) setState(() => _claiming.remove(chore.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final app = context.read<AppState>();
    final family = app.family;
    final chores = widget.chores;

    return Card(
      color: cs.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.bolt_rounded, color: cs.primary),
                const SizedBox(width: 6),
                Text(
                  'Bonus chores',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Want extra coins and XP? Pick one!',
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Column(
              children: chores.map((chore) {
                final xp =
                    family?.settings.difficultyToXP[chore.difficulty] ??
                    (chore.difficulty.clamp(1, 5) * 10);
                final coins = family != null
                    ? (xp * family.settings.coinPerPoint).round()
                    : 0;

                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: cs.primaryContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          chore.icon?.isNotEmpty == true ? chore.icon! : '🧩',
                          style: const TextStyle(fontSize: 20),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              chore.title,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '$xp XP · $coins coins',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonal(
                        onPressed: _claiming.contains(chore.id)
                            ? null
                            : () => _claim(chore),
                        child: Text(
                          _claiming.contains(chore.id) ? 'Adding…' : 'Do this',
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }
}

class _KidStatsBar extends StatelessWidget {
  const _KidStatsBar({required this.member});
  final Member member;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final ts = Theme.of(context).textTheme;

    final allowanceConfig = app.allowanceForMember(member.id);
    final hasAllowance = allowanceConfig.enabled && allowanceConfig.fullAmountCents > 0;

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // Coins
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '🪙 ${member.coins}',
                    style: ts.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  Text(
                    'coins',
                    style: ts.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),

              // Streak (only if active)
              if (member.effectiveStreak > 0) ...[
                const SizedBox(width: 20),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '🔥 ${member.effectiveStreak}',
                      style: ts.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      'day streak',
                      style: ts.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ],

              const Spacer(),

              // Spend button
              FilledButton.tonal(
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  minimumSize: Size.zero,
                ),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => KidRewardsPage(memberId: member.id),
                  ),
                ),
                child: const Text('🎁 Spend'),
              ),
            ],
          ),

          // Allowance section
          if (hasAllowance) ...[
            const SizedBox(height: 10),
            Divider(height: 1, color: cs.outlineVariant),
            const SizedBox(height: 10),
            AllowanceHeaderSummary(memberId: member.id),
          ],
        ],
      ),
    );
  }
}

// ---- Reward burst overlay -------------------------------------------------

class _RewardBurst extends StatefulWidget {
  final int coins;
  final int xp;
  const _RewardBurst({required this.coins, required this.xp});

  @override
  State<_RewardBurst> createState() => _RewardBurstState();
}

class _RewardBurstState extends State<_RewardBurst>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _opacity;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    );

    _opacity = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0), weight: 15),
      TweenSequenceItem(
        tween: ConstantTween(1.0),
        weight: 60,
      ),
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 25),
    ]).animate(_ctrl);

    _slide = TweenSequence<Offset>([
      TweenSequenceItem(
        tween: Tween(begin: const Offset(0, 0.25), end: Offset.zero),
        weight: 15,
      ),
      TweenSequenceItem(tween: ConstantTween(Offset.zero), weight: 60),
      TweenSequenceItem(
        tween: Tween(begin: Offset.zero, end: const Offset(0, -0.25)),
        weight: 25,
      ),
    ]).animate(_ctrl);

    _ctrl.forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (ctx, _) => Opacity(
        opacity: _opacity.value,
        child: SlideTransition(
          position: _slide,
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 18),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.75),
                borderRadius: BorderRadius.circular(24),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 24,
                children: [
                  _RewardChip(
                    emoji: '🪙',
                    value: '+${widget.coins}',
                    color: Colors.amber,
                  ),
                  _RewardChip(
                    emoji: '⭐',
                    value: '+${widget.xp} XP',
                    color: Colors.purpleAccent,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RewardChip extends StatelessWidget {
  final String emoji;
  final String value;
  final Color color;
  const _RewardChip({
    required this.emoji,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(emoji, style: const TextStyle(fontSize: 28)),
        const SizedBox(height: 4),
        Text(
          value,
          style: TextStyle(
            color: color,
            fontSize: 22,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }
}

// ============================================================================
// Earned badges strip — dashboard shortcut to badges page
// ============================================================================

class _EarnedBadgesStrip extends StatelessWidget {
  const _EarnedBadgesStrip({required this.member});
  final Member member;

  static const _iconSize = 36.0;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ts = Theme.of(context).textTheme;

    // Resolve (assetPath, icon) for every earned badge ID.
    final items = <({String? assetPath, String icon})>[];
    for (final id in member.badges) {
      final def = BadgeCatalog.byId(id);
      if (def != null && !def.isTiered) {
        items.add((assetPath: def.assetPath, icon: def.icon));
      } else {
        final tieredDef = BadgeCatalog.byTieredId(id);
        if (tieredDef != null) {
          final tier = id.endsWith('_gold')
              ? BadgeTier.gold
              : id.endsWith('_silver')
                  ? BadgeTier.silver
                  : BadgeTier.bronze;
          items.add((
            assetPath: tieredDef.assetPathForTier(tier),
            icon: tieredDef.icon,
          ));
        }
      }
    }

    if (items.isEmpty) return const SizedBox.shrink();

    void goToBadges() => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => KidBadgesPage(memberId: member.id),
          ),
        );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: GestureDetector(
        onTap: goToBadges,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: .05),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text(
                    'My Badges',
                    style: ts.labelMedium?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  Text(
                    '${items.length}',
                    style: ts.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 16,
                    color: cs.onSurfaceVariant,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: _iconSize,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (_, i) {
                    final item = items[i];
                    return SizedBox(
                      width: _iconSize,
                      height: _iconSize,
                      child: item.assetPath != null
                          ? Image.asset(
                              item.assetPath!,
                              fit: BoxFit.contain,
                              errorBuilder: (_, _, _) => Text(
                                item.icon,
                                style: const TextStyle(fontSize: 22),
                                textAlign: TextAlign.center,
                              ),
                            )
                          : Text(
                              item.icon,
                              style: const TextStyle(fontSize: 22),
                              textAlign: TextAlign.center,
                            ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// handy extension
extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
