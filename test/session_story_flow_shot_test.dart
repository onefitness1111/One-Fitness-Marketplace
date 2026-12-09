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
import "package:onefitness/features/client/log_progress/session_share_card.dart";
import "package:onefitness/features/client/log_progress/session_story_card.dart";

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

/// A color photo, so the story is not a grayscale plate.
Uint8List _samplePhoto() {
  const w = 540;
  const h = 960;
  final photo = img.Image(width: w, height: h);
  for (var y = 0; y < h; y += 4) {
    final t = y / h;
    final r = (16 + (1 - t) * 36).round();
    final g = (28 + (1 - t) * 48).round();
    final b = (42 + (1 - t) * 70).round();
    img.fillRect(
      photo,
      x1: 0,
      y1: y,
      x2: w,
      y2: (y + 4).clamp(0, h),
      color: img.ColorRgb8(r, g, b),
    );
  }
  img.fillRect(photo, x1: 36, y1: 70, x2: 504, y2: 86, color: img.ColorRgb8(210, 214, 220));
  img.fillCircle(photo, x: 270, y: 210, radius: 46, color: img.ColorRgb8(214, 164, 132));
  img.fillRect(photo, x1: 214, y1: 250, x2: 326, y2: 470, color: img.ColorRgb8(186, 122, 96));
  img.fillRect(photo, x1: 150, y1: 250, x2: 214, y2: 292, color: img.ColorRgb8(186, 122, 96));
  img.fillRect(photo, x1: 326, y1: 250, x2: 390, y2: 292, color: img.ColorRgb8(186, 122, 96));
  img.fillRect(photo, x1: 228, y1: 470, x2: 268, y2: 680, color: img.ColorRgb8(48, 52, 64));
  img.fillRect(photo, x1: 278, y1: 470, x2: 318, y2: 680, color: img.ColorRgb8(48, 52, 64));
  return Uint8List.fromList(img.encodeJpg(photo, quality: 85));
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
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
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
  testWidgets("client share flow, phone screenshots and the story card", (tester) async {
    AppColors.apply(AppPalette.dark);
    await tester.runAsync(_loadMontserrat);
    final base = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    final theme = base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: "Montserrat"),
      primaryTextTheme: base.primaryTextTheme.apply(fontFamily: "Montserrat"),
    );
    final photo = _samplePhoto();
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
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text("Workout complete"), findsOneWidget);
    expect(find.text("8450"), findsOneWidget);
    expect(find.text(shareToSocialsLabel), findsOneWidget);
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
    expect(find.text("Choose from Photos"), findsOneWidget);
    expect(find.text("No Photo"), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _writeShot(
      tester,
      const Key("phone-shot"),
      "02-photo-choice.png",
      pixelRatio: 3,
      width: 1170,
      height: 2532,
    );

    await tester.tap(find.text("Choose from Photos"));
    await tester.pumpAndSettle();
    expect(picked, ImageSource.gallery);
    expect(find.byKey(const Key("session-share-preview")), findsOneWidget);
    expect(find.byKey(const Key("story-brightness")), findsOneWidget);
    expect(find.text("Pull - Strength"), findsOneWidget);
    expect(find.text("Pinch or drag the photo to reposition it."), findsOneWidget);
    final previewContext = tester.element(find.byType(SessionStoryCard));
    await tester.runAsync(() => precacheImage(MemoryImage(photo), previewContext));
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
    expect(tester.getSize(find.byKey(const Key("session-story-card"))), const Size(1080, 1920));
    expect(find.text("8,450"), findsOneWidget);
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
