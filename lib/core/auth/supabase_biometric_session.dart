import "dart:convert";

import "package:supabase_flutter/supabase_flutter.dart";

import "biometric_sign_in.dart";

/// Live Supabase session snapshot and restore for Face ID unlock.
class SupabaseBiometricSessionGateway implements BiometricSessionGateway {
  GoTrueClient get _auth => Supabase.instance.client.auth;

  @override
  Future<BiometricSession?> currentSession() async =>
      biometricSessionFromAuth(_auth.currentSession, _auth.currentUser);

  @override
  Future<void> restore(BiometricSession session) async {
    final json = session.sessionJson ?? "";
    if (json.isNotEmpty) {
      await _auth.recoverSession(json);
    } else {
      await _auth.setSession(session.refreshToken);
    }
    try {
      await _auth.refreshSession();
    } catch (_) {}
    if (_auth.currentSession == null || _auth.currentUser == null) {
      throw Exception("session expired");
    }
  }

  @override
  Future<bool> mfaChallengeRequired() async {
    try {
      final aal = _auth.mfa.getAuthenticatorAssuranceLevel();
      return aal.nextLevel == AuthenticatorAssuranceLevels.aal2 &&
          aal.currentLevel != AuthenticatorAssuranceLevels.aal2;
    } catch (_) {
      return false;
    }
  }
}

BiometricSession? biometricSessionFromAuth(Session? session, User? user) {
  if (session == null || user == null) return null;
  final refresh = session.refreshToken ?? "";
  if (refresh.isEmpty) return null;
  return BiometricSession(
    email: user.email ?? "",
    refreshToken: refresh,
    accessToken: session.accessToken,
    sessionJson: jsonEncode(session.toJson()),
  );
}

BiometricSession? currentSupabaseBiometricSession() {
  try {
    final auth = Supabase.instance.client.auth;
    return biometricSessionFromAuth(auth.currentSession, auth.currentUser);
  } catch (_) {
    return null;
  }
}
