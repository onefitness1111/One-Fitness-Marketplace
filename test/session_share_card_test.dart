import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/session_share.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/progress_photo.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/data/models/workout_log.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/features/client/log_progress/pr_share_card.dart";
import "package:onefitness/features/client/log_progress/session_share_card.dart";
import "package:onefitness/core/utils/pr_increases.dart";

const _longTitle =
    "Day 1 — Full Body Strength: Back, Core, Carries, and a Long Conditioning Finisher";

/// 1×1 png. Enough for the photo toggle without a network call.
const _png =
    "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";

WorkoutLogEntry _log() {
  return WorkoutLogEntry(
    id: "s",
    date: "2026-12-04",
    loggedAt: "2026-12-04T18:00:00",
    programId: "prog",
    programName: "Strength",
    dayId: "d1",
    dayTitle: _longTitle,
    loggedBy: "coach",
    loggedByName: "Coach Chris Hale",
    durationMin: 42,
    exercises: [
      const LoggedExercise(
        name: "Bench Press",
        sets: [
          LoggedSet(
            setNum: 1,
            completed: true,
            completedReps: 8,
            completedWeight: 135,
          ),
          LoggedSet(
            setNum: 2,
            completed: true,
            completedReps: 6,
            completedWeight: 145,
          ),
        ],
      ),
      for (var i = 2; i <= 10; i++)
        LoggedExercise(
          name: "Move $i",
          sets: const [
            LoggedSet(setNum: 1, completed: true, completedReps: 10),
          ],
        ),
    ],
  );
}

List<SavedProgram> _programs() => [
  SavedProgram(
    id: "prog",
    name: "Strength",
    programDays: [
      ProgramDay(
        id: "d1",
        title: _longTitle,
        exercises: const [
          ExercisePrescription(
            id: "e1",
            name: "Bench Press",
            time: "40s",
            distance: "400m",
          ),
        ],
      ),
    ],
  ),
];

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));

  test(
    "the share model keeps a first name, wraps the title, and caps the list",
    () {
      final model = buildSessionShare(
        log: _log(),
        programs: _programs(),
        clientName: "Jordan Hale",
      );
      expect(model.clientFirstName, "Jordan");
      expect(model.coachFirstName, "Chris");
      expect(model.title, _longTitle);
      expect(model.hiddenCount, 2);
      expect(model.visible, hasLength(8));
      expect(model.visible.last.name, "Move 8");
      expect(model.exercises.first.time, "40s");
      expect(model.exercises.first.distance, "400m");
      expect(model.exercises.first.sets.first.line, "Set 1  135 lb × 8");
      expect(model.summary, "11 sets · 1950 lb");
      expect(model.durationLabel, "42 min");
      expect(shareFirstName("Jordan Hale"), "Jordan");
      expect(coachShareFirstName("Coach"), isNull);
      expect(loggedDurationMinutes(null), isNull);
      expect(
        loggedDurationMinutes(
          DateTime(2026, 12, 4, 10),
          DateTime(2026, 12, 4, 10, 0, 30),
        ),
        isNull,
      );
      expect(
        loggedDurationMinutes(
          DateTime(2026, 12, 4, 10),
          DateTime(2026, 12, 4, 10, 42),
        ),
        42,
      );

      final self = buildSessionShare(
        log: WorkoutLogEntry(
          id: "self",
          date: "2026-12-04",
          programId: "prog",
          programName: "Strength",
          dayId: "d1",
          dayTitle: "Push",
          loggedBy: "client",
          loggedByName: "Coach Chris",
        ),
        clientName: "Jordan Hale",
      );
      expect(self.coachFirstName, isNull);
      expect(self.clientFirstName, "Jordan");
      expect(self.durationLabel, isNull);
    },
  );

  testWidgets(
    "the workout card wraps the title and stops after eight exercises",
    (tester) async {
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = buildSessionShare(
        log: _log(),
        programs: _programs(),
        clientName: "Jordan Hale",
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: SessionShareFace(model: model)),
          ),
        ),
      );

      final title = tester.widget<Text>(find.text(_longTitle));
      expect(title.maxLines, isNull);
      expect(title.overflow, isNot(TextOverflow.ellipsis));
      expect(tester.getSize(find.text(_longTitle)).height, greaterThan(30));

      expect(find.text("ONE FITNESS"), findsOneWidget);
      expect(find.text("Jordan"), findsOneWidget);
      expect(find.text("With Chris"), findsOneWidget);
      expect(find.textContaining("Hale"), findsNothing);
      expect(find.textContaining("@"), findsNothing);
      expect(find.textContaining("18185559876"), findsNothing);
      expect(find.text("Time: 40s   Distance: 400m"), findsOneWidget);
      expect(find.text("Set 1  135 lb × 8"), findsOneWidget);
      expect(find.text("Move 8"), findsOneWidget);
      expect(find.text("Move 9"), findsNothing);
      expect(find.text("+2 more"), findsOneWidget);
      expect(find.text("11 sets · 1950 lb"), findsOneWidget);
    expect(find.text("42 min"), findsOneWidget);
    expect(find.byKey(const Key("share-progress-photo")), findsNothing);
    },
  );

  testWidgets("the photo toggle starts off", (tester) async {
    tester.view.physicalSize = const Size(500, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    container
        .read(clientInfoProvider.notifier)
        .update(
          (info) => ClientInfo(
            id: info.id,
            name: "Jordan Hale",
            email: "jordan@example.com",
            phone: "18185559876",
          ),
        );
    container
        .read(clientRecordProvider.notifier)
        .update(
          (record) => record.copyWith(
            photos: const [
              ProgressPhoto(id: "p", date: "2026-12-01", img: _png),
            ],
            savedPrograms: [],
            workoutLogs: [],
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(body: SessionShareButton(log: _log())),
        ),
      ),
    );

    await tester.tap(find.text("Share this workout"));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();

    expect(find.text("Include a photo"), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    expect(find.byKey(const Key("share-progress-photo")), findsNothing);
    expect(find.textContaining("Hale"), findsNothing);
    expect(find.textContaining("jordan@example.com"), findsNothing);
    expect(find.textContaining("18185559876"), findsNothing);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    expect(find.byKey(const Key("share-progress-photo")), findsOneWidget);
  });

  testWidgets("a session with no increases shows no PR prompt", (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: PrShareBanner(lifts: [])),
      ),
    );
    expect(find.text("You hit new PRs"), findsNothing);
    expect(find.text("Share"), findsNothing);
  });

  testWidgets("the PR card lists only the lifts that went up", (tester) async {
    const lifts = [
      PrLift(name: "Bench Press", previousTop: 135, newWeight: 145),
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PrShareFace(lifts: lifts, clientFirstName: "Jordan"),
        ),
      ),
    );
    expect(find.text("ONE FITNESS"), findsOneWidget);
    expect(find.text("Jordan"), findsOneWidget);
    expect(find.text("You hit new PRs"), findsOneWidget);
    expect(find.text("Bench Press 135 -> 145 lb"), findsOneWidget);
    expect(find.textContaining("Hale"), findsNothing);
  });
}
