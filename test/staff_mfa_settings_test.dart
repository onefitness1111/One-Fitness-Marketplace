import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/auth/staff_mfa.dart";
import "package:supabase_flutter/supabase_flutter.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/features/auth/staff_mfa_settings.dart";

import "staff_mfa_fakes.dart";

Widget _app(Widget home) {
  return MaterialApp(
    theme: AppTheme.current,
    home: Scaffold(
      backgroundColor: AppColors.bg,
      body: home,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppColors.apply(AppPalette.dark);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == "Clipboard.setData") return null;
      if (call.method == "Clipboard.getData") {
        return <String, dynamic>{"text": "SAMPLESETUPKEY"};
      }
      return null;
    });
  });

  tearDown(() {
    AppColors.apply(AppPalette.dark);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets("settings row shows Off when no verified factor is enrolled", (tester) async {
    final gateway = FakeStaffMfaGateway();
    var opened = false;
    await tester.pumpWidget(
      _app(
        StaffTwoFactorSetting(
          gateway: gateway,
          onOpenSetup: () => opened = true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text("Two-Factor Authentication"), findsOneWidget);
    expect(find.byKey(const Key("staff-mfa-setting-state")), findsOneWidget);
    expect(find.text("Off"), findsOneWidget);

    await tester.tap(find.byKey(const Key("staff-mfa-setting")));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
  });

  testWidgets("settings row shows On when a verified factor is enrolled", (tester) async {
    final gateway = FakeStaffMfaGateway(
      factors: [const StaffTotpFactor(id: "factor-1", verified: true)],
    );
    await tester.pumpWidget(
      _app(
        StaffTwoFactorSetting(
          gateway: gateway,
          onOpenSetup: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text("On"), findsOneWidget);
  });

  testWidgets("setup copies the key, opens the authenticator link, verifies, and ignores stale unverified factors", (tester) async {
    final gateway = FakeStaffMfaGateway(
      factors: [const StaffTotpFactor(id: "stale", verified: false)],
    );
    var enabled = false;
    Uri? launched;
    await tester.pumpWidget(
      _app(
        StaffMfaSetupScreen(
          gateway: gateway,
          onBack: () {},
          onEnabled: () => enabled = true,
          launchUri: (uri) async {
            launched = uri;
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text("1"), findsOneWidget);
    expect(find.textContaining("Apple Passwords"), findsWidgets);
    expect(find.textContaining("Google Authenticator"), findsWidgets);
    expect(find.textContaining("Enter Setup Key"), findsOneWidget);
    expect(find.text("SAMPLESETUPKEY"), findsOneWidget);
    expect(gateway.unenrolled, contains("stale"));
    expect(gateway.enrollCalls, 1);

    await tester.ensureVisible(find.byKey(const Key("staff-mfa-open-authenticator")));
    await tester.tap(find.byKey(const Key("staff-mfa-open-authenticator")));
    await tester.pump();
    expect(launched?.scheme, "otpauth");

    await tester.ensureVisible(find.byKey(const Key("staff-mfa-copy-key")));
    await tester.tap(find.byKey(const Key("staff-mfa-copy-key")));
    await tester.pump();
    expect(find.text("Copied"), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key("staff-mfa-setup-code")));
    await tester.enterText(find.byKey(const Key("staff-mfa-setup-code")), "123456");
    await tester.ensureVisible(find.byKey(const Key("staff-mfa-verify")));
    await tester.tap(find.byKey(const Key("staff-mfa-verify")));
    await tester.pumpAndSettle();
    expect(gateway.verifiedCodes, ["123456"]);
    expect(gateway.ensureAal2Calls, greaterThan(0));
    expect(gateway.level, AuthenticatorAssuranceLevels.aal2);
    expect(enabled, isTrue);
  });

  testWidgets("opening an authenticator falls back when no app handles otpauth", (tester) async {
    final gateway = FakeStaffMfaGateway();
    await tester.pumpWidget(
      _app(
        StaffMfaSetupScreen(
          gateway: gateway,
          onBack: () {},
          onEnabled: () {},
          launchUri: (_) async => false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key("staff-mfa-open-authenticator")));
    await tester.tap(find.byKey(const Key("staff-mfa-open-authenticator")));
    await tester.pump();
    expect(find.textContaining("No authenticator app opened"), findsOneWidget);
  });

  testWidgets("cancel cleans up the newly created unverified factor", (tester) async {
    final gateway = FakeStaffMfaGateway();
    var backed = false;
    await tester.pumpWidget(
      _app(
        StaffMfaSetupScreen(
          gateway: gateway,
          onBack: () => backed = true,
          onEnabled: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(gateway.lastEnrolledId, "new-factor");

    await tester.scrollUntilVisible(
      find.byKey(const Key("staff-mfa-cancel")),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key("staff-mfa-cancel")));
    await tester.pumpAndSettle();
    expect(backed, isTrue);
    expect(gateway.unenrolled, contains("new-factor"));
    expect(gateway.factors.where((factor) => !factor.verified), isEmpty);
  });

  testWidgets("turning MFA off asks first, then shows Off", (tester) async {
    final gateway = FakeStaffMfaGateway(
      factors: [const StaffTotpFactor(id: "factor-1", verified: true)],
      level: AuthenticatorAssuranceLevels.aal2,
    );
    await tester.pumpWidget(
      _app(
        StaffTwoFactorSetting(
          gateway: gateway,
          onOpenSetup: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("staff-mfa-setting")));
    await tester.pumpAndSettle();
    expect(find.text("Turn off Two-Factor Authentication?"), findsOneWidget);

    await tester.tap(find.text("Keep on"));
    await tester.pumpAndSettle();
    expect(find.text("On"), findsOneWidget);
    expect(gateway.unenrolled, isEmpty);

    await tester.tap(find.byKey(const Key("staff-mfa-setting")));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Turn off"));
    await tester.pumpAndSettle();
    expect(gateway.unenrolled, ["factor-1"]);
    expect(find.text("Off"), findsOneWidget);
  });

  testWidgets("turning MFA off at aal1 asks for the current 6-digit code first", (tester) async {
    final gateway = FakeStaffMfaGateway(
      factors: [const StaffTotpFactor(id: "factor-1", verified: true)],
      level: AuthenticatorAssuranceLevels.aal1,
    );
    await tester.pumpWidget(
      _app(
        StaffTwoFactorSetting(
          gateway: gateway,
          onOpenSetup: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("staff-mfa-setting")));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Turn off"));
    await tester.pumpAndSettle();
    expect(find.text("On"), findsOneWidget);
    expect(find.byKey(const Key("staff-mfa-turn-off-code")), findsOneWidget);
    expect(gateway.unenrolled, isEmpty);

    await tester.enterText(find.byKey(const Key("staff-mfa-turn-off-code")), "123456");
    await tester.tap(find.byKey(const Key("staff-mfa-turn-off-confirm")));
    await tester.pumpAndSettle();
    expect(gateway.verifiedCodes, ["123456"]);
    expect(gateway.unenrolled, ["factor-1"]);
    expect(find.text("Off"), findsOneWidget);
  });

  testWidgets("a failed unenroll keeps MFA on and shows a gold warning", (tester) async {
    final gateway = FakeStaffMfaGateway(
      factors: [const StaffTotpFactor(id: "factor-1", verified: true)],
      level: AuthenticatorAssuranceLevels.aal2,
      failUnenroll: true,
    );
    await tester.pumpWidget(
      _app(
        StaffTwoFactorSetting(
          gateway: gateway,
          onOpenSetup: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("staff-mfa-setting")));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Turn off"));
    await tester.pumpAndSettle();
    expect(find.text("On"), findsOneWidget);
    expect(find.textContaining("Could not turn Two-Factor Authentication off"), findsOneWidget);
    final warning = tester.widget<Text>(
      find.textContaining("Could not turn Two-Factor Authentication off"),
    );
    expect(warning.style?.color, AppColors.gold);
  });

  test("enroll retries after cleaning a leftover unverified factor", () async {
    final gateway = FakeStaffMfaGateway(
      factors: [const StaffTotpFactor(id: "stale", verified: false)],
      failEnrollOnce: true,
    );
    final enrolled = await startStaffTotpEnrollment(gateway);
    expect(enrolled.secret, "SAMPLESETUPKEY");
    expect(gateway.unenrolled, contains("stale"));
    expect(gateway.enrollCalls, 2);
  });
}
