import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/auth/staff_mfa.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/features/auth/staff_mfa_screen.dart";
import "package:supabase_flutter/supabase_flutter.dart";

import "staff_mfa_fakes.dart";

void main() {
  tearDown(() => AppColors.apply(AppPalette.dark));

  test("clients are not asked for staff MFA", () {
    final status = staffMfaStatusFrom(
      role: "client",
      enrolled: false,
      currentLevel: AuthenticatorAssuranceLevels.aal1,
    );
    expect(status.blocking, isFalse);
    expect(status.needsVerification, isFalse);
  });

  test("a coach with no verified factor is not blocked on sign-in", () {
    final status = staffMfaStatusFrom(
      role: "coach",
      enrolled: false,
      currentLevel: AuthenticatorAssuranceLevels.aal1,
    );
    expect(status.needsEnrollment, isTrue);
    expect(status.needsVerification, isFalse);
    expect(status.blocking, isFalse);
  });

  test("an owner with no verified factor is not blocked on sign-in", () {
    final status = staffMfaStatusFrom(
      role: "owner",
      enrolled: false,
      currentLevel: AuthenticatorAssuranceLevels.aal1,
    );
    expect(status.blocking, isFalse);
  });

  test("listFactors totp bucket is verified-only, so cleanup reads every totp factor", () {
    // Guard the live gateway contract: gotrue's `.totp` list drops unverified
    // factors. The app lists `.all` and keeps every totp factor instead.
    expect(staffHasVerifiedTotp(const [
      StaffTotpFactor(id: "stale", verified: false),
    ]), isFalse);
  });

  test("an unverified leftover factor does not count as enrolled", () async {
    final gateway = FakeStaffMfaGateway(
      factors: [
        const StaffTotpFactor(id: "stale", verified: false),
      ],
    );
    final status = await readStaffMfaStatus(role: "coach", gateway: gateway);
    expect(status.enrolled, isFalse);
    expect(status.blocking, isFalse);
    expect(status.factorId, isNull);
  });

  test("a coach with a verified factor at aal1 is prompted for the 6-digit code", () {
    final status = staffMfaStatusFrom(
      role: "coach",
      enrolled: true,
      currentLevel: AuthenticatorAssuranceLevels.aal1,
      factorId: "factor-1",
    );
    expect(status.needsVerification, isTrue);
    expect(status.blocking, isTrue);
  });

  test("an owner with a verified factor at aal1 is prompted for the 6-digit code", () {
    final status = staffMfaStatusFrom(
      role: "owner",
      enrolled: true,
      currentLevel: AuthenticatorAssuranceLevels.aal1,
      factorId: "factor-1",
    );
    expect(status.needsChallenge, isTrue);
    expect(status.blocking, isTrue);
  });

  test("aal2 with a verified factor opens the staff shell", () {
    final status = staffMfaStatusFrom(
      role: "owner",
      enrolled: true,
      currentLevel: AuthenticatorAssuranceLevels.aal2,
      factorId: "factor-1",
    );
    expect(status.blocking, isFalse);
    expect(status.satisfied, isTrue);
  });

  test("a client with a verified factor is still never prompted", () async {
    final gateway = FakeStaffMfaGateway(
      factors: [
        const StaffTotpFactor(id: "factor-1", verified: true),
      ],
      level: AuthenticatorAssuranceLevels.aal1,
    );
    final status = await readStaffMfaStatus(role: "client", gateway: gateway);
    expect(status.blocking, isFalse);
    expect(gateway.listCalls, 0);
  });

  testWidgets("challenge screen asks for the authenticator code and can sign out", (tester) async {
    AppColors.apply(AppPalette.dark);
    var signedOut = false;
    var satisfied = false;
    final gateway = FakeStaffMfaGateway(
      factors: [const StaffTotpFactor(id: "factor-1", verified: true)],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.current,
        home: StaffMfaScreen(
          status: staffMfaStatusFrom(
            role: "coach",
            enrolled: true,
            currentLevel: AuthenticatorAssuranceLevels.aal1,
            factorId: "factor-1",
          ),
          gateway: gateway,
          onSatisfied: () => satisfied = true,
          onSignOut: () => signedOut = true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text("Authenticator code"), findsOneWidget);
    expect(find.textContaining("Apple Passwords"), findsOneWidget);
    expect(find.text("Sign out"), findsOneWidget);
    expect(find.text("Set up authenticator"), findsNothing);

    await tester.enterText(find.byKey(const Key("staff-mfa-challenge-code")), "123456");
    await tester.tap(find.text("Continue"));
    await tester.pumpAndSettle();
    expect(gateway.verifiedCodes, ["123456"]);
    expect(gateway.ensureAal2Calls, greaterThan(0));
    expect(satisfied, isTrue);

    await tester.tap(find.text("Sign out"));
    await tester.pump();
    expect(signedOut, isTrue);
  });
}
