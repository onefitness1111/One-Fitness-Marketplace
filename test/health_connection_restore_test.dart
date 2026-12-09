import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/health/health_connection.dart";
import "package:onefitness/core/health/health_stats.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/features/client/log_progress/health_section.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
  });

  group("saved connection", () {
    test(
      "the flag is per account and is still there after a new store",
      () async {
        final store = HealthConnectionStore();
        expect(await store.read("user-a"), isFalse);
        expect(await store.read(null), isFalse);
        expect(await store.read("  "), isFalse);

        await store.write("user-a", true);
        expect(await store.read("user-a"), isTrue);
        expect(await store.read("user-b"), isFalse);
        expect(
          HealthConnectionStore.keyFor("user-a"),
          isNot(HealthConnectionStore.keyFor("user-b")),
        );

        expect(await HealthConnectionStore().read("user-a"), isTrue);
        await HealthConnectionStore().write("user-a", false);
        expect(await HealthConnectionStore().read("user-a"), isFalse);
      },
    );

    test("iOS read checks do not clear a saved connection", () {
      for (final permission in <bool?>[null, false, true]) {
        expect(
          planHealthResume(
            remembered: true,
            ios: true,
            readPermission: permission,
          ),
          HealthResumeAction.read,
          reason: "permission $permission",
        );
      }
      expect(
        planHealthResume(
          remembered: true,
          ios: true,
          readPermission: false,
          needsInstall: true,
        ),
        HealthResumeAction.read,
      );
    });

    test("a missing flag never resumes and never looks like a revoke", () {
      expect(
        planHealthResume(remembered: false, ios: true, readPermission: null),
        HealthResumeAction.skip,
      );
      expect(
        planHealthResume(remembered: false, ios: false, readPermission: true),
        HealthResumeAction.skip,
      );
    });

    test(
      "Android false is a revoke, and a missing Health Connect install is not",
      () {
        expect(
          planHealthResume(remembered: true, ios: false, readPermission: false),
          HealthResumeAction.revoked,
        );
        expect(
          planHealthResume(remembered: true, ios: false, readPermission: true),
          HealthResumeAction.read,
        );
        expect(
          planHealthResume(remembered: true, ios: false, readPermission: null),
          HealthResumeAction.read,
        );
        expect(
          planHealthResume(
            remembered: true,
            ios: false,
            readPermission: false,
            needsInstall: true,
          ),
          HealthResumeAction.unavailable,
        );
      },
    );

    test("only an authorization failure forgets the connection", () {
      expect(isHealthAuthorizationFailure(const HealthAccessDenied()), isTrue);
      expect(
        isHealthAuthorizationFailure(
          PlatformException(code: "PERMISSION_ERROR", message: "denied"),
        ),
        isTrue,
      );
      expect(
        isHealthAuthorizationFailure(
          PlatformException(
            code: "HEALTH_ERROR",
            message: "Error getting health data: Authorization not determined",
          ),
        ),
        isTrue,
      );
      expect(
        isHealthAuthorizationFailure(
          PlatformException(code: "HEALTH_ERROR", message: "HealthKit error 5"),
        ),
        isTrue,
      );
      expect(
        isHealthAuthorizationFailure(
          Exception("SecurityException: Permission not granted for Steps"),
        ),
        isTrue,
      );
      expect(
        isHealthAuthorizationFailure(
          PlatformException(
            code: "HEALTH_ERROR",
            message: "Protected health data is inaccessible",
          ),
        ),
        isFalse,
      );
      expect(isHealthAuthorizationFailure(Exception("network")), isFalse);
      expect(
        isHealthAuthorizationFailure(Exception("Couldn't read health data.")),
        isFalse,
      );
    });
  });

  testWidgets("a saved iPhone connection resumes without asking again", (
    tester,
  ) async {
    final harness = _Harness();
    await harness.pump(tester, accountId: "client-9");
    expect(harness.prompts, 0);
    expect(harness.resumes, 0);
    expect(find.text("Connect a device"), findsOneWidget);
    expect(find.text("Continue with Apple Health"), findsNothing);

    await tester.tap(find.text("Connect a device"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Continue with Apple Health"));
    await tester.pumpAndSettle();

    expect(harness.prompts, 1);
    expect(harness.resumes, 0);
    expect(find.text("Refresh"), findsOneWidget);
    expect(find.textContaining("8,432"), findsWidgets);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(HealthConnectionStore.keyFor("client-9")), isTrue);
    expect(prefs.getBool(HealthConnectionStore.keyFor("client-8")), isNull);

    await harness.pump(
      tester,
      accountId: "client-9",
      key: const ValueKey("reopen"),
    );
    expect(harness.prompts, 1);
    expect(harness.resumes, 1);
    expect(find.text("Connect a device"), findsNothing);
    expect(find.text("Continue with Apple Health"), findsNothing);
    expect(find.text("Refresh"), findsOneWidget);
    expect(find.textContaining("8,432"), findsWidgets);

    await tester.tap(find.text("Refresh"));
    await tester.pumpAndSettle();
    expect(harness.prompts, 1);
    expect(harness.resumes, 2);
    expect(find.text("Continue with Apple Health"), findsNothing);

    await harness.pump(
      tester,
      accountId: "client-8",
      key: const ValueKey("other-account"),
    );
    expect(find.text("Connect a device"), findsOneWidget);
    expect(harness.resumes, 2);
    expect(harness.prompts, 1);
  });

  testWidgets("disconnect is the in-app way back to Connect", (tester) async {
    final harness = _Harness();
    await harness.seed("client-9");
    await harness.pump(tester, accountId: "client-9");
    expect(find.text("Refresh"), findsOneWidget);
    expect(harness.prompts, 0);

    await tester.tap(find.text("Disconnect"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Yes, disconnect"));
    await tester.pumpAndSettle();

    expect(find.text("Connect a device"), findsOneWidget);
    expect(find.textContaining("Disconnected"), findsOneWidget);
    expect(harness.prompts, 0);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(HealthConnectionStore.keyFor("client-9")), isFalse);

    await harness.pump(
      tester,
      accountId: "client-9",
      key: const ValueKey("after-disconnect"),
    );
    expect(find.text("Connect a device"), findsOneWidget);
    expect(harness.resumes, 1);
    expect(harness.prompts, 0);
  });

  testWidgets("an authorization error on resume shows Connect again", (
    tester,
  ) async {
    final harness = _Harness()..resumeError = const HealthAccessDenied();
    await harness.seed("client-9");
    await harness.pump(tester, accountId: "client-9");
    expect(find.text("Connect a device"), findsOneWidget);
    expect(find.textContaining("health settings"), findsOneWidget);
    expect(harness.prompts, 0);
    expect(harness.resumes, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(HealthConnectionStore.keyFor("client-9")), isFalse);
  });

  testWidgets(
    "a read failure that is not an authorization error stays connected",
    (tester) async {
      final harness = _Harness()..resumeError = Exception("network");
      await harness.seed("client-9");
      await harness.pump(tester, accountId: "client-9");
      expect(find.text("Refresh"), findsOneWidget);
      expect(find.text("Connect a device"), findsNothing);
      expect(find.textContaining("Still connected"), findsOneWidget);
      expect(harness.prompts, 0);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(HealthConnectionStore.keyFor("client-9")), isTrue);
    },
  );

  testWidgets("Health Connect saying no forgets the flag without a prompt", (
    tester,
  ) async {
    final harness = _Harness(ios: false);
    await harness.seed("client-9");
    await harness.pump(tester, accountId: "client-9");
    expect(find.text("Connect a device"), findsOneWidget);
    expect(find.text("Continue with Health Connect"), findsNothing);
    expect(harness.resumes, 0);
    expect(harness.prompts, 0);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(HealthConnectionStore.keyFor("client-9")), isFalse);
  });

  testWidgets("a missing Health Connect install keeps the saved connection", (
    tester,
  ) async {
    final harness = _Harness(ios: false, needsInstall: true);
    await harness.seed("client-9");
    await harness.pump(tester, accountId: "client-9");
    expect(find.text("Refresh"), findsOneWidget);
    expect(find.textContaining("Install Health Connect"), findsOneWidget);
    expect(harness.resumes, 0);
    expect(harness.prompts, 0);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(HealthConnectionStore.keyFor("client-9")), isTrue);
  });
}

class _Harness {
  _Harness({this.ios = true, this.needsInstall = false});

  final bool ios;
  final bool needsInstall;
  Object? resumeError;
  int prompts = 0;
  int resumes = 0;

  Future<void> seed(String accountId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(HealthConnectionStore.keyFor(accountId), true);
  }

  Future<void> pump(
    WidgetTester tester, {
    required String accountId,
    Key? key,
  }) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: HealthSection(
              key: key,
              platform: ios ? HealthPlatform.ios : HealthPlatform.android,
              resolveAccount: false,
              accountId: accountId,
              loadShare: (_) async => false,
              probeAccess: () async =>
                  HealthAccessProbe(granted: false, needsInstall: needsInstall),
              resumeRead: () async {
                resumes += 1;
                final error = resumeError;
                if (error != null) throw error;
                return _reading();
              },
              read: () async {
                prompts += 1;
                return _reading();
              },
              save: (_, _) async => persistOutcome(requestedShare: false),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

HealthReading _reading() {
  final now = DateTime.now();
  return HealthReading(
    days: [
      HealthDay(
        day: dateOnly(now),
        steps: 8432,
        sleepMinutes: 372,
        weightLb: 172,
      ),
    ],
    workouts: const [],
    syncedAt: now,
    sourceId: "apple_health",
    sourceLabel: "Apple Health",
  );
}
