// Share workout screen at iPhone 15 size (393×852 logical points).
//
// Kept out of `flutter test` on purpose: it loads Montserrat, a photo, and
// writes a PNG. Pass a photo with SHARE_PREVIEW_PHOTO; when that is unset
// the test uses test/assets/gym_share_photo.jpg (test-only, not in the app
// bundle).
//
//   SHARE_PREVIEW_OUT=/opt/cursor/artifacts/share-workout-after-393x852.png \
//   SHARE_PREVIEW_PHOTO=/path/to/photo.jpg \
//   flutter test tool/share_workout_preview_test.dart
//
// SHARE_PREVIEW_OUT is the 393×852 PNG. A 3× sibling is written next to it.

import "dart:io";
import "dart:math" as math;
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:image/image.dart" as img;
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/session_story.dart";
import "package:onefitness/data/models/workout_log.dart";
import "package:onefitness/features/client/log_progress/session_share_card.dart";
import "package:onefitness/features/client/log_progress/session_story_card.dart";

const _logical = Size(393, 852);
const _dpr = 3.0;

// iPhone 15 safe area, in logical points. The engine padding is physical.
const _safeTop = 59.0;
const _safeBottom = 34.0;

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
  programName: "Lower",
  dayId: "d1",
  dayTitle: "Lower — Glute Priority, Back-Friendly",
  exercises: [
    LoggedExercise(name: name, sets: [_set(1, 5, weight)]),
  ],
);

/// 5 exercises, 16 sets, 29,510 lb, three records.
WorkoutLogEntry _session() => WorkoutLogEntry(
  id: "today",
  date: "2026-12-09",
  loggedAt: "2026-12-09T18:00:00",
  programId: "prog",
  programName: "Lower",
  dayId: "d1",
  dayTitle: "Lower — Glute Priority, Back-Friendly",
  exercises: [
    LoggedExercise(
      name: "Barbell hip thrust",
      sets: [
        _set(1, 12, 185),
        _set(2, 10, 205),
        _set(3, 8, 225),
        _set(4, 6, 250),
      ],
    ),
    LoggedExercise(
      name: "Low-foot leg press",
      sets: [
        _set(1, 12, 270),
        _set(2, 10, 300),
        _set(3, 8, 330),
        _set(4, 8, 310),
      ],
    ),
    LoggedExercise(
      name: "Dumbbell Romanian deadlift",
      sets: [_set(1, 12, 45), _set(2, 10, 55), _set(3, 8, 65)],
    ),
    LoggedExercise(
      name: "Cable pull-through",
      sets: [_set(1, 12, 150), _set(2, 12, 150), _set(3, 12, 150)],
    ),
    LoggedExercise(
      name: "Seated hip abduction",
      sets: [_set(1, 10, 180), _set(2, 10, 177)],
    ),
  ],
);

List<WorkoutLogEntry> _history() => [
  _earlier("Barbell hip thrust", 225),
  _earlier("Low-foot leg press", 300),
  _earlier("Dumbbell Romanian deadlift", 55),
];

Uint8List _photoBytes() {
  final override = Platform.environment["SHARE_PREVIEW_PHOTO"]?.trim();
  final path = (override != null && override.isNotEmpty)
      ? override
      : "test/assets/gym_share_photo.jpg";
  final file = File(path);
  if (!file.existsSync()) {
    throw StateError("Share preview photo not found: $path");
  }
  return file.readAsBytesSync();
}

String _outPath() {
  final override = Platform.environment["SHARE_PREVIEW_OUT"]?.trim();
  if (override != null && override.isNotEmpty) return override;
  return "tool/output/share-workout-preview-393x852.png";
}

Future<void> _loadFonts() async {
  final montserrat = FontLoader("Montserrat");
  for (final name in ["Regular", "Medium", "SemiBold", "Bold"]) {
    final bytes = await File("assets/fonts/Montserrat-$name.ttf").readAsBytes();
    montserrat.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
  }
  await montserrat.load();
  final material = FontLoader("MaterialIcons")
    ..addFont(rootBundle.load("fonts/MaterialIcons-Regular.otf"));
  await material.load();
}

void _expectPhoto(img.Image image) {
  // Top of the card, under the app bar, where the fade is still clear.
  const x0 = 40;
  const y0 = 200;
  const size = 80;
  var sum = 0.0;
  var sumSq = 0.0;
  var n = 0;
  for (var y = y0; y < y0 + size; y++) {
    for (var x = x0; x < x0 + size; x++) {
      final pixel = image.getPixel(x, y);
      final lum = 0.2126 * pixel.r + 0.7152 * pixel.g + 0.0722 * pixel.b;
      sum += lum;
      sumSq += lum * lum;
      n++;
    }
  }
  final mean = sum / n;
  final variance = sumSq / n - mean * mean;
  expect(
    math.sqrt(variance),
    greaterThan(8),
    reason: "The card photo looks blank or flat. Check SHARE_PREVIEW_PHOTO.",
  );
}

void main() {
  testWidgets("share workout preview at iPhone 15 size", (tester) async {
    AppColors.apply(AppPalette.dark);
    await tester.runAsync(_loadFonts);
    final base = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    final theme = base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: "Montserrat"),
      primaryTextTheme: base.primaryTextTheme.apply(fontFamily: "Montserrat"),
    );
    final photo = _photoBytes();
    final story = buildSessionStory(
      log: _session(),
      earlierLogs: _history(),
      weightUnit: "lb",
    );
    expect(story.title, "Lower — Glute Priority, Back-Friendly");
    expect(story.exercises, 5);
    expect(story.sets, 16);
    expect(story.volume, 29510);
    expect(story.volumeText, "29,510");
    expect(story.prs.map((p) => "${p.name} ${p.weight.round()}"), [
      "Barbell hip thrust 250",
      "Low-foot leg press 330",
      "Dumbbell Romanian deadlift 65",
    ]);

    tester.view.physicalSize = _logical * _dpr;
    tester.view.devicePixelRatio = _dpr;
    tester.view.padding = const FakeViewPadding(
      top: _safeTop * _dpr,
      bottom: _safeBottom * _dpr,
    );
    tester.view.viewPadding = const FakeViewPadding(
      top: _safeTop * _dpr,
      bottom: _safeBottom * _dpr,
    );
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
              key: const Key("share-preview-shot"),
              child: child ?? const SizedBox.shrink(),
            ),
          );
        },
        home: SessionSharePreviewScreen(story: story, photoBytes: photo),
      ),
    );
    await tester.pump();
    final card = tester.element(find.byType(SessionStoryCard));
    await tester.runAsync(() => precacheImage(MemoryImage(photo), card));
    await tester.pump();
    await tester.pump();

    expect(find.text("Share workout"), findsOneWidget);
    expect(find.text("Lower — Glute Priority, Back-Friendly"), findsOneWidget);
    expect(find.text("Exercises"), findsNothing);
    expect(find.text("Sets"), findsNothing);
    expect(find.text("Lbs Lifted"), findsNothing);
    expect(find.text("29,510"), findsNothing);
    expect(find.text("PRS THIS SESSION"), findsOneWidget);
    expect(find.text("ONE Fitness"), findsOneWidget);
    expect(find.text("250 lbs"), findsOneWidget);
    expect(find.text("330 lbs"), findsOneWidget);
    expect(find.text("65 lbs"), findsOneWidget);
    expect(find.text("Powered by"), findsOneWidget);
    expect(find.text("Brightness"), findsNothing);
    expect(find.byKey(const Key("story-brightness")), findsNothing);
    final hint = tester.widget<Text>(
      find.text("Pinch or drag the photo to reposition it."),
    );
    expect(hint.maxLines, 1);
    expect(hint.softWrap, isFalse);
    expect(find.text("Share"), findsOneWidget);
    final title = tester.widget<Text>(find.byKey(const Key("story-title")));
    expect(title.maxLines, 1);
    expect(title.overflow, TextOverflow.ellipsis);
    final titleSize = title.style?.fontSize ?? 0;
    expect(titleSize, lessThan(76));
    expect(titleSize, greaterThan(76 * 0.55 - 0.01));
    final hintTop = tester
        .getTopLeft(find.text("Pinch or drag the photo to reposition it."))
        .dy;
    final hintBottom = tester
        .getBottomLeft(find.text("Pinch or drag the photo to reposition it."))
        .dy;
    final titleTop = tester.getTopLeft(find.byKey(const Key("story-title"))).dy;
    final shareTop = tester.getTopLeft(find.text("Share")).dy;
    expect(hintBottom, lessThan(titleTop));
    expect(hintTop, lessThan(shareTop));
    final cardTop = tester.getTopLeft(
      find.byKey(const Key("session-story-card")),
    );
    final cardBottom = tester.getBottomRight(
      find.byKey(const Key("session-story-card")),
    );
    expect(
      cardBottom.dy - cardTop.dy,
      greaterThan(640),
      reason: "The card should use the height freed by dropping brightness.",
    );
    expect(tester.takeException(), isNull);

    final bytes = await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const Key("share-preview-shot")),
      );
      final image = await boundary.toImage(pixelRatio: _dpr);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    });
    final decoded = img.decodePng(bytes!);
    expect(decoded, isNotNull);
    expect(decoded!.width, (393 * _dpr).round());
    expect(decoded.height, (852 * _dpr).round());
    _expectPhoto(decoded);

    final fitted = img.copyResize(
      decoded,
      width: 393,
      height: 852,
      interpolation: img.Interpolation.average,
    );
    final out = File(_outPath());
    out.parent.createSync(recursive: true);
    out.writeAsBytesSync(img.encodePng(fitted));
    final sharp = File(out.path.replaceFirst(RegExp(r"\.png$"), "@3x.png"));
    sharp.writeAsBytesSync(bytes);
  });

  testWidgets("share workout controls fit small and large phones", (
    tester,
  ) async {
    AppColors.apply(AppPalette.dark);
    await tester.runAsync(_loadFonts);
    final photo = _photoBytes();
    final story = buildSessionStory(
      log: _session(),
      earlierLogs: _history(),
      weightUnit: "lb",
    );
    final theme = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);

    Future<void> pumpPhone(Size logical, double top, double bottom) async {
      tester.view.physicalSize = logical * _dpr;
      tester.view.devicePixelRatio = _dpr;
      tester.view.padding = FakeViewPadding(
        top: top * _dpr,
        bottom: bottom * _dpr,
      );
      tester.view.viewPadding = FakeViewPadding(
        top: top * _dpr,
        bottom: bottom * _dpr,
      );
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme,
          home: SessionSharePreviewScreen(story: story, photoBytes: photo),
        ),
      );
      await tester.pump();
      await tester.runAsync(
        () => precacheImage(
          MemoryImage(photo),
          tester.element(find.byType(SessionStoryCard)),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull, reason: "$logical");
      expect(find.text("Brightness"), findsNothing, reason: "$logical");
      final hint = tester.widget<Text>(
        find.text("Pinch or drag the photo to reposition it."),
      );
      expect(hint.maxLines, 1, reason: "$logical");
      expect(
        tester.getSize(find.byWidget(hint)).height,
        lessThan(20),
        reason: "$logical",
      );
      final hintBottom = tester
          .getBottomLeft(find.text("Pinch or drag the photo to reposition it."))
          .dy;
      final titleTop = tester
          .getTopLeft(find.byKey(const Key("story-title")))
          .dy;
      expect(hintBottom, lessThan(titleTop), reason: "$logical");
      final hintTop = tester
          .getTopLeft(find.text("Pinch or drag the photo to reposition it."))
          .dy;
      final shareTop = tester.getTopLeft(find.text("Share")).dy;
      expect(hintTop, lessThan(shareTop), reason: "$logical");
      final cardTop = tester.getTopLeft(
        find.byKey(const Key("session-story-card")),
      );
      final cardBottom = tester.getBottomRight(
        find.byKey(const Key("session-story-card")),
      );
      final cardHeight = cardBottom.dy - cardTop.dy;
      // Wider than 9:16 of the side padding would allow the card to be
      // limited by width. It should still take most of the body.
      expect(
        cardHeight,
        greaterThan(logical.height * 0.55),
        reason: "$logical",
      );
    }

    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);

    // Narrow phone, iPhone SE, and iPhone 15 Pro Max.
    await pumpPhone(const Size(320, 568), 20, 0);
    await pumpPhone(const Size(375, 667), 20, 0);
    await pumpPhone(const Size(430, 932), 59, 34);
  });
}
