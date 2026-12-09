import "story_video_request.dart";

/// The browser build does not compose a story video.
Future<String?> exportStoryVideo(StoryVideoRequest request) async => null;

Future<List<List<int>>> storyVideoFrames(String path, {int count = 8}) async =>
    const [];
