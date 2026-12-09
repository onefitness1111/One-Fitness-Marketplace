import "dart:async";

import "package:camera/camera.dart";
import "package:flutter/material.dart";

import "../../../core/utils/story_video.dart";
import "../../../core/widgets/app_buttons.dart";

/// Camera recording that stops itself. Photos still use the system camera.
class StoryVideoRecordScreen extends StatefulWidget {
  const StoryVideoRecordScreen({
    super.key,
    required this.limit,
    required this.title,
    this.boomerang = false,
  });

  final Duration limit;
  final String title;
  final bool boomerang;

  @override
  State<StoryVideoRecordScreen> createState() => _StoryVideoRecordScreenState();
}

class _StoryVideoRecordScreenState extends State<StoryVideoRecordScreen> {
  CameraController? _camera;
  Timer? _ticker;
  DateTime? _started;
  var _progress = 0.0;
  var _recording = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_openCamera());
  }

  Future<void> _openCamera() async {
    try {
      final cameras = await availableCameras();
      if (!mounted) return;
      if (cameras.isEmpty) {
        setState(() => _problem = "This phone has no camera to record with.");
        return;
      }
      final back = cameras.where(
        (c) => c.lensDirection == CameraLensDirection.back,
      );
      final chosen = back.isEmpty ? cameras.first : back.first;
      final controller = CameraController(
        chosen,
        ResolutionPreset.high,
        enableAudio: true,
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() => _camera = controller);
    } catch (_) {
      if (mounted) {
        setState(() => _problem = "The camera couldn't be opened.");
      }
    }
  }

  Future<void> _start() async {
    final camera = _camera;
    if (camera == null || _recording || !camera.value.isInitialized) return;
    try {
      await camera.startVideoRecording();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't start recording.")),
        );
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _recording = true;
      _started = DateTime.now();
      _progress = 0;
    });
    _ticker = Timer.periodic(const Duration(milliseconds: 50), (_) => _tick());
  }

  void _tick() {
    final started = _started;
    if (started == null) return;
    final elapsed = DateTime.now().difference(started);
    final fraction = elapsed.inMilliseconds / widget.limit.inMilliseconds;
    if (fraction >= 1) {
      unawaited(_finish());
      return;
    }
    if (mounted) setState(() => _progress = fraction.clamp(0.0, 1.0));
  }

  Future<void> _finish() async {
    if (!_recording) return;
    _ticker?.cancel();
    _ticker = null;
    final camera = _camera;
    if (camera == null) return;
    setState(() {
      _recording = false;
      _progress = 1;
    });
    try {
      final file = await camera.stopVideoRecording();
      if (!mounted) return;
      Navigator.pop(context, file.path);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't save that recording.")),
        );
      }
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    final camera = _camera;
    _camera = null;
    unawaited(camera?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final camera = _camera;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.title),
      ),
      body: Column(
        children: [
          Expanded(
            child: camera != null && camera.value.isInitialized
                ? CameraPreview(camera)
                : Center(
                    child: Text(
                      _problem ?? "Opening the camera…",
                      style: const TextStyle(color: Colors.white),
                      textAlign: TextAlign.center,
                    ),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
            child: Column(
              children: [
                Text(
                  widget.boomerang
                      ? "A short burst, looped forward and back."
                      : "Stops on its own at 5 seconds.",
                  style: const TextStyle(
                    color: Color(0xFF8B8A85),
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 14),
                GestureDetector(
                  key: const Key("story-record-button"),
                  onTap: _recording ? null : _start,
                  child: SizedBox(
                    width: 88,
                    height: 88,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        CircularProgressIndicator(
                          value: _recording ? _progress : 0,
                          strokeWidth: 4,
                          color: Colors.white,
                          backgroundColor: const Color(0xFF3A3A3C),
                        ),
                        Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _recording
                                ? const Color(0xFFE05555)
                                : Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Picks which five seconds of a longer video to share.
class StoryTrimScreen extends StatefulWidget {
  const StoryTrimScreen({
    super.key,
    required this.videoLength,
    required this.frames,
    this.initialStart = Duration.zero,
  });

  final Duration videoLength;
  final List<ImageProvider> frames;
  final Duration initialStart;

  @override
  State<StoryTrimScreen> createState() => _StoryTrimScreenState();
}

class _StoryTrimScreenState extends State<StoryTrimScreen> {
  late Duration _start = storyTrimWindow(
    videoLength: widget.videoLength,
    start: widget.initialStart,
  ).start;

  StoryTrimWindow get _window =>
      storyTrimWindow(videoLength: widget.videoLength, start: _start);

  void _drag(double delta, double stripWidth) {
    final length = widget.videoLength;
    if (!storyVideoNeedsTrim(length) || stripWidth <= 0) return;
    final maxStart = length - storyClipLength;
    final fraction = delta / stripWidth;
    final moved = Duration(
      microseconds: (maxStart.inMicroseconds * fraction).round(),
    );
    setState(() {
      _start = storyTrimWindow(
        videoLength: length,
        start: _start + moved,
      ).start;
    });
  }

  @override
  Widget build(BuildContext context) {
    final window = _window;
    final preview = widget.frames.isEmpty ? null : widget.frames.first;
    return Scaffold(
      key: const Key("story-trim-screen"),
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text("Choose 5 seconds"),
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
        child: Column(
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: preview == null
                    ? const ColoredBox(color: Color(0xFF161617))
                    : Image(
                        image: preview,
                        fit: BoxFit.cover,
                        width: double.infinity,
                      ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              "${formatStoryClock(window.start)} – ${formatStoryClock(window.end)}",
              key: const Key("story-trim-range"),
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final fraction = widget.videoLength <= storyClipLength
                    ? 1.0
                    : storyClipLength.inMilliseconds /
                          widget.videoLength.inMilliseconds;
                final windowWidth = width * fraction;
                final maxLeft = width - windowWidth;
                final left = widget.videoLength <= storyClipLength
                    ? 0.0
                    : maxLeft *
                          (_start.inMilliseconds /
                              (widget.videoLength - storyClipLength)
                                  .inMilliseconds);
                return GestureDetector(
                  key: const Key("story-trim-strip"),
                  onHorizontalDragUpdate: (details) =>
                      _drag(details.delta.dx, maxLeft <= 0 ? width : maxLeft),
                  child: SizedBox(
                    height: 64,
                    child: Stack(
                      children: [
                        Row(
                          children: [
                            for (final frame
                                in widget.frames.isEmpty
                                    ? const <ImageProvider>[]
                                    : widget.frames)
                              Expanded(
                                child: Image(
                                  image: frame,
                                  fit: BoxFit.cover,
                                  height: 64,
                                ),
                              ),
                          ],
                        ),
                        Positioned(
                          left: left,
                          width: windowWidth,
                          top: 0,
                          bottom: 0,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              border: Border.all(color: Colors.white, width: 3),
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 18),
            BtnGold(
              full: true,
              onPressed: () => Navigator.pop(context, window),
              child: const Text("Use this clip"),
            ),
          ],
        ),
      ),
    );
  }
}
