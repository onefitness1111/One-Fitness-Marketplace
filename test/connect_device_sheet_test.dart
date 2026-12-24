import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/core/health/health_stats.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/text_scale.dart";
import "package:onefitness/features/client/log_progress/connect_device_sheet.dart";

const _phone = Size(375, 812);
const _statusBar = 59.0;

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));

  Future<void> setPhone(WidgetTester tester, {double textScale = 1.0, double top = 0}) async {
    tester.view.physicalSize = _phone;
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = FakeViewPadding(top: top);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  Widget app({required Widget home, double textScale = 1.0, double top = 0}) {
    return MaterialApp(
      builder: (context, child) {
        final media = MediaQuery.of(context).copyWith(
          size: _phone,
          padding: EdgeInsets.only(top: top),
          viewPadding: EdgeInsets.only(top: top),
          textScaler: TextScaler.linear(textScale),
        );
        return MediaQuery(
          data: media.copyWith(textScaler: clampAppTextScaler(media.textScaler)),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: home,
    );
  }

  Future<String?> openSheet(
    WidgetTester tester, {
    HealthPlatform platform = HealthPlatform.ios,
    bool healthConnected = false,
    bool connecting = false,
    double textScale = 1.0,
    double top = 0,
  }) async {
    String? choice;
    await tester.pumpWidget(
      app(
        textScale: textScale,
        top: top,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                choice = await showConnectDeviceSheet(
                  context,
                  platform: platform,
                  healthConnected: healthConnected,
                  connecting: connecting,
                );
              },
              child: const Text("open"),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text("open"));
    await tester.pumpAndSettle();
    return choice;
  }

  testWidgets("disconnected Apple Watch and Oura cards offer Connect via Apple Health", (tester) async {
    await setPhone(tester);
    await openSheet(tester);

    expect(find.text("Apple Watch"), findsOneWidget);
    expect(find.text("Oura Ring"), findsOneWidget);
    expect(find.text("Connect via Apple Health"), findsNWidgets(2));
    expect(find.byKey(const Key("connect-apple_watch")), findsOneWidget);
    expect(find.byKey(const Key("connect-oura")), findsOneWidget);
    expect(find.text("Continue with Apple Health"), findsOneWidget);
  });

  testWidgets("tapping Apple Watch Connect via Apple Health starts the Apple Health flow", (tester) async {
    await setPhone(tester);
    String? choice;
    await tester.pumpWidget(
      app(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                choice = await showConnectDeviceSheet(context, platform: HealthPlatform.ios);
              },
              child: const Text("open"),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text("open"));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key("connect-apple_watch")));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("connect-apple_watch")));
    await tester.pumpAndSettle();
    expect(choice, "apple_health");
  });

  testWidgets("tapping Oura Ring Connect via Apple Health starts the Apple Health flow", (tester) async {
    await setPhone(tester);
    String? choice;
    await tester.pumpWidget(
      app(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                choice = await showConnectDeviceSheet(context, platform: HealthPlatform.ios);
              },
              child: const Text("open"),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text("open"));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key("connect-oura")));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("connect-oura")));
    await tester.pumpAndSettle();
    expect(choice, "apple_health");
  });

  testWidgets("connected Apple Watch and Oura cards show Connected via Apple Health", (tester) async {
    await setPhone(tester);
    await openSheet(tester, healthConnected: true);

    expect(find.text("Connected via Apple Health"), findsNWidgets(3));
    expect(find.byKey(const Key("apple_watch-health-status")), findsOneWidget);
    expect(find.byKey(const Key("oura-health-status")), findsOneWidget);
    expect(find.text("Connect via Apple Health"), findsNothing);
    expect(find.textContaining("Apple Health sync is turned on in the Oura app"), findsOneWidget);
  });

  testWidgets("connecting locks the Apple Health buttons so a second tap cannot fire", (tester) async {
    await setPhone(tester);
    String? choice;
    await tester.pumpWidget(
      app(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                choice = await showConnectDeviceSheet(
                  context,
                  platform: HealthPlatform.ios,
                  connecting: true,
                );
              },
              child: const Text("open"),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text("open"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text("Asking the phone for health access…"), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key("connect-apple_watch")));
    await tester.tap(find.byKey(const Key("connect-apple_watch")), warnIfMissed: false);
    await tester.pump();
    expect(choice, isNull);
    expect(find.byKey(const Key("connect-device-header")), findsOneWidget);
  });

  testWidgets("Android keeps Health Connect and never offers Connect via Apple Health", (tester) async {
    await setPhone(tester);
    await openSheet(tester, platform: HealthPlatform.android);

    expect(find.text("Continue with Health Connect"), findsOneWidget);
    expect(find.text("Connect via Apple Health"), findsNothing);
    expect(find.text("Connected via Apple Health"), findsNothing);
    expect(find.text("Apple Watch"), findsNothing);
    expect(find.text("Oura Ring"), findsOneWidget);
  });

  testWidgets("full-screen devices page respects the status-bar inset and large text", (tester) async {
    await setPhone(tester, textScale: 1.35, top: _statusBar);
    await tester.pumpWidget(
      app(
        textScale: 1.35,
        top: _statusBar,
        home: const Scaffold(
          body: ConnectDeviceSheet(platform: HealthPlatform.ios),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final titleTop = tester.getTopLeft(find.text("Connect a device")).dy;
    expect(titleTop, greaterThanOrEqualTo(_statusBar));

    await tester.drag(find.byKey(const Key("connect-device-scroll")), const Offset(0, -420));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(tester.getTopLeft(find.text("Connect a device")).dy, greaterThanOrEqualTo(_statusBar));
    final headerBottom = tester.getBottomLeft(find.byKey(const Key("connect-device-header"))).dy;
    expect(headerBottom, greaterThan(_statusBar));
    _expectClippedSheetTextBelowStatusBar(tester, _statusBar);
  });

  testWidgets("devices sheet keeps scrolled cards below the status bar at 1.35x text", (tester) async {
    await setPhone(tester, textScale: 1.35, top: _statusBar);
    await openSheet(tester, textScale: 1.35, top: _statusBar);

    expect(tester.takeException(), isNull);
    expect(find.text("Connect a device"), findsOneWidget);
    expect(tester.getTopLeft(find.text("Connect a device")).dy, greaterThanOrEqualTo(_statusBar));

    await tester.drag(find.byKey(const Key("connect-device-scroll")), const Offset(0, -480));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getTopLeft(find.text("Connect a device")).dy, greaterThanOrEqualTo(_statusBar));
    _expectClippedSheetTextBelowStatusBar(tester, _statusBar);
  });
}

void _expectClippedSheetTextBelowStatusBar(WidgetTester tester, double statusBar) {
  final sheet = find.byType(ConnectDeviceSheet);
  expect(sheet, findsOneWidget);
  final clip = tester.getRect(find.byKey(const Key("connect-device-scroll")));
  for (final element in find.descendant(of: sheet, matching: find.byType(Text)).evaluate()) {
    final box = element.renderObject;
    if (box is! RenderBox || !box.hasSize || !box.attached) continue;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final visible = rect.intersect(clip);
    if (visible.isEmpty) continue;
    if (visible.top < statusBar) {
      final text = (element.widget as Text).data ?? "";
      fail('"$text" overlaps the status bar (top ${visible.top}, status bar $statusBar)');
    }
  }
}
