/// A shared story clip is five seconds. Shorter videos stay as they are.
const storyClipLength = Duration(seconds: 5);

/// How long the camera runs for a boomerang before it is looped.
const storyBoomerangCapture = Duration(milliseconds: 1250);

/// The part of a longer video that will be shared.
class StoryTrimWindow {
  const StoryTrimWindow({required this.start, required this.end});

  final Duration start;
  final Duration end;

  Duration get length => end - start;
}

/// A five-second window inside [videoLength], clamped so it never runs past
/// the end or before the start. A video that is already five seconds or
/// shorter is used whole.
StoryTrimWindow storyTrimWindow({
  required Duration videoLength,
  required Duration start,
}) {
  if (videoLength <= Duration.zero) {
    return const StoryTrimWindow(start: Duration.zero, end: Duration.zero);
  }
  if (videoLength <= storyClipLength) {
    return StoryTrimWindow(start: Duration.zero, end: videoLength);
  }
  final maxStart = videoLength - storyClipLength;
  var clipped = start;
  if (clipped < Duration.zero) clipped = Duration.zero;
  if (clipped > maxStart) clipped = maxStart;
  return StoryTrimWindow(start: clipped, end: clipped + storyClipLength);
}

bool storyVideoNeedsTrim(Duration videoLength) => videoLength > storyClipLength;

/// One ping-pong pass: forward, then back through the middle frames so the
/// ends are not shown twice in a row.
List<int> boomerangCycle(int frameCount) {
  if (frameCount <= 0) return const [];
  if (frameCount == 1) return const [0];
  final reverse = <int>[for (var i = frameCount - 2; i >= 1; i--) i];
  return [for (var i = 0; i < frameCount; i++) i, ...reverse];
}

/// Forward then reverse, repeated until the loop is about [target] long.
List<int> boomerangFrameOrder({
  required int frameCount,
  required Duration frameGap,
  Duration target = storyClipLength,
}) {
  final cycle = boomerangCycle(frameCount);
  if (cycle.isEmpty || frameGap <= Duration.zero) return const [];
  final wanted = (target.inMicroseconds / frameGap.inMicroseconds).ceil();
  if (wanted <= 0) return const [];
  final order = <int>[];
  while (order.length < wanted) {
    order.addAll(cycle);
  }
  if (order.length > wanted) return order.sublist(0, wanted);
  return order;
}

bool storyFileIsVideo(String path, [String? mimeType]) {
  final mime = (mimeType ?? "").toLowerCase();
  if (mime.startsWith("video/")) return true;
  final lower = path.toLowerCase();
  return lower.endsWith(".mp4") ||
      lower.endsWith(".mov") ||
      lower.endsWith(".m4v") ||
      lower.endsWith(".webm");
}

String formatStoryClock(Duration time) {
  final total = time.inSeconds < 0 ? 0 : time.inSeconds;
  final minutes = total ~/ 60;
  final seconds = total % 60;
  return "$minutes:${seconds.toString().padLeft(2, "0")}";
}
