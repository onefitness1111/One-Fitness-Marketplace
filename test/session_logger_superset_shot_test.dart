import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/live_log/live_log_store.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/features/shared/session_logger_view.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await _loadFont();
  });

  for (final mode in [ThemeMode.dark, ThemeMode.light]) {
    testWidgets("grouped superset preview ${mode.name}", (tester) async {
      final base = AppTheme.themeFor(mode, mode == ThemeMode.dark ? Brightness.dark : Brightness.light);
      final inter = File("/usr/share/fonts/truetype/macos/Inter-Regular.ttf");
      final theme = inter.existsSync()
          ? base.copyWith(textTheme: base.textTheme.apply(fontFamily: "Inter"))
          : base;
      tester.view.physicalSize = const Size(390 * 3, 1100 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme,
            builder: (context, child) {
              return MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              );
            },
            home: Scaffold(
              backgroundColor: AppColors.bg,
              body: RepaintBoundary(
                key: const Key("shot"),
                child: SessionLoggerView(
                  initialDayId: "day",
                  client: ClientRecord(
                    id: "shot",
                    savedPrograms: [
                      SavedProgram(
                        id: "prog",
                        name: "Strength",
                        status: "active",
                        programDays: [
                          ProgramDay(
                            id: "day",
                            title: "Arms",
                            exercises: const [
                              ExercisePrescription(
                                id: "a1",
                                name: "Dumbbell Curl",
                                sets: 3,
                                reps: 10,
                                rest: "60s",
                                weight: "25",
                                supersetId: "ss-arms",
                              ),
                              ExercisePrescription(
                                id: "a2",
                                name: "Cable Pushdown",
                                sets: 3,
                                reps: 12,
                                rest: "60s",
                                weight: "40",
                                supersetId: "ss-arms",
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                  loggedBy: "client",
                  loggedByName: "Alex",
                  liveSync: false,
                  offerBoxingTimer: false,
                  logStore: LiveLogStore(),
                  onSave: (_) async {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text("SUPERSET · 2 EXERCISES"), findsOneWidget);
      expect(find.text("Dumbbell Curl"), findsOneWidget);
      expect(find.text("Cable Pushdown"), findsOneWidget);

      final path = "/opt/cursor/artifacts/superset-one-at-a-time-${mode.name}.png";
      await _save(tester, path);
      expect(File(path).existsSync(), isTrue);
    });
  }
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
}

Future<void> _save(WidgetTester tester, String path) async {
  await tester.pump();
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key("shot")));
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 2));
  if (image == null) return;
  final bytes = await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.png));
  if (bytes == null) return;
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes.buffer.asUint8List());
}
