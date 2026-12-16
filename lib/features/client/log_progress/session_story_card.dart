import "dart:typed_data";
import "dart:ui" as ui;

import "package:flutter/material.dart";

import "../../../core/utils/session_story.dart";

/// Montserrat, the face the story mockup is set in.
const storyFontFamily = "Montserrat";

const storyDropShadow = <Shadow>[
  Shadow(color: Color(0xE6000000), offset: Offset(0, 2), blurRadius: 8),
  Shadow(color: Color(0xBF000000), blurRadius: 18),
];

/// Dark fade over the lower half of the photo, matching the story mockup.
const storyFade = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  stops: [0, 0.36, 0.46, 0.56, 0.65, 0.74, 0.84, 1],
  colors: [
    Color(0x00000000),
    Color(0x00000000),
    Color(0x40000000),
    Color(0x9E000000),
    Color(0xE0000000),
    Color(0xF7000000),
    Color(0xFF000000),
    Color(0xFF000000),
  ],
);

TextStyle storyText({
  required double size,
  FontWeight weight = FontWeight.w500,
  double letterSpacing = 0,
  double height = 1.05,
  List<Shadow> shadows = storyDropShadow,
}) {
  return TextStyle(
    inherit: false,
    decoration: TextDecoration.none,
    fontFamily: storyFontFamily,
    color: Colors.white,
    fontSize: size,
    fontWeight: weight,
    letterSpacing: letterSpacing,
    height: height,
    shadows: shadows,
  );
}

/// 1080×1920 workout story. White and black only. No client name.
class SessionStoryCard extends StatelessWidget {
  const SessionStoryCard({
    super.key,
    required this.story,
    this.photo,
    this.brightness = storyBrightnessDefault,
    this.photoTransform,
    this.transparentBackground = false,
  });

  final SessionStory story;
  final ImageProvider? photo;
  final double brightness;

  /// Overlay export. The video shows through; the fade and type stay.
  final bool transparentBackground;

  /// Pinch and drag. Owned by the preview so a rebuild does not reset the
  /// crop. Omitted on a still render.
  final TransformationController? photoTransform;

  @override
  Widget build(BuildContext context) {
    // The story is captured from a RepaintBoundary that may sit outside a
    // Material. Without one, text picks up the app's fallback style: a yellow
    // double underline. Material plus an explicit none decoration keeps the
    // exported picture clean.
    return Material(
      type: MaterialType.transparency,
      child: DefaultTextStyle(
        style: storyText(size: 32).copyWith(decoration: TextDecoration.none),
        child: SizedBox(
          key: const Key("session-story-card"),
          width: storyCardWidth,
          height: storyCardHeight,
          child: ColoredBox(
            color: transparentBackground ? Colors.transparent : Colors.black,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (photo != null)
                  _Photo(
                    image: photo!,
                    brightness: brightness,
                    transform: photoTransform,
                  ),
                const DecoratedBox(
                  decoration: BoxDecoration(gradient: storyFade),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      _StoryTitle(story.title),
                      const SizedBox(height: 16),
                      _RingsRow(story: story),
                      if (story.hasPrs) ...[
                        // About 5 logical px more than the previous gap once
                        // the 1080 card is fitted onto a phone.
                        const SizedBox(height: 32),
                        _PrBlock(story: story),
                      ],
                      const SizedBox(height: 12),
                      const _PoweredBy(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One line above the rings. Shrinks to fit, then ellipsizes only once it
/// would drop below a readable size on the 1080-wide card.
class _StoryTitle extends StatelessWidget {
  const _StoryTitle(this.text);

  final String text;

  static const _size = 76.0;
  static const _minScale = 0.55;

  @override
  Widget build(BuildContext context) {
    final style = storyText(
      size: _size,
      weight: FontWeight.w600,
      letterSpacing: -0.5,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 40),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxWidth = constraints.maxWidth;
          final painter = TextPainter(
            text: TextSpan(text: text, style: style),
            textDirection: Directionality.of(context),
            maxLines: 1,
            textAlign: TextAlign.center,
          )..layout();
          final natural = painter.width;
          painter.dispose();
          final scale = maxWidth <= 0 || natural <= maxWidth
              ? 1.0
              : ((maxWidth - 2) / natural).clamp(_minScale, 1.0);
          return Text(
            text,
            key: const Key("story-title"),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: scale == 1
                ? style
                : style.copyWith(
                    fontSize: _size * scale,
                    letterSpacing: -0.5 * scale,
                  ),
          );
        },
      ),
    );
  }
}

class _RingsRow extends StatelessWidget {
  const _RingsRow({required this.story});

  final SessionStory story;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _RingStat(value: "${story.exercises}", label: "Exercises"),
        const SizedBox(width: 64),
        _RingStat(value: "${story.sets}", label: "Sets"),
        const SizedBox(width: 64),
        _RingStat(value: story.volumeText, label: story.volumeLabel),
      ],
    );
  }
}

class _Photo extends StatelessWidget {
  const _Photo({
    required this.image,
    required this.brightness,
    required this.transform,
  });

  final ImageProvider image;
  final double brightness;
  final TransformationController? transform;

  @override
  Widget build(BuildContext context) {
    final filtered = ColorFiltered(
      colorFilter: ColorFilter.matrix(storyBrightnessMatrix(brightness)),
      child: Image(
        image: image,
        width: storyCardWidth,
        height: storyCardHeight,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
      ),
    );
    final controller = transform;
    if (controller == null) return filtered;
    return ClipRect(
      child: InteractiveViewer(
        transformationController: controller,
        minScale: 1,
        maxScale: 4,
        panEnabled: true,
        scaleEnabled: true,
        child: filtered,
      ),
    );
  }
}

class _RingStat extends StatelessWidget {
  const _RingStat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final compact = value.length >= 5;
    final tight = value.length >= 7;
    return SizedBox(
      width: 270,
      child: Column(
        children: [
          SizedBox(
            width: 125,
            height: 125,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                const OverflowBox(
                  maxWidth: 230,
                  maxHeight: 230,
                  child: CustomPaint(
                    painter: _NeonRingPainter(),
                    size: Size(230, 230),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      value,
                      maxLines: 1,
                      softWrap: false,
                      style: storyText(
                        size: tight ? 24 : (compact ? 31 : 39),
                        weight: FontWeight.w700,
                        letterSpacing: compact ? -1 : -0.5,
                        shadows: const [
                          Shadow(color: Color(0x8CFFFFFF), blurRadius: 6),
                          Shadow(
                            color: Color(0xE6000000),
                            offset: Offset(0, 1),
                            blurRadius: 4,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: storyText(size: 40, weight: FontWeight.w500),
          ),
        ],
      ),
    );
  }
}

class _NeonRingPainter extends CustomPainter {
  const _NeonRingPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    const stroke = 4.5;
    // Outer diameter 125, half the original ring.
    const radius = (125 - stroke) / 2;

    void glow(Color color, double sigma) {
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma),
      );
    }

    glow(const Color(0x2EFFFFFF), 20);
    glow(const Color(0x61FFFFFF), 11);
    glow(const Color(0xB3FFFFFF), 6);
    glow(const Color(0xF2FFFFFF), 2.5);

    canvas.drawCircle(
      center,
      radius - stroke / 2,
      Paint()..color = const Color(0x40000000),
    );

    canvas.save();
    canvas.clipPath(
      Path()
        ..addOval(Rect.fromCircle(center: center, radius: radius - stroke / 2)),
    );
    canvas.drawCircle(
      center,
      radius - 0.5,
      Paint()
        ..color = const Color(0xE6FFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.restore();

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _PrBlock extends StatelessWidget {
  const _PrBlock({required this.story});

  final SessionStory story;

  @override
  Widget build(BuildContext context) {
    final shown = story.visiblePrs;
    return SizedBox(
      width: 720,
      child: Column(
        children: [
          Row(
            children: [
              const Expanded(child: _HeaderLine(fadeOutLeft: true)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 26),
                child: Text(
                  "PRS THIS SESSION",
                  style: storyText(
                    size: 32,
                    weight: FontWeight.w600,
                    letterSpacing: 5,
                  ),
                ),
              ),
              const Expanded(child: _HeaderLine(fadeOutLeft: false)),
            ],
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < shown.length; i++)
            _PrRow(
              pr: shown[i],
              unit: story.unit,
              underline: i != shown.length - 1 || story.hiddenPrCount > 0,
            ),
          if (story.hiddenPrCount > 0)
            Padding(
              padding: const EdgeInsets.only(left: 62, top: 18),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  "+${story.hiddenPrCount} more",
                  style: storyText(size: 42, weight: FontWeight.w700),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _HeaderLine extends StatelessWidget {
  const _HeaderLine({required this.fadeOutLeft});

  final bool fadeOutLeft;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 2,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: fadeOutLeft
              ? const [Color(0x00FFFFFF), Color(0xB3FFFFFF)]
              : const [Color(0xB3FFFFFF), Color(0x00FFFFFF)],
        ),
      ),
    );
  }
}

class _PrRow extends StatelessWidget {
  const _PrRow({required this.pr, required this.unit, required this.underline});

  final StoryPr pr;
  final String unit;
  final bool underline;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
      decoration: BoxDecoration(
        border: underline
            ? const Border(bottom: BorderSide(color: Color(0x2EFFFFFF)))
            : null,
      ),
      child: Row(
        children: [
          const _Trophy(key: Key("story-trophy")),
          const SizedBox(width: 22),
          Expanded(
            child: Text(
              pr.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: storyText(size: 42, weight: FontWeight.w500),
            ),
          ),
          const SizedBox(width: 16),
          Text(
            storyWeightText(pr.weight, unit),
            style: storyText(size: 42, weight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

/// White cup, handles, stem, and base. Drawn so the story does not depend
/// on an icon font.
class _Trophy extends StatelessWidget {
  const _Trophy({super.key});

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 40,
      height: 40,
      child: CustomPaint(painter: _TrophyPainter()),
    );
  }
}

class _TrophyPainter extends CustomPainter {
  const _TrophyPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final fill = Paint()..color = Colors.white;
    final shadow = Paint()..color = const Color(0xE6000000);
    canvas.save();
    canvas.translate(0, 2);
    _draw(canvas, w, h, shadow);
    canvas.restore();
    _draw(canvas, w, h, fill);
  }

  void _draw(Canvas canvas, double w, double h, Paint paint) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.22, h * 0.06, w * 0.56, h * 0.46),
        Radius.circular(w * 0.08),
      ),
      paint,
    );
    final handle = Paint()
      ..color = paint.color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.09
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromLTWH(w * 0.02, h * 0.10, w * 0.28, h * 0.30),
      1.4,
      2.6,
      false,
      handle,
    );
    canvas.drawArc(
      Rect.fromLTWH(w * 0.70, h * 0.10, w * 0.28, h * 0.30),
      -0.85,
      2.6,
      false,
      handle,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.42, h * 0.50, w * 0.16, h * 0.22),
        Radius.circular(w * 0.04),
      ),
      paint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.18, h * 0.74, w * 0.64, h * 0.16),
        Radius.circular(w * 0.06),
      ),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _PoweredBy extends StatelessWidget {
  const _PoweredBy();

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            "Powered by",
            style: storyText(
              size: 30,
              weight: FontWeight.w500,
              letterSpacing: 1,
            ),
          ),
          const SizedBox(width: 16),
          const _WhiteLogo(),
          const SizedBox(width: 16),
          Text(
            "The ONE Fitness Marketplace",
            style: storyText(
              size: 30,
              weight: FontWeight.w700,
              letterSpacing: 1,
            ),
          ),
        ],
      ),
    );
  }
}

class _WhiteLogo extends StatelessWidget {
  const _WhiteLogo();

  @override
  Widget build(BuildContext context) {
    Widget mark(Color color) {
      return ColorFiltered(
        colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
        child: Image.asset(
          "assets/images/logo.png",
          height: 40,
          errorBuilder: (_, _, _) => const SizedBox(width: 40, height: 40),
        ),
      );
    }

    return SizedBox(
      height: 40,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Transform.translate(
            offset: const Offset(0, 2),
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 3, sigmaY: 3),
              child: mark(const Color(0xE6000000)),
            ),
          ),
          mark(Colors.white),
        ],
      ),
    );
  }
}

/// Kept so a caller can hand raw bytes without building an ImageProvider.
ImageProvider? storyPhotoProvider(Uint8List? bytes) {
  if (bytes == null || bytes.isEmpty) return null;
  return MemoryImage(bytes);
}
