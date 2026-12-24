import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/notifications/notification_router.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/updates/app_announcement.dart";
import "package:onefitness/core/updates/app_announcement_notice.dart";
import "package:onefitness/core/updates/app_update.dart";
import "package:onefitness/features/trainer/dashboard/update_announcement_card.dart";
import "package:shared_preferences/shared_preferences.dart";

const _store = "https://apps.apple.com/app/one-fitness-marketplace/id6811959585";
const _custom = "https://example.com/one-fitness-update";

Widget _app(Widget child) {
  AppColors.apply(AppPalette.dark);
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTheme.current,
    home: Scaffold(
      backgroundColor: AppColors.bg,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(18),
        child: child,
      ),
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppAnnouncementBus.reset();
  });

  tearDown(AppAnnouncementBus.reset);

  group("UpdateAnnouncementCard", () {
    testWidgets("pre-fills the message and the default update link", (tester) async {
      await tester.pumpWidget(_app(UpdateAnnouncementCard(
        loadDefaultUrl: () async => _store,
        onSend: ({required text, required url}) async => {"sent": 1},
      )));
      await tester.pump();

      expect(find.text("Message"), findsOneWidget);
      expect(find.text("Update link (URL)"), findsOneWidget);
      expect(find.text(AppUpdateConfig.fallbackMessage), findsOneWidget);
      expect(find.text(_store), findsWidgets);
      expect(
        tester.widget<TextField>(find.byType(TextField).last).controller?.text,
        _store,
      );
      expect(
        find.textContaining("Update now, which opens the link above, and Skip"),
        findsOneWidget,
      );
    });

    testWidgets("rejects a non-empty link that is not http or https", (tester) async {
      var calls = 0;
      await tester.pumpWidget(_app(UpdateAnnouncementCard(
        loadDefaultUrl: () async => _store,
        onSend: ({required text, required url}) async {
          calls++;
          return {"sent": 1};
        },
      )));
      await tester.pump();

      await tester.enterText(find.byType(TextField).last, "apps.apple.com/one-fitness");
      await tester.pump();
      expect(find.text("The update link needs to start with http:// or https://."), findsOneWidget);

      await tester.tap(find.text("Send update notice"));
      await tester.pump();
      expect(calls, 0);
    });

    testWidgets("sends both the message and the changeable url", (tester) async {
      String? sentText;
      String? sentUrl;
      await tester.pumpWidget(_app(UpdateAnnouncementCard(
        loadDefaultUrl: () async => _store,
        onSend: ({required text, required url}) async {
          sentText = text;
          sentUrl = url;
          return {"sent": 4};
        },
      )));
      await tester.pump();

      await tester.enterText(find.byType(TextField).first, "Please install the new ONE Fitness build.");
      await tester.enterText(find.byType(TextField).last, _custom);
      await tester.pump();
      await tester.tap(find.text("Send update notice"));
      await tester.pumpAndSettle();

      expect(sentText, "Please install the new ONE Fitness build.");
      expect(sentUrl, _custom);
      expect(find.text("Sent to 4 phones."), findsOneWidget);
    });
  });

  group("client announcement notice", () {
    const announcement = AppAnnouncement(
      id: "ann-1",
      message: "A new ONE Fitness build is ready.",
      url: _custom,
    );

    testWidgets("renders the owner message and both actions", (tester) async {
      await tester.pumpWidget(_app(AppAnnouncementNotice(
        announcement: announcement,
        onUpdate: () {},
        onSkip: () {},
      )));

      expect(find.text("A new ONE Fitness build is ready."), findsOneWidget);
      expect(find.text("Update now"), findsOneWidget);
      expect(find.text("Skip"), findsOneWidget);
    });

    testWidgets("Update now opens the configured url and records the skip", (tester) async {
      Uri? opened;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAppAnnouncementNotice(
              context,
              announcement: announcement,
              launch: (uri) async {
                opened = uri;
                return true;
              },
            ),
            child: const Text("open"),
          ),
        ),
      ));

      await tester.tap(find.text("open"));
      await tester.pumpAndSettle();
      expect(find.text("A new ONE Fitness build is ready."), findsOneWidget);

      await tester.tap(find.text("Update now"));
      await tester.pumpAndSettle();

      expect(opened, Uri.parse(_custom));
      expect(find.text("Update now"), findsNothing);
      expect(await AppAnnouncementStore().isSkipped("ann-1"), isTrue);
    });

    testWidgets("Skip dismisses the notice and keeps that announcement from returning", (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAppAnnouncementNotice(
              context,
              announcement: announcement,
            ),
            child: const Text("open"),
          ),
        ),
      ));

      await tester.tap(find.text("open"));
      await tester.pumpAndSettle();
      await tester.tap(find.text("Skip"));
      await tester.pumpAndSettle();

      expect(find.text("A new ONE Fitness build is ready."), findsNothing);
      expect(await AppAnnouncementStore().isSkipped("ann-1"), isTrue);
      expect(await AppAnnouncementStore().isSkipped("ann-2"), isFalse);
    });

    testWidgets("an empty or invalid url does not crash Update now", (tester) async {
      var launched = false;
      const broken = AppAnnouncement(
        id: "ann-bad",
        message: "Please update.",
        url: "not-a-link",
      );
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAppAnnouncementNotice(
              context,
              announcement: broken,
              launch: (uri) async {
                launched = true;
                return true;
              },
            ),
            child: const Text("open"),
          ),
        ),
      ));

      await tester.tap(find.text("open"));
      await tester.pumpAndSettle();
      await tester.tap(find.text("Update now"));
      await tester.pumpAndSettle();

      expect(launched, isFalse);
      expect(find.text("Please update."), findsNothing);
      expect(await AppAnnouncementStore().isSkipped("ann-bad"), isTrue);
    });
  });

  group("NotificationRouter app-update", () {
    test("carries url, body, and announcement_id for a client tap", () {
      final target = routeNotification({
        "kind": "app-update",
        "announcement_id": "ann-9",
        "body": "Please update the app.",
        "url": _custom,
      }, role: "client");

      expect(target.screen, "dashboard");
      expect(target.openAppUpdateNotice, isTrue);
      expect(target.announcementId, "ann-9");
      expect(target.announcementBody, "Please update the app.");
      expect(target.announcementUrl, _custom);
    });

    test("staff still land on the dashboard and do not open the client notice", () {
      final coach = routeNotification({
        "kind": "app-update",
        "announcement_id": "ann-9",
        "body": "Please update the app.",
        "url": _custom,
      }, role: "coach");
      final owner = routeNotification({"kind": "app-update"}, role: "owner");

      expect(coach.screen, "dashboard");
      expect(coach.openAppUpdateNotice, isFalse);
      expect(owner.screen, "dashboard");
      expect(owner.openAppUpdateNotice, isFalse);
    });
  });

  test("saved config and push payloads fill a usable announcement", () {
    final fromConfig = AppAnnouncement.fromConfig({
      "announcement_id": "ann-3",
      "announcement_message": "New classes landed.",
      "announcement_url": _custom,
      "app_store_url": _store,
    });
    expect(fromConfig?.id, "ann-3");
    expect(fromConfig?.message, "New classes landed.");
    expect(fromConfig?.url, _custom);

    final fromPush = AppAnnouncement.fromPush({
      "announcement_id": "ann-4",
      "body": "Please update.",
    }, config: {
      "announcement_url": "not-a-url",
      "app_store_url": _store,
    });
    expect(fromPush?.url, _store);
    expect(resolveAnnouncementUrl(""), kDefaultAppStoreUrl);
    expect(announcementUrlIssue("ftp://files.example"), isNotNull);
    expect(announcementUrlIssue("https://ok.example"), isNull);
  });
}
