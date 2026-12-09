/// What the phone composer needs to burn the story onto a clip.
class StoryVideoRequest {
  const StoryVideoRequest({
    required this.videoPath,
    required this.overlayPngPath,
    required this.outputPath,
    required this.start,
    required this.duration,
    required this.brightness,
    required this.mute,
    required this.boomerang,
    this.boomerangFrames = const [],
    this.scale = 1,
    this.translateX = 0,
    this.translateY = 0,
  });

  final String videoPath;
  final String overlayPngPath;
  final String outputPath;
  final Duration start;
  final Duration duration;
  final double brightness;
  final bool mute;
  final bool boomerang;
  final List<int> boomerangFrames;
  final double scale;
  final double translateX;
  final double translateY;

  Map<String, Object?> toMap() => {
    "videoPath": videoPath,
    "overlayPath": overlayPngPath,
    "outputPath": outputPath,
    "startMs": start.inMilliseconds,
    "durationMs": duration.inMilliseconds,
    "brightness": brightness,
    "mute": mute,
    "boomerang": boomerang,
    "frameIndexes": boomerangFrames,
    "scale": scale,
    "translateX": translateX,
    "translateY": translateY,
  };
}
