import "package:flutter/services.dart" show PlatformException;
import "package:shared_preferences/shared_preferences.dart";

/// What to do with a saved health connection when the app opens.
///
/// The system permission sheet is never part of this. A launch either reads
/// quietly, leaves the Connect button alone, or forgets a connection the
/// phone has actually revoked.
enum HealthResumeAction {
  /// Nothing was saved for this account. Show Connect. Do not ask the system.
  skip,

  /// The account connected before. Read without requesting permission.
  read,

  /// Health Connect reported that read access is gone. Forget the flag.
  revoked,

  /// Health Connect is not on the phone. Keep the flag and do not ask.
  unavailable,
}

/// A read was refused because this app is no longer allowed to see the data.
class HealthAccessDenied implements Exception {
  const HealthAccessDenied();

  @override
  String toString() => "HealthAccessDenied";
}

/// What [Health.hasPermissions] can actually tell us.
///
/// On iOS, [granted] is null for read access. HealthKit will not say whether
/// a read was allowed, and a false from that check is the same silence, not
/// a revoke. On Android, false means Health Connect has no grant.
class HealthAccessProbe {
  const HealthAccessProbe({this.granted, this.needsInstall = false});

  final bool? granted;
  final bool needsInstall;
}

/// Per-account flag on this phone.
///
/// Apple Health and Health Connect keep the permission themselves, but this
/// app cannot ask Apple whether a read is still allowed. The flag is how a
/// cold start knows to read again instead of showing Connect. It is keyed by
/// the account id so two people on one phone do not share a connection.
class HealthConnectionStore {
  HealthConnectionStore({Future<SharedPreferences> Function()? preferences})
    : _preferences = preferences ?? SharedPreferences.getInstance;

  final Future<SharedPreferences> Function() _preferences;

  static String keyFor(String accountId) => "health_connected_v1_$accountId";

  Future<bool> read(String? accountId) async {
    final id = accountId?.trim() ?? "";
    if (id.isEmpty) return false;
    try {
      return (await _preferences()).getBool(keyFor(id)) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> write(String? accountId, bool connected) async {
    final id = accountId?.trim() ?? "";
    if (id.isEmpty) return;
    try {
      await (await _preferences()).setBool(keyFor(id), connected);
    } catch (_) {}
  }
}

/// [ios] is true on iPhone. A null or false [readPermission] there is
/// HealthKit refusing to answer, so a saved connection still resumes.
/// On Android, false is Health Connect saying the grant is gone, and
/// [needsInstall] means the read cannot run yet. Neither path opens a prompt.
HealthResumeAction planHealthResume({
  required bool remembered,
  required bool ios,
  bool? readPermission,
  bool needsInstall = false,
}) {
  if (!remembered) return HealthResumeAction.skip;
  if (ios) return HealthResumeAction.read;
  if (needsInstall) return HealthResumeAction.unavailable;
  if (readPermission == false) return HealthResumeAction.revoked;
  return HealthResumeAction.read;
}

/// True only for a real authorization failure.
///
/// An empty reading is not one: HealthKit returns no samples when read
/// access is off, and it does that without an error. A locked phone
/// ("Protected health data is inaccessible") is not one either. The
/// connection stays until the user disconnects, or a read comes back
/// with an authorization error.
bool isHealthAuthorizationFailure(Object error) {
  if (error is HealthAccessDenied) return true;
  final code = error is PlatformException ? error.code.toUpperCase() : "";
  final message = error is PlatformException ? (error.message ?? "") : "";
  final text = "$code $message $error".toLowerCase();
  if (text.contains("protected health data") ||
      text.contains("inaccessible") ||
      text.contains("device is locked") ||
      text.contains("database inaccessible")) {
    return false;
  }
  if (code == "PERMISSION_ERROR" ||
      code == "PERMISSION_DENIED" ||
      code == "AUTHORIZATION_ERROR" ||
      code == "AUTHORIZATION_DENIED") {
    return true;
  }
  if (text.contains("authorization not determined") ||
      text.contains("authorization denied") ||
      text.contains("errorauthorizationdenied") ||
      text.contains("errorauthorizationnotdetermined") ||
      text.contains("permission denied") ||
      text.contains("not authorized")) {
    return true;
  }
  if (text.contains("securityexception") && text.contains("permission")) {
    return true;
  }
  final healthKitCode =
      text.contains("code=4") ||
      text.contains("code=5") ||
      text.contains("error 4") ||
      text.contains("error 5");
  if (healthKitCode &&
      (code == "HEALTH_ERROR" ||
          text.contains("healthkit") ||
          text.contains("health_error"))) {
    return true;
  }
  return false;
}
