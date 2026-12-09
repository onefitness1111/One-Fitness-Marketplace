import "package:flutter/widgets.dart";

import "../utils/story_video.dart";

/// Browser stand-in. Video recording and export stay on the phone.
class StoryPlayback {
  Widget? get view => null;
  bool get isPlaying => false;
  Future<void> open(
    String path, {
    required Duration start,
    required bool muted,
  }) async {}
  Future<void> toggle() async {}
  Future<void> setMuted(bool muted) async {}
  Future<void> dispose() async {}
}

StoryPlayback createStoryPlayback() => StoryPlayback();

Future<Duration> readStoryVideoDuration(String path) async => storyClipLength;

Future<void> writeStoryTemp(String path, List<int> bytes) async {}
