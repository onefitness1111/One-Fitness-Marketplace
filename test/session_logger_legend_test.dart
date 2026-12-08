import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/live_log/live_log_store.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/features/shared/session_logger_view.dart";
import "package:shared_preferences/shared_preferences.dart";

/// The four color keys above One at a time / Full list.
const _labels = [
  "Hit target reps",
  "Weight PR",
  "Same weight",
  "Weight dropped",
];

void main() {
  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
  });

  for (final width in [320.0, 390.0]) {
    testWidgets(
      "weight legend stays on one line at ${width.toInt()} for client and coach",
      (tester) async {
        for (final loggedBy in ["client", "coach"]) {
          await _open(tester, width: width, loggedBy: loggedBy);
          _expectOneLine(tester, width: width, loggedBy: loggedBy);
        }
      },
    );
  }

  testWidgets("weight legend keeps its full size when there is room", (tester) async {
    await _open(tester, width: 800, loggedBy: "client");
    final fitted = tester.renderObject<RenderFittedBox>(find.byKey(const Key("weight-legend")));
    final child = fitted.child!;
    expect(child.size.width, lessThanOrEqualTo(fitted.size.width + 0.01));
    expect(fitted.size.height, closeTo(child.size.height, 0.01));
    _expectOneLine(tester, width: 800, loggedBy: "client");
  });
}

Future<void> _open(
  WidgetTester tester, {
  required double width,
  required String loggedBy,
}) async {
  tester.view.physicalSize = Size(width, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        builder: (context, child) {
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          );
        },
        home: Scaffold(
          backgroundColor: AppColors.bg,
          body: SessionLoggerView(
            key: ValueKey("$loggedBy-$width"),
            initialDayId: "day",
            client: ClientRecord(
              id: "person",
              savedPrograms: [
                SavedProgram(
                  id: "prog",
                  name: "Strength",
                  status: "active",
                  programDays: [
                    ProgramDay(
                      id: "day",
                      title: "Push",
                      exercises: const [
                        ExercisePrescription(id: "e1", name: "Bench Press", sets: 3, reps: 8),
                      ],
                    ),
                  ],
                ),
              ],
            ),
            loggedBy: loggedBy,
            loggedByName: loggedBy == "client" ? "Alex" : "Coach",
            liveSync: false,
            offerBoxingTimer: false,
            logStore: LiveLogStore(),
            onSave: (_) async {},
          ),
        ),
      ),
    ),
  );
  // The day list paints first. The requested day opens on the next frame.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void _expectOneLine(WidgetTester tester, {required double width, required String loggedBy}) {
  expect(_errors(tester), isEmpty, reason: "$loggedBy logger overflowed at $width");
  expect(find.text("One at a time"), findsOneWidget);
  expect(find.text("Full list"), findsOneWidget);

  final rects = <Rect>[];
  for (final label in _labels) {
    final found = find.text(label);
    expect(found, findsOneWidget, reason: "$label missing for $loggedBy at $width");
    final text = tester.widget<Text>(found);
    expect(text.style?.fontSize, 10);
    expect(text.style?.color, AppColors.mute);
    expect(text.maxLines, isNull);
    final rect = tester.getRect(found);
    expect(rect.left, greaterThanOrEqualTo(0), reason: "$label clipped on the left");
    expect(rect.right, lessThanOrEqualTo(width + 0.5), reason: "$label clipped at $width");
    rects.add(rect);
  }

  for (final rect in rects) {
    expect(
      (rect.top - rects.first.top).abs(),
      lessThan(1),
      reason: "$loggedBy legend wrapped at $width: $rects",
    );
    expect((rect.height - rects.first.height).abs(), lessThan(1));
  }
  for (var i = 0; i < rects.length - 1; i++) {
    expect(rects[i].right, lessThan(rects[i + 1].left));
  }

  final legend = tester.getRect(find.byKey(const Key("weight-legend")));
  expect(legend.left, greaterThanOrEqualTo(0));
  expect(legend.right, lessThanOrEqualTo(width + 0.5));
  expect(legend.height, lessThan(rects.first.height * 1.8));
  expect(legend.bottom, lessThan(tester.getRect(find.text("One at a time")).top));

  expect(_swatch(tester, "Hit target reps"), AppColors.grn);
  expect(_swatch(tester, "Weight PR"), AppColors.statusGreen);
  expect(_swatch(tester, "Same weight"), AppColors.mute);
  expect(_swatch(tester, "Weight dropped"), AppColors.danger);
}

Color _swatch(WidgetTester tester, String label) {
  final row = find.ancestor(of: find.text(label), matching: find.byType(Row)).first;
  final box = tester.widget<Container>(find.descendant(of: row, matching: find.byType(Container)));
  return (box.decoration! as BoxDecoration).color!;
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
