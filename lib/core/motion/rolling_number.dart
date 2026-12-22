import "package:flutter/material.dart";

import "motion.dart";

/// Vertical rolling digits with a subtle fade when a live number changes.
/// Reduce Motion jumps straight to the new value.
class RollingNumber extends StatefulWidget {
  const RollingNumber({
    super.key,
    required this.value,
    this.fractionDigits = 0,
    this.prefix = "",
    this.suffix = "",
    this.groupThousands = false,
    this.style,
    this.athletic = false,
    this.snap = false,
    this.textAlign,
    this.overflow,
  }) : formatted = null;

  /// Rolls the digit characters inside an already formatted label such as
  /// `"$12.00/mo"` or `"0g"`. Non-digits stay put.
  const RollingNumber.formatted(
    String this.formatted, {
    super.key,
    this.style,
    this.athletic = false,
    this.snap = false,
    this.textAlign,
    this.overflow,
  })  : value = 0,
        fractionDigits = 0,
        prefix = "",
        suffix = "",
        groupThousands = false;

  final num value;
  final String? formatted;
  final int fractionDigits;
  final String prefix;
  final String suffix;
  final bool groupThousands;
  final TextStyle? style;

  /// Workout / fast-tracking punch. Defaults to the crisp luxury baseline.
  final bool athletic;

  /// Jump to the new value with no roll. Used when paging days.
  final bool snap;
  final TextAlign? textAlign;
  final TextOverflow? overflow;

  /// The label this widget is showing, including prefix and suffix.
  String get displayText => formatted ?? formatRollingNumber(
        value,
        fractionDigits: fractionDigits,
        prefix: prefix,
        suffix: suffix,
        groupThousands: groupThousands,
      );

  @override
  State<RollingNumber> createState() => _RollingNumberState();
}

String formatRollingNumber(
  num value, {
  int fractionDigits = 0,
  String prefix = "",
  String suffix = "",
  bool groupThousands = false,
}) {
  final negative = value < 0;
  final abs = value.abs();
  final raw = fractionDigits > 0
      ? abs.toStringAsFixed(fractionDigits)
      : (abs % 1 == 0 ? abs.toInt().toString() : abs.toString());
  final grouped = groupThousands ? _groupThousands(raw) : raw;
  return "$prefix${negative ? "-" : ""}$grouped$suffix";
}

String _groupThousands(String raw) {
  final parts = raw.split(".");
  final digits = parts[0];
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(",");
    out.write(digits[i]);
  }
  if (parts.length > 1) {
    out.write(".");
    out.write(parts[1]);
  }
  return out.toString();
}

class _RollingNumberState extends State<RollingNumber>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  late String _from;
  late String _to;
  bool _up = true;

  @override
  void initState() {
    super.initState();
    _to = widget.displayText;
    _from = _to;
    _c = AnimationController(vsync: this, duration: motionLuxuryFast)
      ..value = 1;
  }

  @override
  void didUpdateWidget(RollingNumber old) {
    super.didUpdateWidget(old);
    final next = widget.displayText;
    if (next == _to) return;
    _from = _to;
    _to = next;
    _up = _numeric(next) >= _numeric(_from);
    final reduce = reduceMotionOf(context);
    if (reduce || widget.snap) {
      _c.value = 1;
      return;
    }
    _c.duration = widget.athletic ? motionAthletic : motionLuxuryFast;
    _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  double _numeric(String text) {
    final cleaned = text.replaceAll(RegExp(r"[^0-9.\-]"), "");
    return double.tryParse(cleaned) ?? 0;
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.style ?? DefaultTextStyle.of(context).style;
    final reduce = reduceMotionOf(context) || widget.snap;
    final label = widget.displayText;
    final settled = Text(
      label,
      style: style,
      textAlign: widget.textAlign,
      maxLines: 1,
      overflow: widget.overflow ?? TextOverflow.clip,
    );
    if (reduce || _c.isCompleted) return settled;
    final curve = widget.athletic ? motionAthleticCurve : motionLuxuryCurve;
    return Semantics(
      label: label,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          if (_c.isCompleted) return settled;
          final t = curve.transform(_c.value.clamp(0.0, 1.0));
          return ClipRect(
            child: Stack(
              alignment: widget.textAlign == TextAlign.right
                  ? Alignment.centerRight
                  : Alignment.centerLeft,
              children: [
                // Keep the settled label in the tree so layout and find.text
                // stay stable while the digits roll.
                Opacity(opacity: 0, child: settled),
                Positioned.fill(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: widget.textAlign == TextAlign.right
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: _RollingLabel(
                      from: _from,
                      to: _to,
                      t: t,
                      up: _up,
                      style: style,
                      textAlign: widget.textAlign,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _RollingLabel extends StatelessWidget {
  const _RollingLabel({
    required this.from,
    required this.to,
    required this.t,
    required this.up,
    required this.style,
    this.textAlign,
  });

  final String from;
  final String to;
  final double t;
  final bool up;
  final TextStyle style;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final width = from.length > to.length ? from.length : to.length;
    final fromPad = from.padLeft(width);
    final toPad = to.padLeft(width);
    final fade = t < 0.5 ? (1 - t * 0.35) : (0.825 + (t - 0.5) * 0.35);
    return Opacity(
      opacity: fade.clamp(0.0, 1.0),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: textAlign == TextAlign.right
            ? MainAxisAlignment.end
            : textAlign == TextAlign.center
                ? MainAxisAlignment.center
                : MainAxisAlignment.start,
        children: [
          for (var i = 0; i < width; i++)
            _RollingGlyph(
              from: fromPad[i],
              to: toPad[i],
              t: t,
              up: up,
              style: style,
            ),
        ],
      ),
    );
  }
}

class _RollingGlyph extends StatelessWidget {
  const _RollingGlyph({
    required this.from,
    required this.to,
    required this.t,
    required this.up,
    required this.style,
  });

  final String from;
  final String to;
  final double t;
  final bool up;
  final TextStyle style;

  bool _isDigit(String ch) => ch.compareTo("0") >= 0 && ch.compareTo("9") <= 0;

  @override
  Widget build(BuildContext context) {
    if (!_isDigit(from) && !_isDigit(to)) {
      return Text(to.trim().isEmpty ? from : to, style: style);
    }
    final fontSize = style.fontSize ?? 14;
    final height = fontSize * (style.height ?? 1.15);
    final fromDigit = _isDigit(from) ? int.parse(from) : 0;
    final toDigit = _isDigit(to) ? int.parse(to) : 0;
    var delta = toDigit - fromDigit;
    if (up && delta < 0) delta += 10;
    if (!up && delta > 0) delta -= 10;
    final shown = fromDigit + delta * t;
    final base = shown.floor();
    final frac = shown - base;
    final current = ((base % 10) + 10) % 10;
    final next = (current + 1) % 10;
    final slide = up ? -frac : frac;
    return ClipRect(
      child: SizedBox(
        height: height,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Transform.translate(
              offset: Offset(0, slide * height),
              child: Text("$current", style: style),
            ),
            Transform.translate(
              offset: Offset(0, (slide + (up ? 1 : -1)) * height),
              child: Text("$next", style: style),
            ),
          ],
        ),
      ),
    );
  }
}
