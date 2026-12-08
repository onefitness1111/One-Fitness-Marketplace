import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/programs/suggested_days.dart";
import "package:onefitness/core/programs/suggested_days_view.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));

  Future<void> pump(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(MaterialApp(theme: AppTheme.current, home: Scaffold(body: child)));
  }

  Color segmentColor(WidgetTester tester, int index) {
    final box = tester.widget<Container>(find.byKey(Key("suggested-meter-segment-$index")));
    return (box.decoration! as BoxDecoration).color!;
  }

  testWidgets("3 committed + 2 suggested fills a 5-segment bar", (tester) async {
    await pump(
      tester,
      const SuggestedDaysMeter(
        committed: 3,
        suggested: 2,
        hasSuggestedDays: true,
        goalPhrase: "lose fat and tone up",
      ),
    );

    expect(find.text("Suggested to reach your goal"), findsOneWidget);
    expect(find.text("3 committed + 2 suggested = 5 active days"), findsOneWidget);
    expect(find.byKey(const Key("suggested-meter-segment-0")), findsOneWidget);
    expect(find.byKey(const Key("suggested-meter-segment-4")), findsOneWidget);
    expect(find.byKey(const Key("suggested-meter-segment-5")), findsNothing);

    for (var i = 0; i < 3; i++) {
      expect(segmentColor(tester, i), AppColors.txt, reason: "committed segment $i");
    }
    expect(segmentColor(tester, 3), AppColors.gold);
    expect(segmentColor(tester, 4), AppColors.gold);
  });

  testWidgets("five committed days show a full bar with no suggested segments", (tester) async {
    await pump(
      tester,
      const SuggestedDaysMeter(committed: 5, suggested: 0, hasSuggestedDays: true),
    );
    expect(find.text("5 committed"), findsOneWidget);
    for (var i = 0; i < 5; i++) {
      expect(segmentColor(tester, i), AppColors.txt);
    }
  });

  testWidgets("a hard safety stop hides the meter", (tester) async {
    await pump(
      tester,
      const SuggestedDaysMeter(committed: 3, suggested: 0, hasSuggestedDays: false, hardStop: true),
    );
    expect(find.text("Suggested to reach your goal"), findsNothing);
    expect(find.byKey(const Key("suggested-meter-segment-0")), findsNothing);
  });

  testWidgets("a suggested card shows minutes, effort, and Start here", (tester) async {
    await pump(
      tester,
      const SuggestedDaySummary(
        title: "Full-body lift",
        effortLine: "45 min · Easy (you can talk in full sentences)",
        rationale: "An extra gym day moves you toward your goal faster.",
        startHere: true,
      ),
    );
    expect(find.text("Full-body lift"), findsOneWidget);
    expect(find.text("Start here"), findsOneWidget);
    expect(find.textContaining("45 min"), findsOneWidget);
    expect(find.textContaining("An extra gym day"), findsOneWidget);
    expect(find.textContaining("AI"), findsNothing);
  });

  testWidgets("the owner sees an upgrade banner, and a downgrade is only a notice", (tester) async {
    await pump(
      tester,
      PlanDaysBanner(supported: 4, programmed: 2, owner: true, onCreateDraft: () {}),
    );
    expect(find.text("Plan now supports 4 days; program has 2."), findsOneWidget);
    expect(find.text("Create draft"), findsOneWidget);

    await pump(
      tester,
      const PlanDaysBanner(supported: 2, programmed: 4, owner: true),
    );
    expect(find.text("Plan now supports 2 days; program has 4."), findsOneWidget);
    expect(find.text("The program is unchanged."), findsOneWidget);
    expect(find.text("Create draft"), findsNothing);

    await pump(
      tester,
      PlanDaysBanner(supported: 4, programmed: 2, owner: false, onCreateDraft: () {}),
    );
    expect(find.byKey(const Key("plan-days-banner")), findsNothing);
  });

  testWidgets("create draft promotes the top suggestion and leaves the live program", (tester) async {
    final live = SavedProgram(
      id: "live",
      name: "Alex - (2) per week",
      status: "active",
      programDays: [
        const ProgramDay(id: "upper", title: "Upper"),
        const ProgramDay(id: "lower", title: "Lower"),
        ProgramDay(
          id: "lift",
          title: "Full-body lift",
          suggested: true,
          suggestionType: "lift",
          priority: 1,
          minutes: 45,
          effort: "steady",
          rationale: "An extra gym day moves you toward your goal faster.",
          exercises: const [
            ExercisePrescription(id: "row-1", name: "Goblet squat", weight: "65", sets: 3, reps: 12),
          ],
        ),
        const ProgramDay(
          id: "cardio",
          title: "Zone 2 bike",
          suggested: true,
          suggestionType: "zone2",
          priority: 2,
          minutes: 45,
          effort: "easy",
          countsTowardFive: true,
        ),
      ],
    );

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.current,
      home: Scaffold(body: _DraftHarness(live: live)),
    ));

    expect(find.text("Plan now supports 3 days; program has 2."), findsOneWidget);
    expect(find.text("live still suggested"), findsOneWidget);
    await tester.tap(find.text("Create draft"));
    await tester.pump();

    expect(find.text("Draft for approval"), findsOneWidget);
    expect(find.text("promoted lift kept its id"), findsOneWidget);
    expect(find.text("weight 65"), findsOneWidget);
    expect(find.text("live still suggested"), findsOneWidget);
    expect(find.textContaining("AI"), findsNothing);
  });
}

class _DraftHarness extends StatefulWidget {
  const _DraftHarness({required this.live});

  final SavedProgram live;

  @override
  State<_DraftHarness> createState() => _DraftHarnessState();
}

class _DraftHarnessState extends State<_DraftHarness> {
  SavedProgram? _draft;

  @override
  Widget build(BuildContext context) {
    final liveLift = widget.live.programDays.firstWhere((day) => day.id == "lift");
    final draftLift = _draft?.programDays.where((day) => day.id == "lift").firstOrNull;
    return ListView(
      children: [
        PlanDaysBanner(
          supported: 3,
          programmed: 2,
          owner: true,
          onCreateDraft: () {
            final result = resizeProgramDraft(active: widget.live, targetDays: 3);
            setState(() => _draft = result.draft);
          },
        ),
        Text(liveLift.suggested ? "live still suggested" : "live was edited"),
        if (_draft != null) ...[
          const Text("Draft for approval"),
          Text(_draft!.status),
          if (draftLift != null && !draftLift.suggested) const Text("promoted lift kept its id"),
          if (draftLift?.exercises.single.weight == "65") const Text("weight 65"),
        ],
      ],
    );
  }
}
