import "dart:async";

import "package:shared_preferences/shared_preferences.dart";

import "app_update.dart";

/// Live App Store listing used when the owner has not saved a real link.
const kDefaultAppStoreUrl =
    "https://apps.apple.com/app/one-fitness-marketplace/id6811959585";

const kAnnouncementSkipPrefix = "app_update_announcement_skipped_";

/// True when [url] is a non-empty http or https address.
bool announcementUrlReady(String? url) {
  final text = (url ?? "").trim().toLowerCase();
  return text.startsWith("http://") || text.startsWith("https://");
}

/// Owner-card check. An empty field is allowed and falls back later.
/// A filled field must start with http:// or https://.
String? announcementUrlIssue(String url) {
  final text = url.trim();
  if (text.isEmpty) return null;
  if (announcementUrlReady(text)) return null;
  return "The update link needs to start with http:// or https://.";
}

/// First usable http(s) link, else the live App Store fallback.
String resolveAnnouncementUrl(String? url, {String? fallback}) {
  if (announcementUrlReady(url)) return url!.trim();
  if (announcementUrlReady(fallback)) return fallback!.trim();
  if (storeLinkReady(fallback ?? "")) return fallback!.trim();
  return kDefaultAppStoreUrl;
}

/// One owner update notice, from app_config or from a tapped push.
class AppAnnouncement {
  const AppAnnouncement({
    required this.id,
    required this.message,
    required this.url,
  });

  final String id;
  final String message;
  final String url;

  /// Null when the saved row has no announcement id yet.
  static AppAnnouncement? fromConfig(Map<String, dynamic>? row) {
    if (row == null) return null;
    return fromFields(
      id: row["announcement_id"],
      message: row["announcement_message"],
      url: row["announcement_url"],
      fallbackUrl: row["app_store_url"]?.toString(),
    );
  }

  /// Builds a notice from a push payload, filling gaps from [config].
  static AppAnnouncement? fromPush(
    Map<String, dynamic> data, {
    Map<String, dynamic>? config,
  }) {
    final saved = fromConfig(config);
    return fromFields(
      id: data["announcement_id"] ?? data["announcementId"] ?? saved?.id,
      message: data["body"] ?? data["text"] ?? data["message"] ?? saved?.message,
      url: data["url"] ?? data["announcement_url"] ?? saved?.url,
      fallbackUrl: saved?.url ?? config?["app_store_url"]?.toString(),
    );
  }

  static AppAnnouncement? fromFields({
    dynamic id,
    dynamic message,
    dynamic url,
    String? fallbackUrl,
  }) {
    final announcementId = id?.toString().trim() ?? "";
    if (announcementId.isEmpty) return null;
    final text = message?.toString().trim() ?? "";
    return AppAnnouncement(
      id: announcementId,
      message: text.isNotEmpty ? text : AppUpdateConfig.fallbackMessage,
      url: resolveAnnouncementUrl(url?.toString(), fallback: fallbackUrl),
    );
  }
}

/// Local skip list. One key per announcement id, so a later notice still shows.
class AppAnnouncementStore {
  AppAnnouncementStore({Future<SharedPreferences> Function()? preferences})
      : _preferences = preferences ?? SharedPreferences.getInstance;

  final Future<SharedPreferences> Function() _preferences;

  static String keyFor(String announcementId) =>
      "$kAnnouncementSkipPrefix${announcementId.trim()}";

  Future<bool> isSkipped(String announcementId) async {
    final id = announcementId.trim();
    if (id.isEmpty) return true;
    try {
      return (await _preferences()).getBool(keyFor(id)) == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> skip(String announcementId) async {
    final id = announcementId.trim();
    if (id.isEmpty) return;
    try {
      await (await _preferences()).setBool(keyFor(id), true);
    } catch (_) {}
  }
}

/// A tapped app-update push, held until the client shell can show the notice.
class AppAnnouncementBus {
  static final StreamController<AppAnnouncement?> _opens =
      StreamController<AppAnnouncement?>.broadcast();
  static AppAnnouncement? pending;
  static bool pendingFromPush = false;

  static Stream<AppAnnouncement?> get opens => _opens.stream;

  static void open([AppAnnouncement? announcement]) {
    pending = announcement;
    pendingFromPush = true;
    _opens.add(announcement);
  }

  static AppAnnouncement? takePending() {
    if (!pendingFromPush) return null;
    final held = pending;
    pending = null;
    pendingFromPush = false;
    return held;
  }

  static void reset() {
    pending = null;
    pendingFromPush = false;
  }
}
