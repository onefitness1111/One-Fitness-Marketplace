import "package:flutter/material.dart";

import "../motion/elastic_glide.dart";
import "../motion/motion.dart";
import "../motion/tactile_press.dart";
import "../theme/app_colors.dart";
import "tap_highlight.dart";

/// On/off switch with the same Tap-pill stretch-and-glide as [SegmentedToggle].
///
/// The thumb's leading edge races toward the destination, the trailing edge
/// lags so the thumb elongates, then a short spring settle restores the
/// round thumb. Track colour crossfades with the thumb.
class ElasticSwitch extends StatefulWidget {
  const ElasticSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeThumbColor,
    this.inactiveThumbColor,
    this.activeTrackColor,
    this.inactiveTrackColor,
    this.thumbColor,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? activeThumbColor;
  final Color? inactiveThumbColor;
  final Color? activeTrackColor;
  final Color? inactiveTrackColor;

  /// When set, both on and off thumbs use this colour.
  final Color? thumbColor;

  bool get enabled => onChanged != null;

  @override
  State<ElasticSwitch> createState() => _ElasticSwitchState();
}

class _ElasticSwitchState extends State<ElasticSwitch>
    with SingleTickerProviderStateMixin {
  static const _trackW = 52.0;
  static const _trackH = 32.0;
  static const _thumb = 24.0;
  static const _pad = 4.0;

  late final AnimationController _glide;
  bool _fromOn = false;
  bool _toOn = false;
  bool _dragging = false;
  double _dragT = 0;

  double get _offLeft => _pad;
  double get _onLeft => _trackW - _pad - _thumb;

  @override
  void initState() {
    super.initState();
    _fromOn = widget.value;
    _toOn = widget.value;
    _glide = AnimationController(
      vsync: this,
      duration: motionPillGlide,
      value: 1,
    );
  }

  @override
  void didUpdateWidget(ElasticSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value == widget.value || _dragging) return;
    _animateTo(widget.value);
  }

  @override
  void dispose() {
    _glide.dispose();
    super.dispose();
  }

  void _animateTo(bool next) {
    _fromOn = _toOn;
    _toOn = next;
    if (reduceMotionOf(context)) {
      _glide.value = 1;
    } else {
      _glide.forward(from: 0);
    }
  }

  ({double left, double width}) get _thumbRect {
    if (_dragging) {
      final travel = _onLeft - _offLeft;
      final center = _offLeft + _dragT * travel;
      final stretch = 6.0 * (1 - (2 * _dragT - 1).abs());
      return (left: center - stretch / 2, width: _thumb + stretch);
    }
    if (_glide.value >= 1 || reduceMotionOf(context)) {
      return (left: widget.value ? _onLeft : _offLeft, width: _thumb);
    }
    return ElasticGlide.pillRect(
      t: _glide.value,
      fromLeft: _fromOn ? _onLeft : _offLeft,
      fromWidth: _thumb,
      toLeft: _toOn ? _onLeft : _offLeft,
      toWidth: _thumb,
    );
  }

  double get _progress {
    if (_dragging) return _dragT;
    if (_glide.value >= 1) return widget.value ? 1 : 0;
    final rect = _thumbRect;
    final travel = _onLeft - _offLeft;
    if (travel <= 0) return widget.value ? 1 : 0;
    return ((rect.left + rect.width / 2 - (_offLeft + _thumb / 2)) / travel)
        .clamp(0.0, 1.0);
  }

  void _toggle() {
    if (widget.onChanged == null) return;
    widget.onChanged!(!widget.value);
  }

  void _onDragStart(DragStartDetails _) {
    if (widget.onChanged == null) return;
    setState(() {
      _dragging = true;
      _dragT = widget.value ? 1 : 0;
    });
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    final travel = _onLeft - _offLeft;
    setState(() {
      _dragT = (_dragT + details.delta.dx / travel).clamp(0.0, 1.0);
    });
  }

  void _onDragEnd(DragEndDetails details) {
    if (!_dragging) return;
    final next = _dragT >= 0.5;
    setState(() => _dragging = false);
    if (next != widget.value) {
      widget.onChanged?.call(next);
    } else if (!reduceMotionOf(context)) {
      _fromOn = widget.value;
      _toOn = widget.value;
      _glide.value = 1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onChanged != null;
    final activeThumb =
        widget.thumbColor ?? widget.activeThumbColor ?? AppColors.gold;
    final inactiveThumb =
        widget.thumbColor ?? widget.inactiveThumbColor ?? AppColors.mute;
    final activeTrack =
        widget.activeTrackColor ?? AppColors.gold.withValues(alpha: 0.35);
    final inactiveTrack = widget.inactiveTrackColor ?? AppColors.line;

    return Semantics(
      toggled: widget.value,
      enabled: enabled,
      button: true,
      child: TactilePress(
        enabled: enabled,
        pulseRadius: BorderRadius.circular(_trackH / 2),
        child: Opacity(
          opacity: enabled ? 1 : 0.45,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: enabled ? _toggle : null,
            onHorizontalDragStart: enabled ? _onDragStart : null,
            onHorizontalDragUpdate: enabled ? _onDragUpdate : null,
            onHorizontalDragEnd: enabled ? _onDragEnd : null,
            child: SizedBox(
              width: _trackW,
              height: 48,
              child: Center(
                child: AnimatedBuilder(
                  animation: _glide,
                  builder: (context, _) {
                    final rect = _thumbRect;
                    final t = _progress;
                    final track = Color.lerp(inactiveTrack, activeTrack, t)!;
                    final thumb = Color.lerp(inactiveThumb, activeThumb, t)!;
                    return SizedBox(
                      width: _trackW,
                      height: _trackH,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: track,
                          borderRadius: BorderRadius.circular(_trackH / 2),
                        ),
                        child: Stack(
                          children: [
                            Positioned(
                              left: rect.left,
                              top: (_trackH - _thumb) / 2,
                              width: rect.width,
                              height: _thumb,
                              child: DecoratedBox(
                                key: const Key("elastic-switch-thumb"),
                                decoration: BoxDecoration(
                                  color: thumb,
                                  borderRadius: BorderRadius.circular(
                                    _thumb / 2,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Drop-in replacement for [SwitchListTile] using [ElasticSwitch].
class ElasticSwitchListTile extends StatelessWidget {
  const ElasticSwitchListTile({
    super.key,
    required this.value,
    required this.onChanged,
    required this.title,
    this.subtitle,
    this.contentPadding,
    this.activeThumbColor,
    this.inactiveThumbColor,
    this.activeTrackColor,
    this.inactiveTrackColor,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget title;
  final Widget? subtitle;
  final EdgeInsetsGeometry? contentPadding;
  final Color? activeThumbColor;
  final Color? inactiveThumbColor;
  final Color? activeTrackColor;
  final Color? inactiveTrackColor;

  @override
  Widget build(BuildContext context) {
    return TapHighlight(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      child: Padding(
        padding: contentPadding ?? EdgeInsets.zero,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DefaultTextStyle.merge(
                    style: TextStyle(color: AppColors.txt, fontSize: 14),
                    child: title,
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    DefaultTextStyle.merge(
                      style: TextStyle(color: AppColors.mute, fontSize: 12),
                      child: subtitle!,
                    ),
                  ],
                ],
              ),
            ),
            ElasticSwitch(
              value: value,
              onChanged: onChanged,
              activeThumbColor: activeThumbColor,
              inactiveThumbColor: inactiveThumbColor,
              activeTrackColor: activeTrackColor,
              inactiveTrackColor: inactiveTrackColor,
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact gold/mute switch used where the app previously drew a Lucide
/// toggle icon on a tappable row.
class ElasticToggleSwitch extends StatelessWidget {
  const ElasticToggleSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return ElasticSwitch(
      value: value,
      onChanged: onChanged,
      activeThumbColor: AppColors.gold,
      inactiveThumbColor: AppColors.mute,
      activeTrackColor: AppColors.gold.withValues(alpha: 0.35),
      inactiveTrackColor: AppColors.line,
    );
  }
}
