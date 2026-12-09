import "dart:io";

import "package:flutter/widgets.dart";
import "package:video_player/video_player.dart";

import "../utils/story_video.dart";

class StoryPlayback {
  VideoPlayerController? _controller;

  Widget? get view {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return null;
    return VideoPlayer(controller);
  }

  bool get isPlaying => _controller?.value.isPlaying ?? false;

  Future<void> open(
    String path, {
    required Duration start,
    required bool muted,
  }) async {
    final controller = _controller ?? VideoPlayerController.file(File(path));
    _controller = controller;
    if (!controller.value.isInitialized) await controller.initialize();
    await controller.setVolume(muted ? 0 : 1);
    if (start > Duration.zero) await controller.seekTo(start);
  }

  Future<void> toggle() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (controller.value.isPlaying) {
      await controller.pause();
    } else {
      await controller.play();
    }
  }

  Future<void> setMuted(bool muted) async {
    await _controller?.setVolume(muted ? 0 : 1);
  }

  Future<void> dispose() async {
    await _controller?.dispose();
    _controller = null;
  }
}

StoryPlayback createStoryPlayback() => StoryPlayback();

Future<Duration> readStoryVideoDuration(String path) async {
  final controller = VideoPlayerController.file(File(path));
  try {
    await controller.initialize();
    return controller.value.duration;
  } catch (_) {
    return storyClipLength;
  } finally {
    await controller.dispose();
  }
}

Future<void> writeStoryTemp(String path, List<int> bytes) {
  return File(path).writeAsBytes(bytes);
}
