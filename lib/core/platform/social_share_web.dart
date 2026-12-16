import "share_bytes.dart";
import "social_share_plan.dart";

/// The browser has no Instagram, Facebook, or X app to open. The share
/// sheet (or the browser download) is the hand-off.
Future<String?> deliverWorkoutShare(WorkoutShareRequest request) async {
  final plan = planShareDestination(
    destination: request.destination,
    video: request.video,
    ios: false,
    installed: false,
    metaAppId: request.metaAppId,
  );
  final bytes = request.bytes;
  if (bytes == null || bytes.isEmpty) {
    return "Couldn't open the share sheet.";
  }
  try {
    await shareLocalBytes(
      filename: request.video ? "one-fitness-workout.mp4" : "one-fitness-workout.png",
      bytes: bytes,
      mimeType: request.mimeType,
      sharePositionOrigin: request.origin,
    );
  } catch (_) {
    return "Couldn't open the share sheet.";
  }
  return plan.notice;
}
