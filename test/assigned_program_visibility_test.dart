import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/programs/program_edit.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/ai_visibility.dart";
import "package:onefitness/core/utils/date_utils.dart";
import "package:onefitness/data/models/nutrition_plan.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/client/booking/day_detail_screen.dart";
import "package:onefitness/features/client/plans/workout_tab.dart";
import "package:onefitness/features/trainer/clients/plans_tab.dart";

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));

  ProgramDay day(String id, String title) => ProgramDay(id: id, title: title);

  SavedProgram workout(String id, List<ProgramDay> days, {String status = "active", String? coachName, String? source}) =>
      SavedProgram(id: id, name: id, status: status, source: source, coachName: coachName, programDays: days);

  const nutrition = NutritionProgramEntry(
    id: "n1",
    name: "Macros",
    status: "draft",
    source: "ai",
    trainingTargets: MacroTargets(calories: "2200"),
    restTargets: MacroTargets(calories: "1800"),
    mealBudgets: DaySplit(training: {}, rest: {}),
    createdBy: "AI (draft)",
  );

  test("approving clears AI (draft) and an active program never shows (draft)", () {
    final approved = withApprovedLabel(workout("p", [day("d", "Push")], status: "draft", coachName: "AI (draft)", source: "ai"));
    expect(approved.status, "active");
    expect(approved.coachName, "AI");
    expect(createdByAfterApproval("Coach Chris"), "Coach Chris");
    expect(createdByAfterApproval("ai (draft)"), "AI");

    final applied = nutrition.copyWith(
      status: "active",
      createdBy: createdByAfterApproval(nutrition.createdBy),
      updateCreatedBy: true,
    );
    expect(applied.status, "active");
    expect(applied.createdBy, "AI");

    expect(visibleProgramAttribution("AI (draft)", status: "active", isOwner: true), "AI");
    expect(visibleProgramAttribution("AI (draft)", status: "active", isOwner: false), "");
    expect(visibleProgramAttribution("AI (draft)", status: "draft", isOwner: true), "AI (draft)");
    expect(visibleProgramAttribution("Coach Chris", status: "active", isOwner: false), "Coach Chris");
    expect(visibleProgramAttribution(applied.createdBy, status: applied.status, isOwner: true), "AI");
    expect(visibleProgramAttribution(applied.createdBy, status: applied.status, isOwner: false), isNot(contains("AI")));
  });

  test("the program list marks the client's program and the booking card uses that same program", () {
    final squat = [day("squat", "Squat Day")];
    final old = [day("old", "Old Day")];
    final draftDays = [day("draft-day", "Draft Day")];
    final programs = [
      workout("old", old, status: "archived", coachName: "Coach Chris"),
      workout("draft", draftDays, status: "draft", source: "ai", coachName: "AI (draft)"),
      workout("current", squat, coachName: "AI (draft)", source: "ai"),
    ];

    final lines = clientTrainingProgramLines(programs: programs, liveDays: draftDays);
    expect(lines.map((line) => line.program.id).toList(), ["current", "old"]);
    expect(lines.first.label, kAssignedCurrentLabel);
    expect(lines.last.label, kPastProgramLabel);
    expect(lines.any((line) => line.program.id == "draft"), isFalse);

    expect(assignedWorkoutBookingLine(programs: programs, liveDays: draftDays), "View full plan");
    expect(
      assignedWorkoutBookingLine(
        programs: [workout("draft", draftDays, status: "draft", source: "ai")],
        liveDays: draftDays,
      ),
      "No program assigned yet",
    );
    expect(assignedWorkoutBookingLine(programs: const [], liveDays: draftDays), "No program assigned yet");

    final ownerDays = visibleTrainingDays(programs: programs, liveDays: draftDays, forClient: false);
    final clientDays = visibleTrainingDays(programs: programs, liveDays: draftDays, forClient: true);
    expect(ownerDays.map((d) => d.id), clientDays.map((d) => d.id));
    expect(clientDays.map((d) => d.title), ["Squat Day"]);
    expect(liveDraftAwaitingApproval(programs: programs, liveDays: draftDays)?.id, "draft");
  });

  Future<void> pumpTrainer(WidgetTester tester, ProviderContainer container, {required String sub}) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.current,
          home: Scaffold(
            backgroundColor: AppColors.bg,
            body: PlansTab(clientId: "demo-alex", sub: sub, onSubChanged: (_) {}),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets("owner and coach see Assigned, never (draft), on an active program", (tester) async {
    final squat = [day("squat", "Squat Day")];
    final draftDays = [day("draft-day", "Draft Day")];
    final programs = [
      workout("old", [day("old", "Old Day")], status: "archived"),
      workout("draft", draftDays, status: "draft", source: "ai", coachName: "AI (draft)"),
      workout("current", squat, coachName: "AI (draft)", source: "ai"),
    ];

    for (final role in ["owner", "coach"]) {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(trainerAuthProvider.notifier).signIn(role);
      container.read(trainerClientRecordsProvider.notifier).update("demo-alex", (r) {
        return r.copyWith(programDays: draftDays, savedPrograms: programs, workoutLogs: const []);
      });

      await pumpTrainer(tester, container, sub: "training");
      expect(find.text("Assigned"), findsOneWidget);
      expect(find.text("Squat Day"), findsOneWidget);
      expect(find.text("Draft Day"), findsNothing);
      expect(find.textContaining("(draft)"), findsNothing);
      expect(find.text("Draft, not visible to client yet. Approve & Assign to send it."), findsOneWidget);
      expect(find.text("Approve & Assign"), findsOneWidget);
      if (role == "owner") {
        expect(find.textContaining("1 day split · AI"), findsOneWidget);
      }
      expect(_visibleMentionsAi(tester), role == "owner");

      await pumpTrainer(tester, container, sub: "programs");
      expect(find.text("THIS CLIENT'S TRAINING PROGRAMS"), findsOneWidget);
      expect(find.text("Assigned · current"), findsOneWidget);
      expect(find.text("Past"), findsOneWidget);
      expect(find.text("current"), findsOneWidget);
      expect(find.text("old"), findsOneWidget);
      expect(find.textContaining("(draft)"), findsNothing);
      if (role == "owner") {
        expect(find.textContaining("1 day split · AI"), findsOneWidget);
      }
      expect(_visibleMentionsAi(tester), role == "owner");
    }
  });

  testWidgets("nutrition cards say Assigned and drop (draft) once the program is active", (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(trainerAuthProvider.notifier).signIn("owner");
    final active = nutrition.copyWith(status: "active");
    container.read(trainerClientRecordsProvider.notifier).update("demo-alex", (r) {
      return r.copyWith(savedNutritionPrograms: [active]);
    });
    await pumpTrainer(tester, container, sub: "programs");
    expect(find.text("Assigned"), findsWidgets);
    expect(find.text("Macros"), findsOneWidget);
    expect(find.textContaining("2200 kcal/day · AI"), findsOneWidget);
    expect(find.textContaining("(draft)"), findsNothing);
    expect(_visibleMentionsAi(tester), isTrue);

    container.read(trainerAuthProvider.notifier).signIn("coach");
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text("Assigned"), findsWidgets);
    expect(find.textContaining("2200 kcal/day · AI"), findsNothing);
    expect(find.textContaining("(draft)"), findsNothing);
    expect(_visibleMentionsAi(tester), isFalse);
  });

  testWidgets("a draft on the live split is labeled and the client does not see it", (tester) async {
    final draftDays = [day("draft-day", "Draft Day")];
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(trainerAuthProvider.notifier).signIn("coach");
    container.read(trainerClientRecordsProvider.notifier).update("demo-alex", (r) {
      return r.copyWith(
        programDays: draftDays,
        savedPrograms: [workout("draft", draftDays, status: "draft", source: "ai", coachName: "AI (draft)")],
        workoutLogs: const [],
      );
    });
    await pumpTrainer(tester, container, sub: "training");
    expect(find.text("Draft Day"), findsOneWidget);
    expect(find.text("Assigned"), findsNothing);
    expect(find.text("Draft, not visible to client yet. Approve & Assign to send it."), findsOneWidget);
    expect(find.byKey(const Key("approve-assign-live-draft")), findsOneWidget);
    expect(_visibleMentionsAi(tester), isFalse);

    container.read(clientRecordProvider.notifier).update((r) {
      return r.copyWith(
        programDays: draftDays,
        savedPrograms: [workout("draft", draftDays, status: "draft", source: "ai", coachName: "AI (draft)")],
        workoutLogs: const [],
      );
    });
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: WorkoutTab())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text("No active workout program yet. Your coach will assign one to your profile."), findsOneWidget);
    expect(find.text("Draft Day"), findsNothing);
    expect(_visibleMentionsAi(tester), isFalse);
    expect(find.textContaining("generated"), findsNothing);
  });

  testWidgets("the client and the booking card follow the active program when the live split differs", (tester) async {
    final squat = [day("squat", "Squat Day")];
    final draftDays = [day("draft-day", "Draft Day")];
    final programs = [
      workout("current", squat, source: "ai", coachName: "AI (draft)"),
      workout("draft", draftDays, status: "draft", source: "ai", coachName: "AI (draft)"),
    ];
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(clientRecordProvider.notifier).update((r) {
      return r.copyWith(programDays: draftDays, savedPrograms: programs, workoutLogs: const []);
    });
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: WorkoutTab())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text("Squat Day"), findsOneWidget);
    expect(find.text("Draft Day"), findsNothing);
    expect(_visibleMentionsAi(tester), isFalse);
    expect(find.textContaining("generated"), findsNothing);

    final date = container.read(clientBookingsProvider).firstWhere((b) => b.date.compareTo(isoToday()) >= 0).date;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: DayDetailScreen(date: date, onBack: () {}, onReschedule: (_) {}, onGoPlans: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text("View full plan"), findsOneWidget);
    expect(find.text("No program assigned yet"), findsNothing);

    container.read(clientRecordProvider.notifier).update((r) {
      return r.copyWith(
        programDays: draftDays,
        savedPrograms: [workout("draft", draftDays, status: "draft", source: "ai")],
      );
    });
    await tester.pumpAndSettle();
    expect(find.text("No program assigned yet"), findsOneWidget);
    expect(find.text("View full plan"), findsNothing);
    expect(_visibleMentionsAi(tester), isFalse);
  });
}

/// Whole-word AI, so a heading like "TRAINING" does not count.
bool _visibleMentionsAi(WidgetTester tester) {
  for (final widget in tester.widgetList<Text>(find.byType(Text))) {
    final data = widget.data ?? "";
    if (mentionsAi(data)) return true;
    final span = widget.textSpan;
    if (span != null && mentionsAi(span.toPlainText())) return true;
  }
  return false;
}
