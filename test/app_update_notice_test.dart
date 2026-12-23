import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/updates/app_update.dart";
import "package:onefitness/core/updates/app_update_sheet.dart";
import "package:onefitness/core/widgets/app_buttons.dart";

const _appStore = "https://apps.apple.com/app/id000";
const _playStore = "https://play.google.com/store/apps/details?id=com.fitnessworkout.onefitness";

AppUpdateConfig noticeConfig({
  String appStoreUrl = _appStore,
  String playStoreUrl = _playStore,
}) =>
    AppUpdateConfig(
      minSupportedVersion: "1.0.0",
      latestVersion: "1.2.0",
      message: AppUpdateConfig.fallbackMessage,
      forceUpdate: false,
      appStoreUrl: appStoreUrl,
      playStoreUrl: playStoreUrl,
    );

Future<void> pumpNotice(
  WidgetTester tester, {
  required UpdatePlatform platform,
  required bool blocking,
  AppUpdateConfig? config,
  VoidCallback? onDismiss,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: AppUpdateNotice(
        config: config ?? noticeConfig(),
        blocking: blocking,
        platform: platform,
        onDismiss: onDismiss,
      ),
    ),
  );
}

void main() {
  testWidgets("iOS notice opens the App Store listing and can be dismissed when optional", (tester) async {
    var dismissed = false;
    await pumpNotice(
      tester,
      platform: UpdatePlatform.ios,
      blocking: false,
      onDismiss: () => dismissed = true,
    );

    expect(find.text("Update now"), findsOneWidget);
    expect(find.text("Not now"), findsOneWidget);
    expect(find.text("The App Store link isn't in yet."), findsNothing);
    expect(find.text("The Google Play link isn't in yet."), findsNothing);
    expect(tester.widget<BtnGold>(find.byType(BtnGold)).onPressed, isNotNull);

    await tester.tap(find.text("Not now"));
    expect(dismissed, isTrue);
  });

  testWidgets("iOS blocking notice hides Not now", (tester) async {
    await pumpNotice(
      tester,
      platform: UpdatePlatform.ios,
      blocking: true,
      onDismiss: () {},
    );

    expect(find.text("This version of the app can't be used until it's updated."), findsOneWidget);
    expect(find.text("Not now"), findsNothing);
    expect(tester.widget<BtnGold>(find.byType(BtnGold)).onPressed, isNotNull);
  });

  testWidgets("Android notice uses the Play Store listing", (tester) async {
    await pumpNotice(
      tester,
      platform: UpdatePlatform.android,
      blocking: false,
      onDismiss: () {},
    );

    expect(find.text("You can keep using this version for now."), findsOneWidget);
    expect(find.text("Not now"), findsOneWidget);
    expect(find.text("The Google Play link isn't in yet."), findsNothing);
    expect(tester.widget<BtnGold>(find.byType(BtnGold)).onPressed, isNotNull);
  });

  testWidgets("Android with a missing Play link disables Update now and never mentions the App Store", (tester) async {
    await pumpNotice(
      tester,
      platform: UpdatePlatform.android,
      blocking: true,
      config: noticeConfig(playStoreUrl: ""),
    );

    expect(find.text("The Google Play link isn't in yet."), findsOneWidget);
    expect(find.text("The App Store link isn't in yet."), findsNothing);
    expect(find.text("Not now"), findsNothing);
    expect(tester.widget<BtnGold>(find.byType(BtnGold)).onPressed, isNull);
  });

  testWidgets("Android placeholder Play link is treated as missing", (tester) async {
    await pumpNotice(
      tester,
      platform: UpdatePlatform.android,
      blocking: false,
      config: noticeConfig(playStoreUrl: "PLAY_STORE_LINK"),
      onDismiss: () {},
    );

    expect(find.text("The Google Play link isn't in yet."), findsOneWidget);
    expect(tester.widget<BtnGold>(find.byType(BtnGold)).onPressed, isNull);
    expect(find.text("Not now"), findsOneWidget);
  });

  testWidgets("iOS with a missing App Store link keeps the App Store copy", (tester) async {
    await pumpNotice(
      tester,
      platform: UpdatePlatform.ios,
      blocking: false,
      config: noticeConfig(appStoreUrl: "APP_STORE_LINK"),
      onDismiss: () {},
    );

    expect(find.text("The App Store link isn't in yet."), findsOneWidget);
    expect(find.text("The Google Play link isn't in yet."), findsNothing);
    expect(tester.widget<BtnGold>(find.byType(BtnGold)).onPressed, isNull);
  });
}
