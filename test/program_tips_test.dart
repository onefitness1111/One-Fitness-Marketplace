import "dart:io";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/programs/client_tips.dart";
import "package:onefitness/core/programs/program_edit.dart";
import "package:onefitness/core/supabase/supabase_service.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/nutrition_plan.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/client/plans/nutrition_tab.dart";
import "package:onefitness/features/client/plans/workout_tab.dart";
import "package:onefitness/features/trainer/programs/nutrition_builder_screen.dart";
import "package:onefitness/features/trainer/programs/program_builder_screen.dart";

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));

  test("blank tips are stored as null and are not read from another field", () {
    expect(clientProgramTips(null), isNull);
    expect(clientProgramTips("   "), isNull);
    expect(clientProgramTips(" Rest fully. "), "Rest fully.");
  });

  test("workout tips round-trip on their own and stay off the build request", () {
    final saved = SupabaseService.savedProgramJson(const SavedProgram(
      id: "p1",
      name: "Push",
      tips: "Rest fully.",
    ));
    expect(saved["tips"], "Rest fully.");
    expect(saved.containsKey("guidelines"), isFalse);

    final cleared = SupabaseService.savedProgramJson(const SavedProgram(id: "p1", name: "Push"));
    expect(cleared["tips"], isNull);

    final fromGuidelines = SupabaseService.savedProgramFromMap({
      "id": "p1",
      "name": "Push",
      "guidelines": "Only the coach sees this.",
    });
    expect(fromGuidelines.tips, isNull);

    final kept = SupabaseService.savedProgramFromMap({
      "id": "p1",
      "name": "Push",
      "guidelines": "Only the coach sees this.",
      "tips": " Keep your brace. ",
    });
    expect(kept.tips, "Keep your brace.");

    final workoutBody = SupabaseService.workoutProgramBuildRequest("client-1");
    final nutritionBody = SupabaseService.nutritionProgramBuildRequest("client-1");
    expect(workoutBody.keys, ["clientId", "forceRegenerate", "mode"]);
    expect(nutritionBody.keys, ["clientId", "forceRegenerate"]);
    expect(workoutBody.containsKey("tips"), isFalse);
    expect(nutritionBody.containsKey("tips"), isFalse);
    expect(workoutBody.containsKey("guidelines"), isFalse);
    expect(nutritionBody.containsKey("guidelines"), isFalse);
  });

  test("nutrition tips round-trip and do not fall back to guidelines", () {
    final plan = SupabaseService.nutritionPlanFromMap({
      "guidelines": "Only the coach sees this.",
      "tips": " Drink water with every meal. ",
    });
    expect(plan?.guidelines, "Only the coach sees this.");
    expect(plan?.tips, "Drink water with every meal.");

    final json = SupabaseService.nutritionPlanJson(plan!);
    expect(json["tips"], "Drink water with every meal.");
    expect(json["guidelines"], "Only the coach sees this.");

    final guidelinesOnly = SupabaseService.nutritionPlanFromMap({
      "guidelines": "Only the coach sees this.",
    });
    expect(guidelinesOnly?.tips, isNull);
    expect(guidelinesOnly?.guidelines, "Only the coach sees this.");

    final blank = SupabaseService.nutritionPlanFromMap({
      "guidelines": "Only the coach sees this.",
      "tips": "  ",
    });
    expect(blank?.tips, isNull);
  });

  test("editing a program keeps tips, and a new program only gets the text that was passed", () {
    const day = ProgramDay(id: "d1", title: "Push");
    const current = SavedProgram(
      id: "p1",
      name: "Push",
      status: "active",
      programDays: [day],
      tips: "Rest fully.",
    );
    final kept = applyProgramEdit(
      programs: const [current],
      library: const [],
      previousDays: const [day],
      nextDays: const [day],
      preferredId: "p1",
    );
    expect(kept.updated?.tips, "Rest fully.");

    final changed = applyProgramEdit(
      programs: const [current],
      library: const [],
      previousDays: const [day],
      nextDays: const [day],
      preferredId: "p1",
      tips: "  ",
      updateTips: true,
    );
    expect(changed.updated?.tips, isNull);

    final created = applyProgramEdit(
      programs: const [],
      library: const [],
      previousDays: const [],
      nextDays: const [day],
      createIfMissing: true,
      name: "New",
      newId: "p2",
      tips: "Warm up first.",
      updateTips: true,
    );
    expect(created.updated?.tips, "Warm up first.");

    final assigned = assignLibraryProgram(
      programs: const [],
      template: current,
    );
    expect(assigned.program.tips, "Rest fully.");
  });

  test("the migration revokes default execute and does not grant contact columns", () {
    final files = Directory("supabase/migrations")
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith("_program_client_tips.sql"))
        .toList();
    expect(files, hasLength(1));
    final sql = files.single.readAsStringSync().toLowerCase();
    expect(sql, contains("add column if not exists tips text"));
    expect(sql, contains("add column if not exists nutrition_tips text"));
    expect(sql, contains("add column if not exists workout_tips text"));
    expect(sql, contains("revoke all on function public.programs_library_copy_tips()"));
    expect(sql, contains("revoke all on function public.client_records_copy_tips()"));
    expect(sql, contains("from public"));
    expect(sql, contains("from anon"));
    expect(sql, contains("from authenticated"));
    expect(sql, isNot(contains("grant select (email")));
    expect(sql, isNot(contains("grant select (phone")));
    expect(sql, isNot(contains("grant select (name")));
    expect(sql, isNot(contains("alter table public.profiles")));
    expect(sql, isNot(contains("alter table public.clients")));
    expect(sql.contains("primary_trainer_id"), isTrue);
    expect(sql, contains("does not read or write primary_trainer_id"));
    expect(sql, isNot(contains("data->>'guidelines'")));
    expect(sql, isNot(contains("data->'nutrition'->>'guidelines'")));
  });

  testWidgets("clients see tips only when they were written, and never see guidelines", (tester) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(home: Scaffold(body: WorkoutTab())),
    ));
    await tester.pump();
    expect(find.text("Tips"), findsOneWidget);
    expect(find.text("Rest the full time between sets. Stop a set if the last reps get sloppy."), findsOneWidget);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(clientRecordProvider.notifier).update(
          (record) => record.copyWith(
            savedPrograms: [
              record.savedPrograms.first.copyWith(tips: "  ", updateTips: true),
            ],
          ),
        );
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: WorkoutTab())),
    ));
    await tester.pump();
    expect(find.byKey(const Key("program-tips")), findsNothing);

    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(home: Scaffold(body: NutritionTab())),
    ));
    await tester.pump();
    expect(find.text("Tips"), findsOneWidget);
    expect(find.text("Drink a glass of water with every meal. Weigh in three mornings a week and log it."), findsOneWidget);
    expect(find.textContaining("TRAINING DAYS"), findsNothing);
    expect(find.textContaining("Only you see this"), findsNothing);

    final hidden = ProviderContainer();
    addTearDown(hidden.dispose);
    final base = hidden.read(clientRecordProvider);
    hidden.read(clientRecordProvider.notifier).update(
          (_) => ClientRecord(
            id: base.id,
            nutrition: NutritionPlan(
              guidelines: "Only the coach sees this.",
              trainingTargets: base.nutrition!.trainingTargets,
              restTargets: base.nutrition!.restTargets,
            ),
          ),
        );
    await tester.pumpWidget(UncontrolledProviderScope(
      container: hidden,
      child: const MaterialApp(home: Scaffold(body: NutritionTab())),
    ));
    await tester.pump();
    expect(find.byKey(const Key("program-tips")), findsNothing);
    expect(find.text("Only the coach sees this."), findsNothing);
  });

  testWidgets("the coach fields are separate, and guidelines are not copied into tips", (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const day = ProgramDay(id: "d1", title: "Push");
    await tester.pumpWidget(ProviderScope(
      key: const Key("workout-builder-scope"),
      overrides: [
        trainerClientRecordsProvider.overrideWith(() => _Records({
          "alex": const ClientRecord(
            id: "alex",
            programDays: [day],
            savedPrograms: [
              SavedProgram(
                id: "p1",
                name: "Push",
                status: "active",
                programDays: [day],
                tips: "Rest fully.",
              ),
            ],
          ),
        })),
      ],
      child: const MaterialApp(home: Scaffold(body: ProgramBuilderScreen(clientId: "alex"))),
    ));
    await tester.pump();
    expect(find.text("TIPS FOR CLIENT"), findsOneWidget);
    expect(find.text("Tips, tricks and hints your client will see."), findsOneWidget);
    final tips = tester.widget<TextField>(find.byKey(const Key("tips-for-client")));
    expect(tips.controller?.text, "Rest fully.");

    await tester.pumpWidget(const ProviderScope(
      key: Key("nutrition-builder-scope"),
      child: MaterialApp(
        home: Scaffold(
          body: NutritionBuilderScreen(
            existing: NutritionPlan(
              guidelines: "Only the coach sees this.",
              tips: "Drink water with every meal.",
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key("tips-for-client")));
    await tester.pump();
    expect(find.text("TIPS FOR CLIENT"), findsOneWidget);
    expect(find.text("Tips, tricks and hints your client will see."), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(const Key("tips-for-client"))).controller?.text,
      "Drink water with every meal.",
    );
    await tester.ensureVisible(find.byKey(const Key("guidelines-notes")));
    await tester.pump();
    final guidelines = tester.widget<TextField>(find.byKey(const Key("guidelines-notes")));
    expect(guidelines.controller?.text, "Only the coach sees this.");
    expect(guidelines.decoration?.hintText, contains("Only you see this"));
    expect(find.text("Only you see this."), findsOneWidget);

    await tester.pumpWidget(const ProviderScope(
      key: Key("nutrition-builder-empty-tips"),
      child: MaterialApp(
        home: Scaffold(
          body: NutritionBuilderScreen(
            existing: NutritionPlan(guidelines: "Only the coach sees this."),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key("tips-for-client")));
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byKey(const Key("tips-for-client"))).controller?.text,
      isEmpty,
    );
  });
}

class _Records extends TrainerClientRecordsNotifier {
  _Records(this.data);
  final Map<String, ClientRecord> data;
  @override
  Map<String, ClientRecord> build() => data;
}
