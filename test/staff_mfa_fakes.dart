import "package:onefitness/core/auth/staff_mfa.dart";
import "package:supabase_flutter/supabase_flutter.dart";

class FakeStaffMfaGateway implements StaffMfaGateway {
  FakeStaffMfaGateway({
    List<StaffTotpFactor>? factors,
    this.level = AuthenticatorAssuranceLevels.aal1,
    this.enrollSecret = "SAMPLESETUPKEY",
    this.enrollUri = "otpauth://totp/ONE%20Fitness:coach?secret=SAMPLESETUPKEY&issuer=ONE%20Fitness",
    this.failUnenroll = false,
    this.failEnrollOnce = false,
  }) : factors = [...?factors];

  final List<StaffTotpFactor> factors;
  AuthenticatorAssuranceLevels? level;
  final String enrollSecret;
  final String enrollUri;
  bool failUnenroll;
  bool failEnrollOnce;
  int listCalls = 0;
  int enrollCalls = 0;
  int ensureAal2Calls = 0;
  final verifiedCodes = <String>[];
  final unenrolled = <String>[];
  String? lastEnrolledId;

  @override
  Future<List<StaffTotpFactor>> listTotpFactors() async {
    listCalls += 1;
    return [...factors];
  }

  @override
  AuthenticatorAssuranceLevels? currentLevel() => level;

  @override
  Future<StaffTotpEnrollment> enrollTotp() async {
    enrollCalls += 1;
    if (failEnrollOnce) {
      failEnrollOnce = false;
      throw Exception("duplicate friendly name");
    }
    const id = "new-factor";
    lastEnrolledId = id;
    factors.removeWhere((factor) => factor.id == id);
    factors.add(const StaffTotpFactor(id: id, verified: false));
    return StaffTotpEnrollment(
      factorId: id,
      secret: enrollSecret,
      uri: enrollUri,
    );
  }

  @override
  Future<void> challengeAndVerify({
    required String factorId,
    required String code,
  }) async {
    if (code != "123456") {
      throw Exception("bad code");
    }
    verifiedCodes.add(code);
    final index = factors.indexWhere((factor) => factor.id == factorId);
    if (index >= 0) {
      factors[index] = StaffTotpFactor(id: factorId, verified: true);
    }
    level = AuthenticatorAssuranceLevels.aal2;
    await ensureAal2();
  }

  @override
  Future<void> unenroll(String factorId) async {
    if (failUnenroll) throw Exception("unenroll failed");
    StaffTotpFactor? match;
    for (final factor in factors) {
      if (factor.id == factorId) match = factor;
    }
    if (match != null &&
        match.verified &&
        level != AuthenticatorAssuranceLevels.aal2) {
      throw Exception("aal2 required");
    }
    unenrolled.add(factorId);
    factors.removeWhere((factor) => factor.id == factorId);
  }

  @override
  Future<void> ensureAal2() async {
    ensureAal2Calls += 1;
  }
}
