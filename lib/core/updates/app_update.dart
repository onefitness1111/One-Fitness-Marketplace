import "package:flutter/foundation.dart";
import "package:package_info_plus/package_info_plus.dart";

/// Whether this install should ask for an update.
enum UpdatePrompt { none, optional, blocking }

/// Which store, if any, an update check should use.
enum UpdatePlatform { ios, android, web, other }

/// Runtime platform for update checks. Tests pass [UpdatePlatform] directly.
UpdatePlatform currentUpdatePlatform() {
  if (kIsWeb) return UpdatePlatform.web;
  switch (defaultTargetPlatform) {
    case TargetPlatform.iOS:
      return UpdatePlatform.ios;
    case TargetPlatform.android:
      return UpdatePlatform.android;
    default:
      return UpdatePlatform.other;
  }
}

class AppUpdateConfig {
  const AppUpdateConfig({
    required this.minSupportedVersion,
    required this.latestVersion,
    required this.message,
    required this.forceUpdate,
    required this.appStoreUrl,
    this.playStoreUrl = "",
    this.iosMinSupportedVersion,
    this.iosLatestVersion,
    this.iosForceUpdate,
    this.androidMinSupportedVersion,
    this.androidLatestVersion,
    this.androidForceUpdate,
  });

  final String minSupportedVersion;
  final String latestVersion;
  final String message;
  final bool forceUpdate;
  final String appStoreUrl;
  final String playStoreUrl;
  final String? iosMinSupportedVersion;
  final String? iosLatestVersion;
  final bool? iosForceUpdate;
  final String? androidMinSupportedVersion;
  final String? androidLatestVersion;
  final bool? androidForceUpdate;

  static const fallbackMessage =
      "The ONE Fitness app has been updated with lots of new features. Update now.";

  static const placeholderUrl = "APP_STORE_LINK";
  static const playPlaceholderUrl = "PLAY_STORE_LINK";

  factory AppUpdateConfig.fromJson(Map<String, dynamic> json) => AppUpdateConfig(
        minSupportedVersion: json["min_supported_version"]?.toString() ?? "0.0.0",
        latestVersion: json["latest_version"]?.toString() ?? "0.0.0",
        message: (json["update_message"]?.toString().trim().isNotEmpty ?? false)
            ? json["update_message"].toString()
            : fallbackMessage,
        forceUpdate: json["force_update"] == true,
        appStoreUrl: json["app_store_url"]?.toString() ?? "",
        playStoreUrl: json["play_store_url"]?.toString() ?? "",
        iosMinSupportedVersion: _optionalText(json["ios_min_supported_version"]),
        iosLatestVersion: _optionalText(json["ios_latest_version"]),
        iosForceUpdate: _optionalFlag(json["ios_force_update"]),
        androidMinSupportedVersion: _optionalText(json["android_min_supported_version"]),
        androidLatestVersion: _optionalText(json["android_latest_version"]),
        androidForceUpdate: _optionalFlag(json["android_force_update"]),
      );

  String minSupportedVersionFor(UpdatePlatform platform) {
    switch (platform) {
      case UpdatePlatform.ios:
        return iosMinSupportedVersion ?? minSupportedVersion;
      case UpdatePlatform.android:
        return androidMinSupportedVersion ?? minSupportedVersion;
      case UpdatePlatform.web:
      case UpdatePlatform.other:
        return minSupportedVersion;
    }
  }

  String latestVersionFor(UpdatePlatform platform) {
    switch (platform) {
      case UpdatePlatform.ios:
        return iosLatestVersion ?? latestVersion;
      case UpdatePlatform.android:
        return androidLatestVersion ?? latestVersion;
      case UpdatePlatform.web:
      case UpdatePlatform.other:
        return latestVersion;
    }
  }

  bool forceUpdateFor(UpdatePlatform platform) {
    switch (platform) {
      case UpdatePlatform.ios:
        return iosForceUpdate ?? forceUpdate;
      case UpdatePlatform.android:
        return androidForceUpdate ?? forceUpdate;
      case UpdatePlatform.web:
      case UpdatePlatform.other:
        return forceUpdate;
    }
  }

  /// Store listing for [platform]. Android never receives the Apple URL.
  String storeUrlFor(UpdatePlatform platform) {
    switch (platform) {
      case UpdatePlatform.ios:
        return appStoreUrl;
      case UpdatePlatform.android:
        return playStoreUrl;
      case UpdatePlatform.web:
      case UpdatePlatform.other:
        return "";
    }
  }
}

/// Compares the number parts of two versions. "1.0.8+10" and "1.0.8" match.
int compareAppVersions(String a, String b) {
  final left = _parts(a);
  final right = _parts(b);
  for (var i = 0; i < 3; i++) {
    final diff = left[i] - right[i];
    if (diff != 0) return diff;
  }
  return 0;
}

UpdatePrompt updatePromptFor({
  required String installed,
  required AppUpdateConfig config,
  UpdatePlatform? platform,
}) {
  final resolved = platform ?? currentUpdatePlatform();
  if (resolved == UpdatePlatform.web || resolved == UpdatePlatform.other) {
    return UpdatePrompt.none;
  }
  if (compareAppVersions(installed, config.minSupportedVersionFor(resolved)) < 0) {
    return UpdatePrompt.blocking;
  }
  final behind = compareAppVersions(installed, config.latestVersionFor(resolved)) < 0;
  if (!behind) return UpdatePrompt.none;
  if (config.forceUpdateFor(resolved)) return UpdatePrompt.blocking;
  return UpdatePrompt.optional;
}

/// The version baked into this build. Falls back to the pubspec number when
/// the store metadata isn't available, which is the case in tests.
Future<String> installedAppVersion() async {
  try {
    final info = await PackageInfo.fromPlatform();
    if (info.version.trim().isNotEmpty) return info.version.trim();
  } catch (_) {}
  return "1.0.8";
}

bool storeLinkReady(String url) {
  final text = url.trim();
  if (text.isEmpty) return false;
  return text != AppUpdateConfig.placeholderUrl && text != AppUpdateConfig.playPlaceholderUrl;
}

/// Older name for [storeLinkReady].
bool appStoreLinkReady(String url) => storeLinkReady(url);

String? _optionalText(dynamic value) {
  final text = value?.toString().trim();
  if (text == null || text.isEmpty) return null;
  return text;
}

bool? _optionalFlag(dynamic value) {
  if (value is bool) return value;
  return null;
}

List<int> _parts(String version) {
  final core = version.split("+").first.split("-").first;
  final bits = core.split(".");
  return [
    for (var i = 0; i < 3; i++) i < bits.length ? int.tryParse(bits[i]) ?? 0 : 0,
  ];
}
