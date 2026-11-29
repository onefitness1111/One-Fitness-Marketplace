import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";
import "package:onefitness/core/notifications/ios_preview_tip.dart";
import "package:onefitness/features/client/drawer_screens/profile_settings_screen.dart";

void main() {
  test("Notifications row summarizes app and text settings", () {
    expect(
      notificationsRowDetail(pushOptIn: true, pushAllowedOnDevice: true, smsOptIn: true),
      "App notifications on · Texts on",
    );
    expect(
      notificationsRowDetail(pushOptIn: false, pushAllowedOnDevice: true, smsOptIn: false),
      "App notifications off · Texts off",
    );
    expect(
      notificationsRowDetail(pushOptIn: true, pushAllowedOnDevice: false, smsOptIn: true),
      "App notifications off in phone settings · Texts on",
    );
  });

  test("STOP note tells them to text START", () {
    expect(kSmsRestartNote, contains("START"));
    expect(kSmsRestartNote, contains("ONE Fitness"));
  });

  testWidgets("tapping Notifications opens the app + text switches", (tester) async {
    final original = FlutterError.onError;
    FlutterError.onError = (d) {
      if (d.exceptionAsString().contains("overflowed by")) return;
      original?.call(d);
    };
    addTearDown(() => FlutterError.onError = original);
    tester.view.physicalSize = const Size(500, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(home: Scaffold(body: ProfileSettingsScreen(onReschedule: (_) {}))),
    ));
    await tester.pumpAndSettle();
    expect(find.text("App notifications"), findsNothing);
    await tester.tap(find.text("Notifications"));
    await tester.pumpAndSettle();
    expect(find.text("Notification Preferences"), findsOneWidget);
    expect(find.text("App notifications"), findsOneWidget);
    expect(find.text("Text messages (SMS)"), findsOneWidget);
    expect(find.text(kSmsRestartNote), findsNothing, reason: "only after a STOP");
  });

  group("iOS lock-screen previews tip", () {
    setUp(() => SharedPreferences.setMockInitialValues({}));
    tearDown(() => debugIosPreviewTipPlatformOverride = null);

    test("shown once on iPhone, remembered in local prefs", () async {
      debugIosPreviewTipPlatformOverride = true;
      expect(await takeIosPreviewTipOnce(), isTrue);
      expect(await takeIosPreviewTipOnce(), isFalse);
      expect((await SharedPreferences.getInstance()).getBool(kIosPreviewTipShownKey), isTrue);
    });

    test("never on web or Android", () async {
      debugIosPreviewTipPlatformOverride = false;
      expect(await takeIosPreviewTipOnce(), isFalse);
    });

    test("steps name the Settings path", () {
      expect(kIosPreviewTipBody, contains("Settings app > Notifications > ONE Fitness > Show Previews > Always"));
    });

    testWidgets("note shows under App notifications only on iPhone", (tester) async {
      debugIosPreviewTipPlatformOverride = true;
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: IosPreviewTipNote())));
      expect(find.textContaining("Show Previews"), findsOneWidget);
      debugIosPreviewTipPlatformOverride = false;
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: IosPreviewTipNote(key: ValueKey(2)))));
      expect(find.textContaining("Show Previews"), findsNothing);
    });
  });
}

