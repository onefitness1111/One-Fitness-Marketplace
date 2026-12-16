import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/platform/social_share_plan.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/session_story.dart";
import "package:onefitness/data/models/workout_log.dart";
import "package:onefitness/features/client/log_progress/session_share_card.dart";

WorkoutLogEntry _log() {
  return const WorkoutLogEntry(
    id: "s",
    date: "2026-12-09",
    programId: "prog",
    programName: "Strength",
    dayId: "d1",
    dayTitle: "Pull - Strength",
  );
}

Future<void> _pump(
  WidgetTester tester, {
  required Future<String?> Function(ShareDestination destination) onShare,
}) async {
  final story = buildSessionStory(log: _log(), earlierLogs: const []);
  await tester.pumpWidget(
    MaterialApp(
      home: SessionSharePreviewScreen(
        story: story,
        shareHandler: onShare,
      ),
    ),
  );
  await tester.pump();
}

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));

  testWidgets("the share screen shows four one-word round buttons and More options", (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tapped = <ShareDestination>[];
    await _pump(tester, onShare: (destination) async {
      tapped.add(destination);
      return null;
    });

    expect(find.text("Story"), findsOneWidget);
    expect(find.text("Reel"), findsOneWidget);
    expect(find.text("Facebook"), findsOneWidget);
    expect(find.text("X"), findsOneWidget);
    expect(find.text("More options"), findsOneWidget);
    expect(find.text("Instagram Story"), findsNothing);
    expect(find.text("Share"), findsNothing);

    final story = tester.getCenter(find.text("Story")).dx;
    final reel = tester.getCenter(find.text("Reel")).dx;
    final facebook = tester.getCenter(find.text("Facebook")).dx;
    final x = tester.getCenter(find.text("X")).dx;
    expect(story, lessThan(reel));
    expect(reel, lessThan(facebook));
    expect(facebook, lessThan(x));

    await tester.tap(find.byKey(const Key("share-dest-more")));
    await tester.pump();
    expect(tapped, [ShareDestination.more]);
  });

  testWidgets("a missing app shows the gold fallback and does not use red", (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tapped = <ShareDestination>[];
    await _pump(tester, onShare: (destination) async {
      tapped.add(destination);
      return planShareDestination(
        destination: destination,
        video: false,
        ios: true,
        installed: false,
        metaAppId: "META_APP_ID_PLACEHOLDER",
      ).notice;
    });

    await tester.tap(find.byKey(const Key("share-dest-story")));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(tapped, [ShareDestination.story]);
    expect(find.text(instagramMissingNotice), findsOneWidget);
    final notice = tester.widget<Text>(find.text(instagramMissingNotice));
    expect(notice.style?.color, shareCardGold);
    expect(notice.style?.color, isNot(const Color(0xFFE05555)));
  });
}
