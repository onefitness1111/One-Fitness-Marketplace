import "dart:convert";
import "dart:typed_data";

import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/utils/session_story.dart";
import "package:onefitness/data/models/workout_log.dart";
import "package:onefitness/features/client/log_progress/session_story_card.dart";

/// 1×1 png so the card can paint a photo without a file.
final Uint8List _png = base64Decode(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==",
);

LoggedSet _set(int n, int reps, num weight) => LoggedSet(
  setNum: n,
  completed: true,
  completedReps: reps,
  completedWeight: weight.toDouble(),
);

WorkoutLogEntry _session({
  String id = "today",
  String date = "2026-12-09",
  String title = "Pull - Strength",
  List<LoggedExercise> exercises = const [],
}) {
  return WorkoutLogEntry(
    id: id,
    date: date,
    loggedAt: "${date}T18:00:00",
    programId: "prog",
    programName: "Strength",
    dayId: "d1",
    dayTitle: title,
    exercises: exercises,
  );
}

WorkoutLogEntry _earlier(String name, double weight) {
  return WorkoutLogEntry(
    id: "old-$name",
    date: "2026-12-01",
    loggedAt: "2026-12-01T18:00:00",
    programId: "prog",
    programName: "Strength",
    dayId: "d1",
    dayTitle: "Pull - Strength",
    exercises: [
      LoggedExercise(name: name, sets: [_set(1, 5, weight)]),
    ],
  );
}

/// Six exercises, 16 completed sets, 8,450 lb, two records.
WorkoutLogEntry _pullSession() {
  return _session(
    exercises: [
      LoggedExercise(
        name: "Barbell Row",
        sets: [_set(1, 8, 185), _set(2, 6, 225), _set(3, 5, 205)],
      ),
      LoggedExercise(
        name: "Lat Pulldown",
        sets: [_set(1, 10, 160), _set(2, 8, 180), _set(3, 8, 170)],
      ),
      LoggedExercise(
        name: "Face Pull",
        sets: [_set(1, 15, 5), _set(2, 12, 10)],
      ),
      LoggedExercise(
        name: "Rear Delt Fly",
        sets: [_set(1, 12, 0), _set(2, 12, 0), _set(3, 10, 0)],
      ),
      LoggedExercise(
        name: "Biceps Curl",
        sets: [_set(1, 10, 0), _set(2, 10, 0), _set(3, 8, 0)],
      ),
      LoggedExercise(
        name: "Dead Hang",
        sets: const [
          LoggedSet(
            setNum: 1,
            completed: true,
            completedReps: 1,
            completedWeight: 0,
          ),
          LoggedSet(
            setNum: 2,
            completed: true,
            completedReps: 1,
            completedWeight: 0,
          ),
        ],
      ),
      // Logged after the fact with the flag off, so it stays out of the totals.
      const LoggedExercise(
        name: "Skipped Pullover",
        sets: [
          LoggedSet(
            setNum: 1,
            completed: false,
            completedReps: 10,
            completedWeight: 100,
          ),
        ],
      ),
    ],
  );
}

List<WorkoutLogEntry> _pullHistory() => [
  _earlier("Barbell Row", 205),
  _earlier("Lat Pulldown", 170),
  _earlier("Face Pull", 50),
  _earlier("Rear Delt Fly", 25),
  _earlier("Biceps Curl", 40),
];

void main() {
  test("story stats count completed exercises, sets, and volume", () {
    final story = buildSessionStory(
      log: _pullSession(),
      earlierLogs: _pullHistory(),
    );
    // 3 row + 3 pulldown + 2 face + 3 fly + 3 curl + 2 hang = 16.
    // Volume: 8*185 + 6*225 + 5*205 + 10*160 + 8*180 + 8*170 + 15*5 + 12*10.
    expect(story.exercises, 6);
    expect(story.sets, 16);
    expect(story.volume, 8450);
    expect(story.volumeText, "8,450");
    expect(story.volumeLabel, "Lbs Lifted");
    expect(formatStoryNumber(1234567), "1,234,567");
    expect(formatStoryNumber(1950.5), "1,950.5");
    expect(story.title, "Pull - Strength");

    // The skipped set would have added 1,000 if it had been counted.
    expect(story.volume, isNot(9450));
  });

  test("kilograms relabel the rings and the record without converting", () {
    final story = buildSessionStory(
      log: _session(
        exercises: [
          LoggedExercise(name: "Squat", sets: [_set(1, 5, 100)]),
        ],
      ),
      earlierLogs: [_earlier("Squat", 90)],
      weightUnit: "kg",
    );
    expect(story.volume, 500);
    expect(story.volumeLabel, "Kg Lifted");
    expect(storyWeightText(story.prs.single.weight, story.unit), "100 kg");
    expect(storyWeightUnit("KG"), "kg");
    expect(storyWeightUnit("lb"), "lb");
  });

  test("a first-time lift and a lighter lift are not records", () {
    final story = buildSessionStory(
      log: _session(
        exercises: [
          LoggedExercise(name: "New Move", sets: [_set(1, 5, 100)]),
          LoggedExercise(name: "Barbell Row", sets: [_set(1, 5, 185)]),
        ],
      ),
      earlierLogs: [_earlier("Barbell Row", 205)],
    );
    expect(story.prs, isEmpty);
    expect(story.hasPrs, isFalse);
  });

  test("two records keep the heaviest completed weight", () {
    final story = buildSessionStory(
      log: _pullSession(),
      earlierLogs: _pullHistory(),
    );
    expect(story.prs, hasLength(2));
    expect(story.prs[0].name, "Barbell Row");
    expect(story.prs[0].weight, 225);
    expect(storyWeightText(story.prs[0].weight, story.unit), "225 lbs");
    expect(story.prs[1].name, "Lat Pulldown");
    expect(story.prs[1].weight, 180);
    expect(story.visiblePrs, hasLength(2));
    expect(story.hiddenPrCount, 0);
  });

  test("more than four records show four plus a remainder", () {
    final names = ["Row", "Pulldown", "Curl", "Press", "Squat", "Deadlift"];
    final story = buildSessionStory(
      log: _session(
        exercises: [
          for (final name in names)
            LoggedExercise(name: name, sets: [_set(1, 5, 200)]),
        ],
      ),
      earlierLogs: [for (final name in names) _earlier(name, 100)],
    );
    expect(story.prs, hasLength(6));
    expect(story.visiblePrs.map((p) => p.name), [
      "Row",
      "Pulldown",
      "Curl",
      "Press",
    ]);
    expect(story.hiddenPrCount, 2);
  });

  test("the same session and a later log are not a previous best", () {
    final today = _session(
      exercises: [
        LoggedExercise(name: "Bench Press", sets: [_set(1, 5, 150)]),
      ],
    );
    final story = buildSessionStory(
      log: today,
      earlierLogs: [
        today,
        _session(
          id: "tomorrow",
          date: "2026-12-10",
          exercises: [
            LoggedExercise(name: "Bench Press", sets: [_set(1, 5, 300)]),
          ],
        ),
      ],
    );
    expect(story.prs, isEmpty);
  });

  test("brightness 1 is the identity matrix", () {
    final identity = storyBrightnessMatrix(1);
    expect(identity, [
      1,
      0,
      0,
      0,
      0,
      0,
      1,
      0,
      0,
      0,
      0,
      0,
      1,
      0,
      0,
      0,
      0,
      0,
      1,
      0,
    ]);
    expect(storyBrightnessMatrix(1.2)[0], 1.2);
    expect(storyExportPixelRatio(1080), 1);
    expect(storyExportPixelRatio(360), 3);
  });

  testWidgets("no records hides the record section", (tester) async {
    await _pumpCard(
      tester,
      buildSessionStory(
        log: _session(
          exercises: [
            LoggedExercise(name: "Row", sets: [_set(1, 8, 100)]),
          ],
        ),
      ),
    );
    expect(find.text("PRS THIS SESSION"), findsNothing);
    expect(find.text("Row"), findsNothing);
    expect(find.text("Exercises"), findsOneWidget);
    expect(find.text("Sets"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets("two records are listed with their weights", (tester) async {
    await _pumpCard(
      tester,
      buildSessionStory(log: _pullSession(), earlierLogs: _pullHistory()),
    );
    expect(find.text("Pull - Strength"), findsOneWidget);
    expect(find.text("6"), findsOneWidget);
    expect(find.text("16"), findsOneWidget);
    expect(find.text("8,450"), findsOneWidget);
    expect(find.text("Exercises"), findsOneWidget);
    expect(find.text("Sets"), findsOneWidget);
    expect(find.text("Lbs Lifted"), findsOneWidget);
    expect(find.text("PRS THIS SESSION"), findsOneWidget);
    expect(find.text("Barbell Row"), findsOneWidget);
    expect(find.text("225 lbs"), findsOneWidget);
    expect(find.text("Lat Pulldown"), findsOneWidget);
    expect(find.text("180 lbs"), findsOneWidget);
    expect(find.byKey(const Key("story-trophy")), findsNWidgets(2));
    expect(find.text("Powered by"), findsOneWidget);
    expect(find.text("The ONE Fitness Marketplace"), findsOneWidget);
    expect(find.textContaining("@"), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets("more than four records show four and +N more", (tester) async {
    final names = [
      "Barbell Row",
      "Lat Pulldown",
      "Seated Curl",
      "Overhead Press",
      "Back Squat",
      "Romanian Deadlift",
    ];
    final story = buildSessionStory(
      log: _session(
        title:
            "A very long workout title that must stay on one line and must not overflow the story card",
        exercises: [
          for (final name in names)
            LoggedExercise(name: name, sets: [_set(1, 3, 300)]),
        ],
      ),
      earlierLogs: [for (final name in names) _earlier(name, 100)],
    );
    await _pumpCard(tester, story);
    final title = tester.widget<Text>(find.byKey(const Key("story-title")));
    expect(title.maxLines, 1);
    expect(title.overflow, TextOverflow.ellipsis);
    expect(find.text("Barbell Row"), findsOneWidget);
    expect(find.text("Overhead Press"), findsOneWidget);
    expect(find.text("Back Squat"), findsNothing);
    expect(find.text("Romanian Deadlift"), findsNothing);
    expect(find.text("+2 more"), findsOneWidget);
    expect(find.byKey(const Key("story-trophy")), findsNWidgets(4));
    expect(tester.takeException(), isNull);
  });

  testWidgets("story text has no underline outside a Material parent", (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // MaterialApp's own fallback style is a yellow double underline. The card
    // is the home route, the same way an offscreen capture can miss a Material.
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: SessionStoryCard(
          story: buildSessionStory(
            log: _pullSession(),
            earlierLogs: _pullHistory(),
          ),
        ),
      ),
    );

    final texts = tester.widgetList<Text>(find.byType(Text)).toList();
    expect(texts, isNotEmpty);
    for (final text in texts) {
      expect(text.style?.decoration, isNot(TextDecoration.underline));
      expect(text.style?.decorationStyle, isNot(TextDecorationStyle.double));
      final element = tester.element(find.byWidget(text));
      final ambient = DefaultTextStyle.of(element).style;
      final effective = (text.style == null || text.style!.inherit)
          ? ambient.merge(text.style)
          : text.style!;
      expect(effective.decoration, anyOf(isNull, TextDecoration.none));
      expect(effective.decorationStyle, isNot(TextDecorationStyle.double));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets("the story lays out at 1080x1920 without overflow", (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final story = buildSessionStory(
      log: _pullSession(),
      earlierLogs: _pullHistory(),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: SessionStoryCard(
          story: story,
          photo: MemoryImage(_png),
          brightness: 1.15,
        ),
      ),
    );
    await tester.pump();

    expect(
      tester.getSize(find.byKey(const Key("session-story-card"))),
      const Size(1080, 1920),
    );
    expect(tester.takeException(), isNull);
    expect(find.textContaining("Hale"), findsNothing);
    expect(find.textContaining("@"), findsNothing);
  });
}

Future<void> _pumpCard(WidgetTester tester, SessionStory story) async {
  tester.view.physicalSize = const Size(1080, 1920);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Center(child: SessionStoryCard(story: story)),
    ),
  );
  await tester.pump();
}
