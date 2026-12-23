import "dart:convert";

import "package:flutter/foundation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_secure_storage/flutter_secure_storage.dart";
import "package:local_auth/local_auth.dart";
import "package:shared_preferences/shared_preferences.dart";

/// Which sign-in form a saved biometric session belongs to.
///
/// Client, coach, and owner each keep their own slot so the same person
/// can use Face ID on both a client account and a staff account, and so
/// switching accounts on one form does not sign the other form in.
enum BiometricAccountRole { client, coach, owner }

/// Device biometric capability, already reduced to labels the UI can show.
class BiometricAvailability {
  const BiometricAvailability({
    required this.supported,
    required this.methodLabel,
  });

  static const unavailable = BiometricAvailability(
    supported: false,
    methodLabel: "biometrics",
  );

  final bool supported;

  /// Face ID, Touch ID, fingerprint, face unlock, or biometrics.
  final String methodLabel;

  String get signInLabel => "Sign in with $methodLabel";
  String get enableLabel => "Enable $methodLabel";
  String get settingLabel => "$methodLabel sign-in";
}

/// A Supabase session snapshot stored for biometric unlock. Passwords are
/// never stored.
class BiometricSession {
  const BiometricSession({
    required this.email,
    required this.refreshToken,
    this.accessToken,
    this.sessionJson,
  });

  final String email;
  final String refreshToken;
  final String? accessToken;
  final String? sessionJson;

  Map<String, dynamic> toJson() => {
        "email": email,
        "refreshToken": refreshToken,
        if (accessToken != null) "accessToken": accessToken,
        if (sessionJson != null) "sessionJson": sessionJson,
      };

  factory BiometricSession.fromJson(Map<String, dynamic> json) => BiometricSession(
        email: json["email"] as String? ?? "",
        refreshToken: json["refreshToken"] as String? ?? "",
        accessToken: json["accessToken"] as String?,
        sessionJson: json["sessionJson"] as String?,
      );

  bool get isValid => email.trim().isNotEmpty && refreshToken.trim().isNotEmpty;
}

enum BiometricAuthOutcome { success, canceled, failed, locked, unavailable }

class BiometricAuthResult {
  const BiometricAuthResult(this.outcome);

  final BiometricAuthOutcome outcome;

  bool get ok => outcome == BiometricAuthOutcome.success;
}

/// Result of unlocking a saved session with a biometric prompt.
class BiometricUnlockResult {
  const BiometricUnlockResult._({this.session, this.message});

  factory BiometricUnlockResult.ok(BiometricSession session) =>
      BiometricUnlockResult._(session: session);

  factory BiometricUnlockResult.fail(String message) =>
      BiometricUnlockResult._(message: message);

  final BiometricSession? session;
  final String? message;

  bool get ok => session != null;
}

/// Hardware / OS biometric prompt. Tests supply a fake.
abstract class BiometricAuthBackend {
  Future<bool> canCheckBiometrics();
  Future<bool> isDeviceSupported();
  Future<List<BiometricType>> availableBiometrics();
  Future<BiometricAuthResult> authenticate({required String reason});
}

/// Secret store for the saved session. Production uses the iOS Keychain /
/// Android Keystore via [FlutterSecureStorage].
abstract class BiometricSecretStore {
  Future<void> write(String key, String value);
  Future<String?> read(String key);
  Future<void> delete(String key);
}

/// Non-secret flags, such as "this person tapped Not now".
abstract class BiometricFlagStore {
  Future<bool> readBool(String key);
  Future<void> writeBool(String key, bool value);
  Future<void> delete(String key);
}

/// Reads and restores the live Supabase session. Tests supply a fake.
abstract class BiometricSessionGateway {
  Future<BiometricSession?> currentSession();
  Future<void> restore(BiometricSession session);
  Future<bool> mfaChallengeRequired();
}

/// Face ID / Touch ID / device-biometric unlock of a stored Supabase session.
///
/// The session lives only in [BiometricSecretStore]. Signing out clears the
/// stored session. Passwords are never written or replayed.
class BiometricSignIn {
  BiometricSignIn({
    required this.auth,
    required this.secrets,
    required this.flags,
    this.sessions,
    this.isWeb = kIsWeb,
    TargetPlatform? platform,
  }) : platform = platform ?? defaultTargetPlatform;

  factory BiometricSignIn.platform({BiometricSessionGateway? sessions}) => BiometricSignIn(
        auth: PluginBiometricAuth(),
        secrets: SecureBiometricStore(),
        flags: PrefsBiometricFlags(),
        sessions: sessions,
      );

  final BiometricAuthBackend auth;
  final BiometricSecretStore secrets;
  final BiometricFlagStore flags;
  final BiometricSessionGateway? sessions;
  final bool isWeb;
  final TargetPlatform platform;

  static String emailKey(BiometricAccountRole role) =>
      "biometric_signin_${role.name}_email";
  static String sessionKey(BiometricAccountRole role) =>
      "biometric_signin_${role.name}_session";
  static String passwordKey(BiometricAccountRole role) =>
      "biometric_signin_${role.name}_password";
  static String declinedKey(BiometricAccountRole role) =>
      "biometric_signin_${role.name}_declined";
  static String enabledKey(BiometricAccountRole role) =>
      "biometric_signin_${role.name}_enabled";

  Future<void> scrubLegacyPasswords() async {
    try {
      for (final role in BiometricAccountRole.values) {
        await secrets.delete(passwordKey(role));
      }
    } catch (_) {}
  }

  Future<BiometricAvailability> availability() async {
    await scrubLegacyPasswords();
    if (isWeb) return BiometricAvailability.unavailable;
    try {
      final canCheck = await auth.canCheckBiometrics();
      final supported = await auth.isDeviceSupported();
      if (!canCheck && !supported) return BiometricAvailability.unavailable;
      final types = await auth.availableBiometrics();
      if (types.isEmpty) return BiometricAvailability.unavailable;
      return BiometricAvailability(
        supported: true,
        methodLabel: biometricMethodLabel(types, platform),
      );
    } catch (_) {
      return BiometricAvailability.unavailable;
    }
  }

  Future<BiometricSession?> storedSession(BiometricAccountRole role) async {
    try {
      final raw = await secrets.read(sessionKey(role));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final session = BiometricSession.fromJson(Map<String, dynamic>.from(decoded));
      return session.isValid ? session : null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> isEnabled(BiometricAccountRole role) async {
    if (isWeb) return false;
    await scrubLegacyPasswords();
    try {
      if (!await flags.readBool(enabledKey(role))) return false;
      return await storedSession(role) != null;
    } catch (_) {
      return false;
    }
  }

  Future<String?> enabledEmail(BiometricAccountRole role) async {
    if (!await isEnabled(role)) return null;
    try {
      return await secrets.read(emailKey(role));
    } catch (_) {
      return null;
    }
  }

  /// True when this role can show a biometric button: hardware is ready
  /// and a session for that role is saved.
  Future<bool> canOfferSignIn(BiometricAccountRole role) async {
    final available = await availability();
    if (!available.supported) return false;
    return isEnabled(role);
  }

  /// After a password sign-in: offer Face ID unless this exact account
  /// already has it on, or the person already tapped Not now.
  Future<bool> shouldOfferEnable({
    required BiometricAccountRole role,
    required String email,
  }) async {
    final available = await availability();
    if (!available.supported) return false;
    try {
      if (await flags.readBool(enabledKey(role))) {
        final saved = await secrets.read(emailKey(role));
        if (saved != null && saved.toLowerCase() == email.trim().toLowerCase()) {
          return false;
        }
      }
    } catch (_) {}
    try {
      if (await flags.readBool(declinedKey(role))) return false;
    } catch (_) {}
    return true;
  }

  Future<void> markDeclined(BiometricAccountRole role) async {
    try {
      await flags.writeBool(declinedKey(role), true);
    } catch (_) {}
  }

  Future<void> persistCurrentSession({
    required BiometricAccountRole role,
    required String email,
    BiometricSession? session,
  }) async {
    final snapshot = session ?? await sessions?.currentSession();
    if (snapshot == null || !snapshot.isValid) return;
    await secrets.write(emailKey(role), email.trim());
    await secrets.write(sessionKey(role), jsonEncode(snapshot.toJson()));
    await secrets.delete(passwordKey(role));
    await flags.writeBool(enabledKey(role), true);
    await flags.delete(declinedKey(role));
  }

  /// After a later password sign-in, refresh the stored session when Face
  /// ID is already on for this account.
  Future<void> refreshSessionIfEnabled({
    required BiometricAccountRole role,
    required String email,
    BiometricSession? session,
  }) async {
    try {
      if (!await flags.readBool(enabledKey(role))) return;
      final saved = await secrets.read(emailKey(role));
      if (saved == null || saved.toLowerCase() != email.trim().toLowerCase()) {
        return;
      }
      await persistCurrentSession(role: role, email: email, session: session);
    } catch (_) {}
  }

  /// Prompt biometrics, then save the current Supabase session for [role].
  Future<BiometricAuthResult> enable({
    required BiometricAccountRole role,
    required String email,
    BiometricSession? session,
  }) async {
    final available = await availability();
    if (!available.supported) {
      return const BiometricAuthResult(BiometricAuthOutcome.unavailable);
    }
    final result = await _authenticate(
      "Confirm ${available.methodLabel} to turn on faster sign-in.",
    );
    if (!result.ok) return result;
    try {
      await persistCurrentSession(role: role, email: email, session: session);
      if (await storedSession(role) == null) {
        return const BiometricAuthResult(BiometricAuthOutcome.failed);
      }
    } catch (_) {
      return const BiometricAuthResult(BiometricAuthOutcome.failed);
    }
    return result;
  }

  Future<void> disable(BiometricAccountRole role) async {
    try {
      await secrets.delete(emailKey(role));
      await secrets.delete(sessionKey(role));
      await secrets.delete(passwordKey(role));
      await flags.delete(declinedKey(role));
      await flags.delete(enabledKey(role));
    } catch (_) {}
  }

  /// Drop stored sessions after sign-out. The enable preference stays so
  /// the next password sign-in can save a fresh session.
  Future<void> clearSessionsOnSignOut() async {
    await scrubLegacyPasswords();
    try {
      for (final role in BiometricAccountRole.values) {
        await secrets.delete(sessionKey(role));
      }
    } catch (_) {}
  }

  Future<void> clearSession(BiometricAccountRole role) async {
    try {
      await secrets.delete(sessionKey(role));
      await secrets.delete(passwordKey(role));
    } catch (_) {}
  }

  /// Prompt biometrics and return the saved session for [role].
  Future<BiometricUnlockResult> unlock(BiometricAccountRole role) async {
    final available = await availability();
    if (!available.supported) {
      return BiometricUnlockResult.fail(
        "Biometric sign-in isn't available on this device. Sign in with your email and password.",
      );
    }
    if (!await isEnabled(role)) {
      return BiometricUnlockResult.fail(
        "${available.methodLabel} sign-in is off. Sign in with your email and password.",
      );
    }
    final result = await _authenticate(
      "Sign in to ONE Fitness with ${available.methodLabel}.",
    );
    if (!result.ok) {
      return BiometricUnlockResult.fail(
        biometricFailureMessage(result.outcome, available.methodLabel),
      );
    }
    final session = await storedSession(role);
    if (session == null) {
      await clearSession(role);
      return BiometricUnlockResult.fail(
        "Saved sign-in details are missing. Sign in with your email and password.",
      );
    }
    return BiometricUnlockResult.ok(session);
  }

  Future<void> restoreUnlockedSession(BiometricSession session) async {
    final gateway = sessions;
    if (gateway == null) {
      throw StateError("No session gateway is configured.");
    }
    await gateway.restore(session);
    if (await gateway.mfaChallengeRequired()) {
      throw const BiometricMfaRequired();
    }
  }

  /// Keep the saved email in step after a profile email change.
  Future<void> syncEmailChange({
    required String previousEmail,
    required String nextEmail,
  }) async {
    final previous = previousEmail.trim().toLowerCase();
    final next = nextEmail.trim();
    if (previous.isEmpty || next.isEmpty) return;
    try {
      for (final role in BiometricAccountRole.values) {
        final saved = await secrets.read(emailKey(role));
        if (saved != null && saved.toLowerCase() == previous) {
          await secrets.write(emailKey(role), next);
          final session = await storedSession(role);
          if (session != null) {
            await secrets.write(
              sessionKey(role),
              jsonEncode(BiometricSession(
                email: next,
                refreshToken: session.refreshToken,
                accessToken: session.accessToken,
                sessionJson: session.sessionJson,
              ).toJson()),
            );
          }
        }
      }
    } catch (_) {}
  }

  /// Drop saved sessions for a deleted or signed-out-of account email.
  Future<void> clearForEmail(String email) async {
    final needle = email.trim().toLowerCase();
    if (needle.isEmpty) return;
    try {
      for (final role in BiometricAccountRole.values) {
        final saved = await secrets.read(emailKey(role));
        if (saved != null && saved.toLowerCase() == needle) {
          await disable(role);
        }
      }
    } catch (_) {}
  }

  /// A different account signed in with a password on this form. Drop the
  /// previous account's saved session so Face ID cannot sign them in.
  Future<void> clearIfOtherAccount({
    required BiometricAccountRole role,
    required String email,
  }) async {
    final saved = await enabledEmail(role);
    if (saved == null) {
      try {
        final storedEmail = await secrets.read(emailKey(role));
        if (storedEmail != null && storedEmail.toLowerCase() != email.trim().toLowerCase()) {
          await disable(role);
        }
      } catch (_) {}
      return;
    }
    if (saved.toLowerCase() != email.trim().toLowerCase()) {
      await disable(role);
    }
  }

  Future<BiometricAuthResult> _authenticate(String reason) async {
    try {
      return await auth.authenticate(reason: reason);
    } catch (_) {
      return const BiometricAuthResult(BiometricAuthOutcome.failed);
    }
  }
}

class BiometricMfaRequired implements Exception {
  const BiometricMfaRequired();

  @override
  String toString() =>
      "This account needs its second sign-in step. Sign in with your email and password.";
}

String biometricMethodLabel(List<BiometricType> types, TargetPlatform platform) {
  final face = types.contains(BiometricType.face);
  final fingerprint = types.contains(BiometricType.fingerprint);
  if (platform == TargetPlatform.iOS) {
    if (face && !fingerprint) return "Face ID";
    if (fingerprint && !face) return "Touch ID";
    if (face) return "Face ID";
    return "biometrics";
  }
  if (face && !fingerprint) return "face unlock";
  if (fingerprint && !face) return "fingerprint";
  return "biometrics";
}

String biometricFailureMessage(BiometricAuthOutcome outcome, String methodLabel) {
  switch (outcome) {
    case BiometricAuthOutcome.canceled:
      return "$methodLabel was cancelled. Sign in with your email and password.";
    case BiometricAuthOutcome.locked:
      return "$methodLabel is locked for now. Sign in with your email and password.";
    case BiometricAuthOutcome.unavailable:
      return "$methodLabel isn't available. Sign in with your email and password.";
    case BiometricAuthOutcome.failed:
    case BiometricAuthOutcome.success:
      return "$methodLabel didn't work. Sign in with your email and password.";
  }
}

const kBiometricCredentialsRejected =
    "That saved session is no longer valid. Sign in with your email and password.";

const kBiometricMfaRequired =
    "This account needs its second sign-in step. Sign in with your email and password.";

class PluginBiometricAuth implements BiometricAuthBackend {
  PluginBiometricAuth({LocalAuthentication? plugin})
      : _plugin = plugin ?? LocalAuthentication();

  final LocalAuthentication _plugin;

  @override
  Future<bool> canCheckBiometrics() => _plugin.canCheckBiometrics;

  @override
  Future<bool> isDeviceSupported() => _plugin.isDeviceSupported();

  @override
  Future<List<BiometricType>> availableBiometrics() =>
      _plugin.getAvailableBiometrics();

  @override
  Future<BiometricAuthResult> authenticate({required String reason}) async {
    try {
      final ok = await _plugin.authenticate(
        localizedReason: reason,
        biometricOnly: true,
      );
      return BiometricAuthResult(
        ok ? BiometricAuthOutcome.success : BiometricAuthOutcome.failed,
      );
    } on LocalAuthException catch (e) {
      return BiometricAuthResult(_outcomeFor(e.code));
    } catch (_) {
      return const BiometricAuthResult(BiometricAuthOutcome.failed);
    }
  }

  BiometricAuthOutcome _outcomeFor(LocalAuthExceptionCode code) {
    switch (code) {
      case LocalAuthExceptionCode.userCanceled:
      case LocalAuthExceptionCode.systemCanceled:
      case LocalAuthExceptionCode.userRequestedFallback:
        return BiometricAuthOutcome.canceled;
      case LocalAuthExceptionCode.temporaryLockout:
      case LocalAuthExceptionCode.biometricLockout:
        return BiometricAuthOutcome.locked;
      case LocalAuthExceptionCode.noBiometricHardware:
      case LocalAuthExceptionCode.noBiometricsEnrolled:
      case LocalAuthExceptionCode.noCredentialsSet:
      case LocalAuthExceptionCode.biometricHardwareTemporarilyUnavailable:
      case LocalAuthExceptionCode.uiUnavailable:
        return BiometricAuthOutcome.unavailable;
      default:
        return BiometricAuthOutcome.failed;
    }
  }
}

class SecureBiometricStore implements BiometricSecretStore {
  SecureBiometricStore({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              iOptions: IOSOptions(
                accessibility: KeychainAccessibility.first_unlock_this_device,
              ),
            );

  final FlutterSecureStorage _storage;

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class PrefsBiometricFlags implements BiometricFlagStore {
  @override
  Future<bool> readBool(String key) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(key) ?? false;
  }

  @override
  Future<void> writeBool(String key, bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
  }

  @override
  Future<void> delete(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(key);
  }
}

/// In-memory stores for tests. Never used by the running app.
class MemoryBiometricStore implements BiometricSecretStore {
  final Map<String, String> values = {};

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> delete(String key) async => values.remove(key);
}

class MemoryBiometricFlags implements BiometricFlagStore {
  final Map<String, bool> values = {};

  @override
  Future<bool> readBool(String key) async => values[key] ?? false;

  @override
  Future<void> writeBool(String key, bool value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

class MemoryBiometricSessions implements BiometricSessionGateway {
  BiometricSession? current;
  bool mfaRequired = false;
  bool restoreFails = false;
  int restores = 0;

  @override
  Future<BiometricSession?> currentSession() async => current;

  @override
  Future<void> restore(BiometricSession session) async {
    restores += 1;
    if (restoreFails) throw Exception("session expired");
    current = session;
  }

  @override
  Future<bool> mfaChallengeRequired() async => mfaRequired;
}

final biometricSignInProvider = Provider<BiometricSignIn>(
  (ref) => BiometricSignIn.platform(),
);

// The live session gateway is attached from supabase_biometric_session.dart
// after Supabase is initialized. Tests override this provider.
