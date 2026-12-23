import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";

import "package:onefitness/core/motion/sheet_chrome.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/exercise_def.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/trainer/programs/exercise_picker_sheet.dart";
import "package:onefitness/features/trainer/programs/meal_picker_sheet.dart";
import "package:onefitness/features/trainer/schedule/client_search_picker.dart";

const _keyboard = 336.0;
const _phone = Size(390, 844);
const _statusBar = 59.0;

void main() {
  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets("Pick an Exercise keeps several options above the keyboard and is not full screen", (tester) async {
    await _openExercisePicker(tester);
    await _openKeyboard(tester);

    expect(find.text("PICK AN EXERCISE"), findsOneWidget);
    expect(find.text("Search…"), findsOneWidget);

    final screen = _screen(tester);
    final sheet = tester.getRect(_sheetMaterial());
    expect(sheet.height, lessThan(screen.height), reason: "sheet must not be full-screen");
    expect(sheet.height, lessThanOrEqualTo(screen.height * 0.88 + 1.5));
    expect(sheet.top, greaterThanOrEqualTo(screen.paddingTop + kSheetTopGap - 0.5), reason: "sheet stays below the status bar");
    expect(sheet.bottom, closeTo(screen.height, 1.5));

    final visible = _visibleOptionsAboveKeyboard(tester, const [
      "Back Squat",
      "Bench Press",
      "Deadlift",
      "Overhead Press",
      "Barbell Row",
    ]);
    expect(visible, greaterThanOrEqualTo(2), reason: "multiple exercises must stay visible above the keyboard");

    final title = tester.getRect(find.text("PICK AN EXERCISE"));
    expect(title.top - sheet.top, lessThan(90), reason: "no wasted dead space above the title when the keyboard is up");
  });

  testWidgets("dragging the Pick an Exercise list dismisses the keyboard", (tester) async {
    await _openExercisePicker(tester);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(_searchHasFocus(tester), isTrue);

    await _openKeyboard(tester);
    await tester.drag(_verticalList(), const Offset(0, -140));
    await tester.pump();
    expect(_searchHasFocus(tester), isFalse);
  });

  testWidgets("Pick a Meal keeps options above the keyboard and dismisses on drag", (tester) async {
    await _setPhone(tester);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          builder: _reduceMotion,
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () => showMealPickerSheet(context, "breakfast"),
                  child: const Text("Open meals"),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text("Open meals"));
    await tester.pumpAndSettle();
    expect(find.text("PICK A MEAL"), findsOneWidget);

    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(_searchHasFocus(tester), isTrue);
    await _openKeyboard(tester);

    final screen = _screen(tester);
    final sheet = tester.getRect(_sheetMaterial());
    expect(sheet.height, lessThan(screen.height));
    expect(sheet.top, greaterThanOrEqualTo(screen.paddingTop + kSheetTopGap - 0.5));

    final mealList = _verticalList();
    final listRect = tester.getRect(mealList);
    expect(listRect.top, lessThan(screen.height - _keyboard), reason: "meal list starts above the keyboard");
    expect(listRect.bottom, greaterThan(listRect.top + 40));
    expect(listRect.bottom, lessThanOrEqualTo(screen.height - _keyboard + 1.5), reason: "meal options stay above the keyboard");

    await tester.drag(mealList, const Offset(0, -140));
    await tester.pump();
    expect(_searchHasFocus(tester), isFalse);
  });

  testWidgets("client search picker dismisses the keyboard when the list is dragged", (tester) async {
    await _setPhone(tester);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          builder: _reduceMotion,
          home: Scaffold(
            body: ClientSearchPicker(
              roster: const [
                ClientInfo(id: "c1", name: "Alex Rivera"),
                ClientInfo(id: "c2", name: "Sam Patel"),
                ClientInfo(id: "c3", name: "Blair Chen"),
                ClientInfo(id: "c4", name: "Casey Nguyen"),
              ],
              onSelect: (_) {},
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(_searchHasFocus(tester), isTrue);
    await tester.drag(find.byType(ListView), const Offset(0, -80));
    await tester.pump();
    expect(_searchHasFocus(tester), isFalse);
    expect(find.text("Alex Rivera"), findsOneWidget);
  });
}

Future<void> _openExercisePicker(WidgetTester tester) async {
  await _setPhone(tester);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        exerciseCatalogProvider.overrideWith(() => _Catalog(const [
              ExerciseDef(id: "squat", name: "Back Squat", movementPattern: "Squat", primaryMuscle: "Quads"),
              ExerciseDef(id: "bench", name: "Bench Press", movementPattern: "Push", primaryMuscle: "Chest"),
              ExerciseDef(id: "dead", name: "Deadlift", movementPattern: "Hinge", primaryMuscle: "Hamstrings"),
              ExerciseDef(id: "ohp", name: "Overhead Press", movementPattern: "Push", primaryMuscle: "Shoulders"),
              ExerciseDef(id: "row", name: "Barbell Row", movementPattern: "Pull", primaryMuscle: "Back"),
              ExerciseDef(id: "curl", name: "Barbell Curl", movementPattern: "Isolation", primaryMuscle: "Biceps"),
            ])),
      ],
      child: MaterialApp(
        builder: _reduceMotion,
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showExercisePickerSheet(context),
                child: const Text("Open exercises"),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text("Open exercises"));
  await tester.pumpAndSettle();
}

Future<void> _openKeyboard(WidgetTester tester) async {
  tester.view.viewInsets = const FakeViewPadding(bottom: _keyboard);
  addTearDown(tester.view.resetViewInsets);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

int _visibleOptionsAboveKeyboard(WidgetTester tester, List<String> names) {
  final limit = _screen(tester).height - _keyboard;
  var count = 0;
  for (final name in names) {
    final finder = find.text(name);
    if (finder.evaluate().isEmpty) continue;
    final rect = tester.getRect(finder);
    if (rect.top >= 0 && rect.bottom <= limit + 1 && rect.height > 0) {
      count++;
    }
  }
  return count;
}

bool _searchHasFocus(WidgetTester tester) {
  final editable = tester.state<EditableTextState>(find.byType(EditableText).first);
  return editable.widget.focusNode.hasFocus;
}

Finder _verticalList() {
  return find.byWidgetPredicate(
    (widget) => widget is ListView && widget.scrollDirection == Axis.vertical,
  );
}

class _Screen {
  const _Screen({required this.height, required this.paddingTop});
  final double height;
  final double paddingTop;
}

_Screen _screen(WidgetTester tester) {
  final size = tester.view.physicalSize / tester.view.devicePixelRatio;
  final paddingTop = tester.view.padding.top / tester.view.devicePixelRatio;
  return _Screen(height: size.height, paddingTop: paddingTop);
}

Finder _sheetMaterial() {
  return find.byWidgetPredicate(
    (widget) => widget is Material && widget.borderRadius == const BorderRadius.vertical(top: Radius.circular(16)),
  );
}

Future<void> _setPhone(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = _phone;
  tester.view.padding = const FakeViewPadding(top: _statusBar, bottom: 34);
  addTearDown(tester.view.reset);
}

Widget _reduceMotion(BuildContext context, Widget? child) {
  return MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: true),
    child: child!,
  );
}

class _Catalog extends ExerciseCatalogNotifier {
  _Catalog(this.items);
  final List<ExerciseDef> items;
  @override
  List<ExerciseDef> build() => items;
}
