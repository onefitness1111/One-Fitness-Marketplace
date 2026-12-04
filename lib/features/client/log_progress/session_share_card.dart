import "dart:typed_data";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:http/http.dart" as http;

import "../../../core/platform/share_bytes.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/session_share.dart";
import "../../../core/utils/share_origin.dart";
import "../../../core/widgets/app_buttons.dart";
import "../../../data/models/progress_photo.dart";
import "../../../data/models/workout_log.dart";
import "../../../data/providers/client_providers.dart";

/// Gold edge on the black share image. Fixed so a light theme does not
/// rewrite the picture the client sends.
const shareCardGold = Color(0xFFD9A531);
const shareCardWidth = 320.0;

/// Captures a [RepaintBoundary] and opens the same share sheet the 30-day
/// card uses, including the iPad popover origin.
Future<void> shareWidgetPng({
  required GlobalKey boundaryKey,
  required BuildContext origin,
  required String filename,
}) async {
  final boundary = boundaryKey.currentContext?.findRenderObject();
  if (boundary is! RenderRepaintBoundary) return;
  final image = await boundary.toImage(pixelRatio: 3);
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

/// "Share this workout" for one logged session.
class SessionShareButton extends ConsumerStatefulWidget {
  const SessionShareButton({super.key, required this.log, this.padded = true});

  final WorkoutLogEntry log;

  /// The finish screen sits in page padding. History and day detail already
  /// pad the card, so they pass false.
  final bool padded;

  @override
  ConsumerState<SessionShareButton> createState() => _SessionShareButtonState();
}

class _SessionShareButtonState extends ConsumerState<SessionShareButton> {
  final _boundary = GlobalKey();
  bool _busy = false;
  bool _includePhoto = false;
  ui.Image? _photo;

  Future<void> _open() async {
    final record = ref.read(clientRecordProvider);
    final photos = [...record.photos]..sort((a, b) => b.date.compareTo(a.date));
    _photo = null;
    if (photos.isNotEmpty) {
      final bytes = await _bytes(photos.first);
      if (bytes != null) {
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        _photo = frame.image;
      }
    }
    if (!mounted) return;
    final model = buildSessionShare(
      log: widget.log,
      programs: ref.read(clientRecordProvider).savedPrograms,
      clientName: ref.read(clientInfoProvider).name,
    );
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: AppColors.bg,
          contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RepaintBoundary(
                  key: _boundary,
                  child: SessionShareFace(
                    model: model,
                    photo: _includePhoto ? _photo : null,
                  ),
                ),
                if (_photo != null)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      "Include a photo",
                      style: TextStyle(fontSize: 14),
                    ),
                    value: _includePhoto,
                    activeThumbColor: AppColors.txt,
                    onChanged: (v) => setLocal(() => _includePhoto = v),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("Close"),
            ),
            TextButton(
              onPressed: _busy ? null : () => _share(ctx),
              child: Text(_busy ? "Saving…" : "Share"),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _share(BuildContext origin) async {
    setState(() => _busy = true);
    try {
      await shareWidgetPng(
        boundaryKey: _boundary,
        origin: origin,
        filename: "one-fitness-workout.png",
      );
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

  Future<Uint8List?> _bytes(ProgressPhoto photo) async {
    final inline = photo.inlineBytes;
    if (inline != null && inline.isNotEmpty) return inline;
    if (!photo.isStoredFile) return null;
    try {
      final url = await SupabaseService.signedProgressPhotoUrl(photo.img);
      final res = await http.get(Uri.parse(url));
      if (res.statusCode != 200) return null;
      return res.bodyBytes;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final button = BtnGhost(
      onPressed: _open,
      full: true,
      child: const Text("Share this workout"),
    );
    if (!widget.padded) return button;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 0),
      child: button,
    );
  }
}

class SessionShareFace extends StatelessWidget {
  const SessionShareFace({super.key, required this.model, this.photo});

  final SessionShareModel model;
  final ui.Image? photo;

  @override
  Widget build(BuildContext context) {
    final duration = model.durationLabel;
    final summary = model.summary;
    return ShareCardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ShareCardBrand(),
          const SizedBox(height: 14),
          if (model.clientFirstName != null)
            Text(
              model.clientFirstName!,
              style: const TextStyle(
                color: shareCardGold,
                fontWeight: FontWeight.w800,
                fontSize: 14,
              ),
            ),
          if (model.dateLabel.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                model.dateLabel,
                style: const TextStyle(color: Color(0xFF8B8A85), fontSize: 12),
              ),
            ),
          if (model.coachFirstName != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                "With ${model.coachFirstName}",
                style: const TextStyle(color: Color(0xFFD9D9D9), fontSize: 12),
              ),
            ),
          const SizedBox(height: 12),
          Text(
            model.title,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 18,
              height: 1.25,
            ),
          ),
          if (photo != null) ...[
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                height: 160,
                width: double.infinity,
                child: RawImage(key: const Key("share-progress-photo"), image: photo, fit: BoxFit.cover),
              ),
            ),
          ],
          const SizedBox(height: 14),
          for (final exercise in model.visible) ...[
            Text(
              exercise.name,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 14,
                height: 1.3,
              ),
            ),
            if (exercise.roundsLine != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  exercise.roundsLine!,
                  style: const TextStyle(
                    color: shareCardGold,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            if (exercise.time != null || exercise.distance != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  [
                    if (exercise.time != null) "Time: ${exercise.time}",
                    if (exercise.distance != null)
                      "Distance: ${exercise.distance}",
                  ].join("   "),
                  style: const TextStyle(
                    color: shareCardGold,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    height: 1.3,
                  ),
                ),
              ),
            for (final set in exercise.sets)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  set.line,
                  style: const TextStyle(
                    color: Color(0xFFD9D9D9),
                    fontSize: 13,
                    height: 1.3,
                  ),
                ),
              ),
            const SizedBox(height: 10),
          ],
          if (model.hiddenCount > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                "+${model.hiddenCount} more",
                style: const TextStyle(
                  color: shareCardGold,
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                ),
              ),
            ),
          if (summary.isNotEmpty)
            Text(
              summary,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 14,
              ),
            ),
          if (duration != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                duration,
                style: const TextStyle(color: Color(0xFFD9D9D9), fontSize: 13),
              ),
            ),
        ],
      ),
    );
  }
}
