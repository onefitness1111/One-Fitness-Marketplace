import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/widgets/slide_to_confirm_tile.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/exercise_def.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/workout_log.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/client/plans/exercise_set_grid.dart";
import "package:shared_preferences/shared_preferences.dart";

const _note =
    "For this session only. Changing the program needs approval by a lead coach.";
const _hint = "Swipe right: same as last set · Swipe left: swap";

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test("a short slide does not confirm, and a full slide or fling does", () {
    const width = 400.0;
    expect(slideConfirmDirection(offset: 80, velocity: 0, width: width), 0);
    expect(slideConfirmDirection(offset: -120, velocity: 0, width: width), 0);
    expect(
      slideConfirmDirection(offset: width * 0.95, velocity: 0, width: width),
      1,
    );
    expect(
      slideConfirmDirection(offset: -width * 0.95, velocity: 0, width: width),
      -1,
    );
    // 200px in, flinging hard enough to cover the rest of the 360px line.
    expect(slideConfirmDirection(offset: 200, velocity: 1200, width: width), 1);
    expect(
      slideConfirmDirection(offset: -200, velocity: -1200, width: width),
      -1,
    );
    expect(slideConfirmDirection(offset: 40, velocity: 200, width: 800), 0);
  });

  testWidgets("releasing a short right swipe does nothing", (tester) async {
    final changes = <String>[];
    await _show(tester, _grid(changes: changes));
    await _typeSet(tester, set: 1, reps: "8", weight: "100");
    changes.clear();

    final name = find.text("Bench Press");
    final gesture = await tester.startGesture(tester.getCenter(name));
    await gesture.moveBy(
      const Offset(140, 0),
      timeStamp: const Duration(milliseconds: 250),
    );
    await tester.pump();
    expect(find.text("Same as last set"), findsOneWidget);
    expect(find.byKey(const Key("slide-confirm-bar")), findsOneWidget);

    await gesture.up(timeStamp: const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text("Same as last set"), findsNothing);
    expect(_field(tester, 2, reps: true), "");
    expect(_field(tester, 2, reps: false), "");
    expect(changes, isEmpty);
    expect(find.text("Swap"), findsNothing);
    expect(find.text("Same as last time"), findsNothing);
  });

  testWidgets(
    "a full right swipe fills only the next set from the previous one",
    (tester) async {
      final changes = <String>[];
      await _show(tester, _grid(changes: changes));
      await _typeSet(tester, set: 1, reps: "8", weight: "100");
      changes.clear();

      await _fullSwipe(tester, find.text("Bench Press"), 1);
      expect(_field(tester, 1, reps: true), "8");
      expect(_field(tester, 2, reps: true), "8");
      expect(_field(tester, 2, reps: false), "100");
      expect(_field(tester, 3, reps: true), "");
      expect(_field(tester, 3, reps: false), "");
      expect(changes, ["2|reps|8", "2|weight|100.0"]);

      await _typeSet(tester, set: 2, reps: "15", weight: "110");
      changes.clear();
      await _fullSwipe(tester, find.text("Bench Press"), 1);
      expect(_field(tester, 3, reps: true), "15");
      expect(_field(tester, 3, reps: false), "110");
      expect(_field(tester, 1, reps: true), "8");
      expect(changes, ["3|reps|15", "3|weight|110.0"]);
    },
  );

  testWidgets("a bodyweight set copies the reps and leaves the weight blank", (
    tester,
  ) async {
    final changes = <String>[];
    await _show(tester, _grid(changes: changes));
    await _typeSet(tester, set: 1, reps: "12", weight: "");
    changes.clear();

    await _fullSwipe(tester, find.text("Bench Press"), 1);
    expect(_field(tester, 2, reps: true), "12");
    expect(_field(tester, 2, reps: false), "");
    expect(_field(tester, 3, reps: true), "");
    expect(changes, ["2|reps|12"]);
  });

  testWidgets("set 1 falls back to the last finished workout", (tester) async {
    final changes = <String>[];
    await _show(
      tester,
      _grid(changes: changes, client: _withHistory(reps: 10, weight: 45)),
    );
    await _typeSet(tester, set: 2, reps: "6", weight: "20");
    changes.clear();

    await _fullSwipe(tester, find.text("Bench Press"), 1);
    expect(_field(tester, 1, reps: true), "10");
    expect(_field(tester, 1, reps: false), "45");
    expect(_field(tester, 2, reps: true), "6");
    expect(_field(tester, 2, reps: false), "20");
    expect(changes, ["1|reps|10", "1|weight|45.0"]);
  });

  testWidgets("set 1 with no history asks for a first set", (tester) async {
    final changes = <String>[];
    await _show(tester, _grid(changes: changes));
    await _fullSwipe(tester, find.text("Bench Press"), 1);
    expect(
      find.text("Log your first set, then swipe to repeat it."),
      findsOneWidget,
    );
    expect(_field(tester, 1, reps: true), "");
    expect(changes, isEmpty);
  });

  testWidgets(
    "a full right swipe on a finished exercise says every set is logged",
    (tester) async {
      final changes = <String>[];
      await _show(tester, _grid(changes: changes));
      await _typeSet(tester, set: 1, reps: "8", weight: "100");
      await _typeSet(tester, set: 2, reps: "8", weight: "100");
      await _typeSet(tester, set: 3, reps: "7", weight: "90");
      changes.clear();

      await _fullSwipe(tester, find.text("Bench Press"), 1);
      expect(find.text("All sets are logged."), findsOneWidget);
      expect(_field(tester, 1, reps: true), "8");
      expect(_field(tester, 3, reps: true), "7");
      expect(_field(tester, 3, reps: false), "90");
      expect(changes, isEmpty);
    },
  );

  testWidgets("a drag that starts in a focused set box does not swipe", (
    tester,
  ) async {
    final changes = <String>[];
    await _show(
      tester,
      _grid(changes: changes, client: _withHistory(reps: 10, weight: 45)),
    );
    await tester.tap(find.byType(TextField).first);
    await tester.pump();

    final tile = tester.getRect(find.byType(SlideToConfirmTile));
    final field = tester.getCenter(find.byType(TextField).first);
    final gesture = await tester.startGesture(field);
    await gesture.moveTo(
      Offset(tile.right - 6, field.dy),
      timeStamp: const Duration(milliseconds: 280),
    );
    await gesture.up(timeStamp: const Duration(milliseconds: 420));
    await tester.pumpAndSettle();
    expect(_field(tester, 1, reps: true), "");
    expect(changes, isEmpty);
    expect(
      find.text("Log your first set, then swipe to repeat it."),
      findsNothing,
    );
  });

  testWidgets("a vertical drag scrolls the workout and does not fill a set", (
    tester,
  ) async {
    final changes = <String>[];
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await _show(
      tester,
      _host(
        ListView(
          controller: scroll,
          children: [
            _tile(changes: changes, client: _withHistory(reps: 10, weight: 45)),
            const SizedBox(height: 1600),
          ],
        ),
      ),
    );
    await tester.drag(find.text("Bench Press"), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(40));
    expect(_field(tester, 1, reps: true), "");
    expect(changes, isEmpty);
  });

  testWidgets(
    "a full left swipe opens the library on this muscle and can leave it",
    (tester) async {
      ExerciseDef? picked;
      await _show(
        tester,
        _grid(
          changes: [],
          catalog: const [
            ExerciseDef(
              id: "ex-bench",
              name: "Bench Press",
              movementPattern: "Push",
              primaryMuscle: "Chest",
            ),
            ExerciseDef(
              id: "ex-incline",
              name: "Incline Press",
              movementPattern: "Push",
              primaryMuscle: "Chest",
            ),
            ExerciseDef(
              id: "ex-row",
              name: "Seated Row",
              movementPattern: "Pull",
              primaryMuscle: "Back",
            ),
          ],
          onSwap: (exercise) => picked = exercise,
        ),
      );

      await _fullSwipe(tester, find.text("SET 3"), -1);
      expect(find.text(_note), findsOneWidget);
      expect(find.textContaining("Same muscles"), findsNothing);
      expect(find.text("Incline Press"), findsOneWidget);
      expect(find.text("Seated Row"), findsNothing);
      expect(find.text("Bench Press"), findsOneWidget);

      await tester.tap(find.text("Back"));
      await tester.pumpAndSettle();
      expect(find.text("Seated Row"), findsOneWidget);
      expect(find.text("Incline Press"), findsNothing);

      await tester.tap(find.text("All"));
      await tester.pumpAndSettle();
      expect(find.text("Incline Press"), findsOneWidget);
      expect(find.text("Seated Row"), findsOneWidget);
      expect(find.text("Bench Press"), findsOneWidget);

      await tester.tap(find.text("Seated Row"));
      await tester.pumpAndSettle();
      expect(picked?.id, "ex-row");
      expect(picked?.name, "Seated Row");
      expect(picked?.primaryMuscle, "Back");
    },
  );

  testWidgets("the swipe hint is shown on the first tile once", (tester) async {
    await _show(tester, _grid(changes: [], hint: true));
    await tester.pump();
    await tester.pump();
    expect(find.text(_hint), findsOneWidget);

    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pump();

    await _show(tester, _grid(changes: [], hint: true));
    await tester.pump();
    await tester.pump();
    expect(find.text(_hint), findsNothing);
  });

  testWidgets("removing a partly swiped tile throws nothing", (tester) async {
    var confirmed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SlideToConfirmTile(
            right: SlideConfirmAction(
              label: "Same as last set",
              colorFor: sameSetSlideColor,
              onConfirmed: () => confirmed++,
            ),
            child: const SizedBox(
              height: 72,
              width: double.infinity,
              child: Text("Bench Press"),
            ),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.text("Bench Press")),
    );
    await gesture.moveBy(
      const Offset(120, 0),
      timeStamp: const Duration(milliseconds: 200),
    );
    await tester.pump();
    await gesture.up(timeStamp: const Duration(milliseconds: 280));
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    expect(confirmed, 0);
  });
}

Future<void> _fullSwipe(
  WidgetTester tester,
  Finder target,
  int direction,
) async {
  final tile = tester.getRect(find.byType(SlideToConfirmTile));
  final anchor = tester.getCenter(target);
  final start = direction > 0 ? anchor : Offset(tile.right - 36, anchor.dy);
  final endX = direction > 0 ? tile.right - 8 : tile.left + 8;
  final gesture = await tester.startGesture(start);
  await gesture.moveBy(
    Offset(endX - start.dx, 0),
    timeStamp: const Duration(milliseconds: 280),
  );
  await tester.pump();
  await gesture.up(timeStamp: const Duration(milliseconds: 420));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _show(WidgetTester tester, Widget page) async {
  _phone(tester);
  await tester.pumpWidget(page);
}

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(420, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _typeSet(
  WidgetTester tester, {
  required int set,
  required String reps,
  required String weight,
}) async {
  await tester.enterText(find.byType(TextField).at(set - 1), reps);
  await tester.pump();
  if (weight.isNotEmpty) {
    await tester.enterText(find.byType(TextField).at(3 + set - 1), weight);
    await tester.pump();
  }
}

String _field(WidgetTester tester, int set, {required bool reps}) {
  final index = reps ? set - 1 : 3 + set - 1;
  return tester
      .widget<TextField>(find.byType(TextField).at(index))
      .controller!
      .text;
}

Widget _grid({
  required List<String> changes,
  ClientRecord? client,
  List<ExerciseDef>? catalog,
  void Function(ExerciseDef exercise)? onSwap,
  bool hint = false,
}) {
  return _host(
    SingleChildScrollView(
      child: _tile(
        changes: changes,
        client: client,
        onSwap: onSwap,
        hint: hint,
      ),
    ),
    catalog: catalog,
  );
}

Widget _host(Widget body, {List<ExerciseDef>? catalog}) {
  return ProviderScope(
    overrides: [
      if (catalog != null)
        exerciseCatalogProvider.overrideWith(() => _Catalog(catalog)),
    ],
    child: MaterialApp(home: Scaffold(body: body)),
  );
}

ExerciseSetGrid _tile({
  required List<String> changes,
  ClientRecord? client,
  void Function(ExerciseDef exercise)? onSwap,
  bool hint = false,
}) {
  return ExerciseSetGrid(
    exercise: const ExercisePrescription(
      id: "slot",
      exerciseId: "ex-bench",
      name: "Bench Press",
      group: "Chest",
      sets: 3,
      reps: 8,
    ),
    client: client ?? const ClientRecord(id: "c"),
    sessionData: const {},
    onSetChange: (name, set, field, value) => changes.add("$set|$field|$value"),
    onSwap: onSwap ?? (_) {},
    showSwipeHint: hint,
    dayId: "day",
  );
}

ClientRecord _withHistory({required int reps, required double weight}) {
  return ClientRecord(
    id: "c",
    workoutLogs: [
      WorkoutLogEntry(
        id: "log",
        date: "2026-11-02",
        programId: "p",
        programName: "Program",
        dayId: "day",
        dayTitle: "Day",
        exercises: [
          LoggedExercise(
            name: "Bench Press",
            sets: [
              LoggedSet(
                setNum: 1,
                completed: true,
                completedReps: reps,
                completedWeight: weight,
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

class _Catalog extends ExerciseCatalogNotifier {
  _Catalog(this.items);
  final List<ExerciseDef> items;
  @override
  List<ExerciseDef> build() => items;
}
