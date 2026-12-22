import "dart:async";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:image_picker/image_picker.dart";
import "package:path_provider/path_provider.dart";

import "../../../core/analytics/meta_events.dart";
import "../../../core/platform/share_bytes.dart";
import "../../../core/platform/social_share.dart";
import "../../../core/platform/story_playback.dart";
import "../../../core/platform/story_video_export.dart";
import "../../../core/platform/story_video_request.dart";
import "../../../core/session/login_prompts.dart";
import "../../../core/motion/fluid_sheet.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/session_story.dart";
import "../../../core/utils/share_origin.dart";
import "../../../core/utils/story_video.dart";
import "../../../data/models/workout_log.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/platform_settings_provider.dart";
import "session_story_card.dart";
import "share_destination_bar.dart";
import "story_video_ui.dart";

/// Gold edge on the black share image. Fixed so a light theme does not
/// rewrite the picture the client sends. The workout story does not use it.
const shareCardGold = Color(0xFFD9A531);
const shareCardWidth = 320.0;

/// Label on the button that opens the workout story.
const shareToSocialsLabel = "Share to socials";

/// Captures a [RepaintBoundary] and opens the same share sheet the 30-day
/// card uses, including the iPad popover origin.
Future<void> shareWidgetPng({
  required GlobalKey boundaryKey,
  required BuildContext origin,
  required String filename,
  double pixelRatio = 3,
}) async {
  final boundary = boundaryKey.currentContext?.findRenderObject();
  if (boundary is! RenderRepaintBoundary) return;
  final image = await boundary.toImage(pixelRatio: pixelRatio);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  if (data == null) return;
  if (!origin.mounted) return;
  await shareLocalBytes(
    filename: filename,
    bytes: data.buffer.asUint8List(),
    mimeType: "image/png",
    sharePositionOrigin: shareOriginFrom(origin),
  );
}

/// The workout story is laid out at 1080×1920, so the capture ratio is 1
/// there and larger only if a caller has scaled the boundary down.
Future<void> shareStoryBoundary({
  required GlobalKey boundaryKey,
  required BuildContext origin,
}) async {
  final boundary = boundaryKey.currentContext?.findRenderObject();
  if (boundary is! RenderRepaintBoundary) return;
  await shareWidgetPng(
    boundaryKey: boundaryKey,
    origin: origin,
    filename: "one-fitness-workout.png",
    pixelRatio: storyExportPixelRatio(boundary.size.width),
  );
}

class ShareCardShell extends StatelessWidget {
  const ShareCardShell({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: shareCardWidth,
      color: Colors.black,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const ColoredBox(color: shareCardGold, child: SizedBox(height: 4)),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 22),
            child: child,
          ),
        ],
      ),
    );
  }
}

class ShareCardBrand extends StatelessWidget {
  const ShareCardBrand({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Image.asset(
          "assets/images/logo.png",
          height: 36,
          errorBuilder: (_, _, _) => const SizedBox(width: 36, height: 36),
        ),
        const SizedBox(width: 10),
        const Text(
          "ONE FITNESS",
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.4,
          ),
        ),
      ],
    );
  }
}

/// What the person wants behind the story.
enum SharePhotoChoice { camera, record, boomerang, library, none }

/// Take Photo still opens the system camera. Video choices use the camera
/// package or a library file, so they have no still-image source.
ImageSource? imageSourceForSharePhoto(SharePhotoChoice choice) {
  switch (choice) {
    case SharePhotoChoice.camera:
      return ImageSource.camera;
    case SharePhotoChoice.record:
    case SharePhotoChoice.boomerang:
    case SharePhotoChoice.library:
    case SharePhotoChoice.none:
      return null;
  }
}

/// A photo, or a video, from the library.
class ShareLibraryPick {
  const ShareLibraryPick.image(Uint8List bytes)
    : imageBytes = bytes,
      videoPath = null,
      videoLength = null;

  const ShareLibraryPick.video(String path, Duration length)
    : imageBytes = null,
      videoPath = path,
      videoLength = length;

  final Uint8List? imageBytes;
  final String? videoPath;
  final Duration? videoLength;
}

/// A clip the preview can share. [path] is null in screenshots that only
/// need a still frame of the video.
class StoryShareVideo {
  const StoryShareVideo({
    this.path,
    this.frame,
    this.boomerang = false,
    this.start = Duration.zero,
    this.duration = storyClipLength,
    this.boomerangFrames = const [],
  });

  final String? path;
  final Uint8List? frame;
  final bool boomerang;
  final Duration start;
  final Duration duration;
  final List<int> boomerangFrames;
}

/// Opens the system camera or the photo library and returns the original
/// bytes. No resize is applied here, so the iOS camera keeps tap-to-focus
/// and the exposure slider.
Future<Uint8List?> pickSharePhoto(ImageSource source) async {
  try {
    final picked = await ImagePicker().pickImage(source: source);
    if (picked == null) return null;
    final bytes = await picked.readAsBytes();
    if (bytes.isEmpty) return null;
    return bytes;
  } catch (_) {
    return null;
  }
}

typedef SharePhotoPicker = Future<Uint8List?> Function(ImageSource source);

typedef ShareLibraryPicker = Future<ShareLibraryPick?> Function();

Future<ShareLibraryPick?> pickShareLibrary() async {
  try {
    final picked = await ImagePicker().pickMedia();
    if (picked == null) return null;
    if (storyFileIsVideo(picked.path, picked.mimeType)) {
      final length = await _videoLength(picked.path);
      return ShareLibraryPick.video(picked.path, length);
    }
    final bytes = await picked.readAsBytes();
    if (bytes.isEmpty) return null;
    return ShareLibraryPick.image(bytes);
  } catch (_) {
    return null;
  }
}

Future<Duration> _videoLength(String path) => readStoryVideoDuration(path);

class SharePhotoChoiceSheet extends StatelessWidget {
  const SharePhotoChoiceSheet({super.key});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text(
                  "Add a photo or video",
                  style: TextStyle(
                    color: AppColors.txt,
                    fontWeight: FontWeight.w800,
                    fontSize: 18,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  "It sits behind your workout stats. A video is trimmed to 5 seconds.",
                  style: TextStyle(
                    color: AppColors.mute,
                    fontSize: 13,
                    height: 1.35,
                  ),
                ),
              ),
              _Choice(
                key: const Key("share-photo-camera"),
                icon: Icons.photo_camera_outlined,
                label: "Take Photo",
                onTap: () => Navigator.pop(context, SharePhotoChoice.camera),
              ),
              _Choice(
                key: const Key("share-video-record"),
                icon: Icons.videocam_outlined,
                label: "Record 5s Video",
                onTap: () => Navigator.pop(context, SharePhotoChoice.record),
              ),
              _Choice(
                key: const Key("share-video-boomerang"),
                icon: Icons.autorenew,
                label: "Boomerang",
                onTap: () => Navigator.pop(context, SharePhotoChoice.boomerang),
              ),
              _Choice(
                key: const Key("share-photo-gallery"),
                icon: Icons.photo_library_outlined,
                label: "Choose from Library",
                onTap: () => Navigator.pop(context, SharePhotoChoice.library),
              ),
              _Choice(
                key: const Key("share-photo-none"),
                icon: Icons.block,
                label: "No Photo",
                onTap: () => Navigator.pop(context, SharePhotoChoice.none),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, color: AppColors.txt),
      title: Text(
        label,
        style: TextStyle(
          color: AppColors.txt,
          fontWeight: FontWeight.w700,
          fontSize: 16,
        ),
      ),
      onTap: onTap,
    );
  }
}

/// "Share to socials" for one logged session.
class SessionShareButton extends ConsumerStatefulWidget {
  const SessionShareButton({
    super.key,
    required this.log,
    this.padded = true,
    this.pickPhoto,
    this.pickLibrary,
    this.earlierLogs,
    this.weightUnit,
  });

  final WorkoutLogEntry log;

  /// The finish screen sits in page padding. History and day detail already
  /// pad the card, so they pass false.
  final bool padded;

  /// Tests pass a picker. The phone uses [pickSharePhoto].
  final SharePhotoPicker? pickPhoto;

  /// Tests pass a library picker. The phone uses [pickShareLibrary].
  final ShareLibraryPicker? pickLibrary;

  /// When set, personal records are compared against this history instead of
  /// the signed-in client's record. The current session is still excluded.
  final List<WorkoutLogEntry>? earlierLogs;

  /// "lb" or "kg". When null, the platform setting is used.
  final String? weightUnit;

  @override
  ConsumerState<SessionShareButton> createState() => _SessionShareButtonState();
}

class _SessionShareButtonState extends ConsumerState<SessionShareButton> {
  Future<void> _open() async {
    final choice = await showFluidSheet<SharePhotoChoice>(
      context: context,
      background: AppColors.card,
      builder: (ctx) => const SharePhotoChoiceSheet(),
    );
    if (choice == null || !mounted) return;

    Uint8List? bytes;
    StoryShareVideo? video;
    final source = imageSourceForSharePhoto(choice);
    if (source != null) {
      final pick = widget.pickPhoto ?? pickSharePhoto;
      bytes = await pick(source);
      if (!mounted || bytes == null) return;
    } else if (choice == SharePhotoChoice.library) {
      final picked = await (widget.pickLibrary ?? pickShareLibrary)();
      if (!mounted || picked == null) return;
      if (picked.videoPath != null && picked.videoLength != null) {
        video = await _videoFromLibrary(picked.videoPath!, picked.videoLength!);
        if (!mounted || video == null) return;
      } else {
        bytes = picked.imageBytes;
        if (bytes == null) return;
      }
    } else if (choice == SharePhotoChoice.record ||
        choice == SharePhotoChoice.boomerang) {
      final boomerang = choice == SharePhotoChoice.boomerang;
      final path = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => StoryVideoRecordScreen(
            limit: boomerang ? storyBoomerangCapture : storyClipLength,
            title: boomerang ? "Boomerang" : "Record 5s Video",
            boomerang: boomerang,
          ),
        ),
      );
      if (!mounted || path == null) return;
      final frames = boomerang
          ? boomerangFrameOrder(
              frameCount: 12,
              frameGap: Duration(
                microseconds: storyBoomerangCapture.inMicroseconds ~/ 12,
              ),
            )
          : const <int>[];
      video = StoryShareVideo(
        path: path,
        boomerang: boomerang,
        duration: storyClipLength,
        boomerangFrames: frames,
      );
    }

    final logs =
        widget.earlierLogs ?? ref.read(clientRecordProvider).workoutLogs;
    final unit =
        widget.weightUnit ??
        ref.read(platformSettingsProvider).defaultWeightUnit;
    final story = buildSessionStory(
      log: widget.log,
      earlierLogs: logs,
      weightUnit: unit,
    );
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => SessionSharePreviewScreen(
          story: story,
          photoBytes: bytes,
          video: video,
        ),
      ),
    );
  }

  Future<StoryShareVideo?> _videoFromLibrary(
    String path,
    Duration length,
  ) async {
    if (!storyVideoNeedsTrim(length)) {
      return StoryShareVideo(path: path, duration: length);
    }
    final raw = await storyVideoFrames(path);
    if (!mounted) return null;
    final frames = [
      for (final bytes in raw) MemoryImage(Uint8List.fromList(bytes)),
    ];
    final window = await Navigator.of(context).push<StoryTrimWindow>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => StoryTrimScreen(videoLength: length, frames: frames),
      ),
    );
    if (!mounted || window == null) return null;
    return StoryShareVideo(
      path: path,
      start: window.start,
      duration: window.length,
    );
  }

  @override
  Widget build(BuildContext context) {
    final button = SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: () {
          if (LoginPrompts.claim()) return;
          HapticFeedback.lightImpact();
          _open();
        },
        icon: const Icon(Icons.share, size: 18, color: Colors.white),
        label: const Text(shareToSocialsLabel),
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          backgroundColor: Colors.transparent,
          disabledForegroundColor: Colors.white70,
          side: const BorderSide(color: Colors.white, width: 1.5),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(
            inherit: false,
            color: Colors.white,
            fontFamily: storyFontFamily,
            fontWeight: FontWeight.w700,
            fontSize: 16,
            decoration: TextDecoration.none,
          ),
        ),
      ),
    );
    if (!widget.padded) return button;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 0),
      child: button,
    );
  }
}

/// Preview of the story. A photo can be pinched and dragged.
class SessionSharePreviewScreen extends StatefulWidget {
  const SessionSharePreviewScreen({
    super.key,
    required this.story,
    this.photoBytes,
    this.video,
    this.shareHandler,
  });

  final SessionStory story;
  final Uint8List? photoBytes;
  final StoryShareVideo? video;

  /// Tests pass this so a tap does not write a file or open a share sheet.
  /// The phone leaves it null and uses [deliverWorkoutShare].
  final Future<String?> Function(ShareDestination destination)? shareHandler;

  @override
  State<SessionSharePreviewScreen> createState() =>
      _SessionSharePreviewScreenState();
}

class _SessionSharePreviewScreenState extends State<SessionSharePreviewScreen> {
  final _boundary = GlobalKey();
  final _overlayBoundary = GlobalKey();
  final _stackKey = GlobalKey();
  final _photoTransform = TransformationController();
  double _hintBottom = 240;
  bool _busy = false;
  bool _playing = false;
  bool _muted = false;
  ImageProvider? _photo;
  final StoryPlayback _playback = createStoryPlayback();

  bool get _isVideo => widget.video != null;

  @override
  void initState() {
    super.initState();
    final frame = widget.video?.frame ?? widget.photoBytes;
    if (frame != null && frame.isNotEmpty) _photo = MemoryImage(frame);
  }

  @override
  void dispose() {
    _photoTransform.dispose();
    unawaited(_playback.dispose());
    super.dispose();
  }

  Future<void> _togglePlay() async {
    final path = widget.video?.path;
    if (path == null) {
      setState(() => _playing = !_playing);
      return;
    }
    await _playback.open(
      path,
      start: widget.video?.start ?? Duration.zero,
      muted: _muted,
    );
    await _playback.toggle();
    if (mounted) setState(() => _playing = _playback.isPlaying);
  }

  Future<void> _onDestination(ShareDestination destination) async {
    final handler = widget.shareHandler;
    if (handler != null) {
      setState(() => _busy = true);
      try {
        final notice = await handler(destination);
        if (!mounted || notice == null || notice.isEmpty) return;
        _showNotice(notice);
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }

    final preparingVideo = widget.video?.path != null;
    setState(() => _busy = true);
    if (preparingVideo && mounted) {
      unawaited(
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => const _PreparingVideo(),
        ),
      );
    }
    try {
      final request = preparingVideo
          ? await _videoRequest(destination)
          : await _photoRequest(destination);
      if (request == null || !mounted) return;
      final notice = await deliverWorkoutShare(request);
      if (!mounted || notice == null || notice.isEmpty) return;
      _showNotice(notice);
    } catch (_) {
      _shareFailed(
        preparingVideo
            ? "Couldn't prepare the video."
            : "Couldn't open the share sheet.",
      );
    } finally {
      if (preparingVideo && mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<WorkoutShareRequest?> _photoRequest(ShareDestination destination) async {
    final boundary = _boundary.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary) {
      _shareFailed("Couldn't open the share sheet.");
      return null;
    }
    final image = await boundary.toImage(
      pixelRatio: storyExportPixelRatio(boundary.size.width),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      _shareFailed("Couldn't open the share sheet.");
      return null;
    }
    final bytes = data.buffer.asUint8List();
    final dir = await getTemporaryDirectory();
    final path = "${dir.path}/one-fitness-workout.png";
    await writeStoryTemp(path, bytes);
    if (!mounted) return null;
    return WorkoutShareRequest(
      destination: destination,
      path: path,
      bytes: bytes,
      mimeType: "image/png",
      video: false,
      metaAppId: kMetaAppId,
      origin: shareOriginFrom(context),
    );
  }

  Future<WorkoutShareRequest?> _videoRequest(ShareDestination destination) async {
    final video = widget.video;
    if (video?.path == null) return null;
    final overlay = await _writeOverlayPng();
    if (overlay == null) {
      _shareFailed("Couldn't prepare the video.");
      return null;
    }
    final matrix = _photoTransform.value.storage;
    final dir = await getTemporaryDirectory();
    final output = "${dir.path}/one-fitness-workout.mp4";
    final exported = await exportStoryVideo(
      StoryVideoRequest(
        videoPath: video!.path!,
        overlayPngPath: overlay,
        outputPath: output,
        start: video.start,
        duration: video.duration,
        brightness: storyBrightnessDefault,
        mute: _muted,
        boomerang: video.boomerang,
        boomerangFrames: video.boomerangFrames,
        scale: matrix[0] == 0 ? 1 : matrix[0],
        translateX: matrix[12],
        translateY: matrix[13],
      ),
    );
    if (!mounted) return null;
    if (exported == null) {
      _shareFailed("Couldn't prepare the video.");
      return null;
    }
    return WorkoutShareRequest(
      destination: destination,
      path: exported,
      mimeType: "video/mp4",
      video: true,
      metaAppId: kMetaAppId,
      origin: shareOriginFrom(context),
    );
  }

  void _shareFailed(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  void _showNotice(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF161617),
        content: Text(
          message,
          style: const TextStyle(
            color: shareCardGold,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  Future<String?> _writeOverlayPng() async {
    final boundary = _overlayBoundary.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary) return null;
    final image = await boundary.toImage(
      pixelRatio: storyExportPixelRatio(boundary.size.width),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) return null;
    final dir = await getTemporaryDirectory();
    final path = "${dir.path}/story-overlay.png";
    await writeStoryTemp(path, data.buffer.asUint8List());
    return path;
  }

  /// Puts the reposition hint on the photo, just above the workout title.
  /// The hint stays outside the share boundary, so it is not exported.
  void _alignHint() {
    final stack = _stackKey.currentContext;
    final boundary = _boundary.currentContext;
    if (stack == null || boundary == null) return;
    Element? title;
    void walk(Element element) {
      if (element.widget.key == const Key("story-title")) {
        title = element;
        return;
      }
      element.visitChildElements(walk);
    }

    (boundary as Element).visitChildElements(walk);
    final titleBox = title?.renderObject;
    final stackBox = stack.findRenderObject();
    if (titleBox is! RenderBox || stackBox is! RenderBox) return;
    if (!titleBox.hasSize || !stackBox.hasSize || !titleBox.attached) return;
    final top = titleBox.localToGlobal(Offset.zero, ancestor: stackBox);
    final bottom = stackBox.size.height - top.dy + 10;
    if ((_hintBottom - bottom).abs() < 1) return;
    setState(() => _hintBottom = bottom);
  }

  @override
  Widget build(BuildContext context) {
    final hasPhoto = _photo != null || _isVideo;
    if (hasPhoto) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _alignHint();
      });
    }
    return Scaffold(
      key: const Key("session-share-preview"),
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          color: Colors.white,
          onPressed: () => Navigator.maybePop(context),
        ),
        title: const Text("Share workout"),
      ),
      body: Column(
        children: [
          if (_isVideo)
            ClipRect(
              child: SizedBox(
                width: 0,
                height: 0,
                child: OverflowBox(
                  minWidth: storyCardWidth,
                  maxWidth: storyCardWidth,
                  minHeight: storyCardHeight,
                  maxHeight: storyCardHeight,
                  child: RepaintBoundary(
                    key: _overlayBoundary,
                    child: SessionStoryCard(
                      story: widget.story,
                      transparentBackground: true,
                    ),
                  ),
                ),
              ),
            ),
          Expanded(
            child: Stack(
              key: _stackKey,
              fit: StackFit.expand,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
                  child: FittedBox(
                    child: RepaintBoundary(
                      key: _boundary,
                      child: SessionStoryCard(
                        story: widget.story,
                        photo: _photo,
                        photoTransform: hasPhoto ? _photoTransform : null,
                      ),
                    ),
                  ),
                ),
                if (hasPhoto)
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: _hintBottom,
                    child: IgnorePointer(
                      child: _RepositionHint(
                        _isVideo
                            ? "Pinch or drag the video to reposition it."
                            : "Pinch or drag the photo to reposition it.",
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (_isVideo)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  key: const Key("story-play"),
                  onPressed: _togglePlay,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    _playing ? Icons.pause : Icons.play_arrow,
                    color: Colors.white,
                  ),
                ),
                IconButton(
                  key: const Key("story-mute"),
                  onPressed: () {
                    setState(() => _muted = !_muted);
                    unawaited(_playback.setMuted(_muted));
                  },
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    _muted ? Icons.volume_off : Icons.volume_up,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ShareDestinationBar(
            busy: _busy,
            onPressed: _onDestination,
          ),
        ],
      ),
    );
  }
}

/// One line over the photo. Shrinks on a narrow phone instead of wrapping.
class _RepositionHint extends StatelessWidget {
  const _RepositionHint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: Color(0xFF8B8A85),
          fontSize: 12,
          height: 1.15,
        ),
      ),
    );
  }
}

class _PreparingVideo extends StatelessWidget {
  const _PreparingVideo();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Material(
        color: Color(0xF2000000),
        borderRadius: BorderRadius.all(Radius.circular(16)),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 28, vertical: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: Colors.white),
              SizedBox(height: 16),
              Text(
                "Preparing your video…",
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
