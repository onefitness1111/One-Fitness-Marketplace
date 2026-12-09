import "package:flutter/services.dart";

import "story_video_request.dart";

const _channel = MethodChannel("com.onefitness/story_video");

/// Asks iOS (AVFoundation) or Android (Media3 Transformer) to write the MP4.
Future<String?> exportStoryVideo(StoryVideoRequest request) async {
  try {
    final path = await _channel.invokeMethod<String>("export", request.toMap());
    if (path == null || path.isEmpty) return null;
    return path;
  } catch (_) {
    return null;
  }
}

/// Small JPEG frames for the trim filmstrip. Empty when the phone can't read them.
Future<List<List<int>>> storyVideoFrames(String path, {int count = 8}) async {
  try {
    final raw = await _channel.invokeMethod<List<dynamic>>("frames", {
      "videoPath": path,
      "count": count,
    });
    if (raw == null) return const [];
    return [
      for (final item in raw)
        if (item is Uint8List) item,
    ];
  } catch (_) {
    return const [];
  }
}
