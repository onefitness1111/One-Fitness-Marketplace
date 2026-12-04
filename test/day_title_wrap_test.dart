import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/data/models/workout_log.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/features/client/plans/workout_tab.dart";
import "package:onefitness/features/shared/session_logger_view.dart";

/// iPhone 14 logical size. The day list has to wrap inside this width.
const _phone = Size(390, 844);

const _dayOne = "Day 1 — Full Body: Back & Core";
const _dayTwo = "Day 2 — Lower Strength: Squat & Hinge";
const _suggested = "Easy bag work & steady run";
const _clientTitle = "Full Body: Back & Core — posterior chain and carries";
const _programName = "Matthew Herrera - (3) per week";

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));

  testWidgets("session day titles wrap in full, with the check and button still showing", (tester) async {
    await _setPhone(tester);
    final theme = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);

    await tester.pumpWidget(ProviderScope(child: _app(theme, _sessionLogger())));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    _expectWraps(tester, _dayOne);
    _expectWraps(tester, _dayTwo);
    _expectWraps(tester, _suggested);
    expect(find.text("8 exercises"), findsOneWidget);
    expect(find.text("Start workout"), findsNWidgets(2));
    expect(find.text("Start"), findsOneWidget);
    expect(find.text("Suggested"), findsWidgets);
    expect(find.byIcon(LucideIcons.check), findsOneWidget);
    expect(find.text(_programName), findsOneWidget);

    // The check stays inside the card, beside the wrapped title, not clipped
    // off the row by the button.
    final titleBox = tester.getRect(find.text(_dayOne));
    final checkBox = tester.getRect(find.byIcon(LucideIcons.check));
    expect(checkBox.left, greaterThan(titleBox.left));
    expect(checkBox.center.dy, inInclusiveRange(titleBox.top - 4, titleBox.bottom + 4));

    await _save(tester, "/opt/cursor/artifacts/day-titles-after.png");
  });

  testWidgets("a client's program day title wraps above Start workout", (tester) async {
    await _setPhone(tester);
    final theme = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(clientRecordProvider.notifier).update(
          (r) => r.copyWith(
            savedPrograms: [
              SavedProgram(
                id: "prog",
                name: _programName,
                status: "active",
                programDays: [
                  ProgramDay(id: "d1", title: _clientTitle, exercises: _exercises(4)),
                  ProgramDay(id: "d2", title: "Pull strength", exercises: _exercises(2)),
                ],
              ),
            ],
            workoutLogs: const [
              WorkoutLogEntry(
                id: "log-1",
                date: "2026-12-01",
                loggedAt: "2026-12-01T09:00:00",
                programId: "prog",
                programName: _programName,
                dayId: "d1",
                dayTitle: _clientTitle,
              ),
            ],
          ),
        );

    await tester.pumpWidget(_app(
      theme,
      UncontrolledProviderScope(
        container: container,
        child: const WorkoutTab(),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    _expectWraps(tester, _clientTitle);
    expect(find.text("Day 1"), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(find.byIcon(Icons.expand_more), findsWidgets);

    final titleBox = tester.getRect(find.text(_clientTitle));
    final checkBox = tester.getRect(find.byIcon(Icons.check));
    expect(checkBox.left, greaterThan(titleBox.left));
    expect(checkBox.center.dy, inInclusiveRange(titleBox.top - 4, titleBox.bottom + 4));

    await tester.tap(find.text("Day 1"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text("Start workout"), findsOneWidget);
    _expectWraps(tester, _clientTitle);

    await _save(tester, "/opt/cursor/artifacts/client-program-day-after.png");
  });
}

void _expectWraps(WidgetTester tester, String value) {
  final finder = find.text(value);
  expect(finder, findsOneWidget);
  final text = tester.widget<Text>(finder);
  expect(text.maxLines, isNull, reason: "$value should not be limited to one line");
  expect(text.overflow, isNot(TextOverflow.ellipsis));
  final paragraph = tester.renderObject<RenderParagraph>(finder);
  expect(paragraph.didExceedMaxLines, isFalse);
  expect(paragraph.text.toPlainText(), value);
  final fontSize = text.style?.fontSize ?? 15;
  expect(
    paragraph.size.height,
    greaterThan(fontSize * 1.6),
    reason: "$value should wrap onto a second line instead of being cut off",
  );
}

List<ExercisePrescription> _exercises(int count) => [
      for (var i = 0; i < count; i++) ExercisePrescription(id: "e$i", name: "Exercise ${i + 1}"),
    ];

Widget _sessionLogger() {
  return SessionLoggerView(
    client: ClientRecord(
      id: "matthew",
      savedPrograms: [
        SavedProgram(
          id: "prog",
          name: _programName,
          status: "active",
          programDays: [
            ProgramDay(id: "d1", title: _dayOne, exercises: _exercises(8)),
            ProgramDay(id: "d2", title: _dayTwo, exercises: _exercises(6)),
            ProgramDay(
              id: "d3",
              title: _suggested,
              suggested: true,
              rationale: "Keeps the aerobic base up without adding another heavy lifting day.",
              exercises: _exercises(3),
            ),
          ],
        ),
      ],
      workoutLogs: const [
        WorkoutLogEntry(
          id: "log-1",
          date: "2026-12-01",
          loggedAt: "2026-12-01T09:00:00",
          programId: "prog",
          programName: _programName,
          dayId: "d1",
          dayTitle: _dayOne,
        ),
      ],
    ),
    loggedBy: "coach",
    loggedByName: "Coach",
    liveSync: false,
    offerBoxingTimer: false,
    onSave: (_) async {},
  );
}

Future<void> _setPhone(WidgetTester tester) async {
  tester.view.physicalSize = Size(_phone.width * 3, _phone.height * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _app(ThemeData theme, Widget body) {
  return MaterialApp(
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
        key: const ValueKey("shot"),
        child: SizedBox(width: _phone.width, height: _phone.height, child: body),
      ),
    ),
  );
}

Future<void> _save(WidgetTester tester, String path) async {
  if (!Directory("/opt/cursor/artifacts").existsSync()) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey("shot")));
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 3);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File(path).writeAsBytes(bytes!.buffer.asUint8List());
  });
}
