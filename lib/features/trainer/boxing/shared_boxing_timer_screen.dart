import "dart:async";
import "dart:math" as math;

import "package:flutter/material.dart";

import "../../../core/boxing/boxing_sounds.dart";
import "../../../core/boxing/boxing_timer_engine.dart";
import "../../../core/boxing/screen_awake.dart";
import "../../../core/boxing/shared_rounds.dart";
import "../../../data/models/boxing_program.dart";

/// What the shared clock finished. The caller writes each client's history.
class SharedBoxingTimerResult {
  const SharedBoxingTimerResult({required this.finishedRounds, required this.endedEarly});

  final int finishedRounds;
  final bool endedEarly;
}

/// One round clock for the whole session, with a tile per client.
class SharedBoxingTimerScreen extends StatefulWidget {
  const SharedBoxingTimerScreen({
    super.key,
    required this.program,
    required this.plans,
    this.preview,
    this.highlightRound,
    this.timeUpHoldMs = 800,
  });

  final BoxingProgram program;
  final List<ClientBoxingPlan> plans;

  /// A frozen frame for screenshots and tests. The clock does not run.
  final BoxingTimerFrame? preview;

  /// Which shared round the tiles highlight while [preview] is set.
  final int? highlightRound;

  final int timeUpHoldMs;

  @override
  State<SharedBoxingTimerScreen> createState() => _SharedBoxingTimerScreenState();
}

class _SharedBoxingTimerScreenState extends State<SharedBoxingTimerScreen> with SingleTickerProviderStateMixin {
  late final BoxingTimerRun _run = BoxingTimerRun(
    day: sharedClockDay(widget.program),
    timeUpHoldMs: widget.timeUpHoldMs,
  );
  Timer? _clock;
  bool _closed = false;
  late final PageController _pages = PageController();
  int _page = 0;
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
  );
  int? _pulsedNumber;

  bool get _frozen => widget.preview != null;

  @override
  void initState() {
    super.initState();
    if (_frozen) return;
    unawaited(ScreenAwake.hold());
    final opening = _run.start();
    unawaited(BoxingSounds.instance.playAll(opening));
    _clock = Timer.periodic(const Duration(milliseconds: 100), (_) => _onTick());
    _pulse.forward();
    _pulse.addListener(() {
      if (mounted && !_closed) setState(() {});
    });
  }

  void _onTick() {
    if (!mounted || _closed) return;
    final cues = _run.tick(100);
    if (cues.isNotEmpty) unawaited(BoxingSounds.instance.playAll(cues));
    if (_run.isDone) {
      _finish(endedEarly: false);
      return;
    }
    _kickPulse();
    setState(() {});
  }

  void _kickPulse() {
    final number = _run.phase == BoxingPhase.countdown ? _run.countdownNumber : null;
    if (number == null || number == _pulsedNumber) return;
    _pulsedNumber = number;
    _pulse.forward(from: 0);
  }

  Future<void> _finish({required bool endedEarly}) async {
    if (_closed) return;
    _closed = true;
    _clock?.cancel();
    final finished = finishedSharedRounds(_run.completed);
    _run.end();
    unawaited(ScreenAwake.release());
    if (!mounted) return;
    Navigator.of(context).pop(SharedBoxingTimerResult(
      finishedRounds: finished,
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
    _kickPulse();
    setState(() {});
  }

  @override
  void dispose() {
    _clock?.cancel();
    _pages.dispose();
    _pulse.dispose();
    if (!_frozen) unawaited(ScreenAwake.release());
    super.dispose();
  }

  int get _round {
    if (_frozen && widget.highlightRound != null) return widget.highlightRound!;
    return highlightedRound(
      phase: _run.phase,
      stepIndex: _run.stepIndex,
      stepCount: _run.steps.length,
    );
  }

  String _headline(BoxingTimerFrame frame) {
    final total = widget.program.totalRounds;
    if (frame.nextLine != null || _run.phase == BoxingPhase.breakTime) {
      final next = _round;
      return "Next: Round $next of $total";
    }
    if (frame.face == BoxingFace.red && frame.giant == null && frame.nextLine == null && _run.phase != BoxingPhase.work) {
      return "Round ${_run.stepIndex + 1} of $total";
    }
    final current = _frozen ? _round : _run.stepIndex + 1;
    return "Round $current of $total";
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 700 && widget.plans.length > 1;
      return _buildTimer(context, wide);
    });
  }

  Widget _buildTimer(BuildContext context, bool wide) {
    final frame = widget.preview ?? _run.frame;
    final scale = _frozen
        ? 1.0
        : Tween<double>(begin: 0.55, end: 1).transform(Curves.elasticOut.transform(_pulse.value.clamp(0.0, 1.0)));
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_frozen) _finish(endedEarly: true);
      },
      child: Scaffold(
        backgroundColor: frame.background,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
              children: [
                Text(
                  _phaseLabel(frame),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.9),
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.4,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _headline(frame),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 26,
                    height: 1.1,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                SizedBox(
                  height: frame.giant != null ? 132 : 148,
                  child: frame.giant != null
                      ? _GiantCount(text: frame.giant!, scale: scale)
                      : _RoundRing(
                          fill: frame.fill,
                          clock: frame.clock,
                          pulsing: frame.face == BoxingFace.flashRed || frame.face == BoxingFace.flashYellow,
                        ),
                ),
                if (frame.paused)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 6),
                    child: Text(
                      "PAUSED",
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, letterSpacing: 2),
                    ),
                  ),
                if (!wide) ...[
                  const SizedBox(height: 4),
                  _ClientChips(
                    plans: widget.plans,
                    index: _page,
                    onSelect: (index) {
                      setState(() => _page = index);
                      if (_pages.hasClients) _pages.animateToPage(index, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
                    },
                  ),
                  const SizedBox(height: 8),
                ],
                Expanded(
                  child: wide
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < widget.plans.length; i++) ...[
                              if (i > 0) const SizedBox(width: 10),
                              Expanded(child: _ClientTile(plan: widget.plans[i], round: _round)),
                            ],
                          ],
                        )
                      : PageView(
                          controller: _pages,
                          onPageChanged: (index) => setState(() => _page = index),
                          children: [
                            for (final plan in widget.plans) _ClientTile(plan: plan, round: _round),
                          ],
                        ),
                ),
                const SizedBox(height: 8),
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

String _phaseLabel(BoxingTimerFrame frame) {
  if (frame.countdownNumber != null) return "GET READY";
  if (frame.nextLine != null) return "BREAK";
  if (frame.face == BoxingFace.red) return "TIME";
  return "ROUND";
}

class _ClientChips extends StatelessWidget {
  const _ClientChips({required this.plans, required this.index, required this.onSelect});

  final List<ClientBoxingPlan> plans;
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: plans.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final on = i == index;
          return Material(
            color: on ? Colors.white : const Color(0x33000000),
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              onTap: on ? null : () => onSelect(i),
              borderRadius: BorderRadius.circular(18),
              child: Container(
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: Colors.white, width: 1.4),
                ),
                child: Text(
                  plans[i].firstName,
                  style: TextStyle(
                    color: on ? const Color(0xFF111111) : Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ClientTile extends StatelessWidget {
  const _ClientTile({required this.plan, required this.round});

  final ClientBoxingPlan plan;
  final int round;

  @override
  Widget build(BuildContext context) {
    final current = plan.drillForRound(round);
    final done = current == null;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: const Color(0xF0141414),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  plan.firstName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900),
                ),
              ),
              if (done)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    "Done",
                    style: TextStyle(color: Color(0xFF111111), fontWeight: FontWeight.w900, fontSize: 12),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  for (var index = 0; index < plan.drills.length; index++)
                    Padding(
                      padding: EdgeInsets.only(top: index == 0 ? 0 : 6),
                      child: _DrillRow(
                        index: index,
                        drill: plan.drills[index],
                        active: !done && current?.id == plan.drills[index].id,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DrillRow extends StatelessWidget {
  const _DrillRow({required this.index, required this.drill, required this.active});

  final int index;
  final ClientDrillPlan drill;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final ink = active ? const Color(0xFF111111) : Colors.white;
    final mute = active ? const Color(0xFF111111) : Colors.white70;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: active ? Colors.white : const Color(0xFF1C1C1C),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: active ? Colors.white : const Color(0xFF3A3A3A)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "Drill ${index + 1} · ${drill.plannedRounds} ${drill.plannedRounds == 1 ? "round" : "rounds"}",
            style: TextStyle(color: mute, fontWeight: FontWeight.w800, fontSize: 12),
          ),
          const SizedBox(height: 2),
          Text(
            drill.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: ink, fontWeight: FontWeight.w800, fontSize: 16),
          ),
        ],
      ),
    );
  }
}

class _GiantCount extends StatelessWidget {
  const _GiantCount({required this.text, required this.scale});
  final String text;
  final double scale;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Transform.scale(
        scale: scale,
        child: Text(
          text,
          style: TextStyle(
            color: countdownGiantColor(text),
            fontSize: 140,
            fontWeight: FontWeight.w900,
            height: 0.9,
            letterSpacing: -2,
            shadows: [Shadow(color: Color(0x66000000), blurRadius: 18, offset: Offset(0, 6))],
          ),
        ),
      ),
    );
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
      return Center(
        child: SizedBox(
          width: size,
          height: size,
          child: CustomPaint(
            painter: _RingPainter(fill: fill),
            child: Center(
              child: Text(
                clock,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: pulsing ? 40 : 36,
                  fontWeight: FontWeight.w900,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  shadows: const [Shadow(color: Color(0x66000000), blurRadius: 12, offset: Offset(0, 4))],
                ),
              ),
            ),
          ),
        ),
      );
    });
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.fill});
  final double fill;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 8;
    final track = Paint()
      ..color = const Color(0x55FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10;
    final arc = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, track);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -1.5707963267948966,
      6.283185307179586 * fill.clamp(0.0, 1.0),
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
