import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/story_video.dart";
import "package:onefitness/features/client/log_progress/session_share_card.dart";
import "package:onefitness/features/client/log_progress/story_video_ui.dart";

void main() {
  test("the trim window stays inside the video and is exactly 5 seconds", () {
    final middle = storyTrimWindow(
      videoLength: const Duration(seconds: 12),
      start: const Duration(seconds: 3),
    );
    expect(middle.start, const Duration(seconds: 3));
    expect(middle.end, const Duration(seconds: 8));
    expect(middle.length, storyClipLength);

    final pastTheEnd = storyTrimWindow(
      videoLength: const Duration(seconds: 12),
      start: const Duration(seconds: 20),
    );
    expect(pastTheEnd.start, const Duration(seconds: 7));
    expect(pastTheEnd.end, const Duration(seconds: 12));
    expect(pastTheEnd.length, storyClipLength);

    final beforeTheStart = storyTrimWindow(
      videoLength: const Duration(seconds: 9),
      start: const Duration(seconds: -4),
    );
    expect(beforeTheStart.start, Duration.zero);
    expect(beforeTheStart.end, storyClipLength);

    final short = storyTrimWindow(
      videoLength: const Duration(seconds: 3),
      start: const Duration(seconds: 1),
    );
    expect(short.start, Duration.zero);
    expect(short.end, const Duration(seconds: 3));
    expect(storyVideoNeedsTrim(const Duration(seconds: 5)), isFalse);
    expect(
      storyVideoNeedsTrim(const Duration(seconds: 5, milliseconds: 1)),
      isTrue,
    );
  });

  test(
    "a boomerang plays forward then reverse, then repeats to about 5 seconds",
    () {
      expect(boomerangCycle(4), [0, 1, 2, 3, 2, 1]);
      expect(boomerangCycle(1), [0]);
      final order = boomerangFrameOrder(
        frameCount: 4,
        frameGap: const Duration(milliseconds: 250),
      );
      expect(order.take(6).toList(), [0, 1, 2, 3, 2, 1]);
      expect(order[6], 0);
      expect(order.length, 20);
      expect(
        order.length * 250,
        greaterThanOrEqualTo(storyClipLength.inMilliseconds),
      );
      expect(order.every((index) => index >= 0 && index < 4), isTrue);
    },
  );

  testWidgets(
    "the choice sheet lists photo, video, boomerang, library, and none",
    (tester) async {
      AppColors.apply(AppPalette.dark);
      SharePhotoChoice? choice;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  choice = await showModalBottomSheet<SharePhotoChoice>(
                    context: context,
                    builder: (_) => const SharePhotoChoiceSheet(),
                  );
                },
                child: const Text("Open"),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text("Open"));
      await tester.pumpAndSettle();
      expect(find.text("Take Photo"), findsOneWidget);
      expect(find.text("Record 5s Video"), findsOneWidget);
      expect(find.text("Boomerang"), findsOneWidget);
      expect(find.text("Choose from Library"), findsOneWidget);
      expect(find.text("No Photo"), findsOneWidget);
      await tester.tap(find.text("Boomerang"));
      await tester.pumpAndSettle();
      expect(choice, SharePhotoChoice.boomerang);
    },
  );

  testWidgets("the trim screen shows a 5 second window", (tester) async {
    AppColors.apply(AppPalette.dark);
    await tester.pumpWidget(
      const MaterialApp(
        home: StoryTrimScreen(
          videoLength: Duration(seconds: 12),
          initialStart: Duration(seconds: 3),
          frames: [],
        ),
      ),
    );
    expect(find.text("0:03 – 0:08"), findsOneWidget);
    expect(find.text("Use this clip"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
