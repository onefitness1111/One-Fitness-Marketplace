import "package:flutter/material.dart";

import "../motion/elastic_glide.dart";
import "../motion/motion.dart";
import "../theme/app_colors.dart";
import "../theme/text_scale.dart";
import "tap_highlight.dart";

/// The nutrition page's pill control, shared for the rest of the app.
///
/// One track, equal segments, the selected one filled in the same light
/// chip. Settled look: card background, hairline border, 6px radius on
/// the chip, 12px weight-700 labels.
///
/// Pass [position] while a page is moving and the chip follows that
/// fraction, stretching as it goes. Without it, a tap glides the chip with
/// the Tap-pill stretch: the leading edge races ahead, the trailing edge
/// lags, then a short spring settle snaps the pill back to segment width.
class SegmentedToggle extends StatefulWidget {
  const SegmentedToggle({
    super.key,
    required this.labels,
    required this.index,
    required this.onChanged,
    this.position,
    this.itemKeys,
    this.fontSize = 12,
    this.trackColor,
    this.trackBorderColor,
    this.trackRadius = 8,
    this.pillRadius = 6,
    this.pillColor,
    this.activeLabelColor,
    this.inactiveLabelColor,
    this.verticalPadding = 7,
    this.horizontalPadding = 2,
    this.letterSpacing,
    this.expand = true,
    this.pillKey = const Key("segment-pill"),
  });

  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;

  /// Fractional segment, for example a [PageView] page. The chip tracks it.
  final double? position;

  final List<Key>? itemKeys;
  final double fontSize;
  final Color? trackColor;
  final Color? trackBorderColor;
  final double trackRadius;
  final double pillRadius;
  final Color? pillColor;
  final Color? activeLabelColor;
  final Color? inactiveLabelColor;
  final double verticalPadding;
  final double horizontalPadding;
  final double? letterSpacing;

  /// When false, segments hug their labels instead of sharing the row.
  final bool expand;
  final Key pillKey;

  @override
  State<SegmentedToggle> createState() => _SegmentedToggleState();
}

class _SegmentedToggleState extends State<SegmentedToggle> with SingleTickerProviderStateMixin {
  late final AnimationController _glide;
  double _fromLeft = 0;
  double _fromWidth = 0;
  double _toLeft = 0;
  double _toWidth = 0;
  double _segWidth = 0;
  double _seenPosition = 0;
  bool _laidOut = false;

  @override
  void initState() {
    super.initState();
    _glide = AnimationController(vsync: this, duration: motionPillGlide, value: 1);
    _seenPosition = widget.position ?? widget.index.toDouble();
  }

  @override
  void didUpdateWidget(SegmentedToggle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.labels.length != oldWidget.labels.length) {
      _laidOut = false;
    }
    if (widget.position != null) return;
    if (oldWidget.index == widget.index && oldWidget.position == null) return;
    _startTapGlide(fromIndex: oldWidget.position != null ? oldWidget.position!.round() : oldWidget.index);
  }

  @override
  void dispose() {
    _glide.dispose();
    super.dispose();
  }

  int get _last => widget.labels.isEmpty ? 0 : widget.labels.length - 1;

  int get _selected {
    if (widget.position != null) return widget.position!.round().clamp(0, _last);
    return widget.index.clamp(0, _last);
  }

  void _startTapGlide({required int fromIndex}) {
    final reduce = reduceMotionOf(context);
    final from = fromIndex.clamp(0, _last);
    final to = widget.index.clamp(0, _last);
    if (_segWidth <= 0) {
      _fromLeft = from.toDouble();
      _fromWidth = 1;
      _toLeft = to.toDouble();
      _toWidth = 1;
    } else if (_glide.isAnimating) {
      final current = ElasticGlide.pillRect(
        t: _glide.value,
        fromLeft: _fromLeft,
        fromWidth: _fromWidth,
        toLeft: _toLeft,
        toWidth: _toWidth,
      );
      _fromLeft = current.left;
      _fromWidth = current.width;
      _toLeft = to * _segWidth;
      _toWidth = _segWidth;
    } else {
      _fromLeft = from * _segWidth;
      _fromWidth = _segWidth;
      _toLeft = to * _segWidth;
      _toWidth = _segWidth;
    }
    if (reduce || from == to) {
      _glide.value = 1;
    } else {
      _glide.forward(from: 0);
    }
  }

  ({double left, double width}) _tapRect() {
    final width = _segWidth <= 0 ? 1.0 : _segWidth;
    if (_glide.value >= 1 || reduceMotionOf(context)) {
      final i = widget.index.clamp(0, _last).toDouble();
      return (left: i * width, width: width);
    }
    return ElasticGlide.pillRect(
      t: _glide.value,
      fromLeft: _fromLeft,
      fromWidth: _fromWidth,
      toLeft: _toLeft,
      toWidth: _toWidth,
    );
  }

  ({double left, double width}) _positionRect(double segWidth) {
    final pos = widget.position!.clamp(0.0, _last.toDouble());
    final targetLeft = pos * segWidth;
    if (reduceMotionOf(context) || segWidth <= 0) {
      _seenPosition = pos;
      return (left: targetLeft, width: segWidth);
    }
    final delta = pos - _seenPosition;
    _seenPosition = pos;
    if (delta.abs() < 0.001) {
      return (left: targetLeft, width: segWidth);
    }
    final stretch = (delta.abs() * segWidth * 0.55).clamp(0.0, segWidth * 0.72);
    if (delta > 0) {
      // Moving right: leading (right) edge stays with the page, trailing lags.
      final right = targetLeft + segWidth;
      final left = (right - segWidth - stretch).clamp(0.0, right - segWidth * 0.92);
      return (left: left, width: right - left);
    }
    // Moving left: leading (left) edge stays with the page, trailing lags.
    final left = targetLeft;
    final right = (left + segWidth + stretch).clamp(left + segWidth * 0.92, _last * segWidth + segWidth);
    return (left: left, width: right - left);
  }

  void _syncLayout(double segWidth) {
    if (segWidth <= 0) return;
    final first = !_laidOut || (_segWidth - segWidth).abs() > 0.5;
    _segWidth = segWidth;
    if (first) {
      final i = (widget.position ?? widget.index.toDouble()).clamp(0.0, _last.toDouble());
      _fromLeft = i * segWidth;
      _fromWidth = segWidth;
      _toLeft = i * segWidth;
      _toWidth = segWidth;
      _seenPosition = i;
      _laidOut = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    final pillColor = widget.pillColor ?? AppColors.gold;
    final activeLabel = widget.activeLabelColor ?? AppColors.onGold;
    final inactiveLabel = widget.inactiveLabelColor ?? AppColors.mute;
    return clampChromeMediaQuery(
      context,
      Container(
        padding: const EdgeInsets.all(3),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: widget.trackColor ?? AppColors.card,
          border: Border.all(color: widget.trackBorderColor ?? AppColors.line),
          borderRadius: BorderRadius.circular(widget.trackRadius),
        ),
        child: AnimatedBuilder(
          animation: _glide,
          builder: (context, _) {
            return LayoutBuilder(
              builder: (context, constraints) {
                final count = widget.labels.length;
                final maxW = constraints.maxWidth.isFinite ? constraints.maxWidth : 0.0;
                final width = count == 0 ? 0.0 : (widget.expand ? maxW / count : _intrinsicSegWidth(context, maxW, count));
                _syncLayout(width);
                final rect = widget.position != null ? _positionRect(width) : _tapRect();
                return Stack(
                  children: [
                    Positioned(
                      left: rect.left,
                      top: 0,
                      bottom: 0,
                      width: rect.width <= 0 ? width : rect.width,
                      child: DecoratedBox(
                        key: widget.pillKey,
                        decoration: BoxDecoration(
                          color: pillColor,
                          borderRadius: BorderRadius.circular(widget.pillRadius),
                        ),
                      ),
                    ),
                    Row(
                      mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
                      children: [
                        for (var i = 0; i < count; i++)
                          _segment(
                            i: i,
                            selected: selected,
                            width: width,
                            rect: rect,
                            activeLabel: activeLabel,
                            inactiveLabel: inactiveLabel,
                          ),
                      ],
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  double _intrinsicSegWidth(BuildContext context, double maxW, int count) {
    if (count == 0) return 0;
    var widest = 0.0;
    final style = TextStyle(
      fontSize: widget.fontSize,
      fontWeight: FontWeight.w700,
      letterSpacing: widget.letterSpacing,
    );
    for (final label in widget.labels) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: style),
        maxLines: 1,
        textDirection: TextDirection.ltr,
      )..layout();
      widest = mathMax(widest, painter.width + widget.horizontalPadding * 2);
    }
    if (maxW > 0) return mathMin(widest, maxW / count);
    return widest;
  }

  Widget _segment({
    required int i,
    required int selected,
    required double width,
    required ({double left, double width}) rect,
    required Color activeLabel,
    required Color inactiveLabel,
  }) {
    final cover = ElasticGlide.coverage(
      pillLeft: rect.left,
      pillWidth: rect.width,
      segmentLeft: i * width,
      segmentWidth: width,
    );
    final color = Color.lerp(inactiveLabel, activeLabel, cover)!;
    final child = TapHighlight(
      key: widget.itemKeys != null && i < widget.itemKeys!.length ? widget.itemKeys![i] : null,
      onTap: () => widget.onChanged(i),
      borderRadius: BorderRadius.circular(widget.pillRadius),
      child: Container(
        padding: EdgeInsets.symmetric(vertical: widget.verticalPadding, horizontal: widget.horizontalPadding),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            widget.labels[i],
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.fade,
            style: TextStyle(
              fontSize: widget.fontSize,
              fontWeight: FontWeight.w700,
              letterSpacing: widget.letterSpacing,
              color: color,
            ),
          ),
        ),
      ),
    );
    final labeled = Semantics(
      button: true,
      selected: i == selected,
      label: widget.labels[i],
      child: child,
    );
    if (widget.expand) return Expanded(child: labeled);
    return SizedBox(width: width, child: labeled);
  }
}

double mathMax(double a, double b) => a > b ? a : b;
double mathMin(double a, double b) => a < b ? a : b;
