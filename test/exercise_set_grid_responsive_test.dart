import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/weight_logging_prefs.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/features/client/plans/exercise_set_grid.dart";
import "package:shared_preferences/shared_preferences.dart";

const _labels = ["Target reps", "Reps Cmpl.", "Last Wt (lbs)", "Wt (lbs)"];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
    WeightLoggingStore.instance.debugReset();
  });

  for (final width in [375.0, 390.0]) {
    testWidgets(
      "4-set exercise fits ${width.toInt()}px with pinned labels and no overflow",
      (tester) async {
        await _pumpGrid(tester, width: width, sets: 4, reps: 10, weight: "70");

        expect(_errors(tester), isEmpty, reason: "4-set grid overflowed at $width");
        for (final n in [1, 2, 3, 4]) {
          _expectOnScreen(tester, find.text("SET $n"), width, "SET $n");
        }
        for (final label in _labels) {
          _expectOnScreen(tester, find.text(label), width, label);
        }
        expect(find.text("Sugg. 70"), findsWidgets);
        expect(find.byKey(const Key("exercise-set-columns-scroll")), findsNothing);
      },
    );
  }

  for (final width in [375.0, 390.0]) {
    testWidgets(
      "6-set exercise on ${width.toInt()}px keeps labels pinned while SET 6 scrolls in",
      (tester) async {
        await _pumpGrid(tester, width: width, sets: 6, reps: 8, weight: "135");

        expect(_errors(tester), isEmpty, reason: "6-set grid overflowed at $width");
        expect(find.byKey(const Key("exercise-set-columns-scroll")), findsOneWidget);

        final targetBefore = tester.getTopLeft(find.text("Target reps"));
        final weightBefore = tester.getTopLeft(find.text("Wt (lbs)"));
        expect(targetBefore.dx, greaterThanOrEqualTo(0));
        expect(weightBefore.dx, greaterThanOrEqualTo(0));

        final set6 = find.text("SET 6");
        expect(set6, findsOneWidget);
        expect(
          tester.getRect(set6).left,
          greaterThan(width - 8),
          reason: "SET 6 should start off the right edge before scrolling",
        );

        final scrollView = tester.widget<SingleChildScrollView>(
          find.byKey(const Key("exercise-set-columns-scroll")),
        );
        final controller = scrollView.controller!;
        controller.jumpTo(controller.position.maxScrollExtent);
        await tester.pumpAndSettle();

        expect(_errors(tester), isEmpty, reason: "scrolling 6 sets overflowed at $width");
        _expectOnScreen(tester, find.text("SET 6"), width, "SET 6");

        final targetAfter = tester.getTopLeft(find.text("Target reps"));
        final weightAfter = tester.getTopLeft(find.text("Wt (lbs)"));
        expect(targetAfter.dx, closeTo(targetBefore.dx, 0.5));
        expect(weightAfter.dx, closeTo(weightBefore.dx, 0.5));
        expect(targetAfter.dx, greaterThanOrEqualTo(0));
        expect(weightAfter.dx, greaterThanOrEqualTo(0));
        for (final label in _labels) {
          _expectOnScreen(tester, find.text(label), width, label);
        }
      },
    );
  }

  testWidgets("4-set exercise still fits a 375px logger with 18px side padding", (tester) async {
    tester.view.physicalSize = const Size(375, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
              child: ExerciseSetGrid(
                exercise: const ExercisePrescription(
                  id: "db",
                  name: "Dumbbell bench press",
                  sets: 4,
                  reps: 10,
                  weight: "135",
                ),
                client: const ClientRecord(id: "alex"),
                sessionData: const {},
                onSetChange: (_, _, _, _) {},
                dayId: "day",
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(_errors(tester), isEmpty, reason: "padded 4-set grid overflowed at 375");
    for (final n in [1, 2, 3, 4]) {
      _expectOnScreen(tester, find.text("SET $n"), 375, "SET $n");
    }
    for (final label in _labels) {
      _expectOnScreen(tester, find.text(label), 375, label);
    }
    expect(find.text("Sugg. 135"), findsWidgets);
  });

  testWidgets("PR badge keeps the Wt label centered on the weight boxes", (tester) async {
    await _pumpGrid(
      tester,
      width: 375,
      sets: 4,
      reps: 10,
      weight: "70",
      showsPr: (n) => n == 2,
    );

    expect(_errors(tester), isEmpty);
    expect(find.text("PR"), findsOneWidget);

    final label = tester.getRect(find.text("Wt (lbs)"));
    final fields = find.byType(TextField);
    // Four reps fields, then four weight fields.
    final weightBox = tester.getRect(fields.at(5));
    expect(
      (label.center.dy - weightBox.center.dy).abs(),
      lessThan(3),
      reason: "Wt label drifted from the weight boxes when a PR badge is showing",
    );
    for (var i = 4; i < 8; i++) {
      final box = tester.getRect(fields.at(i));
      expect((box.center.dy - weightBox.center.dy).abs(), lessThan(1));
    }
  });

  testWidgets("1-set and 2-set columns stay capped instead of stretching wide", (tester) async {
    await _pumpGrid(tester, width: 430, sets: 1, reps: 5, id: "one");
    expect(_errors(tester), isEmpty);
    final one = tester.getSize(find.byKey(const Key("exercise-set-col-1")));
    expect(one.width, lessThanOrEqualTo(86.5));

    await _pumpGrid(tester, width: 430, sets: 2, reps: 5, id: "two");
    expect(_errors(tester), isEmpty);
    final two = tester.getRect(find.byKey(const Key("exercise-set-header-2")));
    expect(two.right, lessThanOrEqualTo(430.5));
    expect(find.byKey(const Key("exercise-set-columns-scroll")), findsNothing);
  });

  testWidgets("logging a set and tapping last weight still work on a narrow phone", (tester) async {
    double? savedWeight;
    int? savedReps;
    await _pumpGrid(
      tester,
      width: 375,
      sets: 4,
      reps: 10,
      weight: "70",
      onSetChange: (_, _, field, value) {
        if (field == "weight") savedWeight = value as double?;
        if (field == "reps") savedReps = value as int?;
      },
    );

    await tester.enterText(find.byType(TextField).first, "10");
    await tester.pump();
    expect(savedReps, 10);

    await tester.enterText(find.byType(TextField).at(4), "70");
    await tester.pump();
    expect(savedWeight, 70);

    await tester.tap(find.text("Sugg. 70").first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text("Per hand: 35 lb"), findsOneWidget);
    expect(find.text("Exact pair"), findsOneWidget);
  });
}

Future<void> _pumpGrid(
  WidgetTester tester, {
  required double width,
  required int sets,
  String id = "db",
  int reps = 10,
  String? weight,
  bool Function(int setNum)? showsPr,
  void Function(String exerciseName, int setNum, String field, Object? value)? onSetChange,
}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: ExerciseSetGrid(
            exercise: ExercisePrescription(
              id: id,
              name: "Dumbbell bench press",
              sets: sets,
              reps: reps,
              weight: weight,
            ),
            client: const ClientRecord(id: "alex"),
            sessionData: const {},
            onSetChange: onSetChange ?? (_, _, _, _) {},
            dayId: "day",
            showsPr: showsPr,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void _expectOnScreen(WidgetTester tester, Finder finder, double width, String name) {
  expect(finder, findsOneWidget, reason: "$name missing");
  final rect = tester.getRect(finder);
  expect(rect.left, greaterThanOrEqualTo(-0.5), reason: "$name clipped on the left");
  expect(rect.right, lessThanOrEqualTo(width + 0.5), reason: "$name clipped on the right at $width");
  expect(rect.top, greaterThanOrEqualTo(-0.5), reason: "$name clipped on the top");
}

List<Object> _errors(WidgetTester tester) {
  final errors = <Object>[];
  Object? next = tester.takeException();
  while (next != null) {
    errors.add(next);
    next = tester.takeException();
  }
  return errors;
}
