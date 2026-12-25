import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/auth/staff_mfa.dart";
import "package:supabase_flutter/supabase_flutter.dart";

void main() {
  test("clients are not asked for staff MFA", () {
    final status = staffMfaStatusFrom(
      role: "client",
      enrolled: false,
      currentLevel: AuthenticatorAssuranceLevels.aal1,
    );
    expect(status.blocking, isFalse);
  });

  test("a coach with no factor must enroll", () {
    final status = staffMfaStatusFrom(
      role: "coach",
      enrolled: false,
      currentLevel: AuthenticatorAssuranceLevels.aal1,
    );
    expect(status.needsEnrollment, isTrue);
    expect(status.blocking, isTrue);
  });

  test("an owner with a factor still needs aal2", () {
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
}
