import 'package:chorezilla/components/premium_upgrade_sheet.dart';
import 'package:chorezilla/logic/free_tier_counts.dart';
import 'package:chorezilla/logic/starter_chores.dart';
import 'package:chorezilla/models/common.dart';
import 'package:chorezilla/models/member.dart';
import 'package:chorezilla/pages/parent_dashboard/starter_pack_view.dart';
import 'package:chorezilla/services/subscription_service.dart';
import 'package:chorezilla/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// Opens the starter-pack checklist for one kid.
///
/// Returns the save result, or null when the parent skips.
Future<StarterPackApplyResult?> openStarterPack({
  required BuildContext context,
  required String memberId,
  required String memberName,
  DateTime? birthMonth,
}) {
  if (SubscriptionService.guardCoParentReadOnly(context)) {
    return Future.value();
  }
  return Navigator.of(context).push<StarterPackApplyResult>(
    MaterialPageRoute(
      builder: (_) => StarterPackPage(
        memberId: memberId,
        memberName: memberName,
        birthMonth: birthMonth,
      ),
    ),
  );
}

/// Lets the parent choose a kid, then opens that kid's starter pack.
Future<void> openStarterPackPicker(BuildContext context) async {
  if (SubscriptionService.guardCoParentReadOnly(context)) return;
  final app = context.read<AppState>();
  final kids = _starterPackKids(app);
  if (kids.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Add a kid first. We will suggest chores that fit their age.',
        ),
      ),
    );
    return;
  }

  final Member? kid;
  if (kids.length == 1) {
    kid = kids.single;
  } else {
    kid = await showModalBottomSheet<Member>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final ts = Theme.of(ctx).textTheme;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  'Who is this pack for?',
                  style: ts.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              for (final child in kids)
                ListTile(
                  title: Text(child.displayName),
                  subtitle: Text(starterPackKidSubtitle(child)),
                  onTap: () => Navigator.pop(ctx, child),
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }
  if (kid == null || !context.mounted) return;
  final result = await openStarterPack(
    context: context,
    memberId: kid.id,
    memberName: kid.displayName,
    birthMonth: kid.birthMonth,
  );
  if (!context.mounted) return;
  showStarterPackResultSnackBar(context, result: result);
}

List<Member> _starterPackKids(AppState app) {
  final kids = app.members
      .where((member) => member.role == FamilyRole.child && member.active)
      .toList();
  kids.sort(
    (a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
  );
  return kids;
}

String starterPackKidSubtitle(Member kid) {
  final years = ageInYears(birthMonth: kid.birthMonth, onDate: DateTime.now());
  if (years == null) return 'Age not set — you can pick a band';
  final band = ageBandForAge(years);
  if (band == null) return 'Age $years';
  return 'Age $years · ${infoForStarterBand(band).title}';
}

String? starterPackResultMessage({
  StarterPackApplyResult? result,
  String? addedKidName,
}) {
  if (result != null && result.total > 0) {
    final noun = result.total == 1 ? 'chore' : 'chores';
    return 'Added ${result.total} starter $noun for ${result.memberName}.';
  }
  final kid = addedKidName?.trim();
  if (kid != null && kid.isNotEmpty) {
    if (result != null) {
      return '$kid was added. Those chores are already on their list.';
    }
    return '$kid was added.';
  }
  if (result != null) {
    return 'Those chores are already on ${result.memberName}\'s list.';
  }
  return null;
}

void showStarterPackResultSnackBar(
  BuildContext context, {
  StarterPackApplyResult? result,
  String? addedKidName,
}) {
  final message = starterPackResultMessage(
    result: result,
    addedKidName: addedKidName,
  );
  if (message == null) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

class StarterPackPage extends StatefulWidget {
  const StarterPackPage({
    super.key,
    required this.memberId,
    required this.memberName,
    this.birthMonth,
  });

  final String memberId;
  final String memberName;
  final DateTime? birthMonth;

  @override
  State<StarterPackPage> createState() => _StarterPackPageState();
}

class _StarterPackPageState extends State<StarterPackPage> {
  late final int? _age;
  late final StarterAgeBand? _suggestedBand;
  StarterAgeBand? _band;
  List<StarterChoreDraft> _drafts = const [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _age = ageInYears(birthMonth: widget.birthMonth, onDate: DateTime.now());
    _suggestedBand = ageBandForAge(_age);
    _band = _suggestedBand;
    if (_band != null) _drafts = starterDraftsFor(_band!);
  }

  StarterPackPlan _plan() {
    final app = context.read<AppState>();
    return planStarterPack(
      drafts: _drafts,
      existingChores: [
        for (final chore in app.chores)
          StarterExistingChore(
            id: chore.id,
            title: chore.title,
            icon: chore.icon,
            difficulty: chore.difficulty,
            requiresApproval: chore.requiresApproval,
            active: chore.active,
            bonusOnly: chore.bonusOnly,
          ),
      ],
      scheduledChoreIds: {
        for (final schedule in app.choreSchedulesVN.value)
          if (schedule.memberId == widget.memberId && schedule.active)
            schedule.choreId,
      },
      currentCustomChoreCount: freeTierCustomChoreCount(app.chores),
      isPremium: SubscriptionService.isPremium(app.family),
      freeCustomChoreLimit: SubscriptionLimits.freeCustomChores,
    );
  }

  int _pointsFor(int difficulty) {
    final settings = context.read<AppState>().family?.settings;
    return starterChorePoints(
      difficulty,
      difficultyToXp: settings?.difficultyToXP,
    );
  }

  Future<void> _selectBand(StarterAgeBand band) async {
    if (band == _band) return;
    final dirty = _drafts.any((draft) => !draft.selected || draft.edited);
    if (_band != null && dirty) {
      final switchBands = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Switch age group?'),
          content: const Text(
            'Your checkmarks and edits on this pack will reset.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Keep this pack'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Switch'),
            ),
          ],
        ),
      );
      if (switchBands != true || !mounted) return;
    }
    setState(() {
      _band = band;
      _drafts = starterDraftsFor(band);
    });
  }

  Future<void> _edit(int index) async {
    final draft = _drafts[index];
    final saved = await showDialog<_ChoreEdit>(
      context: context,
      builder: (ctx) => _TweakChoreDialog(
        initialTitle: draft.title,
        initialDescription: draft.description,
        initialDifficulty: draft.difficulty,
        pointsFor: _pointsFor,
      ),
    );
    if (saved == null || !mounted) return;
    setState(() {
      draft.title = saved.title;
      draft.description = saved.description;
      draft.difficulty = saved.difficulty;
    });
  }

  Future<void> _add() async {
    if (SubscriptionService.guardCoParentReadOnly(context)) return;
    final plan = _plan();
    if (plan.exceedsCustomLimit) {
      await showPremiumUpgradeSheet(
        context,
        reason: UpgradeReason.customChores,
      );
      return;
    }
    if (plan.applyCount == 0) return;

    setState(() => _busy = true);
    final app = context.read<AppState>();
    try {
      final result = await app.applyStarterPack(
        memberId: widget.memberId,
        memberName: widget.memberName,
        plan: plan,
      );
      if (!mounted) return;
      Navigator.of(context).pop(result);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not add those chores. Check your connection.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final plan = _plan();
    final name = widget.memberName.trim().isEmpty
        ? 'your kid'
        : widget.memberName.trim();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Starter pack'),
        backgroundColor: cs.secondary,
        foregroundColor: Colors.white,
      ),
      body: StarterPackView(
        memberName: name,
        age: _age,
        suggestedBand: _suggestedBand,
        band: _band,
        drafts: _drafts,
        plan: plan,
        busy: _busy,
        pointsFor: _pointsFor,
        hero: Image.asset(
          'assets/mascot/mascot_no_bg.png',
          height: 96,
        ),
        onSelectBand: _selectBand,
        onToggle: (index, selected) {
          setState(() => _drafts[index].selected = selected);
        },
        onEdit: _edit,
        onAdd: _add,
        onSkip: () => Navigator.of(context).pop(),
      ),
    );
  }
}

class _ChoreEdit {
  const _ChoreEdit({
    required this.title,
    required this.description,
    required this.difficulty,
  });

  final String title;
  final String description;
  final int difficulty;
}

/// Owns the text controllers so they are disposed with the route, after the
/// exit animation, instead of while the fields are still on screen.
class _TweakChoreDialog extends StatefulWidget {
  const _TweakChoreDialog({
    required this.initialTitle,
    required this.initialDescription,
    required this.initialDifficulty,
    required this.pointsFor,
  });

  final String initialTitle;
  final String initialDescription;
  final int initialDifficulty;
  final int Function(int difficulty) pointsFor;

  @override
  State<_TweakChoreDialog> createState() => _TweakChoreDialogState();
}

class _TweakChoreDialogState extends State<_TweakChoreDialog> {
  late final TextEditingController _title;
  late final TextEditingController _description;
  late int _difficulty;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: widget.initialTitle);
    _description = TextEditingController(text: widget.initialDescription);
    _difficulty = widget.initialDifficulty.clamp(1, 5);
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Tweak this chore'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _title,
              maxLength: kStarterChoreTitleMaxLength,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Title'),
            ),
            TextField(
              controller: _description,
              minLines: 2,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'What to do'),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<int>(
              initialValue: _difficulty,
              decoration: const InputDecoration(labelText: 'Difficulty'),
              items: [
                for (var level = 1; level <= 5; level++)
                  DropdownMenuItem(
                    value: level,
                    child: Text(
                      '${starterDifficultyLabel(level)} · ${widget.pointsFor(level)} XP',
                    ),
                  ),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() => _difficulty = value);
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            _ChoreEdit(
              title: _title.text,
              description: _description.text,
              difficulty: _difficulty,
            ),
          ),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
