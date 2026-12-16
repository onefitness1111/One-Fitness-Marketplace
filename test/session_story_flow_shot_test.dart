import "dart:io";
import "dart:typed_data";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:image/image.dart" as img;
import "package:image_picker/image_picker.dart";
import "package:onefitness/core/motion/workout_complete_screen.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/session_story.dart";
import "package:onefitness/data/models/workout_log.dart";
import "package:onefitness/core/utils/story_video.dart";
import "package:onefitness/features/client/log_progress/session_share_card.dart";
import "package:onefitness/features/client/log_progress/session_story_card.dart";
import "package:onefitness/features/client/log_progress/story_video_ui.dart";

const _phone = Size(390, 844);

LoggedSet _set(int n, int reps, num weight) => LoggedSet(
  setNum: n,
  completed: true,
  completedReps: reps,
  completedWeight: weight.toDouble(),
);

WorkoutLogEntry _earlier(String name, double weight) => WorkoutLogEntry(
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

/// Same session the story math test checks: 6 exercises, 16 sets, 8,450 lb.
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
    LoggedExercise(
      name: "Rear Delt Fly",
      sets: [_set(1, 12, 0), _set(2, 12, 0), _set(3, 10, 0)],
    ),
    LoggedExercise(
      name: "Biceps Curl",
      sets: [_set(1, 10, 0), _set(2, 10, 0), _set(3, 8, 0)],
    ),
    const LoggedExercise(
      name: "Dead Hang",
      sets: [
        LoggedSet(setNum: 1, completed: true, completedReps: 1),
        LoggedSet(setNum: 2, completed: true, completedReps: 1),
      ],
    ),
  ],
);

List<WorkoutLogEntry> _history() => [
  _earlier("Barbell Row", 205),
  _earlier("Lat Pulldown", 170),
  _earlier("Face Pull", 50),
];

/// Test-only photo. Not listed in pubspec, so it is not in the app bundle.
Uint8List _gymPhoto() =>
    File("test/assets/gym_share_photo.jpg").readAsBytesSync();

Future<void> _loadIconFonts() async {
  final material = FontLoader("MaterialIcons")
    ..addFont(rootBundle.load("fonts/MaterialIcons-Regular.otf"));
  await material.load();
  final cupertino = FontLoader("packages/cupertino_icons/CupertinoIcons")
    ..addFont(
      rootBundle.load("packages/cupertino_icons/assets/CupertinoIcons.ttf"),
    );
  await cupertino.load();
}

Future<void> _writeShot(
  WidgetTester tester,
  Key key,
  String name, {
  required double pixelRatio,
  required int width,
  required int height,
}) async {
  final bytes = await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(key),
    );
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  });
  expect(bytes, isNotNull);
  final decoded = img.decodePng(bytes!);
  expect(decoded, isNotNull, reason: name);
  expect(decoded!.width, width, reason: name);
  expect(decoded.height, height, reason: name);
  final file = File("/opt/cursor/artifacts/$name");
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes);
}

Future<void> _loadMontserrat() async {
  final loader = FontLoader("Montserrat");
  for (final name in ["Regular", "Medium", "SemiBold", "Bold"]) {
    final bytes = await File("assets/fonts/Montserrat-$name.ttf").readAsBytes();
    loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
}

void main() {
  testWidgets("client share flow, phone screenshots and the story card", (
    tester,
  ) async {
    AppColors.apply(AppPalette.dark);
    await tester.runAsync(() async {
      await _loadMontserrat();
      await _loadIconFonts();
    });
    final base = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    final theme = base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: "Montserrat"),
      primaryTextTheme: base.primaryTextTheme.apply(fontFamily: "Montserrat"),
    );
    final photo = _gymPhoto();
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    ImageSource? picked;
    final story = buildSessionStory(
      log: _pullSession(),
      earlierLogs: _history(),
      weightUnit: "lb",
    );
    expect(story.exercises, 6);
    expect(story.sets, 16);
    expect(story.volumeText, "8,450");

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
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
          home: WorkoutCompleteScreen(
            stats: const WorkoutCompleteStats(
              volume: 8450,
              sets: 16,
              prs: 2,
              exercises: 6,
              streak: 4,
            ),
            onDone: () {},
            share: SessionShareButton(
              log: _pullSession(),
              earlierLogs: _history(),
              weightUnit: "lb",
              padded: false,
              pickPhoto: (source) async {
                picked = source;
                return photo;
              },
              pickLibrary: () async => ShareLibraryPick.image(photo),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text("Workout complete"), findsOneWidget);
    expect(find.text("8450"), findsOneWidget);
    expect(find.text(shareToSocialsLabel), findsOneWidget);
    expect(find.byIcon(Icons.share), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _writeShot(
      tester,
      const Key("phone-shot"),
      "01-session-complete.png",
      pixelRatio: 3,
      width: 1170,
      height: 2532,
    );

    await tester.tap(find.text(shareToSocialsLabel));
    await tester.pumpAndSettle();
    expect(find.text("Take Photo"), findsOneWidget);
    expect(find.text("Record 5s Video"), findsOneWidget);
    expect(find.text("Boomerang"), findsOneWidget);
    expect(find.text("Choose from Library"), findsOneWidget);
    expect(find.text("No Photo"), findsOneWidget);
    expect(find.byIcon(Icons.photo_camera_outlined), findsOneWidget);
    expect(find.byIcon(Icons.videocam_outlined), findsOneWidget);
    expect(find.byIcon(Icons.autorenew), findsOneWidget);
    expect(find.byIcon(Icons.photo_library_outlined), findsOneWidget);
    expect(find.byIcon(Icons.block), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _writeShot(
      tester,
      const Key("phone-shot"),
      "02-photo-choice.png",
      pixelRatio: 3,
      width: 1170,
      height: 2532,
    );

    await tester.tap(find.text("Choose from Library"));
    await tester.pumpAndSettle();
    expect(picked, isNull);
    expect(find.byKey(const Key("session-share-preview")), findsOneWidget);
    expect(find.byKey(const Key("story-brightness")), findsNothing);
    expect(find.text("Brightness"), findsNothing);
    expect(find.byIcon(Icons.arrow_back), findsOneWidget);
    expect(find.text("Pull - Strength"), findsOneWidget);
    expect(
      find.text("Pinch or drag the photo to reposition it."),
      findsOneWidget,
    );
    final previewContext = tester.element(find.byType(SessionStoryCard));
    await tester.runAsync(
      () => precacheImage(MemoryImage(photo), previewContext),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    await _writeShot(
      tester,
      const Key("phone-shot"),
      "03-share-preview.png",
      pixelRatio: 3,
      width: 1170,
      height: 2532,
    );

    Widget phone(Widget child) {
      return MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: RepaintBoundary(key: const Key("phone-shot"), child: child),
      );
    }

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme,
        builder: (context, child) => phone(child ?? const SizedBox.shrink()),
        home: StoryTrimScreen(
          videoLength: const Duration(seconds: 12),
          initialStart: const Duration(seconds: 3),
          frames: List<ImageProvider>.filled(8, MemoryImage(photo)),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(
      () => precacheImage(
        MemoryImage(photo),
        tester.element(find.byType(Image).first),
      ),
    );
    await tester.pump();
    expect(find.text("Choose 5 seconds"), findsOneWidget);
    expect(find.text("0:03 – 0:08"), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _writeShot(
      tester,
      const Key("phone-shot"),
      "05-trim-video.png",
      pixelRatio: 3,
      width: 1170,
      height: 2532,
    );

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme,
        builder: (context, child) => phone(child ?? const SizedBox.shrink()),
        home: SessionSharePreviewScreen(
          story: story,
          video: StoryShareVideo(frame: photo, duration: storyClipLength),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(
      () => precacheImage(
        MemoryImage(photo),
        tester.element(find.byType(SessionStoryCard).first),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key("story-play")), findsOneWidget);
    expect(find.byKey(const Key("story-mute")), findsOneWidget);
    expect(find.byKey(const Key("story-brightness")), findsNothing);
    expect(find.text("Brightness"), findsNothing);
    expect(
      find.text("Pinch or drag the video to reposition it."),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await _writeShot(
      tester,
      const Key("phone-shot"),
      "06-video-preview.png",
      pixelRatio: 3,
      width: 1170,
      height: 2532,
    );

    tester.view.physicalSize = const Size(storyCardWidth, storyCardHeight);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: RepaintBoundary(
          key: const Key("card-shot"),
          child: SessionStoryCard(
            story: story,
            photo: MemoryImage(photo),
            brightness: storyBrightnessDefault,
          ),
        ),
      ),
    );
    await tester.pump();
    final cardContext = tester.element(find.byType(SessionStoryCard));
    await tester.runAsync(() => precacheImage(MemoryImage(photo), cardContext));
    await tester.pump();
    expect(
      tester.getSize(find.byKey(const Key("session-story-card"))),
      const Size(1080, 1920),
    );
    expect(find.text("Exercises"), findsNothing);
    expect(find.text("225 lbs"), findsOneWidget);
    expect(find.text("180 lbs"), findsOneWidget);
    expect(find.textContaining("@"), findsNothing);
    expect(tester.takeException(), isNull);
    await _writeShot(
      tester,
      const Key("card-shot"),
      "04-final-card.png",
      pixelRatio: 1,
      width: 1080,
      height: 1920,
    );
  });
}
