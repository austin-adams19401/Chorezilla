import 'package:chorezilla/logic/starter_chores.dart';
import 'package:flutter/material.dart';

/// Checklist for an age-based starter pack.
///
/// The page owns saving and the edit dialog. This widget only draws the
/// suggestion list so it can be tested without Firebase.
class StarterPackView extends StatelessWidget {
  const StarterPackView({
    super.key,
    required this.memberName,
    required this.age,
    required this.suggestedBand,
    required this.band,
    required this.drafts,
    required this.plan,
    required this.busy,
    required this.onSelectBand,
    required this.onToggle,
    required this.onEdit,
    required this.onAdd,
    required this.onSkip,
    this.pointsFor,
    this.hero,
  });

  final String memberName;
  final int? age;
  final StarterAgeBand? suggestedBand;
  final StarterAgeBand? band;
  final List<StarterChoreDraft> drafts;
  final StarterPackPlan plan;
  final bool busy;
  final ValueChanged<StarterAgeBand> onSelectBand;
  final void Function(int index, bool selected) onToggle;
  final ValueChanged<int> onEdit;
  final VoidCallback onAdd;
  final VoidCallback onSkip;
  final int Function(int difficulty)? pointsFor;
  final Widget? hero;

  int _points(int difficulty) =>
      pointsFor?.call(difficulty) ?? starterChorePoints(difficulty);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final ts = theme.textTheme;
    final selected = band;
    final limitMessage = starterPackLimitMessage(plan);
    final canAdd = !busy &&
        selected != null &&
        (plan.applyCount > 0 || plan.exceedsCustomLimit);

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            children: [
              if (hero != null) ...[
                Center(child: hero),
                const SizedBox(height: 8),
              ],
              Text(
                selected == null
                    ? 'Pick an age group for $memberName'
                    : 'Starter chores for $memberName',
                style: ts.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              Text(
                selected == null
                    ? 'We will suggest chores kids that age can actually do. Everything starts checked, and you can change any of them.'
                    : infoForStarterBand(selected).pitch,
                style: ts.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
              if (_ageLine(selected) case final line?) ...[
                const SizedBox(height: 8),
                Text(
                  line,
                  style: ts.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              if (selected == null)
                ..._bandCards(context, suggested: true)
              else ...[
                _bandChips(context, selected),
                const SizedBox(height: 12),
                if (limitMessage != null) ...[
                  _NoteBanner(
                    icon: Icons.lock_outline_rounded,
                    color: cs.errorContainer,
                    foreground: cs.onErrorContainer,
                    message: limitMessage,
                  ),
                  const SizedBox(height: 12),
                ],
                if (plan.alreadyOnListTitles.isNotEmpty) ...[
                  _NoteBanner(
                    icon: Icons.check_circle_outline_rounded,
                    color: cs.secondaryContainer,
                    foreground: cs.onSecondaryContainer,
                    message:
                        'Already on $memberName\'s list: ${plan.alreadyOnListTitles.join(', ')}.',
                  ),
                  const SizedBox(height: 12),
                ],
                if (plan.collapsedDuplicates > 0) ...[
                  _NoteBanner(
                    icon: Icons.content_copy_rounded,
                    color: cs.surfaceContainerHighest,
                    foreground: cs.onSurfaceVariant,
                    message: 'Two chores share a name, so that one is added once.',
                  ),
                  const SizedBox(height: 12),
                ],
                for (var i = 0; i < drafts.length; i++)
                  _ChoreTile(
                    draft: drafts[i],
                    item: _itemFor(drafts[i]),
                    pointsFor: _points,
                    busy: busy,
                    onToggle: (selected) => onToggle(i, selected),
                    onEdit: () => onEdit(i),
                  ),
              ],
            ],
          ),
        ),
        Material(
          elevation: 8,
          color: cs.surface,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (plan.assignExistingCount > 0)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        plan.assignExistingCount == 1
                            ? '1 is already in your family. We will assign it to $memberName.'
                            : '${plan.assignExistingCount} are already in your family. We will assign them to $memberName.',
                        style: ts.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ),
                  Row(
                    children: [
                      TextButton(
                        onPressed: busy ? null : onSkip,
                        child: const Text('Not now'),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          onPressed: canAdd ? onAdd : null,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                            shape: const StadiumBorder(),
                          ),
                          child: busy
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : Text(starterPackAddLabel(plan)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  String? _ageLine(StarterAgeBand? selected) {
    final years = age;
    final suggested = suggestedBand;
    if (years == null || suggested == null || selected == null) return null;
    final info = infoForStarterBand(suggested);
    if (starterBandIsBelowListedRange(years)) {
      return '$memberName is $years, so we started with ${info.title}, the youngest pack. You can switch.';
    }
    if (selected == suggested) {
      return 'Picked for $memberName, age $years. Uncheck anything that does not fit.';
    }
    return '$memberName is $years. ${info.title} is the closest pack, and you can switch.';
  }

  List<Widget> _bandCards(BuildContext context, {required bool suggested}) {
    final cs = Theme.of(context).colorScheme;
    final ts = Theme.of(context).textTheme;
    return [
      for (final info in kStarterAgeBands) ...[
        Card(
          margin: const EdgeInsets.only(bottom: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: info.band == suggestedBand ? cs.primary : cs.outlineVariant,
              width: info.band == suggestedBand ? 2 : 1,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: busy ? null : () => onSelectBand(info.band),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Text(info.emoji, style: const TextStyle(fontSize: 32)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                info.title,
                                style: ts.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            if (suggested && info.band == suggestedBand) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: cs.primaryContainer,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text(
                                  'Suggested',
                                  style: ts.labelSmall?.copyWith(
                                    color: cs.onPrimaryContainer,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        Text(
                          info.label,
                          style: ts.bodySmall?.copyWith(
                            color: cs.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          info.pitch,
                          style: ts.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
                ],
              ),
            ),
          ),
        ),
      ],
    ];
  }

  Widget _bandChips(BuildContext context, StarterAgeBand selected) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final info in kStarterAgeBands)
          ChoiceChip(
            label: Text(info.title),
            selected: info.band == selected,
            onSelected: busy
                ? null
                : (_) {
                    if (info.band != selected) onSelectBand(info.band);
                  },
          ),
      ],
    );
  }

  StarterPackItem? _itemFor(StarterChoreDraft draft) {
    for (final item in plan.items) {
      if (item.sourceTemplateId == draft.template.id) return item;
    }
    return null;
  }
}

class _ChoreTile extends StatelessWidget {
  const _ChoreTile({
    required this.draft,
    required this.item,
    required this.pointsFor,
    required this.busy,
    required this.onToggle,
    required this.onEdit,
  });

  final StarterChoreDraft draft;
  final StarterPackItem? item;
  final int Function(int difficulty) pointsFor;
  final bool busy;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final ts = theme.textTheme;
    final locked = item?.alreadyScheduled ?? false;
    final reusesExisting = item?.existingChoreId != null;
    final checked = locked || draft.selected;
    final duplicate = draft.selected && item == null;
    final shownTitle = reusesExisting
        ? item!.title
        : (draft.title.trim().isEmpty ? 'Untitled chore' : draft.title.trim());
    final shownIcon = reusesExisting
        ? item!.icon
        : (draft.icon.trim().isEmpty ? draft.template.icon : draft.icon);
    final shownDifficulty = reusesExisting ? item!.difficulty : draft.difficulty;
    final shownPoints = pointsFor(shownDifficulty);

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Checkbox(
              value: checked,
              onChanged: busy || locked
                  ? null
                  : (value) => onToggle(value ?? false),
            ),
            Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: cs.primaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                shownIcon,
                style: const TextStyle(fontSize: 24),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    shownTitle,
                    style: ts.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${starterDifficultyLabel(shownDifficulty)} · $shownPoints XP · ${starterScheduleLabel(reusesExisting ? item!.weeklyDays : draft.template.weeklyDays)}',
                    style: ts.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  if (reusesExisting && item!.requiresApproval)
                    Text(
                      'Needs your approval',
                      style: ts.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  if (locked)
                    Text(
                      'Already on their list',
                      style: ts.labelSmall?.copyWith(color: cs.primary),
                    )
                  else if (reusesExisting)
                    Text(
                      'Already in your family — we will assign that one',
                      style: ts.labelSmall?.copyWith(color: cs.primary),
                    )
                  else if (item?.countsAsCustom ?? false)
                    Text(
                      'Counts as a custom chore',
                      style: ts.labelSmall?.copyWith(color: cs.error),
                    )
                  else if (duplicate)
                    Text(
                      'Same name as another chore — added once',
                      style: ts.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                ],
              ),
            ),
            if (!locked && !reusesExisting)
              IconButton(
                tooltip: 'Edit chore',
                onPressed: busy ? null : onEdit,
                icon: const Icon(Icons.edit_outlined),
              ),
          ],
        ),
      ),
    );
  }
}

class _NoteBanner extends StatelessWidget {
  const _NoteBanner({
    required this.icon,
    required this.color,
    required this.foreground,
    required this.message,
  });

  final IconData icon;
  final Color color;
  final Color foreground;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: foreground),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: foreground,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
