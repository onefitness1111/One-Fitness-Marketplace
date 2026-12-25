import "dart:async";

import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";

import "../../../core/boxing/interval_cue.dart";
import "../../../core/boxing/boxing_sounds.dart";
import "../../../core/boxing/boxing_timer_engine.dart";
import "../../../core/boxing/screen_awake.dart";
import "../../../core/boxing/shared_rounds.dart";
import "../../../core/boxing/timer_labels.dart";
import "../../../core/theme/app_colors.dart";
import "../../../data/models/boxing_program.dart";
import "countdown_pop.dart";
import "round_clock_face.dart";

/// What the shared clock finished. The caller writes each client's history.
class SharedBoxingTimerResult {
  const SharedBoxingTimerResult({
    required this.finishedRounds,
    required this.endedEarly,
  });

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
  State<SharedBoxingTimerScreen> createState() =>
      _SharedBoxingTimerScreenState();
}

class _SharedBoxingTimerScreenState extends State<SharedBoxingTimerScreen> {
  late final BoxingTimerRun _run = BoxingTimerRun(
    day: sharedClockDay(widget.program),
    timeUpHoldMs: widget.timeUpHoldMs,
  );
  Timer? _clock;
  bool _closed = false;
  late final PageController _pages = PageController();
  int _page = 0;
  Color _countBg = countdownBackdrop;

  bool get _frozen => widget.preview != null;

  @override
  void initState() {
    super.initState();
    if (_frozen) return;
    unawaited(ScreenAwake.hold());
    final opening = _run.start();
    unawaited(BoxingSounds.instance.playAll(opening));
    _clock = Timer.periodic(
      const Duration(milliseconds: 100),
      (_) => _onTick(),
    );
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
    final finished = finishedSharedRounds(_run.completed);
    _run.end();
    unawaited(ScreenAwake.release());
    if (!mounted) return;
    Navigator.of(context).pop(
      SharedBoxingTimerResult(finishedRounds: finished, endedEarly: endedEarly),
    );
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
    _pages.dispose();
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
    if (frame.face == BoxingFace.red &&
        frame.giant == null &&
        frame.nextLine == null &&
        _run.phase != BoxingPhase.work) {
      return "Round ${_run.stepIndex + 1} of $total";
    }
    final current = _frozen ? _round : _run.stepIndex + 1;
    return "Round $current of $total";
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 700 && widget.plans.length > 1;
        return _buildTimer(context, wide);
      },
    );
  }

  Widget _buildTimer(BuildContext context, bool wide) {
    final frame = widget.preview ?? _run.frame;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_frozen) _finish(endedEarly: true);
      },
      child: Scaffold(
        backgroundColor: frame.giant != null
            ? _countBg
            : (frame.cue.screenRed ? intervalBarRed : const Color(0xFF000000)),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
              children: [
                if (frame.giant != null) ...[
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
                      fontSize: 22,
                      height: 1.1,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  SizedBox(
                    height: 180,
                    child: CountdownPop(
                      label: frame.giant!,
                      paused: frame.paused,
                      frozen: _frozen,
                      onBackdrop: (color) {
                        if (!mounted || _countBg == color) return;
                        setState(() => _countBg = color);
                      },
                    ),
                  ),
                ] else
                  RoundClockFace(
                    compact: true,
                    resting: frame.resting,
                    roundLabel: frame.roundLabel ?? _headline(frame),
                    phaseWord: _sharedPhaseWord(
                      widget,
                      frame,
                      wide: wide,
                      page: _page,
                      round: _round,
                    ),
                    clock: frame.clock,
                    cue: frame.cue,
                    progress: frame.intervalProgress,
                    upNext: _sharedUpNext(
                      frame,
                      widget,
                      page: _page,
                      round: _round,
                    ),
                  ),
                if (frame.paused)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 6),
                    child: Text(
                      "PAUSED",
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 2,
                      ),
                    ),
                  ),
                if (!wide) ...[
                  const SizedBox(height: 4),
                  _ClientChips(
                    plans: widget.plans,
                    index: _page,
                    onSelect: (index) {
                      setState(() => _page = index);
                      if (_pages.hasClients)
                        _pages.animateToPage(
                          index,
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOut,
                        );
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
                              Expanded(
                                child: _ClientTile(
                                  plan: widget.plans[i],
                                  round: _round,
                                ),
                              ),
                            ],
                          ],
                        )
                      : PageView(
                          controller: _pages,
                          onPageChanged: (index) =>
                              setState(() => _page = index),
                          children: [
                            for (final plan in widget.plans)
                              _ClientTile(plan: plan, round: _round),
                          ],
                        ),
                ),
                const SizedBox(height: 8),
                _SharedPause(
                  label: frame.paused ? "Resume" : "Pause",
                  onTap: _frozen ? null : () => setState(_run.togglePause),
                ),
                Row(
                  children: [
                    Expanded(
                      child: TextButton(
                        onPressed: _frozen ? null : _skip,
                        child: Text(
                          "Skip round",
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.8),
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: TextButton(
                        onPressed: _frozen
                            ? null
                            : () => _finish(endedEarly: true),
                        child: Text(
                          "End session",
                          style: TextStyle(
                            color: AppColors.statusYellow,
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                          ),
                        ),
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

String _sharedUpNext(
  BoxingTimerFrame frame,
  SharedBoxingTimerScreen screen, {
  required int page,
  required int round,
}) {
  if (!frame.resting) return frame.upNext;
  if (screen.plans.isEmpty) return frame.upNext;
  final safePage = page.clamp(0, screen.plans.length - 1);
  final drill = screen.plans[safePage].drillForRound(round);
  if (drill == null) return "";
  return restUpNext(round: round, drillName: drill.name);
}

String _sharedPhaseWord(
  SharedBoxingTimerScreen screen,
  BoxingTimerFrame frame, {
  required bool wide,
  required int page,
  required int round,
}) {
  final resting = frame.nextLine != null || frame.face == BoxingFace.breakDim;
  final safePage = screen.plans.isEmpty
      ? 0
      : page.clamp(0, screen.plans.length - 1);
  final drill = wide || screen.plans.isEmpty
      ? null
      : screen.plans[safePage].drillForRound(round)?.name;
  return timerPhaseWord(
    resting: resting,
    preferredName: screen.program.blockDrillName(round),
    fallbackName: drill,
  );
}

String _phaseLabel(BoxingTimerFrame frame) {
  if (frame.countdownNumber != null) return "GET READY";
  if (frame.nextLine != null) return "BREAK";
  if (frame.face == BoxingFace.red) return "TIME";
  return "ROUND";
}

class _ClientChips extends StatelessWidget {
  const _ClientChips({
    required this.plans,
    required this.index,
    required this.onSelect,
  });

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
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              if (done)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    "Done",
                    style: TextStyle(
                      color: Color(0xFF111111),
                      fontWeight: FontWeight.w900,
                      fontSize: 12,
                    ),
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
                        active: !done && current.id == plan.drills[index].id,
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
  const _DrillRow({
    required this.index,
    required this.drill,
    required this.active,
  });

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
        border: Border.all(
          color: active ? Colors.white : const Color(0xFF3A3A3A),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "Drill ${index + 1} · ${drill.plannedRounds} ${drill.plannedRounds == 1 ? "round" : "rounds"}",
            style: TextStyle(
              color: mute,
              fontWeight: FontWeight.w800,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            drill.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: ink,
              fontWeight: FontWeight.w800,
              fontSize: 16,
            ),
          ),
        ],
      ),
    );
  }
}

class _SharedPause extends StatelessWidget {
  const _SharedPause({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  label == "Pause" ? LucideIcons.pause : LucideIcons.play,
                  size: 16,
                  color: Colors.black,
                ),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: const TextStyle(
                    color: Colors.black,
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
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
