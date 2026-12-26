import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "package:shared_preferences/shared_preferences.dart";
import "dart:async";
import "package:supabase_flutter/supabase_flutter.dart";
import "../../core/boxing/boxing_session.dart";
import "../../core/boxing/boxing_timer_engine.dart";
import "../../core/boxing/shared_rounds.dart";
import "../trainer/boxing/boxing_timer_screen.dart";
import "../trainer/boxing/session_timer_setup.dart";
import "../trainer/boxing/shared_boxing_timer_screen.dart";
import "workout_history_list.dart";
import "../../core/live_log/live_log_store.dart";
import "../../core/live_log/workout_attempt.dart";
import "../../core/live_log/current_live_day.dart";
import "../../core/motion/motion.dart";
import "../../core/motion/pr_bus.dart";
import "../../core/motion/pr_logic.dart";
import "../../core/motion/stagger_in.dart";
import "../../core/live_log/live_log_sync.dart";
import "../../core/navigation/local_back_stack.dart";
import "../../core/programs/exchange_exercise.dart";
import "../../core/programs/rationale_queue.dart";
import "../../core/programs/suggested_days.dart";
import "../../core/programs/suggested_days_view.dart";
import "../../core/programs/superset_blocks.dart";
import "../../core/supabase/supabase_service.dart";
import "../../core/feature_flags.dart";
import "../../core/theme/app_colors.dart";
import "../../core/utils/date_utils.dart";
import "../../core/utils/program_utils.dart";
import "../../core/utils/rest_clock.dart";
import "../../core/utils/set_completion.dart";
import "../../core/utils/workout_logging.dart";
import "../../data/models/exercise_def.dart";
import "../client/log_progress/results_card.dart";
import "../client/log_progress/session_share_card.dart";
import "../../core/utils/session_share.dart";
import "../../core/widgets/widgets.dart";
import "../../data/models/client_record.dart";
import "../../data/models/exercise_prescription.dart";
import "../../data/models/program_day.dart";
import "../../data/models/saved_program.dart";
import "../../data/models/workout_log.dart";
import "../client/plans/exercise_set_grid.dart";
import "../client/plans/weight_logging_settings.dart";
import "live_log_widgets.dart";
import "rest_countdown_banner.dart";
import "workout_full_list.dart";

/// The session-logging state machine — active-programs list -> day list
/// with "Start workout" -> active-day ExerciseSetGrids -> Save -> "Session
/// logged!" confirmation.
///
/// That button picks which DAY of the program is being logged; it is not a
/// second "start the session". The coach's own Start Session, on the
/// dashboard, is what opens the session and switches Beep Your Coach on —
/// the two were both labelled "Start Session", which read as the first one
/// having failed. Extracted out of what used to be
/// `WorkoutTab`'s private state so a coach logging a session *for* a
/// client (trainer_home_screen.dart's Start Session) runs through the
/// exact same logic a client logging their own session does
/// (workout_tab.dart) — not a parallel reimplementation that could drift.
///
/// Deliberately takes [client] as a plain snapshot rather than reading a
/// provider itself: the two callers watch different providers
/// (`clientRecordProvider` for a client logging themselves,
/// `trainerClientRecordsProvider` for a coach logging on a client's
/// behalf) and persist to different local state — that's entirely the
/// caller's job via [onSave]. [loggedBy] and [onSave] together let each
/// caller decide who's logging and how the result gets saved (both real
/// backend + local state), rather than baking that into this widget.
class SessionLoggerView extends StatefulWidget {
  const SessionLoggerView({
    super.key,
    required this.client,
    required this.onSave,
    this.onAdoptSwap,
    this.loggedBy = "client",
    this.loggedByName,
    this.emptyProgramText =
        "No active workout program yet. Your coach will assign one to your profile.",
    this.exerciseFooterBuilder,
    this.footer,
    this.beepBarBuilder,
    this.authorName,
    this.authorRole,
    this.initialDayId,
    this.initialProgramId,
    this.liveSync = true,
    this.sessionId = "",
    this.sessionPlaceKey,
    this.logStore,
    this.onEnded,
    this.offerBoxingTimer = false,
    this.sessionSeats = const [],
    this.autoOpenBoxingTimer = true,
    this.onBoxingTimerStarted,
    this.onSaveClientLog,
    this.clientFirstName,
  });

  /// Coach schedule, today only. A day with a boxing program opens the
  /// round timer instead of the set grid. Other days are unchanged, and
  /// this does not mark attendance.
  final bool offerBoxingTimer;

  /// Everyone booked in this session, in booking order. Two or more people
  /// on a boxing day share one clock. Empty for a client logging alone.
  final List<SessionBoxingSeat> sessionSeats;

  /// The first time today's session opens a boxing day, the timer starts
  /// on its own. Later visits in the same session wait for Start timer.
  final bool autoOpenBoxingTimer;

  /// Fired when a boxing timer (one person or shared) is actually opened.
  final VoidCallback? onBoxingTimerStarted;

  /// Saves a log for any client in the session. Used by the shared clock,
  /// which writes one history card per person.
  final Future<void> Function(String clientId, WorkoutLogEntry entry)? onSaveClientLog;

  /// First name on the one-person timer. Seats win when they carry a name.
  final String? clientFirstName;

  /// Called after "End workout" closes the live marker (e.g. so the coach's
  /// Watch live page can go back to the dashboard).
  final VoidCallback? onEnded;

  final ClientRecord client;

  /// Shared live log: what the coach, client and owner enter during the
  /// session is one log, synced in real time (and queued while offline).
  final bool liveSync;

  /// The running session. Logged values are stored under this plus the
  /// client and the exercise, so two clients never share a box.
  ///
  /// Callers keep this the same for the life of the session. Changing it
  /// rebuilds the set grid and the typed numbers land under a new key.
  final String sessionId;

  /// When set, this live session remembers the open day and exercise.
  /// A rebuild opens that workout again. No key means a fresh open, which
  /// still starts on the split picker at the first exercise. Ending the
  /// session drops the saved place; this widget does not do that itself.
  final String? sessionPlaceKey;

  final LiveLogStore? logStore;

  LiveLogStore get _store => logStore ?? LiveLogStore.instance;

  /// Name / role (client | coach | owner) attached to notes written here.
  final String? authorName;
  final String? authorRole;

  /// Open straight into this program day (e.g. a coach joining a client who
  /// is already working out).
  final String? initialDayId;

  /// Which saved program [initialDayId] belongs to, when the client has
  /// more than one. Empty leaves the first active program selected.
  final String? initialProgramId;

  /// Pinned under the program — used for the health-guidance citations that
  /// App Review guideline 1.4.1 requires alongside a training program.
  final Widget? footer;

  /// "client" (self-logged) | "coach" (logged on the client's behalf).
  final String loggedBy;

  /// Public name shown as "Logged by …". Coaches pass their coach name.
  final String? loggedByName;

  /// Persists the newly-completed entry (real backend write + the
  /// caller's own local provider update) — throw to signal failure, which
  /// this widget surfaces as a SnackBar without losing the in-progress
  /// session.
  final Future<void> Function(WorkoutLogEntry entry) onSave;

  /// Writes the swap into this client's own program. The shared library is
  /// not included. Null leaves the swap on this workout only.
  final Future<void> Function(ClientProgramCopy copy)? onAdoptSwap;

  final String emptyProgramText;

  /// Beep Your Coach, rendered above the first exercise. Only the client's
  /// own view supplies one — a coach logging on someone's behalf has no one
  /// to beep. Given the day's exercises and where the client is in them, so
  /// a Spot can name the right one.
  final Widget Function(List<String> exerciseNames, int focusIndex, bool fullView)?
      beepBarBuilder;

  /// Hidden while [kBeepYourCoachEnabled] is off, even if a builder was
  /// supplied, so a missed call site cannot show the bar.
  bool get _showBeepBar => kBeepYourCoachEnabled && beepBarBuilder != null;

  /// Optional extra content rendered under each exercise's set grid — used
  /// by the client's own view to show/edit a per-exercise note to their
  /// coach (not offered when a coach is logging on a client's behalf,
  /// since there's no one to notify).
  final Widget Function(
    SavedProgram prog,
    ProgramDay day,
    ExercisePrescription ex,
  )?
  exerciseFooterBuilder;

  @override
  State<SessionLoggerView> createState() => _SessionLoggerViewState();
}

class _SessionLoggerViewState extends State<SessionLoggerView> with WidgetsBindingObserver {
  String? _selectedProgId;
  String? _dayId;
  bool _sessionStarted = false;
  final Map<String, SetDraft> _sessionData = {};
  bool _saved = false;
  bool _saving = false;
  bool _saveFailed = false;
  WorkoutLogEntry? _finished;
  String _attemptId = "";
  int? _restSecondsLeft;
  int _restEpoch = 0;
  DateTime? _openedAt;
  final Map<String, ExerciseDef> _swaps = {};
  final Map<String, String> _swapFrom = {};
  ClientProgramCopy? _adopted;
  final Map<String, String> _liveRationale = {};
  final Set<String> _rationalePending = {};
  final Set<String> _cueLocked = {};
  late final RationaleQueue _rationales = RationaleQueue(
    ask: (request) => SupabaseService.exerciseRationale(
      clientId: request.clientId,
      dayId: request.dayId,
      dayTitle: request.dayTitle,
      exerciseId: request.exerciseId,
      exerciseName: request.exerciseName,
      muscle: request.muscle,
      neighbors: request.neighbors,
    ),
  );

  // ── shared live log ──────────────────────────────────────────────────────
  LiveLogController? _live;
  int _syncTick = 0;
  Set<String> _liveDays = {};
  String? _coachLedDayId;
  RealtimeChannel? _activity;

  /// The day this phone opened but has not marked live yet. Opening or
  /// watching a day is not working out: the live marker is written on the
  /// first set this phone actually logs.
  String? _pendingLiveDayId;
  bool _ending = false;
  bool _timerOffered = false;
  List<_SavedClientLog> _sharedLogs = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _selectedProgId = widget.initialProgramId;
    _captureSavedPlace();
    if (widget.liveSync && widget.client.id.isNotEmpty) {
      LiveActivity.revision.addListener(_onLiveRevision);
      _refreshLiveDays();
      try {
        _activity = LiveActivity.watch(clientId: widget.client.id, onChange: _refreshLiveDays);
      } catch (_) {}
    }
    final initial = widget.initialDayId;
    if (initial != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startDay(initial);
      });
    }
    unawaited(_loadViewPref());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _offerSingleBoxingDay();
      unawaited(_restorePlaceIfNeeded());
    });
  }

  /// A place already in memory is applied before the first frame, so the
  /// split picker does not flash for a workout that is already underway.
  void _captureSavedPlace() {
    final key = widget.sessionPlaceKey;
    if (key == null || key.isEmpty || widget.initialDayId != null) return;
    final place = widget._store.sessionPlace(key);
    if (place != null && place.started && (place.dayId ?? "").isNotEmpty) {
      _applyPlaceFields(place);
    }
  }

  Future<void> _restorePlaceIfNeeded() async {
    final key = widget.sessionPlaceKey;
    if (key == null || key.isEmpty || !mounted || widget.initialDayId != null) return;
    if (_sessionStarted && _dayId != null) {
      _finishResume();
      return;
    }
    await widget._store.ensureLoaded();
    if (!mounted || _sessionStarted) return;
    final place = widget._store.sessionPlace(key);
    if (place == null || !place.started || (place.dayId ?? "").isEmpty) return;
    setState(() => _applyPlaceFields(place));
    _finishResume();
  }

  void _applyPlaceFields(LiveSessionPlace place) {
    if (place.programId != null && place.programId!.isNotEmpty) {
      _selectedProgId = place.programId;
    }
    _dayId = place.dayId;
    _sessionStarted = true;
    _focusIndex = place.exerciseIndex < 0 ? 0 : place.exerciseIndex;
    _openedAt ??= DateTime.now();
    if (place.dayId != null && place.dayId!.isNotEmpty) _liveDays = {place.dayId!};
  }

  /// Seeds drafts and the live channel for a workout that was already open.
  /// Does not clear typed sets and does not start the day over at exercise 1.
  void _finishResume() {
    if (!_sessionStarted || _dayId == null || _dayId!.isEmpty) return;
    _seedDraftsFromStore();
    final prog = _currentProgram();
    if (prog != null && _live == null) _attachLive(prog, _dayId!);
    // The first set still marks the day live when that has not happened yet.
    _pendingLiveDayId ??= _dayId;
    if (mounted) setState(() {});
  }

  void _writePlace() {
    final key = widget.sessionPlaceKey;
    if (key == null || key.isEmpty) return;
    widget._store.rememberSessionPlace(
      key: key,
      clientId: widget.client.id,
      programId: _selectedProgId ?? _currentProgram()?.id,
      dayId: _sessionStarted ? _dayId : null,
      exerciseIndex: _focusIndex,
      started: _sessionStarted && _dayId != null,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      _writePlace();
    }
  }

  /// One boxing day and nothing else: starting the session opens the timer.
  /// A split with other days waits for the coach to choose.
  void _offerSingleBoxingDay() {
    if (!mounted || !widget.offerBoxingTimer || !widget.autoOpenBoxingTimer || _timerOffered || widget.initialDayId != null || _sessionStarted) {
      return;
    }
    final programs = programsForCoachSession(widget.client);
    if (programs.isEmpty) return;
    final days = programs.first.programDays;
    if (days.length == 1 && days.first.boxing != null && expandBoxingSteps(days.first).isNotEmpty) {
      _timerOffered = true;
      _openBoxingTimer(days.first, programs.first);
    }
  }

  String _timerFirstName() {
    for (final seat in widget.sessionSeats) {
      if (seat.clientId == widget.client.id && seat.firstName.trim().isNotEmpty) {
        return seat.firstName.trim();
      }
    }
    return widget.clientFirstName?.trim() ?? "";
  }

  Future<void> _openBoxingTimer(ProgramDay day, SavedProgram prog) async {
    if (expandBoxingSteps(day).isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text("Add at least one drill with rounds before starting the timer."),
      ));
      return;
    }
    final plans = boxingPlansForSession(
      seats: widget.sessionSeats,
      activeClientId: widget.client.id,
      preferredDayId: day.id,
    );
    if (plans.length >= 2) {
      widget.onBoxingTimerStarted?.call();
      await _openSharedTimer(plans);
      return;
    }
    widget.onBoxingTimerStarted?.call();
    await _openSingleTimer(day, prog);
  }

  Future<void> _persistLog(String clientId, WorkoutLogEntry entry) {
    final saveClient = widget.onSaveClientLog;
    if (saveClient != null) return saveClient(clientId, entry);
    return widget.onSave(entry);
  }

  Future<void> _openSharedTimer(List<ClientBoxingPlan> plans) async {
    final initial = plans.first.day.boxing;
    if (initial == null) return;
    final chosen = await showSessionTimerSetup(context, initial: initial);
    if (chosen == null || !mounted) return;
    final timerOpened = DateTime.now();
    final result = await Navigator.of(context).push<SharedBoxingTimerResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => SharedBoxingTimerScreen(program: chosen, plans: plans),
      ),
    );
    if (result == null || !mounted) return;
    final saved = <_SavedClientLog>[];
    setState(() => _saving = true);
    try {
      for (final plan in plans) {
        final entry = boxingSessionLog(
          id: boxingLogId(date: isoToday(), dayId: plan.day.id),
          date: isoToday(),
          programId: plan.programId,
          programName: plan.programName,
          day: plan.day,
          roundsCompleted: roundsCompletedFor(plan, result.finishedRounds),
          loggedBy: widget.loggedBy,
          loggedByName: widget.loggedByName,
          loggedAt: DateTime.now().toUtc().toIso8601String(),
          durationMin: loggedDurationMinutes(timerOpened),
        );
        await _persistLog(plan.clientId, entry);
        saved.add(_SavedClientLog(plan.firstName, entry));
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text("Couldn't save the rounds — check your connection and try again."),
      ));
      return;
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _sharedLogs = saved;
      _finished = saved.isEmpty ? null : saved.first.entry;
      _saved = true;
      _sessionStarted = false;
    });
    _writePlace();
  }

  Future<void> _openSingleTimer(ProgramDay day, SavedProgram prog) async {
    final timerOpened = DateTime.now();
    final result = await Navigator.of(context).push<BoxingTimerResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => BoxingTimerScreen(day: day, clientFirstName: _timerFirstName()),
      ),
    );
    if (result == null || !mounted) return;
    final entry = boxingSessionLog(
      id: boxingLogId(date: isoToday(), dayId: day.id),
      date: isoToday(),
      programId: prog.id,
      programName: prog.name,
      day: day,
      roundsCompleted: result.roundsCompleted,
      loggedBy: widget.loggedBy,
      loggedByName: widget.loggedByName,
      loggedAt: DateTime.now().toUtc().toIso8601String(),
      durationMin: loggedDurationMinutes(timerOpened),
    );
    setState(() => _saving = true);
    try {
      await _persistLog(widget.client.id, entry);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text("Couldn't save the rounds — check your connection and try again."),
      ));
      return;
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _sharedLogs = const [];
      _finished = entry;
      _saved = true;
      _sessionStarted = false;
    });
    _writePlace();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _placeScroll.dispose();
    _rationales.dispose();
    _live?.dispose();
    LiveActivity.revision.removeListener(_onLiveRevision);
    final a = _activity;
    if (a != null) SupabaseService.client.removeChannel(a);
    super.dispose();
  }

  void _onLiveRevision() {
    unawaited(_refreshLiveDays());
  }

  Future<void> _refreshLiveDays() async {
    try {
      // The badge is the one open live-day row. An unfinished set log on
      // another day does not make that day live, and a day nobody has
      // touched for a few hours is over.
      final now = DateTime.now();
      final parsed = (await LiveActivity.openRuns(clientId: widget.client.id))
          .where((r) => !isLiveDayStale(r, now))
          .toList();
      String? coachDay;
      DateTime? coachAt;
      for (final r in parsed) {
        final role = r.startedRole;
        if ((role == "coach" || role == "owner") && (coachAt == null || r.startedAt.isAfter(coachAt))) {
          coachDay = r.dayId;
          coachAt = r.startedAt;
        }
      }
      final live = currentLiveDayByClient(parsed, now: now)[widget.client.id];
      if (!mounted) return;
      setState(() {
        _liveDays = live == null ? {} : {live};
        _coachLedDayId = live != null && coachDay == live ? coachDay : null;
      });
      if (widget.loggedBy == "client" && _coachLedDayId != null && _dayId != _coachLedDayId) {
        _startDay(_coachLedDayId!, announce: false);
      }
    } catch (_) {}
  }

  String? _preferredLiveDay(List<ProgramDay> days) {
    final coach = _coachLedDayId;
    if (coach != null && days.any((d) => d.id == coach)) return coach;
    for (final d in days) {
      if (_liveDays.contains(d.id)) return d.id;
    }
    return null;
  }

  SavedProgram? _currentProgram() {
    final programs = widget.client.savedPrograms.where((p) => p.status == "active").toList();
    if (programs.isEmpty) return null;
    return programs.firstWhere((p) => p.id == _selectedProgId, orElse: () => programs.first);
  }

  void _detachLive() {
    _live?.dispose();
    _live = null;
  }

  void _attachLive(SavedProgram prog, String dayId) {
    _detachLive();
    if (!widget.liveSync || widget.client.id.isEmpty || dayId.isEmpty) return;
    final role = widget.authorRole ?? widget.loggedBy;
    final c = LiveLogController(
      clientId: widget.client.id,
      date: isoToday(),
      dayId: dayId,
      programId: prog.id,
      myName: widget.authorName ?? (role == "client" ? "Client" : "Coach"),
      myRole: role,
    );
    _live = c;
    c.remoteTick.addListener(() => _applyLive(c));
    unawaited(c.start());
  }

  /// Someone else's change (or the first load) arrived — fold it into the
  /// drafts the grid shows.
  void _applyLive(LiveLogController c) {
    if (!mounted || _live != c) return;
    final store = widget._store;
    final day = _currentDay();
    final weights = <(String, int, double?)>[];
    setState(() {
      c.sets.forEach((k, v) {
        final parts = k.split("__");
        if (parts.length < 2) return;
        final name = parts.sublist(0, parts.length - 1).join("__");
        final setNum = int.tryParse(parts.last);
        if (setNum == null) return;
        final matches = day?.exercises.where((e) => e.name == name) ?? const <ExercisePrescription>[];
        final byId = day?.exercises.where((e) => e.id == name || e.exerciseId == name) ??
            const <ExercisePrescription>[];
        final exerciseId = byId.isNotEmpty
            ? ((byId.first.exerciseId != null && byId.first.exerciseId!.isNotEmpty)
                ? byId.first.exerciseId!
                : byId.first.id)
            : (matches.isEmpty
                ? name
                : ((matches.first.exerciseId != null && matches.first.exerciseId!.isNotEmpty)
                    ? matches.first.exerciseId!
                    : matches.first.id));
        if (v.reps != null && v.repsAt != null) {
          store.remember(
            sessionId: widget.sessionId,
            clientId: widget.client.id,
            exerciseId: exerciseId,
            setIndex: setNum,
            field: "reps",
            raw: "${v.reps}",
            at: v.repsAt!,
            programId: _currentProgram()?.id ?? "",
            dayId: _dayId ?? "",
            attemptId: _attemptId,
          );
        }
        if (v.weight != null && v.weightAt != null) {
          weights.add((name, setNum, v.weight));
          final whole = v.weight! % 1 == 0 ? v.weight!.toInt().toString() : v.weight!.toString();
          store.remember(
            sessionId: widget.sessionId,
            clientId: widget.client.id,
            exerciseId: exerciseId,
            setIndex: setNum,
            field: "weight",
            raw: whole,
            at: v.weightAt!,
            programId: _currentProgram()?.id ?? "",
            dayId: _dayId ?? "",
            attemptId: _attemptId,
          );
        }
      });
      _seedDraftsFromStore();
      _syncTick++;
    });
    if (widget.loggedBy == "client") {
      final foreground = WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      for (final (name, setNum, weight) in weights) {
        final exercise = _exerciseNamed(name);
        if (exercise != null) {
          _considerCompletedPr(exercise, setNum);
        } else {
          final best = bestLoggedWeightNamed(widget.client.workoutLogs, name);
          PrBus.instance.consider(
            exercise: name,
            setNum: setNum,
            weight: weight,
            previousBest: best,
            appInForeground: foreground,
          );
        }
      }
    }
  }

  ProgramDay? _currentDay() {
    final prog = _currentProgram();
    if (prog == null || _dayId == null) return null;
    final days = prog.programDays.where((d) => d.id == _dayId);
    return days.isEmpty ? null : days.first;
  }

  void _seedDraftsFromStore() {
    final day = _currentDay();
    if (day == null) return;
    final store = widget._store;
    for (final ex in day.exercises) {
      final exerciseId = (ex.exerciseId != null && ex.exerciseId!.isNotEmpty) ? ex.exerciseId! : ex.id;
      final sets = ex.sets > 0 ? ex.sets : 3;
      for (var n = 1; n <= sets; n++) {
        final reps = store.raw(
          sessionId: widget.sessionId,
          clientId: widget.client.id,
          exerciseId: exerciseId,
          setIndex: n,
          field: "reps",
          programId: _currentProgram()?.id ?? "",
          dayId: day.id,
          attemptId: _attemptId,
        );
        final weight = store.raw(
          sessionId: widget.sessionId,
          clientId: widget.client.id,
          exerciseId: exerciseId,
          setIndex: n,
          field: "weight",
          programId: _currentProgram()?.id ?? "",
          dayId: day.id,
          attemptId: _attemptId,
        );
        final time = store.raw(
          sessionId: widget.sessionId,
          clientId: widget.client.id,
          exerciseId: exerciseId,
          setIndex: 1,
          field: "time",
          programId: _currentProgram()?.id ?? "",
          dayId: day.id,
          attemptId: _attemptId,
        );
        final distance = store.raw(
          sessionId: widget.sessionId,
          clientId: widget.client.id,
          exerciseId: exerciseId,
          setIndex: 1,
          field: "distance",
          programId: _currentProgram()?.id ?? "",
          dayId: day.id,
          attemptId: _attemptId,
        );
        if ((reps == null || reps.isEmpty) &&
            (weight == null || weight.isEmpty) &&
            (time == null || time.isEmpty) &&
            (distance == null || distance.isEmpty)) {
          continue;
        }
        final draft = _sessionData.putIfAbsent("${ex.id}__$n", () => SetDraft());
        final parsedReps = liveLogReps(reps);
        final parsedWeight = liveLogWeight(weight);
        if (reps != null && reps.isNotEmpty) draft.reps = parsedReps;
        if (weight != null && weight.isNotEmpty) draft.weight = parsedWeight;
        if (n == 1 && time != null && time.isNotEmpty) draft.time = time;
        if (n == 1 && distance != null && distance.isNotEmpty) draft.distance = distance;
        _sessionData["${ex.name}__$n"] = draft;
        _sessionData["${exerciseId}__$n"] = draft;
      }
    }
  }

  bool _hasDraftSets() => _sessionData.values.any((d) => d.reps != null || d.weight != null);

  Future<void> _leaveDay() async {
    if (_hasDraftSets() && !_saved) {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.card,
          title: const Text("Save this workout?"),
          content: const Text(
            "You have sets that are not saved to the workout yet. They stay on this phone as a draft either way.",
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, "stay"), child: const Text("Keep going")),
            TextButton(onPressed: () => Navigator.pop(ctx, "draft"), child: const Text("Leave as draft")),
            TextButton(onPressed: () => Navigator.pop(ctx, "save"), child: const Text("Save")),
          ],
        ),
      );
      if (!mounted || choice == null || choice == "stay") return;
      if (choice == "save") {
        final prog = _currentProgram();
        final day = _currentDay();
        if (prog != null && day != null) await _saveSession(prog, day);
        return;
      }
    }
    _detachLive();
    _pendingLiveDayId = null;
    unawaited(widget._store.flush());
    if (mounted) {
      setState(() {
        _sessionStarted = false;
        _focusIndex = 0;
      });
      _writePlace();
      _scrollPlaceToTop();
    }
  }

  /// Which exercise the one-at-a-time view is showing.
  ///
  /// This stays an exercise index even when that row sits inside a
  /// superset, so saved place, Beep Your Coach, and Full list highlight
  /// still name a single movement. The view itself shows every consecutive
  /// partner that shares the same `supersetId`.
  ///
  /// This stays put while this logger stays on screen, so a coach can flip
  /// to another client — or another live session — and come back to the
  /// same exercise and scroll position. A fresh open of a program still
  /// starts at the first exercise. A live session that passes
  /// [SessionLoggerView.sessionPlaceKey] also writes the day and this index
  /// so a rebuild of the dashboard opens the same workout.
  int _focusIndex = 0;

  /// Owned by this logger, not the route's primary controller, so a scroll
  /// offset from another screen cannot reopen this workout part-way down.
  /// [keepScrollOffset] is off so PageStorage cannot put it back either.
  /// Client switching keeps the offset because this State stays mounted.
  final ScrollController _placeScroll = ScrollController(keepScrollOffset: false);

  void _scrollPlaceToTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_placeScroll.hasClients) return;
      if (_placeScroll.offset == 0) return;
      _placeScroll.jumpTo(0);
    });
  }

  /// One card or the whole day. The same [_sessionData] feeds both, and the
  /// last choice is remembered for this person and this client.
  bool _fullView = false;

  String get _viewPrefKey {
    var who = widget.loggedBy;
    try {
      who = SupabaseService.currentUser?.id ?? who;
    } catch (_) {}
    return "workout_view:$who:${widget.client.id}";
  }

  Future<void> _loadViewPref() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_viewPrefKey);
      if (!mounted || raw == null) return;
      setState(() => _fullView = raw == "full");
      if (_sessionStarted) _scrollPlaceToTop();
    } catch (_) {}
  }

  void _persistViewPref(bool full) {
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_viewPrefKey, full ? "full" : "one");
      } catch (_) {}
    }());
  }

  void _chooseView(bool full) {
    if (_fullView == full) return;
    setState(() => _fullView = full);
    _scrollPlaceToTop();
    _persistViewPref(full);
  }

  /// Full List is an overview. Tapping a row returns to Single View.
  /// A row inside a superset opens that whole block, with [_focusIndex]
  /// still naming the tapped movement for notes, beep, and saved place.
  void _openExerciseFromFullList(int index) {
    setState(() {
      _focusIndex = index;
      _fullView = false;
    });
    _writePlace();
    _scrollPlaceToTop();
    _persistViewPref(false);
  }

  void _goToWorkoutStep(List<WorkoutStep> steps, int stepIndex) {
    if (stepIndex < 0 || stepIndex >= steps.length) return;
    setState(() => _focusIndex = steps[stepIndex].start);
    _writePlace();
    _scrollPlaceToTop();
  }

  /// One at a time / Full list, side by side. [compact] is the short form
  /// that shares the End workout row; each label scales down inside its
  /// own button when the phone is narrow.
  Widget _workoutViewToggle({required bool compact}) {
    return SegmentedToggle(
      labels: const ["One at a time", "Full list"],
      index: _fullView ? 1 : 0,
      onChanged: (i) => _chooseView(i == 1),
      fontSize: compact ? 11 : 12,
      verticalPadding: compact ? 5 : 7,
      trackColor: AppColors.card,
      trackBorderColor: AppColors.line,
      trackRadius: 10,
      pillRadius: 8,
      pillColor: AppColors.txt,
      activeLabelColor: AppColors.bg,
      inactiveLabelColor: AppColors.mute,
    );
  }

  /// One step at a time: a single exercise, or every consecutive partner
  /// that shares a non-empty `supersetId`. Progress, notes, and Previous /
  /// Next follow those blocks so a paired set does not need a page flip.
  Widget _singleExerciseView({
    required ProgramDay activeDay,
    required SavedProgram prog,
    required ClientRecord client,
  }) {
    // Clamped rather than assumed in range: the day can change under this
    // view (day chips, or a coach switching clients) and land on a shorter
    // program.
    final total = activeDay.exercises.length;
    if (total == 0) return const SizedBox.shrink();
    final steps = groupWorkoutSteps(activeDay.exercises);
    final focus = _focusIndex.clamp(0, total - 1);
    final stepIndex = workoutStepIndexForExercise(steps, focus);
    final step = steps[stepIndex];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          workoutStepHeader(step: step, exerciseTotal: total),
          key: const Key("workout-step-header"),
          style: TextStyle(
            fontSize: 10,
            color: AppColors.mute,
            letterSpacing: 1,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        // A segmented bar rather than the count alone —
        // "how much is left" is what gets asked
        // mid-session, and this answers it at a glance.
        // One segment per step, so a superset counts as one block.
        Row(
          key: const Key("workout-progress-bar"),
          children: List.generate(steps.length, (i) {
            return Expanded(
              child: Container(
                height: 3,
                margin: EdgeInsets.only(right: i == steps.length - 1 ? 0 : 3),
                decoration: BoxDecoration(
                  color: i <= stepIndex ? kWorkoutGoldHint : AppColors.line,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            );
          }),
        ),
        const SizedBox(height: 14),
        if (step.isSuperset)
          _supersetBlock(
            activeDay: activeDay,
            prog: prog,
            client: client,
            step: step,
          )
        else
          _exerciseLoggerBlock(
            ex: activeDay.exercises[step.start],
            index: step.start,
            activeDay: activeDay,
            prog: prog,
            client: client,
          ),
        const SizedBox(height: 14),
        // Previous is wider than half of a 320-wide phone.
        // Scale the label down instead of overflowing the button.
        Row(
          children: [
            Expanded(
              child: BtnGhost(
                onPressed: stepIndex == 0
                    ? null
                    : () => _goToWorkoutStep(steps, stepIndex - 1),
                child: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(LucideIcons.chevronLeft, size: 15),
                      SizedBox(width: 4),
                      Text("Previous"),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: BtnGold(
                onPressed: stepIndex >= steps.length - 1
                    ? null
                    : () => _goToWorkoutStep(steps, stepIndex + 1),
                child: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text("Next"),
                      SizedBox(width: 4),
                      Icon(LucideIcons.chevronRight, size: 15),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
      ],
    );
  }

  /// Stacked partners on one screen. Thin gold hint, never a gold fill.
  Widget _supersetBlock({
    required ProgramDay activeDay,
    required SavedProgram prog,
    required ClientRecord client,
    required WorkoutStep step,
  }) {
    return AnimatedContainer(
      key: const Key("workout-superset-block"),
      duration: motionDurationOf(context, motionLuxury),
      curve: motionLuxuryCurve,
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: kWorkoutGoldHint, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            workoutSupersetLabel(step.length),
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w800,
              color: kWorkoutGoldHint,
              letterSpacing: 1,
            ),
          ),
          const SizedBox(height: 10),
          for (var i = step.start; i <= step.end; i++)
            CrispEntrance(
              index: i - step.start,
              child: Padding(
                padding: EdgeInsets.only(bottom: i == step.end ? 8 : 14),
                child: _exerciseLoggerBlock(
                  ex: activeDay.exercises[i],
                  index: i,
                  activeDay: activeDay,
                  prog: prog,
                  client: client,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Set grid, live notes, and the per-exercise footer for one movement.
  /// Swap keeps the row id, so a partner stays in the same superset.
  Widget _exerciseLoggerBlock({
    required ExercisePrescription ex,
    required int index,
    required ProgramDay activeDay,
    required SavedProgram prog,
    required ClientRecord client,
  }) {
    return Column(
      key: Key("workout-exercise-$index"),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExerciseSetGrid(
          key: ValueKey("${widget.client.id}|${widget.sessionId}|${_shown(ex).exerciseId ?? ex.id}|${_shown(ex).name}"),
          exercise: _shown(ex),
          onSwap: (replacement) => _swapExercise(ex, replacement, activeDay, prog),
          showSwipeHint: ex.id == activeDay.exercises.first.id,
          rationalePending: _rationalePending.contains(ex.id),
          client: client,
          sessionData: _sessionData,
          onSetChange: _onSetChange,
          dayId: activeDay.id,
          syncTick: _syncTick,
          logStore: widget._store,
          sessionId: widget.sessionId,
          clientId: client.id,
          coachLed: widget.loggedBy != "client",
          showsPr: widget.loggedBy == "client" ? (n) => _showsPr(_shown(ex).name, n) : null,
          programId: prog.id,
          dayIdForStore: activeDay.id,
          attemptId: _attemptId,
          savedPrograms: _adopted?.savedPrograms ?? client.savedPrograms,
          liveDays: _adopted?.programDays ?? client.programDays,
          onSaveCue: (copy) => _persistCue(ex.id, copy),
        ),
        if (_live != null)
          LiveNotesBox(
            key: ValueKey("notes-${ex.id}-${_live.hashCode}"),
            controller: _live!,
            exercise: _shown(ex).name,
          ),
        if (widget.exerciseFooterBuilder != null)
          widget.exerciseFooterBuilder!(prog, activeDay, _shown(ex)),
      ],
    );
  }

  Future<void> _ensureAttempt(String dayId) async {
    final prog = _currentProgram();
    if (prog == null) return;
    await WorkoutAttemptStore.instance.ensureLoaded();
    await widget._store.ensureLoaded();
    final attempt = WorkoutAttemptStore.instance.openOrCreate(
      clientId: widget.client.id,
      programId: prog.id,
      dayId: dayId,
      sessionId: widget.sessionId,
    );
    _attemptId = attempt.id;
  }

  void _startDay(String dayId, {bool announce = true}) {
    setState(() {
      _dayId = dayId;
      _sessionStarted = true;
      _openedAt = DateTime.now();
      _sessionData.clear();
      _focusIndex = 0;
      _saveFailed = false;
      _restSecondsLeft = null;
      // Only this day is live, even before the server row comes back.
      _liveDays = {dayId};
    });
    _scrollPlaceToTop();
    unawaited(() async {
      await _ensureAttempt(dayId);
      if (!mounted) return;
      setState(_seedDraftsFromStore);
    }());
    final prog = _currentProgram();
    _pendingLiveDayId = null;
    if (prog != null) {
      _attachLive(prog, dayId);
      if (announce) _pendingLiveDayId = dayId;
    }
    _writePlace();
  }

  /// Marks the open day live (and coach-led when staff log it). Runs once,
  /// on the first set logged after the day was opened.
  void _markLiveOnFirstSet() {
    final dayId = _pendingLiveDayId;
    if (dayId == null || dayId != _dayId) return;
    // Keep the pending day when the client is not up yet, so the next set
    // can still mark it live. Reading the user before that throws.
    if (!SupabaseService.isReady) return;
    _pendingLiveDayId = null;
    final prog = _currentProgram();
    if (prog == null || !widget.liveSync || widget.client.id.isEmpty) return;
    final role = widget.authorRole ?? widget.loggedBy;
    final me = SupabaseService.currentUser?.id;
    final today = isoToday();
    unawaited(() async {
      await LiveActivity.closeOtherDays(widget.client.id, keepDayId: dayId, keepDate: today);
      await SupabaseService.startLiveDay(
        clientId: widget.client.id,
        date: today,
        dayId: dayId,
        programId: prog.id,
        role: role == "owner" ? "owner" : (role == "client" ? "client" : "coach"),
        trainerId: role == "client" ? null : me,
      );
      LiveActivity.changed();
    }());
    if (role != "client" && mounted) {
      setState(() => _coachLedDayId = dayId);
    }
  }

  /// "End workout": closes the live marker for this client. Set logs and
  /// saved workouts are never deleted. With unsaved sets, offers to save
  /// first.
  Future<void> _endWorkout() async {
    if (_ending) return;
    final hasSets = _hasDraftSets() && !_saved;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text("End this workout?"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text("Anything already logged stays saved."),
            const SizedBox(height: 14),
            SwipeToConfirmSlider(
              label: hasSets ? "Save & end" : "End workout",
              successLabel: "Ended",
              onConfirmed: () => Navigator.pop(ctx, hasSets ? "save" : "end"),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text("Cancel")),
          if (hasSets)
            TextButton(onPressed: () => Navigator.pop(ctx, "end"), child: const Text("End without saving")),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == "save") {
      final prog = _currentProgram();
      final day = _currentDay();
      if (prog != null && day != null) await _saveSession(prog, day);
      // A failed save keeps the session open (and says so).
      if (!mounted || !_saved) return;
    }
    setState(() => _ending = true);
    _pendingLiveDayId = null;
    await LiveActivity.closeAllDays(widget.client.id);
    LiveActivity.changed();
    if (!mounted) return;
    if (choice == "end") {
      _detachLive();
      unawaited(widget._store.flush());
    }
    setState(() {
      _ending = false;
      _liveDays = {};
      _coachLedDayId = null;
      if (choice == "end") _sessionStarted = false;
    });
    _writePlace();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text("Workout ended.")),
    );
    widget.onEnded?.call();
  }

  // Mutating _sessionData alone doesn't tell this State to rebuild — the
  // Save button's `if (_sessionData.isNotEmpty)` check below only
  // re-evaluates on a real setState. ExerciseSetGrid already calls its
  // own local setState per keystroke (to redraw its own hit/PR
  // highlighting), but that only rebuilds itself, not this parent.
  SetDraft? _draftFor(ExercisePrescription exercise, int setNum) {
    return _sessionData["${exercise.id}__$setNum"] ??
        _sessionData["${exercise.exerciseId}__$setNum"] ??
        _sessionData["${exercise.name}__$setNum"];
  }

  ExercisePrescription? _exerciseNamed(String exerciseName) {
    final day = _currentDay();
    if (day == null) return null;
    for (final raw in day.exercises) {
      final shown = _shown(raw);
      if (shown.name == exerciseName || shown.id == exerciseName || shown.exerciseId == exerciseName) {
        return shown;
      }
    }
    return null;
  }

  void _onSetChange(
    String exerciseName,
    int setNum,
    String field,
    Object? value,
  ) {
    final exercise = _exerciseNamed(exerciseName);
    final day = _currentDay();
    var loggedIndex = _focusIndex;
    if (day != null) {
      for (var i = 0; i < day.exercises.length; i++) {
        final shown = _shown(day.exercises[i]);
        if (shown.name == exerciseName ||
            shown.id == exerciseName ||
            shown.exerciseId == exerciseName) {
          loggedIndex = i;
          break;
        }
      }
    }
    setState(() {
      _focusIndex = loggedIndex;
      final keys = <String>{
        "${exerciseName}__$setNum",
        if (exercise != null) "${exercise.id}__$setNum",
        if (exercise?.exerciseId != null && exercise!.exerciseId!.isNotEmpty)
          "${exercise.exerciseId}__$setNum",
      };
      SetDraft? draft;
      for (final key in keys) {
        draft = _sessionData[key] ?? draft;
      }
      draft ??= SetDraft();
      if (field == "reps") draft.reps = value as int?;
      if (field == "weight") {
        draft.weight = preservedCompletedWeight(
          incoming: value as double?,
          previous: draft.weight,
        );
      }
      if (field == "time") draft.time = value as String?;
      if (field == "distance") draft.distance = value as String?;
      for (final key in keys) {
        _sessionData[key] = draft;
      }
    });
    _writePlace();
    // Shared with the other side right away (queued if offline).
    if (field == "reps" || field == "weight") {
      _live?.setField(exercise?.id ?? exerciseName, setNum, field, value);
    }
    // Logging a set is what marks the client as working out now.
    _markLiveOnFirstSet();
    if (exercise != null) _maybeStartRest(exercise, setNum);
    if (widget.loggedBy == "client" && exercise != null) {
      _considerCompletedPr(exercise, setNum);
    }
  }

  void _maybeStartRest(ExercisePrescription exercise, int setNum) {
    final draft = _draftFor(exercise, setNum);
    final kind = exerciseLogKind(exercise);
    if (!setIsValidCompletion(
      kind: kind,
      reps: draft?.reps,
      weight: draft?.weight,
      time: draft?.time,
      distance: draft?.distance,
      roundsCompleted: exercise.rounds,
    )) {
      return;
    }
    final seconds = parseRestSeconds(exercise.rest);
    if (seconds == null) return;
    setState(() {
      _restSecondsLeft = seconds;
      _restEpoch++;
    });
  }

  void _considerCompletedPr(ExercisePrescription exercise, int setNum) {
    final draft = _draftFor(exercise, setNum);
    final kind = exerciseLogKind(exercise);
    if (!setIsValidCompletion(
      kind: kind,
      reps: draft?.reps,
      weight: draft?.weight,
      time: draft?.time,
      distance: draft?.distance,
    )) {
      return;
    }
    final weight = draft?.weight;
    final best = bestLoggedWeightNamed(widget.client.workoutLogs, exercise.name);
    final foreground = WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    PrBus.instance.consider(
      exercise: exercise.name,
      setNum: setNum,
      weight: weight,
      previousBest: best,
      appInForeground: foreground,
    );
    // record_breaker is a coach-awarded badge. A typed or completed PR
    // never grants it by itself.
  }

  bool _showsPr(String exerciseName, int setNum) {
    final exercise = _exerciseNamed(exerciseName);
    final draft = exercise == null
        ? _sessionData["${exerciseName}__$setNum"]
        : _draftFor(exercise, setNum);
    if (exercise != null &&
        !setIsValidCompletion(
          kind: exerciseLogKind(exercise),
          reps: draft?.reps,
          weight: draft?.weight,
          time: draft?.time,
          distance: draft?.distance,
        )) {
      return false;
    }
    return weightIsPersonalRecord(
      previousBest: bestLoggedWeightNamed(widget.client.workoutLogs, exerciseName),
      weight: draft?.weight,
    );
  }

  ExercisePrescription _shown(ExercisePrescription ex) {
    final swap = _swaps[ex.id];
    if (swap == null) return ex;
    final swapped = ex.copyWith(
      name: swap.name,
      exerciseId: swap.id,
      setExerciseId: true,
      group: swap.primaryMuscle,
      setGroup: true,
      swappedIn: true,
    );
    if (_cueLocked.contains(ex.id)) return swapped;
    return withGeneratedRationale(swapped, _liveRationale[ex.id]);
  }

  bool _coachHoldsCue(List<ProgramDay> days, String dayId, String prescriptionId) {
    for (final day in days) {
      if (day.id != dayId) continue;
      for (final exercise in day.exercises) {
        if (exercise.id == prescriptionId && exercise.rationaleByCoach) return true;
      }
    }
    return false;
  }

  bool _copyHoldsCue(ClientProgramCopy copy, String dayId, String prescriptionId) {
    if (_coachHoldsCue(copy.programDays, dayId, prescriptionId)) return true;
    for (final program in copy.savedPrograms) {
      if (_coachHoldsCue(program.programDays, dayId, prescriptionId)) return true;
    }
    return false;
  }

  void _persistCue(String exerciseId, ClientProgramCopy copy) {
    setState(() {
      _cueLocked.add(exerciseId);
      _rationalePending.remove(exerciseId);
      _liveRationale.remove(exerciseId);
      if (copy.changed) _adopted = copy;
    });
    if (copy.changed) _persistSwap(copy);
  }

  /// The swap stays on this workout and is written into the client's own
  /// program. The new sentence is kept on the row the coach is looking at.
  void _swapExercise(ExercisePrescription ex, ExerciseDef replacement, ProgramDay day, SavedProgram prog) {
    final adopted = adoptSwappedExercise(
      savedPrograms: _adopted?.savedPrograms ?? widget.client.savedPrograms,
      programDays: _adopted?.programDays ?? widget.client.programDays,
      programId: prog.id,
      dayId: day.id,
      prescriptionId: ex.id,
      name: replacement.name,
      exerciseId: replacement.id,
      group: replacement.primaryMuscle,
    );
    if (widget.loggedBy == "client") {
      setState(() {
        _swapFrom.putIfAbsent(ex.id, () => ex.name);
        _swaps[ex.id] = replacement;
        if (adopted.changed) _adopted = adopted;
      });
      if (adopted.changed) _persistSwap(adopted);
      return;
    }
    setState(() {
      _swapFrom.putIfAbsent(ex.id, () => ex.name);
      _swaps[ex.id] = replacement;
      _liveRationale.remove(ex.id);
      if (adopted.changed) {
        _adopted = adopted;
        _cueLocked.remove(ex.id);
      }
    });
    if (adopted.changed) _persistSwap(adopted);
    if (_copyHoldsCue(adopted, day.id, ex.id)) return;
    _rationales.schedule(
      key: ex.id,
      request: RationaleAsk(
        clientId: widget.client.id,
        dayId: day.id,
        dayTitle: day.title,
        exerciseId: replacement.id,
        exerciseName: replacement.name,
        muscle: replacement.primaryMuscle,
        neighbors: [
          for (final other in day.exercises)
            if (other.id != ex.id) other.name,
        ],
      ),
      onPending: () {
        if (!mounted) return;
        setState(() => _rationalePending.add(ex.id));
      },
      onSentence: (sentence) {
        if (!mounted) return;
        final stillThisSwap = _swaps[ex.id]?.id == replacement.id;
        setState(() {
          _rationalePending.remove(ex.id);
          if (sentence != null && stillThisSwap && !_cueLocked.contains(ex.id)) {
            _liveRationale[ex.id] = sentence;
          }
        });
      },
    );
  }

  void _persistSwap(ClientProgramCopy adopted) {
    final save = widget.onAdoptSwap;
    if (save == null) return;
    unawaited(() async {
      try {
        await save(adopted);
      } catch (_) {
        if (!mounted) return;
        final whose = widget.loggedBy == "client" ? "your" : "their";
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Couldn't update $whose program. This exercise stays for this workout.")),
        );
      }
    }());
  }

  Future<void> _saveSession(SavedProgram prog, ProgramDay day) async {
    final exercises = day.exercises.map((raw) {
      final ex = _shown(raw);
      final sets = List.generate(ex.sets > 0 ? ex.sets : 3, (i) {
        final setNum = i + 1;
        final d = _draftFor(ex, setNum);
        final kind = exerciseLogKind(ex);
        final previous = _previousCompletedWeight(ex, setNum);
        final weight = preservedCompletedWeight(incoming: d?.weight, previous: previous);
        return LoggedSet(
          setNum: setNum,
          targetReps: ex.reps,
          completedReps: d?.reps,
          completedWeight: weight,
          completedTime: d?.time,
          completedDistance: d?.distance,
          completed: setIsValidCompletion(
            kind: kind,
            reps: d?.reps,
            weight: weight,
            time: d?.time,
            distance: d?.distance,
            roundsCompleted: ex.rounds,
          ),
        );
      });
      final catalogId = ex.exerciseId?.trim() ?? "";
      return LoggedExercise(
        name: ex.name,
        exerciseId: catalogId.isEmpty ? null : catalogId,
        sets: sets,
      );
    }).toList();

    final entry = WorkoutLogEntry(
      // One live session = one saved entry. Coach and client may both press
      // Save; the same id means the second save replaces the first instead of
      // logging the workout twice.
      id: _attemptId.isNotEmpty
          ? _attemptId
          : DateTime.now().microsecondsSinceEpoch.toString(),
      date: isoToday(),
      programId: prog.id,
      programName: prog.name,
      dayId: day.id,
      dayTitle: day.title,
      loggedAt: DateTime.now().toIso8601String(),
      exercises: exercises,
      loggedBy: widget.loggedBy,
      loggedByName: widget.loggedByName,
      durationMin: loggedDurationMinutes(_openedAt),
      swaps: [
        for (final raw in day.exercises)
          if (_swaps[raw.id] case final swap?)
            if ((_swapFrom[raw.id] ?? raw.name) != swap.name)
              LoggedSwap(
                fromName: _swapFrom[raw.id] ?? raw.name,
                toName: swap.name,
                muscle: swap.primaryMuscle,
              ),
      ],
    );

    setState(() {
      _saving = true;
      _saveFailed = false;
    });
    try {
      await widget.onSave(entry);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveFailed = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              "Couldn't save — check your connection and try again.",
              style: TextStyle(color: AppColors.statusYellow),
            ),
          ),
        );
      }
      return;
    }
    // The workout is done — it stops showing as "working out now".
    unawaited(LiveActivity.end(widget.client.id, isoToday(), dayId: day.id));
    if (!mounted) return;
    _detachLive();
    final progId = prog.id;
    widget._store.dropAttempt(
      sessionId: widget.sessionId,
      clientId: widget.client.id,
      programId: progId,
      dayId: day.id,
      attemptId: _attemptId,
    );
    WorkoutAttemptStore.instance.clear(
      clientId: widget.client.id,
      programId: progId,
      dayId: day.id,
      sessionId: widget.sessionId,
    );
    setState(() {
      _saving = false;
      _saveFailed = false;
      _sessionData.clear();
      _finished = entry;
      _saved = true;
      _sessionStarted = false;
      _swaps.clear();
      _swapFrom.clear();
      _attemptId = "";
      _restSecondsLeft = null;
    });
    _writePlace();
  }

  double? _previousCompletedWeight(ExercisePrescription exercise, int setNum) {
    final last = getLastSetData(widget.client, exercise.name, setNum, _dayId);
    return last.weight > 0 ? last.weight : null;
  }

  @override
  Widget build(BuildContext context) {
    final client = widget.client;
    final programs = widget.offerBoxingTimer
        ? programsForCoachSession(client)
        : client.savedPrograms.where((p) => p.status == "active").toList();

    if (programs.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(18),
        child: HintBox(text: widget.emptyProgramText),
      );
    }

    final prog = programs.firstWhere(
      (p) => p.id == _selectedProgId,
      orElse: () => programs.first,
    );
    final days = prog.programDays;
    final activeDay = days.firstWhere(
      (d) => d.id == _dayId,
      orElse: () =>
          days.isNotEmpty ? days.first : const ProgramDay(id: "", title: ""),
    );

    if (_saved) {
      return LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _saved = false),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const SizedBox(height: 20),
              const Text("\u{1F4AA}", style: TextStyle(fontSize: 44)),
              const SizedBox(height: 10),
              Text(
                "Session logged!",
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AppColors.txt),
              ),
              if (_sharedLogs.isNotEmpty) ...[
                const SizedBox(height: 16),
                for (final saved in _sharedLogs) ...[
                  _ClientRoundSummary(name: saved.name, entry: saved.entry),
                  const SizedBox(height: 12),
                ],
              ] else if (_finished != null && workoutLogIsBoxing(_finished!)) ...[
                const SizedBox(height: 16),
                _ClientRoundSummary(name: _timerFirstName(), entry: _finished!),
              ] else if (_finished != null) ...[
                const SizedBox(height: 16),
                _SummaryBlock(session: _finished!, earlier: widget.client.workoutLogs),
              ],
              const SizedBox(height: 20),
              BtnGold(
                onPressed: () => setState(() {
                  _saved = false;
                  _sharedLogs = const [];
                }),
                full: true,
                child: const Text("Back to Days"),
              ),
              if (widget.loggedBy == "client" && _finished != null) ...[
                const SizedBox(height: 16),
                SessionShareButton(log: _finished!),
              ],
              if (widget.loggedBy == "client") ...[
                const SizedBox(height: 12),
                const ResultsShareButton(),
              ],
            ],
          ),
        ),
      );
    }

    return LocalBackScope(
      isOpen: _sessionStarted,
      onBack: () { _leaveDay(); },
      // In Full view the Beep bar is pinned over the scrolling content, so
      // a client part-way down a long day can still reach their coach
      // without scrolling back to the top.
      child: Stack(
        children: [
      SingleChildScrollView(
      key: ValueKey("workout-scroll-${widget.client.id}"),
      controller: _placeScroll,
      primary: false,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget._showBeepBar && _fullView)
            const SizedBox(height: 148),
          if (programs.length > 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
              child: SizedBox(
                height: 34,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: programs.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (context, i) {
                    final p = programs[i];
                    final on = p.id == prog.id;
                    return _Chip(
                      label: p.name,
                      selected: on,
                      onTap: () {
                        _detachLive();
                        setState(() {
                          _selectedProgId = p.id;
                          _dayId = null;
                          _sessionStarted = false;
                          _sessionData.clear();
                          _focusIndex = 0;
                        });
                        _writePlace();
                        _scrollPlaceToTop();
                      },
                    );
                  },
                ),
              ),
            ),
          if (!_sessionStarted) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
              child: Builder(
                builder: (context) {
                  final cycleCompleted = getCurrentCycleCompletedDays(
                    client,
                    days,
                  );
                  final committedN = committedDayTotal(days);
                  final counted = days.where((d) => d.suggested && d.countsTowardFive).toList();
                  final extras = days.where((d) => d.suggested && !d.countsTowardFive).toList();
                  final ordered = [
                    ...days.where((d) => !d.suggested),
                    ...counted,
                    ...extras,
                  ];
                  final firstCountedId = counted.isEmpty ? null : counted.first.id;
                  final firstExtraId = extras.isEmpty ? null : extras.first.id;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                prog.name,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 16,
                                ),
                              ),
                            ),
                            const WeightLoggingGearButton(),
                          ],
                        ),
                      ),
                      if (days.isEmpty)
                        const HintBox(text: "No days in this program yet."),
                      if (_liveDays.isNotEmpty && days.any((d) => _liveDays.contains(d.id)))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: AppCard(
                            child: Row(
                              children: [
                                Icon(LucideIcons.radio, size: 16, color: AppColors.grn),
                                const SizedBox(width: 10),
                                const Expanded(
                                  child: Text(
                                    "A workout is being logged right now.",
                                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                                  ),
                                ),
                                TextButton(
                                  onPressed: () {
                                    final id = _preferredLiveDay(days);
                                    if (id != null) _startDay(id);
                                  },
                                  child: const Text("Follow live"),
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (showSuggestedMeter(
                        committed: committedN,
                        hasSuggestedDays: counted.isNotEmpty || extras.isNotEmpty,
                        hardStop: prog.suggestionsHidden,
                      ))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: SuggestedDaysMeter(
                            committed: committedN,
                            suggested: counted.length,
                            hasSuggestedDays: counted.isNotEmpty || extras.isNotEmpty,
                            hardStop: prog.suggestionsHidden,
                            goalPhrase: prog.goalPhrase,
                          ),
                        ),
                      // Committed days first, then the suggested gym days,
                      // then any light extra that does not fill the meter.
                      ...ordered.map((d) {
                        final completed = cycleCompleted.contains(d.id);
                        final exCount = d.exercises.length;
                        final startHere = d.suggested && d.countsTowardFive && (d.startHere || d.id == firstCountedId);
                        final effort = suggestedEffortLine(d);
                        return StaggerIn(
                          index: days.indexOf(d).clamp(0, 12),
                          child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (d.id == firstExtraId)
                              Padding(
                                padding: const EdgeInsets.only(top: 6, bottom: 10),
                                child: Text(
                                  "Optional extras",
                                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: AppColors.txt),
                                ),
                              ),
                            AppCard(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: Text(
                                            d.title,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 15,
                                            ),
                                          ),
                                        ),
                                        if (d.suggested) ...[
                                          const SizedBox(width: 6),
                                          const Tag(text: "Suggested"),
                                        ],
                                        if (startHere) ...[
                                          const SizedBox(width: 6),
                                          const Tag(text: "Start here", gold: true),
                                        ],
                                        if (_liveDays.contains(d.id)) ...[
                                          const SizedBox(width: 6),
                                          const Tag(text: "Live now"),
                                        ],
                                        if (completed) ...[
                                          const SizedBox(width: 6),
                                          Icon(
                                            LucideIcons.check,
                                            size: 14,
                                            color: AppColors.grn,
                                          ),
                                        ],
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      d.boxing == null
                                          ? "$exCount exercise${exCount != 1 ? 's' : ''}"
                                          : "Boxing · ${d.boxing!.totalRounds} rounds · $exCount item${exCount == 1 ? '' : 's'}",
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: AppColors.mute,
                                      ),
                                    ),
                                    if (effort != null)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(
                                          effort,
                                          style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.3),
                                        ),
                                      ),
                                    if (d.rationale != null)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(
                                          d.rationale!,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: AppColors.mute,
                                            height: 1.4,
                                            fontStyle: FontStyle.italic,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              ElevatedButton(
                                onPressed: () {
                                  if (widget.offerBoxingTimer && d.boxing != null) {
                                    _openBoxingTimer(d, prog);
                                    return;
                                  }
                                  _startDay(d.id);
                                },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.gold,
                                  foregroundColor: AppColors.onGold,
                                  elevation: 0,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 9,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                                child: Text(
                                  d.suggested
                                      ? "Start"
                                      : (widget.offerBoxingTimer && d.boxing != null ? "Start timer" : "Start workout"),
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                            ),
                          ],
                        ),
                        );
                      }),
                      if (!prog.suggestionsHidden && (prog.stepsNote ?? "").isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            prog.stepsNote!,
                            style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.4),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ] else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      TextButton.icon(
                        onPressed: () { _leaveDay(); },
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.mute,
                          padding: EdgeInsets.zero,
                        ),
                        icon: const Icon(LucideIcons.chevronLeft, size: 15),
                        label: const Text(
                          "Days",
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          activeDay.title,
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                            color: AppColors.txt,
                          ),
                        ),
                      ),
                    ],
                  ),
                  // Always reachable, even before a set is logged, so a
                  // workout can be closed without saving anything.
                  // The view switch fills the empty left side of this row
                  // (client and coach share this logger). The buttons stay
                  // side by side and scale down so End workout keeps the
                  // right edge on a narrow phone.
                  if (widget.liveSync && client.id.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          if (activeDay.exercises.isNotEmpty) ...[
                            Expanded(child: _workoutViewToggle(compact: true)),
                            const SizedBox(width: 8),
                          ] else
                            const Spacer(),
                          TextButton.icon(
                            onPressed: _ending ? null : () { _endWorkout(); },
                            style: TextButton.styleFrom(
                              foregroundColor: kWorkoutGoldHint,
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: const Icon(LucideIcons.square, size: 13),
                            label: const Text(
                              "End workout",
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (days.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(top: 4, bottom: 14),
                      child: Builder(
                        builder: (context) {
                          final cycleCompleted = getCurrentCycleCompletedDays(
                            client,
                            days,
                          );
                          return SizedBox(
                            height: 34,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: days.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 6),
                              itemBuilder: (context, i) {
                                final d = days[i];
                                return _Chip(
                                  label: d.title,
                                  selected: activeDay.id == d.id,
                                  trailingCheck: cycleCompleted.contains(d.id),
                                  onTap: () {
                                    _startDay(d.id, announce: false);
                                  },
                                );
                              },
                            ),
                          );
                        },
                      ),
                    ),
                  if (_live != null)
                    LiveSyncBanner(
                      otherParty: widget.loggedBy == "client" ? "your coach" : "your client",
                      saving: _saving,
                      saved: _saved,
                      failed: _saveFailed,
                    ),
                  if (_saving || _saveFailed || _saved)
                    WorkoutSaveStatusLine(saving: _saving, saved: _saved, failed: _saveFailed),
                  if (_restSecondsLeft != null)
                    RestCountdownBanner(
                      key: ValueKey("rest-$_restEpoch"),
                      seconds: _restSecondsLeft!,
                      onSkip: () => setState(() => _restSecondsLeft = null),
                      onFinished: () {},
                    ),
                  // One line on a phone. A Wrap dropped the last key onto a
                  // second line at 390 wide. Scale down only when the row
                  // is wider than the screen, so a wide layout stays full size.
                  // Shared by the client logger and the coach logger.
                  FittedBox(
                    key: const Key("weight-legend"),
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _LegendDot(
                          color: AppColors.grn,
                          label: "Hit target reps",
                        ),
                        const SizedBox(width: 10),
                        _LegendDot(color: AppColors.statusGreen, label: "Weight PR"),
                        const SizedBox(width: 10),
                        _LegendDot(color: AppColors.mute, label: "Same weight"),
                        const SizedBox(width: 10),
                        _LegendDot(
                          color: AppColors.danger,
                          label: "Weight dropped",
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  // A logger with no live End workout row (demos, and a
                  // client id that was never set) still gets both layouts,
                  // full width under the legend. The live row above owns
                  // the switch whenever End workout is on screen.
                  if (activeDay.exercises.isNotEmpty &&
                      !(widget.liveSync && client.id.isNotEmpty))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _workoutViewToggle(compact: false),
                    ),
                  // In the focused view the bar sits in the flow above the
                  // exercise. In Full view it is pinned instead (see the
                  // Stack below), so it must not also appear here.
                  if (widget._showBeepBar && !_fullView)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: widget.beepBarBuilder!(
                        [for (final e in activeDay.exercises) e.name],
                        _focusIndex,
                        false,
                      ),
                    ),
                  AnimatedSwitcher(
                    duration: motionDurationOf(context, motionLuxury),
                    switchInCurve: motionLuxuryCurve,
                    switchOutCurve: motionLuxuryCurve,
                    layoutBuilder: (currentChild, previousChildren) {
                      return Stack(
                        alignment: Alignment.topCenter,
                        children: [
                          ...previousChildren,
                          ?currentChild,
                        ],
                      );
                    },
                    transitionBuilder: (child, animation) {
                      final slide = Tween<Offset>(
                        begin: const Offset(0, 0.018),
                        end: Offset.zero,
                      ).animate(CurvedAnimation(parent: animation, curve: motionLuxuryCurve));
                      return FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: slide,
                          child: IgnorePointer(
                            ignoring: animation.status == AnimationStatus.reverse,
                            child: child,
                          ),
                        ),
                      );
                    },
                    child: _fullView
                        ? KeyedSubtree(
                            key: const ValueKey("workout-mode-full"),
                            child: WorkoutFullList(
                              exercises: activeDay.exercises,
                              shownOf: _shown,
                              sessionData: _sessionData,
                              currentIndex: activeDay.exercises.isEmpty
                                  ? 0
                                  : _focusIndex.clamp(0, activeDay.exercises.length - 1),
                              onOpenExercise: _openExerciseFromFullList,
                            ),
                          )
                        : KeyedSubtree(
                            key: const ValueKey("workout-mode-one"),
                            child: _singleExerciseView(
                              activeDay: activeDay,
                              prog: prog,
                              client: client,
                            ),
                          ),
                  ),
                  if (_sessionData.isNotEmpty)
                    SwipeToConfirmSlider(
                      label: "Save session log",
                      successLabel: "Saved",
                      enabled: !_saving,
                      busy: _saving,
                      onConfirmed: _saving
                          ? null
                          : () => _saveSession(prog, activeDay),
                    ),
                ],
              ),
            ),
          ],
          // Last in the scroll view, so the citations sit under the whole
          // program rather than interrupting it.
          if (widget.footer != null) widget.footer!,
        ],
      ),
      ),
          if (widget._showBeepBar && _fullView)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                color: AppColors.bg,
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 8),
                child: widget.beepBarBuilder!(
                  [for (final e in activeDay.exercises) e.name],
                  _focusIndex,
                  true,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.trailingCheck = false,
  });
  final String label;
  final bool selected;
  final bool trailingCheck;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TapHighlight(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: AppColors.card,
          border: Border.all(color: selected ? kWorkoutGoldHint : AppColors.line),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: selected ? AppColors.txt : AppColors.mute,
              ),
            ),
            if (trailingCheck) ...[
              const SizedBox(width: 5),
              Icon(LucideIcons.check, size: 13, color: selected ? kWorkoutGoldHint : AppColors.txt),
            ],
          ],
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 3),
        Text(
          label,
          style: TextStyle(fontSize: 10, color: AppColors.mute),
        ),
      ],
    );
  }
}


class _SavedClientLog {
  const _SavedClientLog(this.name, this.entry);
  final String name;
  final WorkoutLogEntry entry;
}

class _ClientRoundSummary extends StatelessWidget {
  const _ClientRoundSummary({required this.name, required this.entry});

  final String name;
  final WorkoutLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final lines = boxingRoundLines(entry);
    final cards = workoutHistory(ClientRecord(
      id: "summary",
      savedPrograms: const [],
      workoutLogs: [entry],
    ));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (name.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(name, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.txt)),
          ),
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(line, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.txt)),
          ),
        const SizedBox(height: 8),
        const SectionLabel("Logged sessions"),
        const SizedBox(height: 8),
        WorkoutHistoryList(cards: cards),
      ],
    );
  }
}

class _SummaryBlock extends StatelessWidget {
  const _SummaryBlock({required this.session, required this.earlier});

  final WorkoutLogEntry session;
  final List<WorkoutLogEntry> earlier;

  @override
  Widget build(BuildContext context) {
    final summary = workoutSummary(
      session: session,
      earlierLogs: earlier.where((log) => log.id != session.id).toList(),
    );
    final volume = summary.volume % 1 == 0 ? summary.volume.toInt().toString() : summary.volume.toStringAsFixed(1);
    final prs = summary.prs.isEmpty ? "No PRs this session" : "PRs: ${summary.prs.join(", ")}";
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text("Volume: $volume lb", style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 6),
          Text(prs, style: TextStyle(color: AppColors.txt, fontSize: 13, height: 1.35)),
          const SizedBox(height: 6),
          Text(
            summary.streakDays == 1 ? "Streak: 1 day" : "Streak: ${summary.streakDays} days",
            style: TextStyle(color: AppColors.mute, fontSize: 13),
          ),
        ],
      ),
    );
  }
}
