import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/motion/pr_bus.dart";
import "package:onefitness/core/motion/pr_celebration.dart";
import "package:onefitness/core/motion/workout_complete_screen.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/pr_increases.dart";
import "package:onefitness/core/utils/program_utils.dart";
import "package:onefitness/core/utils/weight_logging_prefs.dart";
import "package:onefitness/data/models/exercise_def.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/client/log_progress/pr_share_card.dart";
import "package:onefitness/features/client/plans/weight_logging_settings.dart";
import "package:onefitness/features/shared/workout_history_list.dart";
import "package:onefitness/features/trainer/programs/exercise_picker_sheet.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
    WeightLoggingStore.instance.debugReset();
    await _loadFont();
  });

  testWidgets(
    "weight logging, picker, history, recap, and PR card share the dark aesthetic",
    (tester) async {
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _frame(WeightLoggingSettingsSheet(store: WeightLoggingStore.instance)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text("Weight logging"), findsOneWidget);
      await _save(tester, "/opt/cursor/artifacts/weight-logging-settings.png");

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            exerciseCatalogProvider.overrideWith(
              () => _Catalog(const [
                ExerciseDef(
                  id: "squat",
                  name: "Back Squat",
                  movementPattern: "Squat",
                  primaryMuscle: "Quads",
                ),
                ExerciseDef(
                  id: "bench",
                  name: "Bench Press",
                  movementPattern: "Push",
                  primaryMuscle: "Chest",
                ),
                ExerciseDef(
                  id: "dead",
                  name: "Deadlift",
                  movementPattern: "Hinge",
                  primaryMuscle: "Hamstrings",
                ),
                ExerciseDef(
                  id: "ohp",
                  name: "Overhead Press",
                  movementPattern: "Push",
                  primaryMuscle: "Shoulders",
                ),
                ExerciseDef(
                  id: "row",
                  name: "Barbell Row",
                  movementPattern: "Pull",
                  primaryMuscle: "Back",
                ),
              ]),
            ),
          ],
          child: _app(
            Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () => showExercisePickerSheet(
                      context,
                      note: "Swap Bench Press",
                    ),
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
      expect(find.text("PICK AN EXERCISE"), findsOneWidget);
      await _save(tester, "/opt/cursor/artifacts/exercise-picker.png");

      await tester.pumpWidget(
        _frame(
          ListView(
            padding: const EdgeInsets.all(18),
            children: [
              WorkoutHistoryList(
                cards: [
                  WorkoutHistoryCard(
                    id: "w1",
                    dayId: "d1",
                    dayTitle: "Push",
                    date: "2026-12-24",
                    loggedAt: "2026-12-24T18:00:00Z",
                    loggedBy: "client",
                    loggedByName: "Alex",
                    exerciseCount: 2,
                    setCount: 6,
                    volume: 4320,
                    cycleCheck: true,
                    improved: true,
                    pr: true,
                    exercises: const [
                      WorkoutHistoryExercise(
                        name: "Bench Press",
                        sets: [
                          WorkoutHistorySet(
                            setNum: 1,
                            reps: 8,
                            weight: 185,
                            prevWeight: 175,
                            prevReps: 8,
                          ),
                          WorkoutHistorySet(
                            setNum: 2,
                            reps: 8,
                            weight: 185,
                            prevWeight: 175,
                            prevReps: 8,
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
                bannerBuilder: (_) => const PrShareBanner(
                  lifts: [
                    PrLift(
                      name: "Bench Press",
                      previousTop: 175,
                      newWeight: 185,
                    ),
                  ],
                  clientFirstName: "Alex",
                  embedded: true,
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text("Push"), findsOneWidget);
      expect(find.text("PR"), findsOneWidget);
      await _save(tester, "/opt/cursor/artifacts/workout-history.png");

      await tester.pumpWidget(
        _app(
          WorkoutCompleteScreen(
            stats: const WorkoutCompleteStats(
              volume: 8450,
              sets: 16,
              prs: 2,
              exercises: 6,
              streak: 4,
            ),
            onDone: () {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text("Workout complete"), findsOneWidget);
      await _save(tester, "/opt/cursor/artifacts/workout-complete.png");

      await tester.pumpWidget(
        _app(
          PrCelebration(
            flash: const PrFlash(
              exercise: "Bench Press",
              fromWeight: 175,
              toWeight: 185,
              setNum: 1,
            ),
            onDone: () {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text("NEW PR"), findsOneWidget);
      await _save(tester, "/opt/cursor/artifacts/pr-celebration.png");
    },
  );
}

Widget _frame(Widget body) {
  return _app(Scaffold(backgroundColor: AppColors.bg, body: body));
}

Widget _app(Widget home) {
  final base = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: "Inter"),
      primaryTextTheme: base.primaryTextTheme.apply(fontFamily: "Inter"),
    ),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: true),
      child: RepaintBoundary(
        key: const Key("shot"),
        child: DefaultTextStyle.merge(
          style: const TextStyle(
            fontFamily: "Inter",
            decoration: TextDecoration.none,
          ),
          child: child ?? const SizedBox.shrink(),
        ),
      ),
    ),
    home: home,
  );
}

class _Catalog extends ExerciseCatalogNotifier {
  _Catalog(this.data);
  final List<ExerciseDef> data;
  @override
  List<ExerciseDef> build() => data;
}

Future<void> _loadFont() async {
  const files = [
    "/usr/share/fonts/truetype/macos/Inter-Regular.ttf",
    "/usr/share/fonts/truetype/macos/Inter-Medium.ttf",
    "/usr/share/fonts/truetype/macos/Inter-SemiBold.ttf",
    "/usr/share/fonts/truetype/macos/Inter-Bold.ttf",
  ];
  final inter = FontLoader("Inter");
  var any = false;
  for (final path in files) {
    final file = File(path);
    if (!file.existsSync()) continue;
    any = true;
    inter.addFont(
      Future.value(
        ByteData.sublistView(Uint8List.fromList(file.readAsBytesSync())),
      ),
    );
  }
  if (any) await inter.load();
  final lucide = File(
    "/home/ubuntu/.pub-cache/hosted/pub.dev/lucide_flutter-1.25.0/assets/lucide.ttf",
  );
  if (lucide.existsSync()) {
    final icons = FontLoader("LucideIcons");
    icons.addFont(
      Future.value(
        ByteData.sublistView(Uint8List.fromList(lucide.readAsBytesSync())),
      ),
    );
    await icons.load();
  }
}

Future<void> _save(WidgetTester tester, String path) async {
  await tester.pump();
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key("shot")),
  );
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 1));
  if (image == null) return;
  final bytes = await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.png),
  );
  if (bytes == null) return;
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes.buffer.asUint8List());
}
