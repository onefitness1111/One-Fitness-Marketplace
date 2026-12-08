import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/supabase/supabase_service.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/ai_visibility.dart";
import "package:onefitness/data/intake_forms.dart";
import "package:onefitness/data/models/intake_schema.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/client/intake/intake_answers_screen.dart";
import "package:onefitness/features/trainer/clients/plans_tab.dart";

/// The Primary Goal choices that were already on the form. Their stored
/// values are these strings, so adding a choice must not rename them.
const _previousGoals = [
  "Fat Loss",
  "Muscle Gain",
  "Body Recomposition",
  "Strength",
  "Athletic Performance",
  "Endurance",
  "Mobility/Flexibility",
  "General Health",
  "Injury Recovery",
  "Other",
];

const _warning = "Reps don't match this client's goal (Tone / Lean: 15-30). Review before approving.";

IntakeQuestion _primaryGoal() {
  for (final section in kTrainingIntakeSchema.sections) {
    for (final question in section.questions) {
      if (question.id == "primaryGoal") return question;
    }
  }
  throw StateError("Primary Goal question missing");
}

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));

  test("Toning / Leaning Out is added and the existing goal values stay", () {
    final goal = _primaryGoal();
    expect(goal.label, "Primary Goal (choose multiple)");
    expect(goal.type, "multi");
    expect(goal.options, contains("Toning / Leaning Out"));
    expect(
      goal.options.where(_previousGoals.contains).toList(),
      _previousGoals,
    );

    final roundTrip = IntakeSchema.fromJson(kTrainingIntakeSchema.toJson());
    final again = roundTrip.sections
        .expand((section) => section.questions)
        .firstWhere((question) => question.id == "primaryGoal");
    expect(again.options, goal.options);
  });

  testWidgets("an intake filed before the new option still shows those answers", (tester) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.current,
        home: Scaffold(
          body: IntakeAnswersScreen(
            schema: kTrainingIntakeSchema,
            record: const IntakeRecord(
              answers: {
                "primaryGoal": ["Fat Loss", "Strength"],
              },
              completed: true,
              at: "2026-01-01",
              by: "Client",
            ),
            profileId: "client-1",
            assessmentKey: "personalTraining",
            onBack: () {},
            onEdit: () {},
          ),
        ),
      ),
    );

    expect(find.text("Fat Loss, Strength"), findsOneWidget);
    expect(find.text("Primary Goal (choose multiple)"), findsOneWidget);
  });

  test("a stored draft keeps the rep warning, and an older program still opens", () {
    final record = SupabaseService.parseStoredRecord("client-1", {
      "savedPrograms": [
        {
          "id": "draft-1",
          "name": "Alex - (3) per week",
          "status": "draft",
          "source": "ai",
          "repGoalWarning": _warning,
          "programDays": [
            {
              "id": "day-1",
              "title": "Full body",
              "kind": "committed",
              "exercises": [
                {"id": "ex-1", "name": "Goblet Squat", "reps": "12"},
              ],
            },
          ],
        },
        {
          "id": "older",
          "name": "Coach plan",
          "status": "active",
          "programDays": [
            {
              "id": "day-2",
              "title": "Upper",
              "exercises": [
                {"id": "ex-2", "name": "Press", "reps": "8"},
              ],
            },
          ],
        },
      ],
    });

    final draft = record.savedPrograms.firstWhere((program) => program.id == "draft-1");
    expect(draft.repGoalWarning, _warning);
    expect(mentionsAi(draft.repGoalWarning), isFalse);
    expect(draft.copyWith(status: "active").repGoalWarning, _warning);
    expect(draft.programDays.single.exercises.single.reps, 12);

    final older = record.savedPrograms.firstWhere((program) => program.id == "older");
    expect(older.repGoalWarning, isNull);
  });

  testWidgets("the draft review card shows the rep warning", (tester) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(trainerAuthProvider.notifier).signIn("owner");
    container.read(trainerClientRecordsProvider.notifier).update("demo-alex", (record) {
      return record.copyWith(
        savedPrograms: [
          ...record.savedPrograms,
          const SavedProgram(
            id: "draft-tone",
            name: "Alex - (3) per week",
            status: "draft",
            source: "ai",
            repGoalWarning: _warning,
            programDays: [
              ProgramDay(id: "d1", title: "Full body A"),
              ProgramDay(id: "d2", title: "Full body B"),
              ProgramDay(id: "d3", title: "Full body C"),
            ],
          ),
        ],
      );
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.current,
          home: Scaffold(
            backgroundColor: AppColors.bg,
            body: PlansTab(clientId: "demo-alex", sub: "programs", onSubChanged: (_) {}),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text(_warning), findsOneWidget);
    expect(find.byKey(const Key("rep-goal-warning-draft-tone")), findsOneWidget);
    expect(find.text("Review & Edit"), findsOneWidget);
    expect(mentionsAi(_warning), isFalse);
  });
}
