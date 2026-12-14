import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/core/health/health_stats.dart";
import "package:onefitness/core/health/whoop_link.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/features/client/log_progress/connect_device_sheet.dart";

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));

  test("a phone save omits WHOOP-only columns", () {
    final row = HealthDay(
      day: DateTime(2026, 12, 14),
      steps: 100,
      hrvMs: null,
      recoveryPct: 70,
      strain: 8,
      sleepPerformancePct: 90,
    ).toRow("client-1");
    expect(row["steps"], 100);
    expect(row.containsKey("hrv_ms"), isTrue);
    expect(row["hrv_ms"], isNull);
    expect(row.containsKey("recovery_pct"), isFalse);
    expect(row.containsKey("strain"), isFalse);
    expect(row.containsKey("sleep_performance_pct"), isFalse);
    expect(row.containsKey("field_sources"), isFalse);
  });

  test("the screen keeps phone numbers and shows WHOOP where the phone is empty", () {
    final day = DateTime(2026, 12, 14);
    final phone = HealthReading(
      days: [HealthDay(day: day, steps: 11000, sleepMinutes: 400)],
      workouts: [
        HealthWorkout(
          externalId: "apple-1",
          startedAt: DateTime.utc(2026, 12, 14, 16),
          endedAt: DateTime.utc(2026, 12, 14, 17),
          activity: "Run",
          source: "apple_health",
        ),
      ],
      syncedAt: day,
      sourceId: "apple_health",
      sourceLabel: "Apple Health",
    );
    final shown = overlayHealthReading(
      phone: phone,
      serverDays: [
        HealthDay(
          day: day,
          steps: 1000,
          sleepMinutes: 200,
          hrvMs: 44,
          recoveryPct: 67,
          strain: 12.4,
          sleepPerformancePct: 86,
        ),
      ],
      serverWorkouts: [
        HealthWorkout(
          externalId: "whoop:overlap",
          startedAt: DateTime.utc(2026, 12, 14, 16, 2),
          endedAt: DateTime.utc(2026, 12, 14, 16, 40),
          activity: "Run",
          source: "whoop",
        ),
        HealthWorkout(
          externalId: "whoop:solo",
          startedAt: DateTime.utc(2026, 12, 13, 18),
          endedAt: DateTime.utc(2026, 12, 13, 18, 30),
          activity: "Strength",
          source: "whoop",
        ),
      ],
    );
    final today = shown!.dayOn(day)!;
    expect(today.steps, 11000);
    expect(today.sleepMinutes, 400);
    expect(today.hrvMs, 44);
    expect(today.recoveryPct, 67);
    expect(today.strain, 12.4);
    expect(today.sleepPerformancePct, 86);
    expect(shown.workouts.map((workout) => workout.externalId), ["apple-1", "whoop:solo"]);
    expect(shown.sourceLabel, "Apple Health, WHOOP");
  });

  test("a WHOOP-only reading uses the server values", () {
    final day = DateTime(2026, 12, 14);
    final shown = overlayHealthReading(
      serverDays: [HealthDay(day: day, steps: 9000, recoveryPct: 71, strain: 10, sleepPerformancePct: 80)],
      whoopSyncedAt: day,
    );
    expect(shown!.sourceId, "whoop");
    expect(shown.sourceLabel, "WHOOP");
    expect(shown.dayOn(day)!.steps, 9000);
    expect(shown.dayOn(day)!.recoveryPct, 71);
  });

  test("the deep link reports success and a cancelled sign-in", () {
    final events = <WhoopReturn>[];
    final sub = WhoopReturns.stream.listen(events.add);
    addTearDown(sub.cancel);
    WhoopReturns.handle(Uri.parse("onefitness://whoop?result=connected"));
    WhoopReturns.handle(Uri.parse("onefitness://whoop?result=error&reason=denied"));
    WhoopReturns.handle(Uri.parse("onefitness://checkout-return?stripe=success"));
    expect(events, hasLength(2));
    expect(events.first.ok, isTrue);
    expect(events.last.ok, isFalse);
    expect(events.last.reason, "denied");
    expect(whoopErrorMessage("denied"), "WHOOP sign-in was cancelled.");
  });

  testWidgets("Connect WHOOP shows the notice before it leaves the sheet", (tester) async {
    String? choice;
    await tester.pumpWidget(
      MaterialApp(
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
    expect(find.text("Connect WHOOP"), findsOneWidget);
    expect(find.textContaining("only if you turn sharing on"), findsWidgets);
    expect(find.text("Coming soon"), findsOneWidget);

    await tester.tap(find.byKey(const Key("connect-whoop")));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key("whoop-notice")), findsOneWidget);
    expect(find.text("Continue"), findsOneWidget);
    await tester.tap(find.byKey(const Key("whoop-notice-cancel")));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key("whoop-notice")), findsNothing);
    expect(choice, isNull);

    await tester.tap(find.byKey(const Key("connect-whoop")));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("whoop-notice-continue")));
    await tester.pumpAndSettle();
    expect(choice, "whoop");
  });

  testWidgets("a connected WHOOP link shows last synced and disconnect", (tester) async {
    String? choice;
    final now = DateTime(2026, 12, 14, 8);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                choice = await showConnectDeviceSheet(
                  context,
                  platform: HealthPlatform.android,
                  now: now,
                  whoop: WhoopLinkStatus(connected: true, lastSyncedAt: DateTime(2026, 12, 14, 6, 2)),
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
    expect(find.byKey(const Key("whoop-connected")), findsOneWidget);
    expect(find.text("Connected · Last synced today at 6:02 AM"), findsOneWidget);
    expect(find.text("Continue with Health Connect"), findsOneWidget);
    expect(find.text("Sign in to Fitbit"), findsNothing);
    await tester.tap(find.byKey(const Key("disconnect-whoop")));
    await tester.pumpAndSettle();
    expect(choice, "whoop_disconnect");
  });
}
