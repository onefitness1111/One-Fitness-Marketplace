import "dart:io";

import "package:flutter/foundation.dart";
import "package:flutter/services.dart";
import "package:path_provider/path_provider.dart";

import "share_bytes.dart";
import "social_share_plan.dart";

const _channel = MethodChannel("com.onefitness/social_share");

/// Sends the workout card to the destination, or to the system share sheet
/// when that app cannot take it.
Future<String?> deliverWorkoutShare(WorkoutShareRequest request) async {
  final path = await _file(request);
  if (path == null) {
    return "Couldn't open the share sheet.";
  }
  final ready = request.copyWith(path: path);
  final installed = await _installed(ready.destination);
  final plan = planShareDestination(
    destination: ready.destination,
    video: ready.video,
    ios: defaultTargetPlatform == TargetPlatform.iOS,
    installed: installed,
    metaAppId: ready.metaAppId,
  );
  if (plan.route != ShareRoute.systemSheet) {
    try {
      final status = await _native(plan.route, ready);
      if (status == "opened") return plan.notice;
    } catch (_) {}
  }
  try {
    await shareLocalFile(
      path: path,
      mimeType: ready.mimeType,
      sharePositionOrigin: ready.origin,
    );
  } catch (_) {
    return "Couldn't open the share sheet.";
  }
  if (plan.route == ShareRoute.systemSheet) return plan.notice;
  return shareOpenFailedNotice(ready.destination);
}

extension on WorkoutShareRequest {
  WorkoutShareRequest copyWith({String? path}) {
    return WorkoutShareRequest(
      destination: destination,
      path: path ?? this.path,
      bytes: bytes,
      mimeType: mimeType,
      video: video,
      metaAppId: metaAppId,
      origin: origin,
    );
  }
}

Future<String?> _file(WorkoutShareRequest request) async {
  final existing = request.path;
  if (existing != null && existing.isNotEmpty && File(existing).existsSync()) {
    return existing;
  }
  final bytes = request.bytes;
  if (bytes == null || bytes.isEmpty) return null;
  final dir = await getTemporaryDirectory();
  final name = request.video ? "one-fitness-workout.mp4" : "one-fitness-workout.png";
  final path = "${dir.path}/$name";
  await File(path).writeAsBytes(bytes, flush: true);
  return path;
}

Future<bool> _installed(ShareDestination destination) async {
  final app = switch (destination) {
    ShareDestination.story || ShareDestination.reel => "instagram",
    ShareDestination.facebook => "facebook",
    ShareDestination.x => "x",
    ShareDestination.more => null,
  };
  if (app == null) return true;
  try {
    final ok = await _channel.invokeMethod<bool>("installed", {"app": app});
    return ok == true;
  } catch (_) {
    return false;
  }
}

Future<String> _native(ShareRoute route, WorkoutShareRequest request) async {
  final action = switch (route) {
    ShareRoute.instagramStory => "instagram_story",
    ShareRoute.instagramReel => "instagram_reel",
    ShareRoute.instagramLibrary => "instagram_library",
    ShareRoute.instagramSend => "instagram_send",
    ShareRoute.facebookStory => "facebook_story",
    ShareRoute.xSend => "x_send",
    ShareRoute.systemSheet => "",
  };
  if (action.isEmpty) return "failed";
  final status = await _channel.invokeMethod<String>("share", {
    "action": action,
    "path": request.path,
    "mime": request.mimeType,
    "appId": request.metaAppId,
  });
  return status ?? "failed";
}
