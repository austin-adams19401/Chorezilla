import 'package:chorezilla/constants/default_chores.dart';
import 'package:chorezilla/models/chore.dart';

/// Age bands for the built-in starter chore packs.
///
/// The cards parents see are 3–5, 6–8, 9–12, and 13+. [ageBandForAge] maps a
/// completed year of age onto those cards. Ages 0–2 use the 3–5 pack, the
/// youngest set in the catalog. A missing or future birth month stays null so
/// the parent picks a band.
enum StarterAgeBand { ages3to5, ages6to8, ages9to12, ages13plus }

/// Must stay equal to [SubscriptionLimits.freeCustomChores]. The page passes
/// that constant in; this default keeps the planner usable in unit tests.
const int kFreeCustomChoreLimit = 3;

/// Same cap the chore editor enforces on a title.
const int kStarterChoreTitleMaxLength = 30;

/// Built-in family points table (difficulty → XP). Matches [FamilySettings].
const Map<int, int> kDefaultDifficultyPoints = {
  1: 10,
  2: 20,
  3: 30,
  4: 50,
  5: 80,
};

class StarterAgeBandInfo {
  const StarterAgeBandInfo({
    required this.band,
    required this.id,
    required this.title,
    required this.label,
    required this.pitch,
    required this.emoji,
    required this.minListedAge,
    this.maxListedAge,
  });

  final StarterAgeBand band;

  /// Stable id stored only in the client catalog, never as a new Firestore field.
  final String id;
  final String title;
  final String label;
  final String pitch;
  final String emoji;
  final int minListedAge;
  final int? maxListedAge;

  String get rangeLabel =>
      maxListedAge == null ? '$minListedAge+' : '$minListedAge–$maxListedAge';
}

const List<StarterAgeBandInfo> kStarterAgeBands = [
  StarterAgeBandInfo(
    band: StarterAgeBand.ages3to5,
    id: '3-5',
    title: 'Ages 3–5',
    label: 'Little helpers',
    pitch: 'Toys, teeth, and helping at meals.',
    emoji: '🧸',
    minListedAge: 3,
    maxListedAge: 5,
  ),
  StarterAgeBandInfo(
    band: StarterAgeBand.ages6to8,
    id: '6-8',
    title: 'Ages 6–8',
    label: 'Growing kids',
    pitch: 'Rooms, backpacks, and easy jobs.',
    emoji: '🎒',
    minListedAge: 6,
    maxListedAge: 8,
  ),
  StarterAgeBandInfo(
    band: StarterAgeBand.ages9to12,
    id: '9-12',
    title: 'Ages 9–12',
    label: 'Big kids',
    pitch: 'Dishes, laundry, and homework.',
    emoji: '🍽️',
    minListedAge: 9,
    maxListedAge: 12,
  ),
  StarterAgeBandInfo(
    band: StarterAgeBand.ages13plus,
    id: '13+',
    title: 'Ages 13+',
    label: 'Teens',
    pitch: 'Real household jobs, with real points.',
    emoji: '🧺',
    minListedAge: 13,
  ),
];

StarterAgeBandInfo infoForStarterBand(StarterAgeBand band) =>
    kStarterAgeBands.firstWhere((info) => info.band == band);

/// Completed years of age from a birth month, using the same month rule as
/// [Member.age]. A future birth month returns null.
int? ageInYears({required DateTime? birthMonth, required DateTime onDate}) {
  if (birthMonth == null) return null;
  var years = onDate.year - birthMonth.year;
  if (onDate.month < birthMonth.month) years--;
  if (years < 0) return null;
  return years;
}

/// True when [age] is younger than the youngest listed band (3–5).
bool starterBandIsBelowListedRange(int age) => age < 3;

StarterAgeBand? ageBandForAge(int? age) {
  if (age == null || age < 0) return null;
  if (age <= 5) return StarterAgeBand.ages3to5;
  if (age <= 8) return StarterAgeBand.ages6to8;
  if (age <= 12) return StarterAgeBand.ages9to12;
  return StarterAgeBand.ages13plus;
}

StarterAgeBand? ageBandForBirthMonth(DateTime? birthMonth, DateTime onDate) {
  return ageBandForAge(ageInYears(birthMonth: birthMonth, onDate: onDate));
}

class StarterChoreTemplate {
  const StarterChoreTemplate({
    required this.id,
    required this.title,
    required this.description,
    required this.icon,
    required this.difficulty,
    required this.category,
    required this.band,
    this.weeklyDays,
  });

  final String id;
  final String title;
  final String description;
  final String icon;
  final int difficulty;
  final ChoreCategory category;
  final StarterAgeBand band;

  /// Null means every day. Otherwise the weekday numbers (DateTime.weekday)
  /// this chore is scheduled on. Saturday is 6.
  final List<int>? weeklyDays;

  bool get isDaily => weeklyDays == null || weeklyDays!.isEmpty;

  int get points => starterChorePoints(difficulty);
}

class StarterChoreDraft {
  StarterChoreDraft({
    required this.template,
    this.selected = true,
    String? title,
    String? description,
    String? icon,
    int? difficulty,
  }) : title = title ?? template.title,
       description = description ?? template.description,
       icon = icon ?? template.icon,
       difficulty = difficulty ?? template.difficulty;

  final StarterChoreTemplate template;
  bool selected;
  String title;
  String description;
  String icon;
  int difficulty;

  bool get edited =>
      title.trim() != template.title ||
      description.trim() != template.description ||
      icon.trim() != template.icon ||
      difficulty != template.difficulty;
}

class StarterExistingChore {
  const StarterExistingChore({
    required this.id,
    required this.title,
    this.icon,
    this.difficulty = 1,
    this.requiresApproval = false,
    this.active = true,
    this.bonusOnly = false,
  });

  final String id;
  final String title;
  final String? icon;
  final int difficulty;
  final bool requiresApproval;
  final bool active;
  final bool bonusOnly;
}

class StarterPackItem {
  const StarterPackItem({
    required this.sourceTemplateId,
    required this.title,
    required this.description,
    required this.icon,
    required this.difficulty,
    required this.category,
    required this.countsAsCustom,
    required this.alreadyScheduled,
    this.requiresApproval = false,
    this.existingChoreId,
    this.weeklyDays,
  });

  final String sourceTemplateId;
  final String title;
  final String? description;
  final String icon;
  final int difficulty;
  final ChoreCategory category;

  /// Null means a daily schedule. Otherwise DateTime.weekday values.
  final List<int>? weeklyDays;

  /// True when this line creates a chore that spends a custom-chore slot.
  final bool countsAsCustom;

  /// Copied from the live chore when this line reuses one. New chores do not
  /// require approval, matching the chore editor's default.
  final bool requiresApproval;

  /// The family already has an active, non-bonus chore with this title.
  final String? existingChoreId;

  /// This kid already has an active schedule for [existingChoreId].
  final bool alreadyScheduled;

  bool get createsChore => existingChoreId == null;
}

class StarterPackPlan {
  const StarterPackPlan({
    required this.items,
    required this.newCustomChores,
    required this.customSlotsRemaining,
    required this.exceedsCustomLimit,
    required this.isPremium,
    required this.freeCustomChoreLimit,
    required this.collapsedDuplicates,
  });

  final List<StarterPackItem> items;
  final int newCustomChores;

  /// Null when the family is premium (no cap).
  final int? customSlotsRemaining;
  final bool exceedsCustomLimit;
  final bool isPremium;
  final int freeCustomChoreLimit;
  final int collapsedDuplicates;

  List<StarterPackItem> get toApply =>
      items.where((item) => !item.alreadyScheduled).toList();

  int get createCount => toApply.where((item) => item.createsChore).length;

  int get assignExistingCount =>
      toApply.where((item) => !item.createsChore).length;

  int get applyCount => toApply.length;

  List<String> get alreadyOnListTitles => items
      .where((item) => item.alreadyScheduled)
      .map((item) => item.title)
      .toList();
}

class StarterPackApplyResult {
  const StarterPackApplyResult({
    required this.memberName,
    required this.created,
    required this.assignedExisting,
  });

  final String memberName;
  final int created;
  final int assignedExisting;

  int get total => created + assignedExisting;
}

/// XP stored on the chore, using the same rule as `AppState.createChore`.
///
/// A null [difficultyToXp] uses the built-in family table. A provided map
/// that is missing [difficulty] falls back to `clamp(1, 5) * 10`.
int starterChorePoints(int difficulty, {Map<int, int>? difficultyToXp}) {
  // A reminder is worth nothing, matching calcAwards. createChore only
  // reaches the clamp fallback for a difficulty the table does not list.
  if (difficulty <= 0) return 0;
  final table = difficultyToXp ?? kDefaultDifficultyPoints;
  if (table.containsKey(difficulty)) return table[difficulty]!;
  final safe = difficulty.clamp(1, 5);
  return safe * 10;
}

/// Short label for the checklist. Daily chores say "Every day".
String starterScheduleLabel(List<int>? weeklyDays) {
  if (weeklyDays == null || weeklyDays.isEmpty) return 'Every day';
  const names = {
    DateTime.monday: 'Mon',
    DateTime.tuesday: 'Tue',
    DateTime.wednesday: 'Wed',
    DateTime.thursday: 'Thu',
    DateTime.friday: 'Fri',
    DateTime.saturday: 'Sat',
    DateTime.sunday: 'Sun',
  };
  return weeklyDays.map((day) => names[day] ?? '').where((n) => n.isNotEmpty).join(', ');
}

/// Whether a starter schedule should create an assignment on [date].
bool starterScheduleOccursOn(List<int>? weeklyDays, DateTime date) {
  if (weeklyDays == null || weeklyDays.isEmpty) return true;
  return weeklyDays.contains(date.weekday);
}

/// Today's assignment is created only when the schedule includes [date] and
/// this kid does not already have one. An existing row, including a finished
/// or pending one, is left alone. That matches the daily generator, which
/// skips any assignment already stored for the chore and kid.
bool shouldCreateStarterAssignment({
  required List<int>? weeklyDays,
  required DateTime date,
  required bool alreadyAssignedToday,
}) {
  if (alreadyAssignedToday) return false;
  return starterScheduleOccursOn(weeklyDays, date);
}

/// Key used to notice an assignment that already exists for a kid today.
String starterAssignmentKey(String choreId, String memberId) =>
    '$choreId|$memberId';

String starterDifficultyLabel(int difficulty) {
  switch (difficulty) {
    case 0:
      return 'Reminder';
    case 1:
      return 'Very easy';
    case 2:
      return 'Easy';
    case 3:
      return 'Medium';
    case 4:
      return 'Hard';
    case 5:
      return 'Epic';
    default:
      return 'Custom';
  }
}

String normalizeChoreTitle(String title) => title.trim().toLowerCase();

String savedStarterTitle(String raw) {
  final trimmed = raw.trim();
  if (trimmed.length <= kStarterChoreTitleMaxLength) return trimmed;
  return trimmed.substring(0, kStarterChoreTitleMaxLength);
}

String? savedStarterDescription(String raw) {
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// Titles that the chore editor already saves with `isCustom: false`.
///
/// The editor treats a case-insensitive match against [kDefaultChores] as a
/// built-in template. Starter-pack titles are the same kind of template, so
/// a match against the catalog counts too.
bool isBuiltInChoreTitle(String title) {
  final key = normalizeChoreTitle(title);
  if (key.isEmpty) return false;
  if (kDefaultChores.any((chore) => chore.title.toLowerCase() == key)) {
    return true;
  }
  return kStarterChoreCatalog.any(
    (chore) => chore.title.toLowerCase() == key,
  );
}

List<StarterChoreTemplate> starterChoresFor(StarterAgeBand band) =>
    kStarterChoreCatalog.where((chore) => chore.band == band).toList();

List<StarterChoreDraft> starterDraftsFor(StarterAgeBand band) => [
  for (final template in starterChoresFor(band))
    StarterChoreDraft(template: template),
];

StarterPackPlan planStarterPack({
  required List<StarterChoreDraft> drafts,
  required List<StarterExistingChore> existingChores,
  required Set<String> scheduledChoreIds,
  required int currentCustomChoreCount,
  required bool isPremium,
  int freeCustomChoreLimit = kFreeCustomChoreLimit,
}) {
  final claimedTitles = <String>{};
  final items = <StarterPackItem>[];
  var collapsedDuplicates = 0;
  var newCustom = 0;

  for (final draft in drafts) {
    if (!draft.selected) continue;
    final title = savedStarterTitle(draft.title);
    if (title.isEmpty) continue;
    final key = normalizeChoreTitle(title);
    if (!claimedTitles.add(key)) {
      collapsedDuplicates++;
      continue;
    }

    final existing = _reusableChore(key, existingChores);
    final alreadyScheduled =
        existing != null && scheduledChoreIds.contains(existing.id);
    final countsAsCustom = existing == null && !isBuiltInChoreTitle(title);
    if (countsAsCustom) newCustom++;

    final draftedDifficulty = draft.difficulty.clamp(1, 5);
    final draftedIcon = draft.icon.trim().isEmpty
        ? draft.template.icon
        : draft.icon.trim();
    // A reused chore keeps the points, icon, title, and approval the family
    // already saved. The checklist has to show those, because that is what
    // the assignment copies.
    final liveIcon = existing?.icon?.trim();
    final icon = existing != null && liveIcon != null && liveIcon.isNotEmpty
        ? liveIcon
        : draftedIcon;

    items.add(
      StarterPackItem(
        sourceTemplateId: draft.template.id,
        title: existing?.title ?? title,
        description: savedStarterDescription(draft.description),
        icon: icon,
        difficulty: existing?.difficulty ?? draftedDifficulty,
        category: draft.template.category,
        countsAsCustom: countsAsCustom,
        requiresApproval: existing?.requiresApproval ?? false,
        existingChoreId: existing?.id,
        alreadyScheduled: alreadyScheduled,
        weeklyDays: draft.template.weeklyDays,
      ),
    );
  }

  final remaining = isPremium
      ? null
      : (freeCustomChoreLimit - currentCustomChoreCount).clamp(0, 1 << 30);
  final exceeds = remaining != null && newCustom > remaining;

  return StarterPackPlan(
    items: items,
    newCustomChores: newCustom,
    customSlotsRemaining: remaining,
    exceedsCustomLimit: exceeds,
    isPremium: isPremium,
    freeCustomChoreLimit: freeCustomChoreLimit,
    collapsedDuplicates: collapsedDuplicates,
  );
}

String? starterPackLimitMessage(StarterPackPlan plan) {
  if (!plan.exceedsCustomLimit) return null;
  final slots = plan.customSlotsRemaining ?? 0;
  final limit = plan.freeCustomChoreLimit;
  final extra = plan.newCustomChores;
  final renamed = extra == 1
      ? '1 chore was renamed and counts as custom'
      : '$extra chores were renamed and count as custom';
  if (slots <= 0) {
    final uncheck = extra == 1 ? 'uncheck it' : 'uncheck them';
    return 'Free accounts include $limit custom chores, and this family is already there. '
        '$renamed. Set the name back to the suggestion, $uncheck, or go Premium.';
  }
  final left = slots == 1 ? '1 spot is left' : '$slots spots are left';
  return 'Free accounts include $limit custom chores, and $left. '
      '$renamed. Set a name back, uncheck one, or go Premium.';
}

String starterPackAddLabel(StarterPackPlan plan) {
  final count = plan.applyCount;
  if (count <= 0) return 'Nothing to add';
  final noun = count == 1 ? 'chore' : 'chores';
  return 'Add $count $noun';
}

StarterExistingChore? _reusableChore(
  String normalizedTitle,
  List<StarterExistingChore> existingChores,
) {
  for (final chore in existingChores) {
    if (!chore.active || chore.bonusOnly) continue;
    if (chore.id.isEmpty) continue;
    if (normalizeChoreTitle(chore.title) == normalizedTitle) return chore;
  }
  return null;
}

StarterChoreTemplate _fromDefault({
  required String id,
  required String title,
  required int difficulty,
  required StarterAgeBand band,
  List<int>? weeklyDays,
}) {
  final match = kDefaultChores.firstWhere((chore) => chore.title == title);
  return StarterChoreTemplate(
    id: id,
    title: match.title,
    description: match.description,
    icon: match.icon,
    difficulty: difficulty,
    category: match.category,
    band: band,
    weeklyDays: weeklyDays,
  );
}

StarterChoreTemplate _original({
  required String id,
  required String title,
  required String description,
  required String icon,
  required int difficulty,
  required ChoreCategory category,
  required StarterAgeBand band,
  List<int>? weeklyDays,
}) {
  return StarterChoreTemplate(
    id: id,
    title: title,
    description: description,
    icon: icon,
    difficulty: difficulty,
    category: category,
    band: band,
    weeklyDays: weeklyDays,
  );
}

/// Curated packs. Titles that already exist in [kDefaultChores] reuse that
/// chore's icon, description, and category so the two lists stay aligned.
final List<StarterChoreTemplate> kStarterChoreCatalog = [
  // Ages 3–5
  _original(
    id: 'preschool-toys',
    title: 'Put Toys Away',
    description: 'Pick up toys and put them back where they belong.',
    icon: '🧸',
    difficulty: 1,
    category: ChoreCategory.cleaning,
    band: StarterAgeBand.ages3to5,
  ),
  _fromDefault(
    id: 'preschool-bed',
    title: 'Make Your Bed',
    difficulty: 1,
    band: StarterAgeBand.ages3to5,
  ),
  _fromDefault(
    id: 'preschool-table',
    title: 'Set the Table',
    difficulty: 1,
    band: StarterAgeBand.ages3to5,
  ),
  _fromDefault(
    id: 'preschool-teeth',
    title: 'Brush Your Teeth',
    difficulty: 1,
    band: StarterAgeBand.ages3to5,
  ),
  _fromDefault(
    id: 'preschool-plants',
    title: 'Water the Plants',
    difficulty: 1,
    band: StarterAgeBand.ages3to5,
  ),
  _original(
    id: 'preschool-shoes',
    title: 'Put Shoes Away',
    description: 'Put shoes in their spot by the door.',
    icon: '👟',
    difficulty: 1,
    category: ChoreCategory.other,
    band: StarterAgeBand.ages3to5,
  ),

  // Ages 6–8
  _fromDefault(
    id: 'early-bed',
    title: 'Make Your Bed',
    difficulty: 1,
    band: StarterAgeBand.ages6to8,
  ),
  _fromDefault(
    id: 'early-room',
    title: 'Clean Your Room',
    difficulty: 2,
    band: StarterAgeBand.ages6to8,
  ),
  _fromDefault(
    id: 'early-clear',
    title: 'Clear the Table',
    difficulty: 1,
    band: StarterAgeBand.ages6to8,
  ),
  _fromDefault(
    id: 'early-backpack',
    title: 'Pack Your Backpack',
    difficulty: 1,
    band: StarterAgeBand.ages6to8,
  ),
  _fromDefault(
    id: 'early-sweep',
    title: 'Sweep the Floor',
    difficulty: 2,
    band: StarterAgeBand.ages6to8,
  ),
  _fromDefault(
    id: 'early-laundry',
    title: 'Put Away Laundry',
    difficulty: 2,
    band: StarterAgeBand.ages6to8,
  ),
  _fromDefault(
    id: 'early-dog',
    title: 'Feed the Dog',
    difficulty: 1,
    band: StarterAgeBand.ages6to8,
  ),

  // Ages 9–12
  _fromDefault(
    id: 'upper-room',
    title: 'Clean Your Room',
    difficulty: 2,
    band: StarterAgeBand.ages9to12,
  ),
  _fromDefault(
    id: 'upper-load',
    title: 'Load the Dishwasher',
    difficulty: 2,
    band: StarterAgeBand.ages9to12,
  ),
  _fromDefault(
    id: 'upper-fold',
    title: 'Fold the Laundry',
    difficulty: 2,
    band: StarterAgeBand.ages9to12,
  ),
  _fromDefault(
    id: 'upper-trash',
    title: 'Take Out the Trash',
    difficulty: 2,
    band: StarterAgeBand.ages9to12,
  ),
  _fromDefault(
    id: 'upper-vacuum',
    title: 'Vacuum',
    difficulty: 3,
    band: StarterAgeBand.ages9to12,
  ),
  _fromDefault(
    id: 'upper-homework',
    title: 'Do Homework',
    difficulty: 2,
    band: StarterAgeBand.ages9to12,
  ),
  _fromDefault(
    id: 'upper-counters',
    title: 'Wipe Down Counters',
    difficulty: 2,
    band: StarterAgeBand.ages9to12,
  ),

  // Ages 13+
  _fromDefault(
    id: 'teen-dishes',
    title: 'Do the Dishes',
    difficulty: 3,
    band: StarterAgeBand.ages13plus,
  ),
  _fromDefault(
    id: 'teen-laundry',
    title: 'Start the Laundry',
    difficulty: 3,
    band: StarterAgeBand.ages13plus,
  ),
  _fromDefault(
    id: 'teen-trash',
    title: 'Take Out the Trash',
    difficulty: 2,
    band: StarterAgeBand.ages13plus,
  ),
  _fromDefault(
    id: 'teen-recycling',
    title: 'Take Out the Recycling',
    difficulty: 2,
    band: StarterAgeBand.ages13plus,
  ),
  _fromDefault(
    id: 'teen-vacuum',
    title: 'Vacuum',
    difficulty: 3,
    band: StarterAgeBand.ages13plus,
  ),
  _fromDefault(
    id: 'teen-sink',
    title: 'Clean the Bathroom Sink',
    difficulty: 3,
    band: StarterAgeBand.ages13plus,
  ),
  _fromDefault(
    id: 'teen-mow',
    title: 'Mow the Lawn',
    difficulty: 4,
    band: StarterAgeBand.ages13plus,
    weeklyDays: const [DateTime.saturday],
  ),
];
