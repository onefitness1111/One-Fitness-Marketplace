import "dart:async";
import "dart:math" as math;

import "package:flutter/material.dart";

import "../../../core/boxing/boxing_sounds.dart";
import "../../../core/boxing/boxing_timer_engine.dart";
import "../../../core/boxing/screen_awake.dart";
import "../../../data/models/program_day.dart";
import "countdown_pop.dart";
import "round_drill_name.dart";

/// What the coach finished. The caller writes the workout log.
/// This screen does not mark attendance or charge a fee.
class BoxingTimerResult {
  const BoxingTimerResult({required this.roundsCompleted, required this.endedEarly});

  final Map<String, int> roundsCompleted;
  final bool endedEarly;
}

/// Full-screen round clock. Bright colors live only here.
class BoxingTimerScreen extends StatefulWidget {
  const BoxingTimerScreen({
    super.key,
    required this.day,
    this.clientFirstName,
    this.preview,
    this.timeUpHoldMs = 800,
  });

  final ProgramDay day;

  /// Shown on a one-person timer so the coach can see who the round is for.
  final String? clientFirstName;

  /// A frozen frame for screenshots and tests. The clock does not run.
  final BoxingTimerFrame? preview;

  final int timeUpHoldMs;

  @override
  State<BoxingTimerScreen> createState() => _BoxingTimerScreenState();
}

class _BoxingTimerScreenState extends State<BoxingTimerScreen> {
  late final BoxingTimerRun _run = BoxingTimerRun(day: widget.day, timeUpHoldMs: widget.timeUpHoldMs);
  Timer? _clock;
  bool _closed = false;
  Color _countBg = countdownBackdrop;

  bool get _frozen => widget.preview != null;

  @override
  void initState() {
    super.initState();
    if (_frozen) return;
    unawaited(ScreenAwake.hold());
    final opening = _run.start();
    unawaited(BoxingSounds.instance.playAll(opening));
    _clock = Timer.periodic(const Duration(milliseconds: 100), (_) => _onTick());
  }

  void _onTick() {
    if (!mounted || _closed) return;
    final cues = _run.tick(100);
    if (cues.isNotEmpty) unawaited(BoxingSounds.instance.playAll(cues));
    if (_run.isDone) {
      _finish(endedEarly: false);
      return;
    }
    setState(() {});
  }

  Future<void> _finish({required bool endedEarly}) async {
    if (_closed) return;
    _closed = true;
    _clock?.cancel();
    final completed = Map<String, int>.from(_run.completed);
    _run.end();
    unawaited(ScreenAwake.release());
    if (!mounted) return;
    Navigator.of(context).pop(BoxingTimerResult(
      roundsCompleted: completed,
      endedEarly: endedEarly,
    ));
  }

  void _skip() {
    final cues = _run.skip();
    if (cues.isNotEmpty) unawaited(BoxingSounds.instance.playAll(cues));
    if (_run.isDone) {
      _finish(endedEarly: true);
      return;
    }
    setState(() {});
  }

  @override
  void dispose() {
    _clock?.cancel();
    if (!_frozen) unawaited(ScreenAwake.release());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final frame = widget.preview ?? _run.frame;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_frozen) _finish(endedEarly: true);
      },
      child: Scaffold(
        backgroundColor: frame.giant != null ? _countBg : frame.background,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: Column(
              children: [
                if (widget.clientFirstName != null && widget.clientFirstName!.trim().isNotEmpty) ...[
                  Text(
                    widget.clientFirstName!.trim(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                Text(
                  frame.phaseLabel,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.9),
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.4,
                  ),
                ),
                const SizedBox(height: 8),
                if (frame.giant != null)
                  Text(
                    frame.headline,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 26,
                      height: 1.15,
                      fontWeight: FontWeight.w900,
                    ),
                  )
                else if (frame.roundLabel != null)
                  Text(
                    frame.roundLabel!,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      height: 1.15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                Expanded(
                  child: frame.giant != null
                      ? CountdownPop(
                          label: frame.giant!,
                          paused: frame.paused,
                          frozen: _frozen,
                          onBackdrop: (color) {
                            if (!mounted || _countBg == color) return;
                            setState(() => _countBg = color);
                          },
                        )
                      : _RoundRing(
                          fill: frame.fill,
                          clock: frame.clock,
                          pulsing: frame.face == BoxingFace.flashRed || frame.face == BoxingFace.flashYellow,
                        ),
                ),
                if (frame.giant == null && frame.drillName != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 12),
                    child: RoundDrillName(
                      name: frame.drillName!,
                      color: _drillNameColor(frame.face),
                    ),
                  ),
                if (frame.paused)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text(
                      "PAUSED",
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, letterSpacing: 2),
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: _TimerButton(
                        label: frame.paused ? "Resume" : "Pause",
                        onTap: _frozen ? null : () => setState(_run.togglePause),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _TimerButton(
                        label: "Skip round",
                        onTap: _frozen ? null : _skip,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _TimerButton(
                        label: "End session",
                        onTap: _frozen ? null : () => _finish(endedEarly: true),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Black on the bright round screens. The break screen is dark, so the name stays white there.
Color _drillNameColor(BoxingFace face) {
  switch (face) {
    case BoxingFace.green:
    case BoxingFace.yellow:
    case BoxingFace.flashYellow:
    case BoxingFace.flashRed:
    case BoxingFace.red:
      return roundDrillNameColor;
    case BoxingFace.breakDim:
    case BoxingFace.countdown:
      return Colors.white;
  }
}

class _RoundRing extends StatelessWidget {
  const _RoundRing({required this.fill, required this.clock, required this.pulsing});
  final double fill;
  final String clock;
  final bool pulsing;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
    final size = math.min(constraints.maxWidth, constraints.maxHeight);
    return Center(child: SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _RingPainter(fill: fill),
        child: Center(
          child: Text(
            clock,
            style: TextStyle(
              color: Colors.white,
              fontSize: pulsing ? 76 : 72,
              fontWeight: FontWeight.w900,
              fontFeatures: const [FontFeature.tabularFigures()],
              shadows: const [Shadow(color: Color(0x66000000), blurRadius: 12, offset: Offset(0, 4))],
            ),
          ),
        ),
      ),
    ));
    });
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.fill});
  final double fill;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 10;
    final track = Paint()
      ..color = const Color(0x55FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 16;
    final arc = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 16
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, track);
    final sweep = 6.283185307179586 * fill.clamp(0.0, 1.0);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -1.5707963267948966,
      sweep,
      false,
      arc,
    );
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) => oldDelegate.fill != fill;
}

class _TimerButton extends StatelessWidget {
  const _TimerButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0x33000000),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white, width: 1.4),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13),
          ),
        ),
      ),
    );
  }
}

extension on BoxingTimerFrame {
  String get phaseLabel {
    if (countdownNumber != null) return "GET READY";
    if (nextLine != null) return "BREAK";
    if (face == BoxingFace.red) return "TIME";
    return "ROUND";
  }
}
