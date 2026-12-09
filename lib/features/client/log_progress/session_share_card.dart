import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:image_picker/image_picker.dart";

import "../../../core/platform/share_bytes.dart";
import "../../../core/session/login_prompts.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/session_story.dart";
import "../../../core/utils/share_origin.dart";
import "../../../core/widgets/app_buttons.dart";
import "../../../data/models/workout_log.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/platform_settings_provider.dart";
import "session_story_card.dart";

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

/// Which photo, if any, sits behind the story.
enum SharePhotoChoice { camera, gallery, none }

/// Take Photo is the phone camera. Choose from Photos is the library.
/// No Photo leaves the story on black.
ImageSource? imageSourceForSharePhoto(SharePhotoChoice choice) {
  switch (choice) {
    case SharePhotoChoice.camera:
      return ImageSource.camera;
    case SharePhotoChoice.gallery:
      return ImageSource.gallery;
    case SharePhotoChoice.none:
      return null;
  }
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

class SharePhotoChoiceSheet extends StatelessWidget {
  const SharePhotoChoiceSheet({super.key});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(
                "Add a photo",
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
                "It sits behind your workout stats. The photo keeps its colors.",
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
              key: const Key("share-photo-gallery"),
              icon: Icons.photo_library_outlined,
              label: "Choose from Photos",
              onTap: () => Navigator.pop(context, SharePhotoChoice.gallery),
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
    this.earlierLogs,
    this.weightUnit,
  });

  final WorkoutLogEntry log;

  /// The finish screen sits in page padding. History and day detail already
  /// pad the card, so they pass false.
  final bool padded;

  /// Tests pass a picker. The phone uses [pickSharePhoto].
  final SharePhotoPicker? pickPhoto;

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
    final choice = await showModalBottomSheet<SharePhotoChoice>(
      context: context,
      backgroundColor: AppColors.card,
      showDragHandle: true,
      builder: (ctx) => const SharePhotoChoiceSheet(),
    );
    if (choice == null || !mounted) return;

    Uint8List? bytes;
    final source = imageSourceForSharePhoto(choice);
    if (source != null) {
      final pick = widget.pickPhoto ?? pickSharePhoto;
      bytes = await pick(source);
      if (!mounted || bytes == null) return;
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
        builder: (_) =>
            SessionSharePreviewScreen(story: story, photoBytes: bytes),
      ),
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

/// Preview of the story, with a brightness slider when a photo is set.
class SessionSharePreviewScreen extends StatefulWidget {
  const SessionSharePreviewScreen({
    super.key,
    required this.story,
    this.photoBytes,
  });

  final SessionStory story;
  final Uint8List? photoBytes;

  @override
  State<SessionSharePreviewScreen> createState() =>
      _SessionSharePreviewScreenState();
}

class _SessionSharePreviewScreenState extends State<SessionSharePreviewScreen> {
  final _boundary = GlobalKey();
  final _photoTransform = TransformationController();
  double _brightness = storyBrightnessDefault;
  bool _busy = false;
  ImageProvider? _photo;

  @override
  void initState() {
    super.initState();
    final bytes = widget.photoBytes;
    if (bytes != null && bytes.isNotEmpty) _photo = MemoryImage(bytes);
  }

  @override
  void dispose() {
    _photoTransform.dispose();
    super.dispose();
  }

  Future<void> _share() async {
    setState(() => _busy = true);
    try {
      await shareStoryBoundary(boundaryKey: _boundary, origin: context);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't open the share sheet.")),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasPhoto = _photo != null;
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
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              child: FittedBox(
                child: RepaintBoundary(
                  key: _boundary,
                  child: SessionStoryCard(
                    story: widget.story,
                    photo: _photo,
                    brightness: _brightness,
                    photoTransform: hasPhoto ? _photoTransform : null,
                  ),
                ),
              ),
            ),
          ),
          if (hasPhoto) ...[
            Text(
              "Brightness",
              style: TextStyle(color: AppColors.mute, fontSize: 13),
            ),
            Slider(
              key: const Key("story-brightness"),
              value: _brightness,
              min: storyBrightnessMin,
              max: storyBrightnessMax,
              activeColor: Colors.white,
              inactiveColor: const Color(0xFF3A3A3C),
              onChanged: (v) => setState(() => _brightness = v),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                "Pinch or drag the photo to reposition it.",
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFF8B8A85), fontSize: 12),
              ),
            ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
            child: BtnGold(
              onPressed: _busy ? null : _share,
              full: true,
              child: Text(_busy ? "Saving…" : "Share"),
            ),
          ),
        ],
      ),
    );
  }
}
