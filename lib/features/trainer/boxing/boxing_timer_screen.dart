import "dart:async";

import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";

import "../../../core/boxing/boxing_sounds.dart";
import "../../../core/boxing/boxing_timer_engine.dart";
import "../../../core/boxing/interval_cue.dart";
import "../../../core/boxing/screen_awake.dart";
import "../../../core/theme/app_colors.dart";
import "../../../data/models/program_day.dart";
import "countdown_pop.dart";
import "round_clock_face.dart";

/// What the coach finished. The caller writes the workout log.
/// This screen does not mark attendance or charge a fee.
class BoxingTimerResult {
  const BoxingTimerResult({
    required this.roundsCompleted,
    required this.endedEarly,
  });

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
  late final BoxingTimerRun _run = BoxingTimerRun(
    day: widget.day,
    timeUpHoldMs: widget.timeUpHoldMs,
  );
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
    final completed = Map<String, int>.from(_run.completed);
    _run.end();
    unawaited(ScreenAwake.release());
    if (!mounted) return;
    Navigator.of(context).pop(
      BoxingTimerResult(roundsCompleted: completed, endedEarly: endedEarly),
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
    if (!_frozen) unawaited(ScreenAwake.release());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final frame = widget.preview ?? _run.frame;
    final counting = frame.giant != null;
    final first = widget.clientFirstName?.trim() ?? "";
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_frozen) _finish(endedEarly: true);
      },
      child: Scaffold(
        backgroundColor: counting
            ? _countBg
            : (frame.cue.screenRed ? intervalBarRed : const Color(0xFF000000)),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
            child: Column(
              children: [
                if (first.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      first,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                Expanded(
                  child: counting
                      ? Column(
                          children: [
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
                            Text(
                              frame.headline,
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
                          ],
                        )
                      : RoundClockFace(
                          resting: frame.resting,
                          roundLabel: frame.roundLabel ?? "",
                          phaseWord: frame.phaseWord,
                          clock: frame.clock,
                          cue: frame.cue,
                          progress: frame.intervalProgress,
                          upNext: frame.upNext,
                        ),
                ),
                if (frame.paused)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text(
                      "PAUSED",
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 2,
                      ),
                    ),
                  ),
                _PauseButton(
                  label: frame.paused ? "Resume" : "Pause",
                  onTap: _frozen ? null : () => setState(_run.togglePause),
                ),
                const SizedBox(height: 6),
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

class _PauseButton extends StatelessWidget {
  const _PauseButton({required this.label, required this.onTap});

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
            padding: const EdgeInsets.symmetric(vertical: 14),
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

extension on BoxingTimerFrame {
  String get phaseLabel {
    if (countdownNumber != null) return "GET READY";
    if (nextLine != null) return "BREAK";
    if (face == BoxingFace.red) return "TIME";
    return "ROUND";
  }
}
