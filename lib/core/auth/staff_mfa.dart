import "package:supabase_flutter/supabase_flutter.dart";

/// Staff (coach / owner) must finish MFA before the staff shell opens.
/// A missing factor is treated as incomplete, not as "MFA optional".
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

  bool get needsEnrollment => required && !enrolled;
  bool get needsChallenge => required && enrolled && !satisfied;
  bool get blocking => needsEnrollment || needsChallenge;
}

bool staffRoleNeedsMfa(String? role) => role == "coach" || role == "owner";

StaffMfaStatus staffMfaStatusFrom({
  required String? role,
  required bool enrolled,
  required AuthenticatorAssuranceLevels? currentLevel,
  String? factorId,
}) {
  final required = staffRoleNeedsMfa(role);
  final satisfied = !required || (enrolled && currentLevel == AuthenticatorAssuranceLevels.aal2);
  return StaffMfaStatus(
    required: required,
    enrolled: enrolled,
    satisfied: satisfied,
    factorId: factorId,
  );
}

Future<StaffMfaStatus> readStaffMfaStatus({
  required String? role,
  GoTrueClient? auth,
}) async {
  if (!staffRoleNeedsMfa(role)) {
    return staffMfaStatusFrom(role: role, enrolled: false, currentLevel: null);
  }
  final client = auth ?? Supabase.instance.client.auth;
  final factors = await client.mfa.listFactors();
  final verified = factors.totp.where((f) => f.status == FactorStatus.verified).toList();
  final aal = client.mfa.getAuthenticatorAssuranceLevel();
  return staffMfaStatusFrom(
    role: role,
    enrolled: verified.isNotEmpty,
    currentLevel: aal.currentLevel,
    factorId: verified.isEmpty ? null : verified.first.id,
  );
}
