import 'package:chorezilla/logic/starter_chores.dart';
import 'package:chorezilla/pages/parent_dashboard/starter_pack_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  StarterPackPlan planFor(List<StarterChoreDraft> drafts) {
    return planStarterPack(
      drafts: drafts,
      existingChores: const [],
      scheduledChoreIds: const {},
      currentCustomChoreCount: 0,
      isPremium: false,
    );
  }

  Future<void> pumpView(
    WidgetTester tester, {
    required StarterAgeBand? band,
    required List<StarterChoreDraft> drafts,
    required StarterPackPlan plan,
    required ValueChanged<StarterAgeBand> onSelectBand,
    required void Function(int index, bool selected) onToggle,
    VoidCallback? onAdd,
    int? age,
    StarterAgeBand? suggestedBand,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StarterPackView(
            memberName: 'Sam',
            age: age,
            suggestedBand: suggestedBand,
            band: band,
            drafts: drafts,
            plan: plan,
            busy: false,
            onSelectBand: onSelectBand,
            onToggle: onToggle,
            onEdit: (_) {},
            onAdd: onAdd ?? () {},
            onSkip: () {},
          ),
        ),
      ),
    );
  }

  testWidgets('asks for an age band when birth month is missing', (tester) async {
    StarterAgeBand? picked;
    await pumpView(
      tester,
      band: null,
      drafts: const [],
      plan: planFor(<StarterChoreDraft>[]),
      onSelectBand: (band) => picked = band,
      onToggle: (_, _) {},
    );

    expect(find.text('Pick an age group for Sam'), findsOneWidget);
    expect(find.text('Ages 3–5'), findsOneWidget);
    expect(find.text('Ages 13+'), findsOneWidget);
    expect(find.text('Nothing to add'), findsOneWidget);

    await tester.tap(find.text('Ages 6–8'));
    await tester.pump();
    expect(picked, StarterAgeBand.ages6to8);
  });

  testWidgets('suggestions start checked and can be unchecked', (tester) async {
    final drafts = starterDraftsFor(StarterAgeBand.ages6to8);
    int? toggled;
    bool? value;
    await pumpView(
      tester,
      band: StarterAgeBand.ages6to8,
      drafts: drafts,
      plan: planFor(drafts),
      age: 7,
      suggestedBand: StarterAgeBand.ages6to8,
      onSelectBand: (_) {},
      onToggle: (index, selected) {
        toggled = index;
        value = selected;
      },
    );

    expect(find.text('Starter chores for Sam'), findsOneWidget);
    expect(find.text('Picked for Sam, age 7. Uncheck anything that does not fit.'), findsOneWidget);
    expect(find.text('Make Your Bed'), findsOneWidget);
    expect(find.text('Add ${drafts.length} chores'), findsOneWidget);

    final boxes = tester.widgetList<Checkbox>(find.byType(Checkbox));
    expect(boxes.every((box) => box.value == true), isTrue);

    await tester.tap(find.byType(Checkbox).first);
    await tester.pump();
    expect(toggled, 0);
    expect(value, isFalse);
  });

  testWidgets('a custom-limit plan shows the free-plan note', (tester) async {
    final drafts = starterDraftsFor(StarterAgeBand.ages9to12);
    drafts.first.title = 'Walk the neighbor\'s dog';
    drafts[1].title = 'Wash the car';
    final plan = planStarterPack(
      drafts: drafts,
      existingChores: const [],
      scheduledChoreIds: const {},
      currentCustomChoreCount: 3,
      isPremium: false,
    );
    var added = 0;
    await pumpView(
      tester,
      band: StarterAgeBand.ages9to12,
      drafts: drafts,
      plan: plan,
      onSelectBand: (_) {},
      onToggle: (_, _) {},
      onAdd: () => added++,
    );

    expect(find.text('Needs your approval'), findsNothing);
    expect(find.textContaining('already there'), findsOneWidget);
    expect(find.text('Counts as a custom chore'), findsNWidgets(2));
    await tester.tap(find.text(starterPackAddLabel(plan)));
    await tester.pump();
    expect(added, 1);
  });

  testWidgets('a reused chore shows the family chore, not the suggestion', (tester) async {
    final drafts = starterDraftsFor(StarterAgeBand.ages6to8);
    drafts.first.difficulty = 5;
    drafts.first.icon = '🔥';
    final plan = planStarterPack(
      drafts: drafts,
      existingChores: const [
        StarterExistingChore(
          id: 'bed',
          title: 'Make Your Bed',
          icon: '🛏️',
          difficulty: 4,
          requiresApproval: true,
        ),
      ],
      scheduledChoreIds: const {},
      currentCustomChoreCount: 0,
      isPremium: false,
    );

    await pumpView(
      tester,
      band: StarterAgeBand.ages6to8,
      drafts: drafts,
      plan: plan,
      onSelectBand: (_) {},
      onToggle: (_, _) {},
    );

    expect(find.textContaining('Hard · 50 XP'), findsOneWidget);
    expect(find.text('Needs your approval'), findsOneWidget);
    expect(find.textContaining('Epic'), findsNothing);
    expect(find.text('🔥'), findsNothing);
  });
}
