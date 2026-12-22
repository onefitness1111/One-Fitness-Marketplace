import "package:flutter/foundation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_secure_storage/flutter_secure_storage.dart";
import "package:local_auth/local_auth.dart";
import "package:shared_preferences/shared_preferences.dart";

/// Which sign-in form a saved biometric credential belongs to.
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

class BiometricCredentials {
  const BiometricCredentials({required this.email, required this.password});

  final String email;
  final String password;
}

enum BiometricAuthOutcome { success, canceled, failed, locked, unavailable }

class BiometricAuthResult {
  const BiometricAuthResult(this.outcome);

  final BiometricAuthOutcome outcome;

  bool get ok => outcome == BiometricAuthOutcome.success;
}

/// Result of unlocking saved credentials with a biometric prompt.
class BiometricUnlockResult {
  const BiometricUnlockResult._({this.credentials, this.message});

  factory BiometricUnlockResult.ok(BiometricCredentials credentials) =>
      BiometricUnlockResult._(credentials: credentials);

  factory BiometricUnlockResult.fail(String message) =>
      BiometricUnlockResult._(message: message);

  final BiometricCredentials? credentials;
  final String? message;

  bool get ok => credentials != null;
}

/// Hardware / OS biometric prompt. Tests supply a fake.
abstract class BiometricAuthBackend {
  Future<bool> canCheckBiometrics();
  Future<bool> isDeviceSupported();
  Future<List<BiometricType>> availableBiometrics();
  Future<BiometricAuthResult> authenticate({required String reason});
}

/// Secret store for the saved email and password. Production uses the
/// iOS Keychain / Android Keystore via [FlutterSecureStorage].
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

/// Face ID / Touch ID / device-biometric sign-in.
///
/// Credentials live only in [BiometricSecretStore]. Signing out does not
/// clear them and does not start a prompt — the sign-in screen waits for
/// a tap on [BiometricAvailability.signInLabel].
class BiometricSignIn {
  BiometricSignIn({
    required this.auth,
    required this.secrets,
    required this.flags,
    this.isWeb = kIsWeb,
    TargetPlatform? platform,
  }) : platform = platform ?? defaultTargetPlatform;

  factory BiometricSignIn.platform() => BiometricSignIn(
        auth: PluginBiometricAuth(),
        secrets: SecureBiometricStore(),
        flags: PrefsBiometricFlags(),
      );

  final BiometricAuthBackend auth;
  final BiometricSecretStore secrets;
  final BiometricFlagStore flags;
  final bool isWeb;
  final TargetPlatform platform;

  static String emailKey(BiometricAccountRole role) =>
      "biometric_signin_${role.name}_email";
  static String passwordKey(BiometricAccountRole role) =>
      "biometric_signin_${role.name}_password";
  static String declinedKey(BiometricAccountRole role) =>
      "biometric_signin_${role.name}_declined";

  Future<BiometricAvailability> availability() async {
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

  Future<bool> isEnabled(BiometricAccountRole role) async {
    if (isWeb) return false;
    try {
      final email = await secrets.read(emailKey(role));
      final password = await secrets.read(passwordKey(role));
      return email != null &&
          email.isNotEmpty &&
          password != null &&
          password.isNotEmpty;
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
  /// and credentials for that role are saved.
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
    final saved = await enabledEmail(role);
    if (saved != null && saved.toLowerCase() == email.trim().toLowerCase()) {
      return false;
    }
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

  /// Prompt biometrics, then save [email] and [password] for [role].
  Future<BiometricAuthResult> enable({
    required BiometricAccountRole role,
    required String email,
    required String password,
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
      await secrets.write(emailKey(role), email.trim());
      await secrets.write(passwordKey(role), password);
      await flags.delete(declinedKey(role));
    } catch (_) {
      return const BiometricAuthResult(BiometricAuthOutcome.failed);
    }
    return result;
  }

  Future<void> disable(BiometricAccountRole role) async {
    try {
      await secrets.delete(emailKey(role));
      await secrets.delete(passwordKey(role));
      await flags.delete(declinedKey(role));
    } catch (_) {}
  }

  /// Prompt biometrics and return the saved credentials for [role].
  /// Does not talk to Supabase — the sign-in screen does that.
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
    String? email;
    String? password;
    try {
      email = await secrets.read(emailKey(role));
      password = await secrets.read(passwordKey(role));
    } catch (_) {
      return BiometricUnlockResult.fail(
        "Saved sign-in details are missing. Sign in with your email and password.",
      );
    }
    if (email == null ||
        email.isEmpty ||
        password == null ||
        password.isEmpty) {
      await disable(role);
      return BiometricUnlockResult.fail(
        "Saved sign-in details are missing. Sign in with your email and password.",
      );
    }
    return BiometricUnlockResult.ok(
      BiometricCredentials(email: email, password: password),
    );
  }

  /// Keep saved biometric passwords in step after a password change.
  Future<void> syncPasswordForEmail(String email, String password) async {
    final needle = email.trim().toLowerCase();
    if (needle.isEmpty || password.isEmpty) return;
    try {
      for (final role in BiometricAccountRole.values) {
        final saved = await secrets.read(emailKey(role));
        if (saved != null && saved.toLowerCase() == needle) {
          await secrets.write(passwordKey(role), password);
        }
      }
    } catch (_) {}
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
        }
      }
    } catch (_) {}
  }

  /// Drop saved credentials for a deleted or signed-out-of account email.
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
  /// previous account's saved credentials so Face ID cannot sign them in.
  Future<void> clearIfOtherAccount({
    required BiometricAccountRole role,
    required String email,
  }) async {
    final saved = await enabledEmail(role);
    if (saved == null) return;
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
    "Those saved sign-in details no longer work. Sign in with your email and password.";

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

final biometricSignInProvider = Provider<BiometricSignIn>(
  (ref) => BiometricSignIn.platform(),
);
