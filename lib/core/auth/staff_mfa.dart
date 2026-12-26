import "package:supabase_flutter/supabase_flutter.dart";

/// Staff (coach / owner) Two-Factor Authentication is optional.
/// Sign-in is blocked only when a verified authenticator is already enrolled
/// and this session is still at aal1.
class StaffMfaStatus {
  const StaffMfaStatus({
    required this.required,
    required this.enrolled,
    required this.satisfied,
    this.factorId,
  });

  final bool required;
  final bool enrolled;
  final bool satisfied;
  final String? factorId;

  /// True when this staff account has not opted in. Never blocks sign-in.
  bool get needsEnrollment => required && !enrolled;

  /// True when a verified authenticator is enrolled and the session still
  /// needs the 6-digit code.
  bool get needsVerification => required && enrolled && !satisfied;

  /// Kept so older call sites still compile. Same meaning as [needsVerification].
  bool get needsChallenge => needsVerification;

  bool get blocking => needsVerification;
}

class StaffTotpFactor {
  const StaffTotpFactor({
    required this.id,
    required this.verified,
  });

  final String id;
  final bool verified;
}

class StaffTotpEnrollment {
  const StaffTotpEnrollment({
    required this.factorId,
    required this.secret,
    this.uri,
    this.qrCode,
  });

  final String factorId;
  final String secret;

  /// `otpauth://totp/...` URI from Supabase, when the enroll response includes it.
  final String? uri;

  /// SVG QR payload from Supabase, when present. Same-phone setup uses the
  /// otpauth link and setup key; the QR is kept for completeness.
  final String? qrCode;
}

/// MFA operations used by the sign-in gate and Settings. Tests inject a fake.
abstract class StaffMfaGateway {
  Future<List<StaffTotpFactor>> listTotpFactors();
  AuthenticatorAssuranceLevels? currentLevel();
  Future<StaffTotpEnrollment> enrollTotp();
  Future<void> challengeAndVerify({
    required String factorId,
    required String code,
  });
  Future<void> unenroll(String factorId);
  Future<void> ensureAal2();
}

class SupabaseStaffMfaGateway implements StaffMfaGateway {
  SupabaseStaffMfaGateway({GoTrueClient? auth}) : _auth = auth;

  final GoTrueClient? _auth;

  GoTrueClient get _client => _auth ?? Supabase.instance.client.auth;

  @override
  Future<List<StaffTotpFactor>> listTotpFactors() async {
    // `listFactors().totp` is verified-only. Unverified leftovers live on
    // `.all` and must be visible so enroll is not rejected for a duplicate
    // friendly name, and so they never count as opted-in MFA.
    final factors = await _client.mfa.listFactors();
    return [
      for (final factor in factors.all)
        if (factor.factorType == FactorType.totp)
          StaffTotpFactor(
            id: factor.id,
            verified: factor.status == FactorStatus.verified,
          ),
    ];
  }

  @override
  AuthenticatorAssuranceLevels? currentLevel() {
    try {
      return _client.mfa.getAuthenticatorAssuranceLevel().currentLevel;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<StaffTotpEnrollment> enrollTotp() async {
    final enrolled = await _client.mfa.enroll(
      factorType: FactorType.totp,
      issuer: "ONE Fitness",
      // Unique so a leftover unverified factor cannot collide on name.
      friendlyName: "ONE Fitness staff ${DateTime.now().millisecondsSinceEpoch}",
    );
    return StaffTotpEnrollment(
      factorId: enrolled.id,
      secret: enrolled.totp?.secret ?? "",
      uri: enrolled.totp?.uri,
      qrCode: enrolled.totp?.qrCode,
    );
  }

  @override
  Future<void> challengeAndVerify({
    required String factorId,
    required String code,
  }) async {
    await _client.mfa.challengeAndVerify(factorId: factorId, code: code);
    await ensureAal2();
  }

  @override
  Future<void> unenroll(String factorId) {
    return _client.mfa.unenroll(factorId);
  }

  @override
  Future<void> ensureAal2() async {
    if (currentLevel() == AuthenticatorAssuranceLevels.aal2) return;
    try {
      await _client.refreshSession();
    } catch (_) {}
    if (currentLevel() == AuthenticatorAssuranceLevels.aal2) return;
    try {
      await _client.refreshSession();
    } catch (_) {}
  }
}

bool staffRoleNeedsMfa(String? role) => role == "coach" || role == "owner";

StaffMfaGateway liveStaffMfaGateway() => SupabaseStaffMfaGateway();

StaffMfaStatus staffMfaStatusFrom({
  required String? role,
  required bool enrolled,
  required AuthenticatorAssuranceLevels? currentLevel,
  String? factorId,
}) {
  final required = staffRoleNeedsMfa(role);
  // Optional MFA: a missing or unverified factor is not a failed sign-in.
  // A verified factor still needs aal2 before the staff shell opens.
  final satisfied = !required ||
      !enrolled ||
      currentLevel == AuthenticatorAssuranceLevels.aal2;
  return StaffMfaStatus(
    required: required,
    enrolled: enrolled,
    satisfied: satisfied,
    factorId: factorId,
  );
}

/// Only a verified TOTP factor counts as opted in. Abandoned unverified
/// factors are ignored so they cannot lock anyone out.
bool staffHasVerifiedTotp(Iterable<StaffTotpFactor> factors) =>
    factors.any((factor) => factor.verified);

StaffTotpFactor? verifiedStaffTotp(Iterable<StaffTotpFactor> factors) {
  for (final factor in factors) {
    if (factor.verified) return factor;
  }
  return null;
}

Future<StaffMfaStatus> readStaffMfaStatus({
  required String? role,
  GoTrueClient? auth,
  StaffMfaGateway? gateway,
}) async {
  if (!staffRoleNeedsMfa(role)) {
    return staffMfaStatusFrom(role: role, enrolled: false, currentLevel: null);
  }
  final client = gateway ?? SupabaseStaffMfaGateway(auth: auth);
  final factors = await client.listTotpFactors();
  final verified = verifiedStaffTotp(factors);
  return staffMfaStatusFrom(
    role: role,
    enrolled: verified != null,
    currentLevel: client.currentLevel(),
    factorId: verified?.id,
  );
}

/// Drop leftover unverified TOTP factors so a new enroll is not rejected
/// for a duplicate friendly name.
Future<void> cleanupUnverifiedStaffTotp(StaffMfaGateway gateway) async {
  final factors = await gateway.listTotpFactors();
  for (final factor in factors) {
    if (factor.verified) continue;
    try {
      await gateway.unenroll(factor.id);
    } catch (_) {
      // A leftover unverified factor should not stop a later retry.
    }
  }
}

Future<StaffTotpEnrollment> startStaffTotpEnrollment(
  StaffMfaGateway gateway,
) async {
  await cleanupUnverifiedStaffTotp(gateway);
  try {
    return await gateway.enrollTotp();
  } catch (_) {
    await cleanupUnverifiedStaffTotp(gateway);
    return gateway.enrollTotp();
  }
}

Future<void> cancelStaffTotpEnrollment(
  StaffMfaGateway gateway,
  String? factorId,
) async {
  if (factorId == null || factorId.isEmpty) {
    await cleanupUnverifiedStaffTotp(gateway);
    return;
  }
  try {
    await gateway.unenroll(factorId);
  } catch (_) {
    await cleanupUnverifiedStaffTotp(gateway);
  }
}

/// Unenroll a verified factor. Supabase requires aal2, so if this session
/// is still aal1 the caller must verify a 6-digit code first.
Future<void> unenrollVerifiedStaffTotp({
  required StaffMfaGateway gateway,
  required String factorId,
  String? code,
}) async {
  if (gateway.currentLevel() != AuthenticatorAssuranceLevels.aal2) {
    final trimmed = (code ?? "").trim();
    if (trimmed.length < 6) {
      throw const StaffMfaNeedsCode();
    }
    await gateway.challengeAndVerify(factorId: factorId, code: trimmed);
  }
  await gateway.ensureAal2();
  await gateway.unenroll(factorId);
}

class StaffMfaNeedsCode implements Exception {
  const StaffMfaNeedsCode();
}
