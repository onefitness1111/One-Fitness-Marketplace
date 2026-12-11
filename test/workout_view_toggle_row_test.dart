import "package:flutter/material.dart";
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

/// Narrow phones the live row has to fit: iPhone SE width, plus a 320-wide
/// surface the rest of the logger already claims.
const _widths = [375.0, 320.0];

void main() {
  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
  });

  for (final width in _widths) {
    for (final loggedBy in ["client", "coach"]) {
      testWidgets(
        "view toggle shares the End workout row at ${width.toInt()} for $loggedBy",
        (tester) async {
          await _open(tester, width: width, loggedBy: loggedBy, liveSync: true);
          _expectSharedRow(tester, width: width);

          await tester.tap(find.text("Full list"));
          await tester.pump();
          _swallowLiveSync(tester);
          expect(find.text("EXERCISE 1 OF 1"), findsNothing);
          _expectSharedRow(tester, width: width);

          await tester.tap(find.text("One at a time"));
          await tester.pump();
          _swallowLiveSync(tester);
          expect(find.text("EXERCISE 1 OF 1"), findsOneWidget);
          _expectSharedRow(tester, width: width);
        },
      );
    }
  }

  testWidgets("without End workout the toggle stays under the legend", (tester) async {
    await _open(tester, width: 375, loggedBy: "client", liveSync: false);
    expect(find.text("End workout"), findsNothing);
    expect(find.text("One at a time"), findsOneWidget);
    final legend = tester.getRect(find.byKey(const Key("weight-legend")));
    final toggle = tester.getRect(find.text("One at a time"));
    expect(legend.bottom, lessThan(toggle.top));
  });
}

Future<void> _open(
  WidgetTester tester, {
  required double width,
  required String loggedBy,
  required bool liveSync,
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
            key: ValueKey("$loggedBy-$width-$liveSync"),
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
                      title: "Upper Push — Chest Priority & Arms",
                      exercises: const [
                        ExercisePrescription(id: "e1", name: "Dumbbell incline bench press", sets: 3, reps: 8),
                      ],
                    ),
                  ],
                ),
              ],
            ),
            loggedBy: loggedBy,
            loggedByName: loggedBy == "client" ? "Alex" : "Coach",
            liveSync: liveSync,
            offerBoxingTimer: false,
            logStore: LiveLogStore(),
            onSave: (_) async {},
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  _swallowLiveSync(tester);
}

void _expectSharedRow(WidgetTester tester, {required double width}) {
  _swallowLiveSync(tester);
  expect(find.text("One at a time"), findsOneWidget);
  expect(find.text("Full list"), findsOneWidget);
  expect(find.text("End workout"), findsOneWidget);

  final one = tester.getRect(find.text("One at a time"));
  final full = tester.getRect(find.text("Full list"));
  final end = tester.getRect(find.text("End workout"));

  expect(one.left, greaterThanOrEqualTo(0));
  expect(one.right, lessThan(full.left), reason: "toggle buttons stacked");
  expect((one.center.dy - full.center.dy).abs(), lessThan(2), reason: "toggle buttons are not on one line");
  expect(full.right, lessThan(end.left), reason: "End workout is not to the right of the toggle");
  expect(end.right, lessThanOrEqualTo(width + 0.5));
  expect(one.center.dy, inInclusiveRange(end.top - 4, end.bottom + 4));

  final legend = tester.getRect(find.byKey(const Key("weight-legend")));
  expect(one.bottom, lessThan(legend.top), reason: "the old toggle row is still under the legend");
}

/// Opening a live logger talks to Supabase, which these widget tests do not
/// start. Layout is what this file checks; a missing client is not a failure.
void _swallowLiveSync(WidgetTester tester) {
  Object? error = tester.takeException();
  while (error != null) {
    final text = error.toString();
    final live = text.contains("Supabase") || text.contains("supabase") || text.contains("initialize the supabase");
    expect(live, isTrue, reason: "unexpected error: $error");
    error = tester.takeException();
  }
}
