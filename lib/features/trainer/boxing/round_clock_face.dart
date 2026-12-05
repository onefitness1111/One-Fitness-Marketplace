import "package:flutter/material.dart";

import "../../../core/boxing/interval_cue.dart";
import "../../../core/boxing/timer_labels.dart";
import "round_drill_name.dart";

/// Work and rest share this clock. Rest says REST, with no round line.
/// The bar and the clock follow the same color rules on both.
class RoundClockFace extends StatelessWidget {
  const RoundClockFace({
    super.key,
    required this.resting,
    required this.roundLabel,
    required this.phaseWord,
    required this.clock,
    required this.cue,
    required this.progress,
    required this.upNext,
    this.compact = false,
  });

  final bool resting;
  final String roundLabel;

  /// Drill name during work. REST during a rest.
  final String phaseWord;
  final String clock;
  final IntervalCue cue;

  /// 0 at the start of this interval, 1 when it is over.
  final double progress;
  final String upNext;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final digits = Text(
      paddedTimerClock(clock),
      textAlign: TextAlign.center,
      style: TextStyle(
        color: Colors.white,
        fontSize: compact ? 64 : 110,
        fontWeight: FontWeight.w900,
        height: 0.9,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    final clockSlot = compact
        ? digits
        : Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: digits,
            ),
          );
    return Column(
      children: [
        if (!resting) ...[
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              phaseWord.toUpperCase(),
              key: const Key("round-drill-heading"),
              textAlign: TextAlign.center,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.9),
                fontSize: compact ? 12 : 13,
                fontWeight: FontWeight.w800,
                letterSpacing: 2,
              ),
            ),
          ),
          SizedBox(height: compact ? 4 : 8),
          Text(
            roundLabel.toUpperCase(),
            textAlign: TextAlign.center,
            maxLines: 1,
            style: TextStyle(
              color: Colors.white,
              fontSize: compact ? 16 : 18,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.2,
              height: 1.1,
            ),
          ),
          SizedBox(height: compact ? 6 : 10),
        ],
        OneLinePhaseWord(
          text: phaseWord,
          textKey: const Key("round-drill-name"),
          maxFontSize: compact ? 44 : drillNameMaxSize,
        ),
        SizedBox(height: compact ? 4 : 8),
        clockSlot,
        SizedBox(height: compact ? 8 : 12),
        IntervalProgressBar(progress: progress, color: cue.barColor),
        if (upNext.isNotEmpty) ...[
          SizedBox(height: compact ? 8 : 14),
          Text(
            "UP NEXT",
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.72),
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.6,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            upNext,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white,
              fontSize: compact ? 15 : 18,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ],
    );
  }
}

/// Segmented bar. Lit dashes are the color cue. The rest stay gray.
class IntervalProgressBar extends StatelessWidget {
  const IntervalProgressBar({super.key, required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final lit = filledIntervalSegments(progress);
    return LayoutBuilder(builder: (context, constraints) {
      const gap = 4.0;
      final count = intervalBarSegments;
      final maxW = constraints.maxWidth.isFinite ? constraints.maxWidth : 280.0;
      final width = ((maxW - gap * (count - 1)) / count).clamp(1.0, maxW);
      return Row(
        key: const Key("interval-bar"),
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < count; i++)
            Container(
              key: Key("interval-segment-$i"),
              width: width,
              height: 4,
              margin: EdgeInsets.only(left: i == 0 ? 0 : gap),
              decoration: BoxDecoration(
                color: i < lit ? color : const Color(0xFF3A3A3A),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
        ],
      );
    });
  }
}
