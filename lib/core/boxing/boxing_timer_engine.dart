import "dart:ui";

import "../../data/models/boxing_program.dart";
import "../../data/models/exercise_prescription.dart";
import "../../data/models/program_day.dart";
import "interval_cue.dart";
import "timer_labels.dart";

/// One work round in order. [programRound] counts across the whole program
/// ("Round 3 of 15"), not inside the drill.
class BoxingRoundStep {
  const BoxingRoundStep({
    required this.itemId,
    required this.name,
    required this.programRound,
    required this.programTotal,
  });

  final String itemId;
  final String name;
  final int programRound;
  final int programTotal;
}

List<BoxingRoundStep> expandBoxingSteps(ProgramDay day) {
  final program = day.boxing;
  if (program == null) return const [];
  final steps = <BoxingRoundStep>[];
  var number = 0;
  for (final item in day.exercises) {
    final rounds = item.rounds ?? 0;
    for (var i = 0; i < rounds; i++) {
      number += 1;
      steps.add(BoxingRoundStep(
        itemId: item.id,
        name: item.name,
        programRound: number,
        programTotal: program.totalRounds,
      ));
    }
  }
  return steps;
}

enum BoxingPhase { countdown, work, timeUp, breakTime, done }

enum BoxingCue { tick, bell, warning }

enum BoxingFace { green, yellow, flashYellow, flashRed, red, breakDim, countdown }

/// Bright colors used only on the boxing timer. The rest of the app stays
/// black, gray, white, and gold.
const boxingGreen = Color(0xFF00E05A);
const boxingYellow = Color(0xFFFFD400);
const boxingRed = Color(0xFFFF2D2D);
const boxingBreak = Color(0xFF2A3544);

/// The word shown for the last count. It is the brand, not the digit 1.
const boxingCountdownOne = "ONE";

/// The countdown sits on black. The round, the break, and the warning stay
/// on their own colors.
const countdownBackdrop = Color(0xFF000000);

/// Dark gray the countdown screen pulses toward. Not a round color.
const countdownDarkGray = Color(0xFF2C2C2C);

/// Light gray the numeral pops in with, before it settles to white.
const countdownLightGray = Color(0xFFD4D4D4);

/// ONE, and every other count once it has landed, is solid white.
const countdownOneText = Color(0xFFFFFFFF);

String countdownLabel(int number) => number == 1 ? boxingCountdownOne : "$number";

class BoxingTimerFrame {
  const BoxingTimerFrame({
    required this.face,
    required this.background,
    required this.headline,
    required this.clock,
    required this.fill,
    required this.paused,
    this.giant,
    this.nextLine,
    this.countdownNumber,
    this.drillName,
    this.roundLabel,
    this.phaseWord = workFallbackLabel,
    this.upNext = "",
    this.roundNumber = 1,
    this.roundCount = 1,
    this.resting = false,
    this.cue = IntervalCue.green,
    this.intervalProgress = 0,
  });

  final BoxingFace face;
  final Color background;
  final String headline;
  final String clock;

  /// 1 is a full ring. 0 is empty.
  final double fill;
  final bool paused;

  /// The huge countdown figure. Null during a round or a break.
  final String? giant;
  final String? nextLine;
  final int? countdownNumber;

  /// Drill title shown under the clock during a round or a break.
  final String? drillName;

  /// "Round 2 of 6", kept above the clock so it stays clear of the drill name.
  final String? roundLabel;

  /// The big word: the drill name, WORK when nothing is named, or REST.
  final String phaseWord;

  /// "1:00 rest" or "2:15 work", under UP NEXT.
  final String upNext;

  /// 1-based round the work screen is on. A rest does not use this as a header.
  final int roundNumber;
  final int roundCount;

  /// True during the break. Rest is not a round.
  final bool resting;

  /// Progress-bar color for the work round or the rest. Same rules for both.
  final IntervalCue cue;

  /// 0 at the start of this work round or this rest, 1 when it is over.
  final double intervalProgress;

  bool get showRing => giant == null;
}

class BoxingTimerRun {
  BoxingTimerRun({
    required this.day,
    this.timeUpHoldMs = 800,
  }) : steps = expandBoxingSteps(day) {
    if (steps.isEmpty || day.boxing == null) {
      phase = BoxingPhase.done;
    }
  }

  final ProgramDay day;
  final List<BoxingRoundStep> steps;

  /// How long the screen stays solid red when a round hits zero, so
  /// "time's up" is visible before the break.
  final int timeUpHoldMs;

  int stepIndex = 0;
  BoxingPhase phase = BoxingPhase.countdown;
  int countdownNumber = 5;
  int remainingMs = 1000;
  bool paused = false;
  final Map<String, int> completed = {};
  bool _warned = false;

  BoxingProgram? get program => day.boxing;

  bool get isDone => phase == BoxingPhase.done;

  /// The opening beep for "5".
  List<BoxingCue> start() {
    if (phase == BoxingPhase.done) return const [];
    return const [BoxingCue.tick];
  }

  void togglePause() {
    if (phase == BoxingPhase.done) return;
    paused = !paused;
  }

  /// Advance [dtMs]. Large jumps still cross 10 seconds, the end of a
  /// count, and the end of a round in order.
  List<BoxingCue> tick(int dtMs) {
    if (paused || phase == BoxingPhase.done || dtMs <= 0) return const [];
    final cues = <BoxingCue>[];
    var left = dtMs;
    var guard = 0;
    while (left > 0 && phase != BoxingPhase.done && guard < 20000) {
      guard += 1;
      if (left < remainingMs) {
        final before = remainingMs;
        remainingMs -= left;
        if (phase == BoxingPhase.work) _maybeWarn(before, remainingMs, cues);
        left = 0;
      } else {
        final before = remainingMs;
        left -= remainingMs;
        remainingMs = 0;
        if (phase == BoxingPhase.work) _maybeWarn(before, 0, cues);
        _advance(cues);
      }
    }
    return cues;
  }

  /// Countdown: start the round now.
  /// Work: drop this round (it does not count) and move on.
  /// Break: go to the next countdown.
  List<BoxingCue> skip() {
    if (phase == BoxingPhase.done) return const [];
    final cues = <BoxingCue>[];
    if (phase == BoxingPhase.countdown) {
      if (countdownNumber != 1) cues.add(BoxingCue.bell);
      phase = BoxingPhase.work;
      remainingMs = _roundMs;
      _warned = false;
      paused = false;
      return cues;
    }
    if (phase == BoxingPhase.timeUp) {
      _leaveTimeUp(cues);
      return cues;
    }
    if (phase == BoxingPhase.work) {
      cues.add(BoxingCue.bell);
      _leaveRound(cues, countIt: false);
      return cues;
    }
    if (phase == BoxingPhase.breakTime) {
      _beginNextCountdown(cues);
      return cues;
    }
    return cues;
  }

  void end() {
    phase = BoxingPhase.done;
    paused = false;
    remainingMs = 0;
  }

  BoxingTimerFrame get frame => frameFor(this);

  /// The round on screen, counting from 1 across the whole day.
  int get _programRound {
    if (steps.isEmpty) return 1;
    final index = stepIndex.clamp(0, steps.length - 1);
    final round = steps[index].programRound;
    return round < 1 ? 1 : round;
  }

  /// Work and rest follow the block that owns the round on screen.
  int get _roundMs {
    final seconds = program?.roundSecondsFor(_programRound) ?? program?.roundSeconds ?? 1;
    return (seconds < 1 ? 1 : seconds) * 1000;
  }

  int get _breakMs {
    final seconds = program?.breakSecondsFor(_programRound) ?? program?.breakSeconds ?? 0;
    return (seconds < 0 ? 0 : seconds) * 1000;
  }

  void _maybeWarn(int before, int after, List<BoxingCue> cues) {
    final roundSeconds = program?.roundSecondsFor(_programRound) ?? program?.roundSeconds ?? 0;
    if (_warned || roundSeconds <= 10) return;
    if (before > 10000 && after <= 10000) {
      _warned = true;
      cues.add(BoxingCue.warning);
    }
  }

  void _advance(List<BoxingCue> cues) {
    switch (phase) {
      case BoxingPhase.countdown:
        if (countdownNumber > 1) {
          countdownNumber -= 1;
          remainingMs = 1000;
          cues.add(countdownNumber == 1 ? BoxingCue.bell : BoxingCue.tick);
        } else {
          phase = BoxingPhase.work;
          remainingMs = _roundMs;
          _warned = false;
        }
      case BoxingPhase.work:
        _countCurrentRound();
        cues.add(BoxingCue.bell);
        phase = BoxingPhase.timeUp;
        remainingMs = timeUpHoldMs;
      case BoxingPhase.timeUp:
        _leaveTimeUp(cues);
      case BoxingPhase.breakTime:
        _beginNextCountdown(cues);
      case BoxingPhase.done:
        break;
    }
  }

  void _countCurrentRound() {
    if (stepIndex < 0 || stepIndex >= steps.length) return;
    final id = steps[stepIndex].itemId;
    completed[id] = (completed[id] ?? 0) + 1;
  }

  void _leaveRound(List<BoxingCue> cues, {required bool countIt}) {
    if (countIt) _countCurrentRound();
    final hasNext = stepIndex + 1 < steps.length;
    if (hasNext && _breakMs > 0) {
      phase = BoxingPhase.breakTime;
      remainingMs = _breakMs;
      _warned = false;
      return;
    }
    if (hasNext) {
      _beginNextCountdown(cues);
      return;
    }
    phase = BoxingPhase.done;
    remainingMs = 0;
  }

  void _leaveTimeUp(List<BoxingCue> cues) {
    final hasNext = stepIndex + 1 < steps.length;
    if (hasNext && _breakMs > 0) {
      phase = BoxingPhase.breakTime;
      remainingMs = _breakMs;
      return;
    }
    if (hasNext) {
      _beginNextCountdown(cues);
      return;
    }
    phase = BoxingPhase.done;
    remainingMs = 0;
  }

  void _beginNextCountdown(List<BoxingCue> cues) {
    if (stepIndex + 1 >= steps.length) {
      phase = BoxingPhase.done;
      remainingMs = 0;
      return;
    }
    stepIndex += 1;
    phase = BoxingPhase.countdown;
    countdownNumber = 5;
    remainingMs = 1000;
    _warned = false;
    cues.add(BoxingCue.tick);
  }
}

BoxingFace faceFor(BoxingTimerRun run) {
  if (run.phase == BoxingPhase.done || run.phase == BoxingPhase.timeUp) {
    return BoxingFace.red;
  }
  if (run.phase == BoxingPhase.breakTime) return BoxingFace.breakDim;
  if (run.phase == BoxingPhase.countdown) return BoxingFace.countdown;
  final total = run._roundMs;
  final remaining = run.remainingMs;
  if (total <= 0 || remaining <= 0) return BoxingFace.red;
  final fraction = remaining / total;
  if (fraction <= 0.15) {
    final elapsed = total - remaining;
    final zoneStart = (total * 0.85).round();
    final inZone = elapsed - zoneStart;
    final red = inZone >= 1500 && ((inZone ~/ 1500) % 2 == 1);
    return red ? BoxingFace.flashRed : BoxingFace.flashYellow;
  }
  if (fraction <= 0.30) return BoxingFace.yellow;
  return BoxingFace.green;
}

Color backgroundFor(BoxingTimerRun run) {
  final face = faceFor(run);
  switch (face) {
    case BoxingFace.green:
      return boxingGreen;
    case BoxingFace.yellow:
    case BoxingFace.flashYellow:
      return boxingYellow;
    case BoxingFace.flashRed:
    case BoxingFace.red:
      return boxingRed;
    case BoxingFace.breakDim:
      return boxingBreak;
    case BoxingFace.countdown:
      return countdownBackdrop;
  }
}

BoxingTimerFrame frameFor(BoxingTimerRun run) {
  final face = faceFor(run);
  final step = run.steps.isEmpty
      ? null
      : run.steps[run.stepIndex.clamp(0, run.steps.length - 1)];
  final workHeadline = step == null
      ? ""
      : "${step.name}, Round ${step.programRound} of ${step.programTotal}";
  String? nextLine;
  String? drillName = step?.name;
  String? roundLabel = step == null ? null : "Round ${step.programRound} of ${step.programTotal}";
  if (run.phase == BoxingPhase.breakTime && run.stepIndex + 1 < run.steps.length) {
    final next = run.steps[run.stepIndex + 1];
    nextLine = "Next: ${next.name}, Round ${next.programRound}";
    drillName = "Next: ${next.name}";
    roundLabel = "Round ${next.programRound} of ${next.programTotal}";
  }
  final segment = switch (run.phase) {
    BoxingPhase.countdown => 1000,
    BoxingPhase.work => run._roundMs,
    BoxingPhase.timeUp => run.timeUpHoldMs,
    BoxingPhase.breakTime => run._breakMs,
    BoxingPhase.done => 1,
  };
  final fill = segment <= 0 ? 0.0 : (run.remainingMs / segment).clamp(0.0, 1.0);
  final giant = run.phase == BoxingPhase.countdown ? countdownLabel(run.countdownNumber) : null;
  final headline = run.phase == BoxingPhase.breakTime
      ? (nextLine ?? "Break")
      : workHeadline;
  final clock = run.phase == BoxingPhase.countdown
      ? countdownLabel(run.countdownNumber)
      : formatTimerRemaining(run.remainingMs);
  final resting = run.phase == BoxingPhase.breakTime;
  final hasNext = run.stepIndex + 1 < run.steps.length;
  final nextStep = hasNext ? run.steps[run.stepIndex + 1] : null;
  final shownRound = resting && nextStep != null ? nextStep.programRound : (step?.programRound ?? 1);
  final shownTotal = resting && nextStep != null ? nextStep.programTotal : (step?.programTotal ?? run.program?.totalRounds ?? 1);
  final phaseWord = timerPhaseWord(
    resting: resting,
    preferredName: run.program?.blockDrillName(step?.programRound ?? 1),
    fallbackName: step?.name,
  );
  final upNext = resting
      ? (nextStep == null ? "" : restUpNext(round: nextStep.programRound, drillName: nextStep.name))
      : workUpNext(
          hasNext: hasNext,
          restSeconds: run.program?.breakSecondsFor(step?.programRound ?? 1) ?? 0,
        );
  final timed = run.phase == BoxingPhase.work || run.phase == BoxingPhase.breakTime;
  final cue = run.phase == BoxingPhase.timeUp
      ? IntervalCue.screen
      : timed
          ? intervalCue(totalMs: segment, remainingMs: run.remainingMs)
          : IntervalCue.green;
  final progress = run.phase == BoxingPhase.timeUp
      ? 1.0
      : timed
          ? intervalProgress(totalMs: segment, remainingMs: run.remainingMs)
          : 0.0;
  return BoxingTimerFrame(
    face: face,
    background: backgroundFor(run),
    headline: headline,
    clock: clock,
    fill: fill,
    paused: run.paused,
    giant: giant,
    nextLine: nextLine,
    countdownNumber: run.phase == BoxingPhase.countdown ? run.countdownNumber : null,
    drillName: drillName,
    roundLabel: roundLabel,
    phaseWord: phaseWord,
    upNext: upNext,
    roundNumber: shownRound,
    roundCount: shownTotal < 1 ? 1 : shownTotal,
    resting: resting,
    cue: cue,
    intervalProgress: progress,
  );
}

/// Planned rounds per item, for a log line even when none were finished.
Map<String, int> plannedRounds(List<ExercisePrescription> items) => {
      for (final item in items) item.id: item.rounds ?? 0,
    };
