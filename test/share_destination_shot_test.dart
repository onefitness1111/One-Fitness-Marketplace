import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/session_story.dart";
import "package:onefitness/data/models/workout_log.dart";
import "package:onefitness/features/client/log_progress/session_share_card.dart";
import "package:onefitness/features/client/log_progress/session_story_card.dart";

LoggedSet _set(int n, int reps, num weight) => LoggedSet(
  setNum: n,
  completed: true,
  completedReps: reps,
  completedWeight: weight.toDouble(),
);

WorkoutLogEntry _pullSession() => WorkoutLogEntry(
  id: "today",
  date: "2026-12-09",
  loggedAt: "2026-12-09T18:00:00",
  programId: "prog",
  programName: "Strength",
  dayId: "d1",
  dayTitle: "Pull - Strength",
  exercises: [
    LoggedExercise(
      name: "Barbell Row",
      sets: [_set(1, 8, 185), _set(2, 6, 225), _set(3, 5, 205)],
    ),
    LoggedExercise(
      name: "Lat Pulldown",
      sets: [_set(1, 10, 160), _set(2, 8, 180), _set(3, 8, 170)],
    ),
    LoggedExercise(name: "Face Pull", sets: [_set(1, 15, 5), _set(2, 12, 10)]),
  ],
);

List<WorkoutLogEntry> _history() => [
  WorkoutLogEntry(
    id: "old-row",
    date: "2026-12-01",
    programId: "prog",
    programName: "Strength",
    dayId: "d1",
    dayTitle: "Pull - Strength",
    exercises: [
      LoggedExercise(name: "Barbell Row", sets: [_set(1, 5, 205)]),
    ],
  ),
  WorkoutLogEntry(
    id: "old-lat",
    date: "2026-12-01",
    programId: "prog",
    programName: "Strength",
    dayId: "d1",
    dayTitle: "Pull - Strength",
    exercises: [
      LoggedExercise(name: "Lat Pulldown", sets: [_set(1, 5, 170)]),
    ],
  ),
];

Future<void> _loadFonts() async {
  final material = FontLoader("MaterialIcons")
    ..addFont(rootBundle.load("fonts/MaterialIcons-Regular.otf"));
  await material.load();
  final montserrat = FontLoader("Montserrat");
  for (final name in ["Regular", "Medium", "SemiBold", "Bold"]) {
    final bytes = await File("assets/fonts/Montserrat-$name.ttf").readAsBytes();
    montserrat.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
  }
  await montserrat.load();
}

void main() {
  testWidgets("finished share screen with round brand buttons", (tester) async {
    await tester.runAsync(_loadFonts);
    final base = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    final theme = base.copyWith(
      platform: TargetPlatform.iOS,
      textTheme: base.textTheme.apply(fontFamily: "Montserrat"),
      primaryTextTheme: base.primaryTextTheme.apply(fontFamily: "Montserrat"),
    );
    final photo = File("test/assets/gym_share_photo.jpg").readAsBytesSync();
    final story = buildSessionStory(
      log: _pullSession(),
      earlierLogs: _history(),
      weightUnit: "lb",
    );

    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme,
        builder: (context, child) {
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: RepaintBoundary(
              key: const Key("phone-shot"),
              child: child ?? const SizedBox.shrink(),
            ),
          );
        },
        home: SessionSharePreviewScreen(
          story: story,
          photoBytes: photo,
          shareHandler: (_) async => null,
        ),
      ),
    );
    await tester.pump();
    final context = tester.element(find.byType(SessionStoryCard));
    await tester.runAsync(() async {
      await precacheImage(MemoryImage(photo), context);
      for (final name in ["instagram", "reels", "facebook", "x"]) {
        await precacheImage(
          AssetImage("assets/images/share/$name.png"),
          context,
        );
      }
    });
    await tester.pump();

    expect(find.text("Story"), findsOneWidget);
    expect(find.text("Reel"), findsOneWidget);
    expect(find.text("Facebook"), findsOneWidget);
    expect(find.text("X"), findsOneWidget);
    expect(find.text("More options"), findsOneWidget);
    expect(find.text("Powered by"), findsOneWidget);
    expect(find.text("ONE Fitness"), findsOneWidget);
    expect(tester.takeException(), isNull);

    final bytes = await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const Key("phone-shot")),
      );
      final image = await boundary.toImage(pixelRatio: 3);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    });
    expect(bytes, isNotNull);
    final file = File("/opt/cursor/artifacts/share-workout-buttons.png");
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes!);
  });
}
