import "dart:typed_data";
import "dart:ui" show Rect;

/// Where the share-card buttons send the workout.
enum ShareDestination { story, reel, facebook, x, more }

/// The hand-off chosen for one tap. [systemSheet] is the phone share sheet.
enum ShareRoute {
  instagramStory,
  instagramReel,
  instagramLibrary,
  instagramSend,
  facebookStory,
  xSend,
  systemSheet,
}

class SharePlan {
  const SharePlan({required this.route, this.notice});

  final ShareRoute route;

  /// Short line shown in gold. Null when the hand-off needs no explanation.
  final String? notice;
}

class WorkoutShareRequest {
  const WorkoutShareRequest({
    required this.destination,
    required this.mimeType,
    required this.video,
    required this.metaAppId,
    this.path,
    this.bytes,
    this.origin,
  });

  final ShareDestination destination;
  final String? path;
  final Uint8List? bytes;
  final String mimeType;
  final bool video;

  /// The Meta App ID from [kMetaAppId]. A placeholder does not open Stories.
  final String metaAppId;
  final Rect? origin;
}

/// A real Meta App ID is a run of digits. The placeholder and a blank
/// value stay off, and nothing here starts Meta tracking.
bool metaAppIdIsReal(String id) {
  final value = id.trim();
  if (value.isEmpty) return false;
  if (value.contains("PLACEHOLDER")) return false;
  return RegExp(r"^\d{6,}$").hasMatch(value);
}

const instagramMissingNotice =
    "Instagram isn't installed. The share sheet is open instead.";
const storyNotReadyNotice =
    "Instagram Story isn't set up yet. The share sheet is open instead.";
const reelNotReadyNotice =
    "Instagram Reel isn't set up yet. The share sheet is open instead.";
const reelPhotoNotice =
    "Instagram is open with this photo. Choose Reel to post it.";
const facebookMissingNotice =
    "Facebook isn't installed. The share sheet is open instead.";
const facebookNotReadyNotice =
    "Facebook isn't set up yet. The share sheet is open instead.";
const xMissingNotice = "X isn't installed. The share sheet is open instead.";

String shareOpenFailedNotice(ShareDestination destination) {
  switch (destination) {
    case ShareDestination.story:
    case ShareDestination.reel:
      return "Couldn't open Instagram. The share sheet is open instead.";
    case ShareDestination.facebook:
      return "Couldn't open Facebook. The share sheet is open instead.";
    case ShareDestination.x:
      return "Couldn't open X. The share sheet is open instead.";
    case ShareDestination.more:
      return "Couldn't open the share sheet.";
  }
}

/// Picks the hand-off. A missing app, or a placeholder Meta App ID on a
/// path that requires one, uses the system share sheet.
SharePlan planShareDestination({
  required ShareDestination destination,
  required bool video,
  required bool ios,
  required bool installed,
  required String metaAppId,
}) {
  if (destination == ShareDestination.more) {
    return const SharePlan(route: ShareRoute.systemSheet);
  }
  final ready = metaAppIdIsReal(metaAppId);
  switch (destination) {
    case ShareDestination.story:
      if (!installed) {
        return const SharePlan(
          route: ShareRoute.systemSheet,
          notice: instagramMissingNotice,
        );
      }
      if (!ready) {
        return const SharePlan(
          route: ShareRoute.systemSheet,
          notice: storyNotReadyNotice,
        );
      }
      return const SharePlan(route: ShareRoute.instagramStory);
    case ShareDestination.reel:
      if (!installed) {
        return const SharePlan(
          route: ShareRoute.systemSheet,
          notice: instagramMissingNotice,
        );
      }
      if (video) {
        if (!ready) {
          return const SharePlan(
            route: ShareRoute.systemSheet,
            notice: reelNotReadyNotice,
          );
        }
        return const SharePlan(route: ShareRoute.instagramReel);
      }
      // A still has no public path into the Reel composer.
      if (ios) {
        return const SharePlan(
          route: ShareRoute.instagramLibrary,
          notice: reelPhotoNotice,
        );
      }
      return const SharePlan(
        route: ShareRoute.instagramSend,
        notice: reelPhotoNotice,
      );
    case ShareDestination.facebook:
      if (!installed) {
        return const SharePlan(
          route: ShareRoute.systemSheet,
          notice: facebookMissingNotice,
        );
      }
      if (!ready) {
        return const SharePlan(
          route: ShareRoute.systemSheet,
          notice: facebookNotReadyNotice,
        );
      }
      return const SharePlan(route: ShareRoute.facebookStory);
    case ShareDestination.x:
      if (!installed) {
        return const SharePlan(
          route: ShareRoute.systemSheet,
          notice: xMissingNotice,
        );
      }
      // X on iPhone has no link that accepts a photo or video.
      if (ios) return const SharePlan(route: ShareRoute.systemSheet);
      return const SharePlan(route: ShareRoute.xSend);
    case ShareDestination.more:
      return const SharePlan(route: ShareRoute.systemSheet);
  }
}
