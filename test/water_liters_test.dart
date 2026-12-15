import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/supabase/supabase_service.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/water_liters.dart";
import "package:onefitness/core/widgets/app_text_field.dart";
import "package:onefitness/core/widgets/mini_field.dart";
import "package:onefitness/data/models/nutrition_plan.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/features/client/plans/nutrition_tab.dart";
import "package:onefitness/features/trainer/programs/nutrition_builder_screen.dart";

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));

  test("plain numbers are liters, and known units convert to one decimal", () {
    expect(normalizeWaterLiters(null), isNull);
    expect(normalizeWaterLiters(""), "");
    expect(normalizeWaterLiters("   "), "");
    expect(normalizeWaterLiters("3"), "3");
    expect(normalizeWaterLiters("2.5"), "2.5");
    expect(normalizeWaterLiters("2.50"), "2.5");
    expect(normalizeWaterLiters("2.54"), "2.5");
    expect(normalizeWaterLiters("2.55"), "2.6");
    expect(normalizeWaterLiters("3.0"), "3");
    expect(normalizeWaterLiters("  3 L "), "3");
    expect(normalizeWaterLiters("2.5 liters"), "2.5");
    expect(normalizeWaterLiters("2.5l"), "2.5");

    expect(normalizeWaterLiters("100 oz"), "3");
    expect(normalizeWaterLiters("100oz"), "3");
    expect(normalizeWaterLiters("100 fl oz"), "3");
    expect(normalizeWaterLiters("100 fl. oz."), "3");
    expect(normalizeWaterLiters("8 oz"), "0.2");
    expect(normalizeWaterLiters("500 ml"), "0.5");
    expect(normalizeWaterLiters("1000 ml"), "1");
    expect(normalizeWaterLiters("1 gal"), "3.8");
    expect(normalizeWaterLiters("1 gallon"), "3.8");
    expect(normalizeWaterLiters("2 cups"), "0.5");
    expect(normalizeWaterLiters("1 cup"), "0.2");

    expect(normalizeWaterLiters("plenty"), "plenty");
    expect(normalizeWaterLiters("about 3"), "about 3");
    expect(normalizeWaterLiters("3 bottles"), "3 bottles");
    expect(normalizeWaterLiters("—"), "—");
    expect(() => normalizeWaterLiters("@@@"), returnsNormally);
  });

  test("the client label adds L only when the amount is liters", () {
    expect(formatWaterTarget(null), "—");
    expect(formatWaterTarget(""), "—");
    expect(formatWaterTarget("3"), "3 L");
    expect(formatWaterTarget("2.5"), "2.5 L");
    expect(formatWaterTarget("100 oz"), "3 L");
    expect(formatWaterTarget("500 ml"), "0.5 L");
    expect(formatWaterTarget("plenty"), "plenty");
    expect(formatWaterTarget("3 bottles"), "3 bottles");
  });

  test(
    "reading a saved plan converts water, and the next save keeps liters",
    () {
      final fromNumber = MacroTargets.fromJson({
        "water": 3,
        "calories": "2200",
      });
      expect(fromNumber.water, "3");
      expect(MacroTargets.fromJson({"water": 2.5}).water, "2.5");

      final plan = SupabaseService.nutritionPlanFromMap({
        "targets": {
          "training": {"calories": "2200", "water": "100 fl oz"},
          "rest": {"calories": "1800", "water": "plenty"},
        },
      });
      expect(plan, isNotNull);
      expect(plan!.trainingTargets.water, "3");
      expect(plan.restTargets.water, "plenty");
      expect(plan.trainingTargets.calories, "2200");

      final json = SupabaseService.nutritionPlanJson(plan);
      final targets = json["targets"] as Map;
      expect((targets["training"] as Map)["water"], "3");
      expect((targets["rest"] as Map)["water"], "plenty");
    },
  );

  testWidgets(
    "the coach water box is labeled in liters and uses a decimal pad",
    (tester) async {
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: NutritionBuilderScreen(
                existing: NutritionPlan(
                  trainingTargets: MacroTargets(
                    calories: "2200",
                    water: "100 oz",
                  ),
                  restTargets: MacroTargets(water: "2.5"),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text("Water (L)"), findsNWidgets(2));
      expect(find.text("Water"), findsNothing);
      final waters = tester
          .widgetList<MiniField>(find.byType(MiniField))
          .where((field) => field.label == "Water (L)")
          .toList();
      expect(waters.map((field) => field.value), ["3", "2.5"]);
      expect(waters.every((field) => field.kind == FieldKind.decimal), isTrue);

      final pads = tester
          .widgetList<TextField>(find.byType(TextField))
          .where(
            (field) =>
                field.controller?.text == "3" ||
                field.controller?.text == "2.5",
          );
      expect(pads, hasLength(2));
      for (final field in pads) {
        expect(
          field.keyboardType,
          const TextInputType.numberWithOptions(decimal: true),
        );
      }
      _expectNoMachineWords(tester);
    },
  );

  testWidgets(
    "the client H2O row shows liters, and odd text stays as written",
    (tester) async {
      tester.view.physicalSize = const Size(400, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: NutritionTab())),
        ),
      );
      await tester.pump();

      expect(find.text("H2O"), findsOneWidget);
      expect(find.text("128 L"), findsOneWidget);
      expect(find.text("128"), findsNothing);
      _expectNoMachineWords(tester);

      container
          .read(clientRecordProvider.notifier)
          .update(
            (record) => record.copyWith(
              nutrition: const NutritionPlan(
                trainingTargets: MacroTargets(
                  calories: "1800",
                  protein: "30",
                  carbs: "40",
                  fats: "30",
                  water: "500 ml",
                ),
                restTargets: MacroTargets(
                  calories: "1600",
                  protein: "30",
                  carbs: "40",
                  fats: "30",
                  water: "plenty",
                ),
              ),
            ),
          );
      await tester.pump();

      expect(find.text("H2O"), findsOneWidget);
      expect(find.text("0.5 L"), findsOneWidget);
      expect(find.text("500 ml"), findsNothing);

      await tester.ensureVisible(find.text("Rest Day"));
      await tester.tap(find.text("Rest Day"));
      await tester.pump();
      expect(find.text("plenty"), findsOneWidget);
      expect(find.text("plenty L"), findsNothing);
      expect(find.text("H2O"), findsOneWidget);
      _expectNoMachineWords(tester);
    },
  );
}

void _expectNoMachineWords(WidgetTester tester) {
  final banned = RegExp(r"\bai\b|generated|automatic", caseSensitive: false);
  for (final text in tester.widgetList<Text>(find.byType(Text))) {
    final data = text.data ?? text.textSpan?.toPlainText() ?? "";
    expect(banned.hasMatch(data), isFalse, reason: data);
  }
}
