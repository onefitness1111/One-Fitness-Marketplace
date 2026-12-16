import "package:flutter/foundation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "package:onefitness/core/live_log/live_log_store.dart";
import "package:onefitness/core/navigation/back_swipe.dart";
import "package:onefitness/core/navigation/local_back_stack.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/widgets/slide_to_confirm_tile.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/features/shared/session_logger_view.dart";
import "package:shared_preferences/shared_preferences.dart";

/// The trainer shell's right-swipe calls the same back handler as the arrow
/// and as system back. While a workout is open that handler is
/// SessionLoggerView._leaveDay, which asks "Save this workout?".
///
/// This wraps the logger the way the shell does: PopScope, a Back arrow, and
/// the real [BackSwipeListener]. Target platform is iOS so a left-edge drag
/// is the system back-swipe when that gesture is enabled.
void main() {
  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
    "a full right swipe fills the next empty set and does not ask to save",
    (tester) async {
      await _open(tester);
      await _typeSet(tester, set: 1, reps: "18", weight: "20");
      await _typeSet(tester, set: 2, reps: "15", weight: "20");

      final name = tester.getCenter(find.text("Dumbbell Romanian deadlift"));
      // Past the drawer's 24px edge, so the shell counts this drag as back.
      expect(name.dx, greaterThan(24));
      await _fullSwipe(tester, name);

      expect(_field(tester, 3, reps: true), "15");
      expect(_field(tester, 3, reps: false), "20");
      expect(find.text("Save this workout?"), findsNothing);
      expect(find.text("Dumbbell Romanian deadlift"), findsOneWidget);
      expect(_field(tester, 2, reps: true), "15");
      expect(_field(tester, 1, reps: true), "18");
    },
  );

  testWidgets(
    "a full right swipe that starts at the left edge fills the set and does not ask to save",
    (tester) async {
      await _open(tester);
      await _typeSet(tester, set: 1, reps: "18", weight: "20");
      await _typeSet(tester, set: 2, reps: "15", weight: "20");

      final tile = tester.getRect(find.byType(SlideToConfirmTile));
      final name = tester.getCenter(find.text("Dumbbell Romanian deadlift"));
      // On the tile, inside the iOS back strip (20px) and the shell's
      // drawer-edge exclusion (24px).
      final start = Offset(tile.left + 1, name.dy);
      expect(start.dx, lessThanOrEqualTo(20));
      expect(tile.contains(start), isTrue);
      await _fullSwipe(tester, start);

      expect(find.text("Save this workout?"), findsNothing);
      expect(find.text("Dumbbell Romanian deadlift"), findsOneWidget);
      expect(_field(tester, 3, reps: true), "15");
      expect(_field(tester, 3, reps: false), "20");
    },
  );

  testWidgets(
    "a right drag long enough to count as back does not ask to save when it is not a full slide",
    (tester) async {
      await _open(tester);
      await _typeSet(tester, set: 1, reps: "18", weight: "20");
      await _typeSet(tester, set: 2, reps: "15", weight: "20");

      final name = tester.getCenter(find.text("Dumbbell Romanian deadlift"));
      expect(name.dx, greaterThan(24));
      final gesture = await tester.startGesture(name);
      // Farther than the shell's 80px back swipe, and short of a confirm.
      // Slow, so the release is not a fling that finishes the slide.
      await gesture.moveBy(
        const Offset(90, 0),
        timeStamp: const Duration(milliseconds: 600),
      );
      await tester.pump();
      expect(find.text("Same as last set"), findsOneWidget);
      await gesture.up(timeStamp: const Duration(milliseconds: 420));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text("Save this workout?"), findsNothing);
      expect(_field(tester, 3, reps: true), "");
      expect(_field(tester, 3, reps: false), "");
      expect(find.text("Dumbbell Romanian deadlift"), findsOneWidget);
    },
  );

  testWidgets("tapping Back still asks to save when sets are unsaved", (
    tester,
  ) async {
    await _open(tester);
    await _typeSet(tester, set: 1, reps: "18", weight: "20");

    await tester.tap(find.byTooltip("Back"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text("Save this workout?"), findsOneWidget);
    expect(
      find.text(
        "You have sets that are not saved to the workout yet. They stay on this phone as a draft either way.",
      ),
      findsOneWidget,
    );

    await tester.tap(find.text("Keep going"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text("Save this workout?"), findsNothing);
    expect(find.text("Dumbbell Romanian deadlift"), findsOneWidget);

    await tester.tap(find.text("Days"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text("Save this workout?"), findsOneWidget);
  });

  testWidgets(
    "a right swipe that is not on the exercise tile still asks to save",
    (tester) async {
      await _open(tester);
      await _typeSet(tester, set: 1, reps: "18", weight: "20");

      final label = tester.getCenter(find.text("EXERCISE 1 OF 1"));
      final tile = tester.getRect(find.byType(SlideToConfirmTile));
      expect(label.dx, greaterThan(24));
      expect(tile.contains(label), isFalse);
      final gesture = await tester.startGesture(label);
      await gesture.moveBy(
        const Offset(120, 0),
        timeStamp: const Duration(milliseconds: 300),
      );
      await gesture.up(timeStamp: const Duration(milliseconds: 450));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text("Save this workout?"), findsOneWidget);
      expect(_field(tester, 2, reps: true), "");
    },
  );
}

Future<void> _open(WidgetTester tester) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  addTearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });
  tester.view.physicalSize = const Size(390, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final store = LiveLogStore();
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
          body: _ShellBack(
            child: SessionLoggerView(
              initialDayId: "day",
              client: const ClientRecord(
                id: "natalia",
                savedPrograms: [
                  SavedProgram(
                    id: "prog",
                    name: "Strength",
                    status: "active",
                    programDays: [
                      ProgramDay(
                        id: "day",
                        title: "Lower",
                        exercises: [
                          ExercisePrescription(
                            id: "e1",
                            name: "Dumbbell Romanian deadlift",
                            sets: 3,
                            reps: 8,
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
              loggedBy: "coach",
              loggedByName: "Coach Chris",
              liveSync: false,
              offerBoxingTimer: false,
              logStore: store,
              onSave: (_) async {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  expect(find.text("Dumbbell Romanian deadlift"), findsOneWidget);
}

class _ShellBack extends ConsumerWidget {
  const _ShellBack({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasLocalBack = ref.watch(localBackStackProvider).isNotEmpty;
    void back() {
      final local = ref.read(localBackStackProvider.notifier).top;
      if (local != null) local();
    }

    return PopScope(
      canPop: !hasLocalBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) back();
      },
      child: BackSwipeListener(
        onBack: back,
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: IconButton(
                tooltip: "Back",
                onPressed: back,
                icon: const Icon(LucideIcons.chevronLeft),
              ),
            ),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

Future<void> _fullSwipe(WidgetTester tester, Offset start) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump();
  final tile = tester.getRect(find.byType(SlideToConfirmTile));
  final gesture = await tester.startGesture(start);
  await gesture.moveTo(
    Offset(tile.right - 6, start.dy),
    timeStamp: const Duration(milliseconds: 280),
  );
  await tester.pump();
  await gesture.up(timeStamp: const Duration(milliseconds: 420));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _typeSet(
  WidgetTester tester, {
  required int set,
  required String reps,
  required String weight,
}) async {
  final fields = find.descendant(
    of: find.byType(SlideToConfirmTile),
    matching: find.byType(TextField),
  );
  await tester.enterText(fields.at(set - 1), reps);
  await tester.pump();
  await tester.enterText(fields.at(3 + set - 1), weight);
  await tester.pump();
}

String _field(WidgetTester tester, int set, {required bool reps}) {
  final fields = find.descendant(
    of: find.byType(SlideToConfirmTile),
    matching: find.byType(TextField),
  );
  final index = reps ? set - 1 : 3 + set - 1;
  return tester.widget<TextField>(fields.at(index)).controller!.text;
}
