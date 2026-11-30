import 'package:chorezilla/constants/default_chores.dart';
import 'package:chorezilla/logic/starter_chores.dart';
import 'package:chorezilla/models/award.dart';
import 'package:chorezilla/models/chore.dart';
import 'package:chorezilla/models/family.dart';
import 'package:chorezilla/services/subscription_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final on = DateTime(2026, 6, 15);

  group('age bands', () {
    test('birth month uses the same month rule as Member.age', () {
      expect(
        ageInYears(birthMonth: DateTime(2018, 6), onDate: on),
        8,
      );
      expect(
        ageInYears(birthMonth: DateTime(2018, 7), onDate: on),
        7,
      );
      expect(
        ageInYears(birthMonth: DateTime(2018, 6, 20), onDate: on),
        8,
      );
    });

    test('a missing or future birth month asks the parent to pick', () {
      expect(ageInYears(birthMonth: null, onDate: on), isNull);
      expect(ageInYears(birthMonth: DateTime(2026, 12), onDate: on), isNull);
      expect(ageBandForBirthMonth(null, on), isNull);
      expect(ageBandForAge(null), isNull);
      expect(ageBandForAge(-1), isNull);
    });

    test('boundary ages land in the listed packs', () {
      expect(ageBandForAge(0), StarterAgeBand.ages3to5);
      expect(ageBandForAge(2), StarterAgeBand.ages3to5);
      expect(starterBandIsBelowListedRange(2), isTrue);
      expect(ageBandForAge(3), StarterAgeBand.ages3to5);
      expect(ageBandForAge(5), StarterAgeBand.ages3to5);
      expect(starterBandIsBelowListedRange(5), isFalse);
      expect(ageBandForAge(6), StarterAgeBand.ages6to8);
      expect(ageBandForAge(8), StarterAgeBand.ages6to8);
      expect(ageBandForAge(9), StarterAgeBand.ages9to12);
      expect(ageBandForAge(12), StarterAgeBand.ages9to12);
      expect(ageBandForAge(13), StarterAgeBand.ages13plus);
      expect(ageBandForAge(17), StarterAgeBand.ages13plus);
    });

    test('each band has a pack of checked suggestions', () {
      expect(kStarterAgeBands, hasLength(4));
      for (final info in kStarterAgeBands) {
        final drafts = starterDraftsFor(info.band);
        expect(drafts.length, greaterThanOrEqualTo(6), reason: info.id);
        expect(drafts.every((draft) => draft.selected), isTrue);
        final titles = drafts.map((draft) => draft.title).toSet();
        expect(titles, hasLength(drafts.length));
      }
    });
  });

  group('catalog', () {
    test('titles, icons, and difficulty match the chore model', () {
      final ids = <String>{};
      for (final chore in kStarterChoreCatalog) {
        expect(ids.add(chore.id), isTrue, reason: chore.id);
        expect(chore.title.trim(), chore.title);
        expect(chore.title.length, lessThanOrEqualTo(kStarterChoreTitleMaxLength));
        expect(chore.icon.trim(), isNotEmpty);
        expect(chore.description.trim(), isNotEmpty);
        expect(chore.difficulty, inInclusiveRange(1, 5));
        expect(chore.points, kDefaultDifficultyPoints[chore.difficulty]);
      }
    });

    test('shared titles reuse the built-in icon and category', () {
      final defaults = {for (final chore in kDefaultChores) chore.title: chore};
      var shared = 0;
      for (final chore in kStarterChoreCatalog) {
        final match = defaults[chore.title];
        if (match == null) continue;
        shared++;
        expect(chore.icon, match.icon, reason: chore.title);
        expect(chore.category, match.category, reason: chore.title);
        expect(chore.description, match.description, reason: chore.title);
      }
      expect(shared, greaterThan(10));
    });

    test('mowing is Saturdays and the other chores are daily', () {
      final mow = kStarterChoreCatalog.firstWhere((chore) => chore.id == 'teen-mow');
      expect(mow.weeklyDays, [DateTime.saturday]);
      var saturday = DateTime(2026, 6, 1);
      while (saturday.weekday != DateTime.saturday) {
        saturday = saturday.add(const Duration(days: 1));
      }
      final monday = saturday.add(const Duration(days: 2));
      expect(starterScheduleOccursOn(mow.weeklyDays, saturday), isTrue);
      expect(starterScheduleOccursOn(mow.weeklyDays, monday), isFalse);
      expect(starterScheduleLabel(mow.weeklyDays), 'Sat');
      expect(
        kStarterChoreCatalog.where((chore) => chore.id != 'teen-mow').every((c) => c.isDaily),
        isTrue,
      );

      final plan = planStarterPack(
        drafts: starterDraftsFor(StarterAgeBand.ages13plus),
        existingChores: const [],
        scheduledChoreIds: const {},
        currentCustomChoreCount: 0,
        isPremium: true,
      );
      expect(
        plan.items.firstWhere((item) => item.sourceTemplateId == 'teen-mow').weeklyDays,
        [DateTime.saturday],
      );
    });

    test('default points match the award helper', () {
      const settings = FamilySettings();
      for (var difficulty = 1; difficulty <= 5; difficulty++) {
        final award = calcAwards(difficulty: difficulty, settings: settings);
        expect(starterChorePoints(difficulty), award.xp);
      }
      expect(
        starterChorePoints(4, difficultyToXp: const {4: 15}),
        15,
      );
      expect(
        starterChorePoints(4, difficultyToXp: const {1: 10}),
        40,
      );
      expect(starterChorePoints(0), 0);
      expect(calcAwards(difficulty: 0, settings: settings).xp, 0);
    });

    test('the planner limit matches SubscriptionLimits', () {
      expect(kFreeCustomChoreLimit, SubscriptionLimits.freeCustomChores);
    });
  });

  group('selection', () {
    List<StarterChoreDraft> pack() => starterDraftsFor(StarterAgeBand.ages6to8);

    test('a full pack of catalog titles does not spend custom slots', () {
      final plan = planStarterPack(
        drafts: pack(),
        existingChores: const [],
        scheduledChoreIds: const {},
        currentCustomChoreCount: 3,
        isPremium: false,
      );
      expect(plan.exceedsCustomLimit, isFalse);
      expect(plan.newCustomChores, 0);
      expect(plan.createCount, pack().length);
      expect(plan.items.every((item) => !item.countsAsCustom), isTrue);
    });

    test('deselected chores are left out', () {
      final drafts = pack();
      drafts[0].selected = false;
      drafts[1].selected = false;
      final plan = planStarterPack(
        drafts: drafts,
        existingChores: const [],
        scheduledChoreIds: const {},
        currentCustomChoreCount: 0,
        isPremium: false,
      );
      expect(plan.applyCount, drafts.length - 2);
      expect(
        plan.items.map((item) => item.sourceTemplateId),
        isNot(contains(drafts[0].template.id)),
      );
    });

    test('a renamed title counts as custom and can hit the free limit', () {
      final drafts = pack();
      drafts[0].title = 'Feed the dragon';
      drafts[1].title = '  Sort the mail  ';
      final under = planStarterPack(
        drafts: drafts,
        existingChores: const [],
        scheduledChoreIds: const {},
        currentCustomChoreCount: 1,
        isPremium: false,
      );
      expect(under.newCustomChores, 2);
      expect(under.customSlotsRemaining, 2);
      expect(under.exceedsCustomLimit, isFalse);
      expect(under.items.first.title, 'Feed the dragon');
      expect(under.items[1].title, 'Sort the mail');
      expect(under.items.first.countsAsCustom, isTrue);

      final blocked = planStarterPack(
        drafts: drafts,
        existingChores: const [],
        scheduledChoreIds: const {},
        currentCustomChoreCount: 2,
        isPremium: false,
      );
      expect(blocked.exceedsCustomLimit, isTrue);
      expect(blocked.customSlotsRemaining, 1);
      expect(starterPackLimitMessage(blocked), contains('1 spot is left'));
      expect(starterPackAddLabel(blocked), 'Add ${blocked.applyCount} chores');

      final full = planStarterPack(
        drafts: drafts,
        existingChores: const [],
        scheduledChoreIds: const {},
        currentCustomChoreCount: 3,
        isPremium: false,
      );
      expect(full.exceedsCustomLimit, isTrue);
      expect(
        starterPackLimitMessage(full),
        contains('already there'),
      );

      final premium = planStarterPack(
        drafts: drafts,
        existingChores: const [],
        scheduledChoreIds: const {},
        currentCustomChoreCount: 3,
        isPremium: true,
      );
      expect(premium.exceedsCustomLimit, isFalse);
      expect(premium.customSlotsRemaining, isNull);
      expect(starterPackLimitMessage(premium), isNull);
    });

    test('renaming onto a built-in title stays a template', () {
      final drafts = pack();
      drafts[1].title = 'make your bed';
      final plan = planStarterPack(
        drafts: drafts,
        existingChores: const [],
        scheduledChoreIds: const {},
        currentCustomChoreCount: 3,
        isPremium: false,
      );
      expect(plan.newCustomChores, 0);
      expect(plan.collapsedDuplicates, 1);
      expect(plan.createCount, drafts.length - 1);
    });

    test('an existing active chore is assigned instead of created', () {
      final drafts = pack();
      final plan = planStarterPack(
        drafts: drafts,
        existingChores: const [
          StarterExistingChore(id: 'bed', title: 'make your bed'),
          StarterExistingChore(id: 'old', title: 'Sweep the Floor', active: false),
          StarterExistingChore(id: 'bonus', title: 'Feed the Dog', bonusOnly: true),
        ],
        scheduledChoreIds: const {'bed'},
        currentCustomChoreCount: 0,
        isPremium: false,
      );

      final bed = plan.items.firstWhere(
        (item) => item.sourceTemplateId == 'early-bed',
      );
      expect(bed.existingChoreId, 'bed');
      expect(bed.alreadyScheduled, isTrue);
      expect(bed.countsAsCustom, isFalse);
      expect(bed.title, 'make your bed');

      final sweep = plan.items.firstWhere(
        (item) => item.sourceTemplateId == 'early-sweep',
      );
      expect(sweep.createsChore, isTrue);

      final dog = plan.items.firstWhere(
        (item) => item.sourceTemplateId == 'early-dog',
      );
      expect(dog.createsChore, isTrue);
      expect(dog.countsAsCustom, isFalse);

      expect(plan.assignExistingCount, 0);
      expect(plan.alreadyOnListTitles, ['make your bed']);
      expect(plan.createCount, drafts.length - 1);
    });

    test('a reused chore previews the live difficulty, icon, and approval', () {
      final drafts = pack();
      drafts.first.difficulty = 5;
      drafts.first.icon = '🔥';
      drafts.first.title = 'make your bed';
      final plan = planStarterPack(
        drafts: drafts,
        existingChores: const [
          StarterExistingChore(
            id: 'bed',
            title: 'Make Your Bed',
            icon: '🛏️',
            difficulty: 2,
            requiresApproval: true,
          ),
        ],
        scheduledChoreIds: const {},
        currentCustomChoreCount: 0,
        isPremium: false,
      );
      final bed = plan.items.firstWhere((item) => item.existingChoreId == 'bed');
      expect(bed.title, 'Make Your Bed');
      expect(bed.icon, '🛏️');
      expect(bed.difficulty, 2);
      expect(bed.requiresApproval, isTrue);
      expect(bed.countsAsCustom, isFalse);
    });

    test('today\'s assignment is skipped when one already exists', () {
      final saturday = DateTime(2026, 6, 13);
      expect(saturday.weekday, DateTime.saturday);
      expect(
        shouldCreateStarterAssignment(
          weeklyDays: null,
          date: saturday,
          alreadyAssignedToday: true,
        ),
        isFalse,
      );
      expect(
        shouldCreateStarterAssignment(
          weeklyDays: const [DateTime.saturday],
          date: saturday,
          alreadyAssignedToday: false,
        ),
        isTrue,
      );
      expect(
        shouldCreateStarterAssignment(
          weeklyDays: const [DateTime.saturday],
          date: saturday.add(const Duration(days: 1)),
          alreadyAssignedToday: false,
        ),
        isFalse,
      );
      expect(
        starterAssignmentKey('chore', 'kid'),
        'chore|kid',
      );
    });

    test('a matching chore that is not scheduled yet is reused', () {
      final drafts = starterDraftsFor(StarterAgeBand.ages3to5);
      final plan = planStarterPack(
        drafts: drafts,
        existingChores: const [
          StarterExistingChore(id: 'bed', title: 'Make Your Bed'),
        ],
        scheduledChoreIds: const {},
        currentCustomChoreCount: 3,
        isPremium: false,
      );
      expect(plan.assignExistingCount, 1);
      expect(plan.createCount, drafts.length - 1);
      expect(plan.exceedsCustomLimit, isFalse);
      expect(
        plan.items
            .firstWhere((item) => item.existingChoreId == 'bed')
            .title,
        'Make Your Bed',
      );
    });

    test('an empty title is dropped and a long title is clipped', () {
      final drafts = pack();
      drafts.first.title = '   ';
      drafts[1].title = 'A' * 40;
      final plan = planStarterPack(
        drafts: drafts,
        existingChores: const [],
        scheduledChoreIds: const {},
        currentCustomChoreCount: 0,
        isPremium: false,
      );
      expect(
        plan.items.any((item) => item.sourceTemplateId == drafts.first.template.id),
        isFalse,
      );
      final clipped = plan.items.firstWhere(
        (item) => item.sourceTemplateId == drafts[1].template.id,
      );
      expect(clipped.title.length, kStarterChoreTitleMaxLength);
      expect(clipped.countsAsCustom, isTrue);
    });

    test('difficulty edits stay on the template when the title does not change', () {
      final drafts = pack();
      drafts.first.difficulty = 5;
      drafts.first.description = 'Fluff the pillows.';
      final plan = planStarterPack(
        drafts: drafts,
        existingChores: const [],
        scheduledChoreIds: const {},
        currentCustomChoreCount: 3,
        isPremium: false,
      );
      final bed = plan.items.first;
      expect(bed.countsAsCustom, isFalse);
      expect(bed.difficulty, 5);
      expect(bed.description, 'Fluff the pillows.');
      expect(plan.exceedsCustomLimit, isFalse);
    });
  });

  test('cache keeps isCustom so a starter chore does not look custom offline', () {
    const chore = Chore(
      id: 'c1',
      title: 'Make Your Bed',
      icon: '🛏️',
      difficulty: 1,
      points: 10,
      active: true,
      isCustom: false,
      category: ChoreCategory.cleaning,
    );
    expect(Chore.fromCacheMap(chore.toCacheMap()).isCustom, isFalse);

    final legacy = Map<String, dynamic>.from(chore.toCacheMap())
      ..remove('isCustom');
    expect(Chore.fromCacheMap(legacy).isCustom, isTrue);
  });
}
