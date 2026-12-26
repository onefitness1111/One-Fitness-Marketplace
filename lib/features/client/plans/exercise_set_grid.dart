import "dart:async";

import "../../../core/programs/exercise_rationale.dart";
import "../../../core/programs/exchange_exercise.dart";
import "../../../core/programs/program_edit.dart";
import "../../../core/programs/rationale_queue.dart";
import "../../../core/widgets/app_buttons.dart";
import "../../../core/widgets/sync_controller_text.dart";
import "../../../core/widgets/tap_highlight.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "package:shared_preferences/shared_preferences.dart";
import "../../../core/live_log/live_log_store.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/program_utils.dart";
import "../../../core/utils/weight_logging_prefs.dart";
import "../../../core/utils/weight_suggestion.dart";
import "../../../core/utils/workout_logging.dart";
import "load_breakdown_sheet.dart";
import "../../../core/widgets/exercise_video.dart";
import "../../../core/widgets/slide_to_confirm_tile.dart";
import "../../trainer/programs/exercise_picker_sheet.dart";
import "../../../data/models/client_record.dart";
import "../../../data/models/workout_log.dart";
import "../../../data/models/exercise_def.dart";
import "../../../data/models/exercise_prescription.dart";
import "../../../data/models/program_day.dart";
import "../../../data/models/saved_program.dart";
import "../../../data/providers/platform_settings_provider.dart";
import "../../../data/providers/trainer_providers.dart";
import "../log_progress/line_chart_painter.dart";

/// One set's live (unsaved) input while a session is in progress.
class SetDraft {
  SetDraft({this.reps, this.weight, this.time, this.distance});
  int? reps;
  double? weight;
  String? time;
  String? distance;
}

/// Mirrors ExerciseSetGrid.jsx, trimmed to the interactive logging grid
/// (name/unilateral tag, prescribed weight/time/distance/rest, notes, and
/// the sets-as-columns grid). The exercise library's own cue text stays in
/// the library. The line under the name is this exercise's note.
///
/// The left row labels stay pinned. Set columns size themselves from the
/// width [LayoutBuilder] reports, so 1–4 sets fit a phone without clipping
/// and 5+ sets scroll beside those labels. Both sides share explicit row
/// heights so a PR badge above a weight box cannot drift the labels.
class ExerciseSetGrid extends StatefulWidget {
  const ExerciseSetGrid({
    super.key,
    required this.exercise,
    required this.client,
    required this.sessionData,
    required this.onSetChange,
    required this.dayId,
    this.syncTick = 0,
    this.logStore,
    this.sessionId = "",
    this.clientId = "",
    this.coachLed = false,
    this.onSwap,
    this.showSwipeHint = false,
    this.showsPr,
    this.rationalePending = false,
    this.programId,
    this.dayIdForStore,
    this.attemptId = "",
    this.savedPrograms,
    this.liveDays,
    this.onSaveCue,
  });

  /// Replaces this exercise in the client's own program.
  final void Function(ExerciseDef replacement)? onSwap;

  /// The first exercise in a workout shows the swipe hint once.
  final bool showSwipeHint;

  final ExercisePrescription exercise;
  final ClientRecord client;
  final Map<String, SetDraft> sessionData;
  final void Function(String exerciseName, int setNum, String field, Object? value) onSetChange;
  final String? dayId;

  /// Where every keystroke is saved, keyed by session, client, exercise and set.
  final LiveLogStore? logStore;
  final String sessionId;
  final String clientId;

  String get logExerciseId {
    final catalogId = exercise.exerciseId;
    if (catalogId != null && catalogId.isNotEmpty) return catalogId;
    return exercise.id;
  }

  /// Bumped by the parent when the shared live log changed from another
  /// device, so the boxes redraw with what the coach (or client) just entered.
  final int syncTick;

  /// A coach logging for the client sees a short note. The client logging
  /// their own session sees the same suggestion written out.
  final bool coachLed;

  /// True when this set's entered weight is a personal record. Client only.
  final bool Function(int setNum)? showsPr;

  /// A new sentence is being written for this movement. The coach's notes
  /// still show. The line itself stays blank until the sentence arrives.
  final bool rationalePending;

  /// The program on screen. The cue is written there when that program
  /// holds the row, and onto the live split when the split has it too.
  final String? programId;

  /// Program day used to scope the local draft. Distinct from [dayId],
  /// which last-weight lookup already uses.
  final String? dayIdForStore;

  /// Open workout attempt. Drafts from another attempt never appear here.
  final String attemptId;

  /// Programs and live days to write. When omitted, the client's own lists
  /// are used. The logger passes the copy it has already adopted so a cue
  /// edit does not drop a swap that has not landed on the record yet.
  final List<SavedProgram>? savedPrograms;
  final List<ProgramDay>? liveDays;

  /// Persists the edited cue. The logger saves it the same way it saves a
  /// swapped exercise.
  final void Function(ClientProgramCopy copy)? onSaveCue;

  @override
  State<ExerciseSetGrid> createState() => _ExerciseSetGridState();
}

class _ExerciseSetGridState extends State<ExerciseSetGrid> {
  final _setScroll = ScrollController();
  WeightLoggingPrefs _prefs = WeightLoggingStore.instance.prefs;
  LoadKind _loadKind = LoadKind.other;
  bool _controllersReady = false;
  late List<TextEditingController> _repsControllers;
  late List<TextEditingController> _weightControllers;
  late List<FocusNode> _repsFocus;
  late List<FocusNode> _weightFocus;
  bool _cueDraftOn = false;
  String _cueDraft = "";

  @override
  void initState() {
    super.initState();
    WeightLoggingStore.instance.addListener(_onWeightPrefs);
    WeightLoggingStore.instance.load();
    _buildControllers();
    _controllersReady = true;
  }

  void _onWeightPrefs() {
    if (!mounted) return;
    final next = WeightLoggingStore.instance.prefs;
    if (next == _prefs) return;
    _prefs = next;
    _refreshWeightDisplay();
    setState(() {});
  }

  void _refreshWeightDisplay() {
    if (!_controllersReady) return;
    for (var i = 0; i < _weightControllers.length; i++) {
      if (_weightFocus[i].hasFocus) continue;
      final stored = _canonicalStoredWeight(i + 1);
      final text = stored == null ? "" : _displayWeight(stored);
      if (_weightControllers[i].text != text) {
        syncControllerText(_weightControllers[i], text);
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = _kindFor(widget.exercise);
    if (next != _loadKind) {
      _loadKind = next;
      _refreshWeightDisplay();
    }
  }

  @override
  void didUpdateWidget(covariant ExerciseSetGrid old) {
    super.didUpdateWidget(old);
    final identityChanged = old.clientId != widget.clientId ||
        old.sessionId != widget.sessionId ||
        old.attemptId != widget.attemptId ||
        old.exercise.id != widget.exercise.id ||
        old.logExerciseId != widget.logExerciseId;
    if (identityChanged) {
      _cueDraftOn = false;
      FocusManager.instance.primaryFocus?.unfocus();
      for (final node in [..._repsFocus, ..._weightFocus]) {
        node.unfocus();
      }
      _disposeControllers();
      _loadKind = _kindFor(widget.exercise);
      _buildControllers();
    } else if (old.exercise.sets != widget.exercise.sets) {
      _disposeControllers();
      _buildControllers();
    } else if (old.syncTick != widget.syncTick) {
      _pullFromStore();
    }
    if (_cueDraftOn) {
      final incoming = widget.exercise.rationale?.trim() ?? "";
      if (widget.exercise.rationaleByCoach && incoming == _cueDraft.trim()) {
        _cueDraftOn = false;
      }
    }
  }

  ExercisePrescription get _cueExercise {
    if (!_cueDraftOn) return widget.exercise;
    return withCoachRationale(widget.exercise, _cueDraft);
  }

  String _stored(String field, int setNum) {
    final store = widget.logStore;
    if (store == null) return "";
    return store.raw(
          sessionId: widget.sessionId,
          clientId: widget.clientId,
          exerciseId: widget.logExerciseId,
          setIndex: setNum,
          field: field,
          programId: widget.attemptId.isEmpty ? "" : (widget.programId ?? ""),
          dayId: widget.attemptId.isEmpty ? "" : (widget.dayIdForStore ?? widget.dayId ?? ""),
          attemptId: widget.attemptId,
        ) ??
        "";
  }

  void _remember(String field, int setNum, String raw) {
    widget.logStore?.remember(
      sessionId: widget.sessionId,
      clientId: widget.clientId,
      exerciseId: widget.logExerciseId,
      setIndex: setNum,
      field: field,
      raw: raw,
      at: DateTime.now().toUtc(),
      programId: widget.attemptId.isEmpty ? "" : (widget.programId ?? ""),
      dayId: widget.attemptId.isEmpty ? "" : (widget.dayIdForStore ?? widget.dayId ?? ""),
      attemptId: widget.attemptId,
    );
  }

  /// Shows the saved text for this client and exercise. Never writes a
  /// shorter number over what is already in the box, and never touches a
  /// box the coach is typing in.
  void _pullFromStore() {
    final store = widget.logStore;
    if (store == null) return;
    for (var i = 0; i < _repsControllers.length; i++) {
      final setNum = i + 1;
      if (!_repsFocus[i].hasFocus) {
        final want = _stored("reps", setNum);
        if (want.isNotEmpty && _repsControllers[i].text != want) {
          syncControllerText(_repsControllers[i], want);
        }
      }
      if (!_weightFocus[i].hasFocus) {
        final stored = _canonicalFromRaw(_stored("weight", setNum));
        if (stored != null) {
          final want = _displayWeight(stored);
          if (_weightControllers[i].text != want) {
            syncControllerText(_weightControllers[i], want);
          }
        }
      }
    }
  }

  void _buildControllers() {
    final numSets = widget.exercise.sets > 0 ? widget.exercise.sets : 3;
    _repsControllers = List.generate(numSets, (i) {
      final saved = _stored("reps", i + 1);
      final draft = widget.sessionData["${widget.logExerciseId}__${i + 1}"] ??
          widget.sessionData["${widget.exercise.name}__${i + 1}"];
      return TextEditingController(text: saved.isNotEmpty ? saved : (draft?.reps?.toString() ?? ""));
    });
    _weightControllers = List.generate(numSets, (i) {
      final saved = _stored("weight", i + 1);
      final draft = widget.sessionData["${widget.logExerciseId}__${i + 1}"] ??
          widget.sessionData["${widget.exercise.name}__${i + 1}"];
      final stored = _canonicalFromRaw(saved) ?? draft?.weight;
      final fallback = stored == null ? "" : _displayWeight(stored);
      return TextEditingController(text: fallback);
    });
    _repsFocus = List.generate(numSets, (_) => FocusNode());
    _weightFocus = List.generate(numSets, (_) => FocusNode());
  }

  void _disposeControllers() {
    for (final c in _repsControllers) {
      c.dispose();
    }
    for (final c in _weightControllers) {
      c.dispose();
    }
    for (final f in [..._repsFocus, ..._weightFocus]) {
      f.dispose();
    }
  }

  @override
  void dispose() {
    WeightLoggingStore.instance.removeListener(_onWeightPrefs);
    _setScroll.dispose();
    _controllersReady = false;
    _disposeControllers();
    super.dispose();
  }

  List<String> _equipmentFor(ExercisePrescription exercise) {
    try {
      final catalog = ProviderScope.containerOf(context, listen: false).read(exerciseCatalogProvider);
      final matches = catalog.where((d) =>
          (exercise.exerciseId != null && d.id == exercise.exerciseId) ||
          (exercise.exerciseId == null && d.name.toLowerCase() == exercise.name.toLowerCase()));
      return matches.isEmpty ? const <String>[] : matches.first.equipment;
    } catch (_) {
      return const <String>[];
    }
  }

  LoadKind _kindFor(ExercisePrescription exercise) {
    return loadKindFor(
      equipment: _equipmentFor(exercise),
      name: exercise.name,
      laterality: exercise.laterality,
    );
  }

  double? _canonicalFromRaw(String raw) => liveLogWeight(raw);

  double? _canonicalStoredWeight(int setNum) {
    final saved = _canonicalFromRaw(_stored("weight", setNum));
    if (saved != null) return saved;
    final draft = widget.sessionData["${widget.logExerciseId}__$setNum"] ??
        widget.sessionData["${widget.exercise.name}__$setNum"];
    return draft?.weight;
  }

  String _displayWeight(double totalLbs) {
    return displayLoggedWeight(totalLbs: totalLbs, prefs: _prefs, kind: _loadKind);
  }

  double? _canonicalFromEntered(String raw) {
    final entered = liveLogWeight(raw);
    if (entered == null) return null;
    return enteredToCanonicalLbs(entered: entered, prefs: _prefs, kind: _loadKind);
  }

  String _canonicalRawFromEntered(String raw) {
    final canonical = _canonicalFromEntered(raw);
    if (canonical == null) return raw;
    return canonicalWeightRaw(canonical);
  }

  @override
  Widget build(BuildContext context) {
    final exercise = widget.exercise;
    _prefs = WeightLoggingStore.instance.prefs;
    _loadKind = _kindFor(exercise);
    final numSets = exercise.sets > 0 ? exercise.sets : 3;
    final sets = List.generate(numSets, (i) => i + 1);
    // Saved and last-session weights stay canonical pounds for everyone.
    const unit = "lbs";
    final inputLabel = weightInputLabel(prefs: _prefs, kind: _loadKind);

    return SlideToConfirmTile(
      right: SlideConfirmAction(
        label: "Same as last set",
        colorFor: sameSetSlideColor,
        onConfirmed: _repeatLastSet,
      ),
      left: widget.onSwap == null
          ? null
          : SlideConfirmAction(
              label: "Swap exercise",
              colorFor: swapSlideColor,
              onConfirmed: () => unawaited(_openSwap()),
            ),
      child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Consumer(builder: (context, ref, _) {
              final catalog = ref.watch(exerciseCatalogProvider);
              final matches = catalog.where((d) =>
                  (exercise.exerciseId != null && d.id == exercise.exerciseId) ||
                  (exercise.exerciseId == null && d.name.toLowerCase() == exercise.name.toLowerCase()));
              final photo = matches.isEmpty ? null : matches.first.photoPath;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: _EquipmentPicture(photoPath: photo),
              );
            }),
            Flexible(
              child: Text(exercise.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            ),
            if (exercise.laterality == "unilateral") ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  border: Border.all(color: AppColors.goldDim),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  "UNILATERAL",
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AppColors.gold, letterSpacing: 0.5),
                ),
              ),
            ],
          ],
        ),
        Consumer(builder: (context, ref, _) {
          final catalog = ref.watch(exerciseCatalogProvider);
          final matches = catalog.where((d) =>
              (exercise.exerciseId != null && d.id == exercise.exerciseId) ||
              (exercise.exerciseId == null && d.name.toLowerCase() == exercise.name.toLowerCase()));
          final equipment = matches.isEmpty ? const <String>[] : matches.first.equipment;
          final bump = suggestWeightIncrease(
            logs: widget.client.workoutLogs,
            exerciseName: exercise.name,
            targetReps: exercise.reps,
            targetWeight: parseTargetWeight(exercise.weight),
            kind: plateKindFor(equipment),
          );
          if (bump == null) return const SizedBox.shrink();
          final shown = displayLoggedWeight(totalLbs: bump, prefs: _prefs, kind: _loadKind);
          const unitWord = "lb";
          return Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              widget.coachLed ? "suggested $shown $unitWord" : "Try $shown $unitWord next time",
              style: TextStyle(
                fontSize: widget.coachLed ? 11 : 13,
                fontWeight: widget.coachLed ? FontWeight.w500 : FontWeight.w600,
                color: widget.coachLed ? AppColors.mute : AppColors.txt,
              ),
            ),
          );
        }),
        if (widget.coachLed)
          _LiftTrend(logs: widget.client.workoutLogs, exerciseName: exercise.name),
        if (widget.showSwipeHint && widget.onSwap != null) const _SwipeHint(),
        _PrescriptionFacts(
          exercise: exercise,
          weightLabel: _prescribedWeightLabel(exercise),
          onPlates: (pounds) => _showPlates(context, pounds),
        ),
        Consumer(builder: (context, ref, _) {
          final catalog = ref.watch(exerciseCatalogProvider);
          final canEdit = mayEditClientWorkouts(
            trainerAuth: ref.watch(trainerAuthProvider),
            coachCanEditClientWorkouts: ref.watch(platformSettingsProvider).coachCanEditClientWorkouts,
          );
          final noted = _cueExercise;
          final shown = shownExerciseNote(
            exercise: noted,
            peers: [
              for (final program in widget.client.savedPrograms)
                for (final day in program.programDays) ...day.exercises,
              for (final day in widget.client.programDays) ...day.exercises,
            ],
            catalog: [
              for (final item in catalog)
                ExerciseLabel(id: item.id, name: item.name, muscle: item.primaryMuscle),
            ],
          );
          final pending = widget.rationalePending && !_cueDraftOn && shown.rationale == null;
          final note = shown.rationale;
          final coachNote = shown.coachNote;
          final hasNote = note != null || pending || coachNote != null;
          if (!hasNote && !canEdit) return const SizedBox.shrink();
          final faint = AppColors.mute.withValues(alpha: 0.55);
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (hasNote) ...[
                  Text(
                    "CUES",
                    style: TextStyle(fontSize: 9.5, color: AppColors.gold, fontWeight: FontWeight.w800, letterSpacing: 1),
                  ),
                  const SizedBox(height: 2),
                ],
                if (note != null)
                  _CueLine(text: note, faint: faint, onEdit: canEdit ? () => _editCue(note) : null),
                if (pending)
                  _CueLine(text: "Writing a line…", faint: faint, onEdit: canEdit ? () => _editCue("") : null),
                if (coachNote != null)
                  Text(coachNote, style: TextStyle(fontSize: 12, color: AppColors.mute, fontStyle: FontStyle.italic)),
                if (canEdit && note == null && !pending)
                  _AddCuesButton(faint: faint, onTap: () => _editCue("")),
              ],
            ),
          );
        }),
        // The library's cue text stays in the library. The demo clip still
        // comes from the same catalogue entry. Coach notes on the catalogue
        // exercise are private and are not read here.
        Consumer(builder: (context, ref, _) {
          final catalog = ref.watch(exerciseCatalogProvider);
          final matches = catalog.where((d) =>
              (exercise.exerciseId != null && d.id == exercise.exerciseId) ||
              (exercise.exerciseId == null && d.name.toLowerCase() == exercise.name.toLowerCase()));
          final videoPath = matches.isEmpty ? "" : (matches.first.videoPath ?? "");
          if (videoPath.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: WatchDemoButton(title: exercise.name, videoPath: videoPath),
          );
        }),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, constraints) {
            final metrics = _SetGridMetrics.from(
              maxWidth: constraints.maxWidth,
              setCount: sets.length,
            );
            final anyPr = sets.any((n) => widget.showsPr?.call(n) ?? false);
            final weightRowHeight =
                _SetGridMetrics.setRowHeight + (anyPr ? _SetGridMetrics.prBadgeHeight : 0);
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  key: const Key("exercise-set-labels"),
                  width: metrics.labelColWidth,
                  child: Column(
                    children: [
                      const SizedBox(height: _SetGridMetrics.headerRowHeight),
                      _labelSlot("Target reps", _SetGridMetrics.setRowHeight),
                      _labelSlot("Reps Cmpl.", _SetGridMetrics.setRowHeight),
                      _labelSlot("Last Wt ($unit)", _SetGridMetrics.setRowHeight),
                      SizedBox(
                        height: weightRowHeight,
                        child: Column(
                          children: [
                            if (anyPr) const SizedBox(height: _SetGridMetrics.prBadgeHeight),
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: _RowLabel(inputLabel),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(width: metrics.labelToSetsGap),
                Expanded(
                  child: _setColumnsPane(
                    metrics: metrics,
                    sets: sets,
                    exercise: exercise,
                    anyPr: anyPr,
                    weightRowHeight: weightRowHeight,
                  ),
                ),
              ],
            );
          },
        ),
        if ((exercise.time ?? "").trim().isNotEmpty || (exercise.distance ?? "").trim().isNotEmpty)
          _LoggedMeasureRow(
            exercise: exercise,
            storedTime: _stored("time", 1),
            storedDistance: _stored("distance", 1),
            onChanged: (field, value) {
              _remember(field, 1, value);
              widget.onSetChange(exercise.name, 1, field, value);
            },
          ),
      ],
      ),
    );
  }

  /// The first set in this session with no reps yet.
  int? _nextOpenSet(int count) {
    final limit = count < _repsControllers.length ? count : _repsControllers.length;
    for (var i = 0; i < limit; i++) {
      if (liveLogReps(_repsControllers[i].text) == null) return i + 1;
    }
    return null;
  }

  void _writeSet(ExercisePrescription exercise, int setNum, {required int? reps, required double? weight}) {
    if (reps != null) {
      final text = "$reps";
      syncControllerText(_repsControllers[setNum - 1], text);
      _remember("reps", setNum, text);
      widget.onSetChange(exercise.name, setNum, "reps", reps);
    }
    if (weight != null && weight > 0) {
      final text = _displayWeight(weight);
      syncControllerText(_weightControllers[setNum - 1], text);
      _remember("weight", setNum, canonicalWeightRaw(weight));
      widget.onSetChange(exercise.name, setNum, "weight", weight);
    }
    setState(() {});
  }

  void _tell(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  /// One full swipe fills only the next empty set from the set before it.
  void _repeatLastSet() {
    final exercise = widget.exercise;
    final count = exercise.sets > 0 ? exercise.sets : 3;
    final next = _nextOpenSet(count);
    if (next == null) {
      _tell("All sets are logged.");
      return;
    }
    if (next == 1) {
      final last = lastTimeFor(
        widget.client.workoutLogs,
        exercise.name,
        1,
        exerciseId: exercise.swappedIn ? exercise.exerciseId : null,
      );
      if (last == null || last.reps == null) {
        _tell("Log your first set, then swipe to repeat it.");
        return;
      }
      _writeSet(exercise, 1, reps: last.reps, weight: last.weight);
      return;
    }
    final reps = liveLogReps(_repsControllers[next - 2].text);
    // The previous box may show canonical pounds after a reopen, or the
    // typed entry while it is still focused. Always copy the stored total.
    final weight = _canonicalStoredWeight(next - 1);
    if (reps == null) {
      _tell("Log your first set, then swipe to repeat it.");
      return;
    }
    _writeSet(exercise, next, reps: reps, weight: weight);
  }

  void _showPlates(BuildContext context, double? total) {
    showLoadBreakdownSheet(
      context,
      kind: _kindFor(widget.exercise),
      totalLbs: total,
      prefs: _prefs,
    );
  }

  String? _prescribedWeightLabel(ExercisePrescription exercise) {
    final raw = filledText(exercise.weight);
    if (raw == null) return null;
    final pounds = parseTargetWeight(raw);
    if (pounds == null) return "@ $raw lbs";
    final shown = _displayWeight(pounds);
    return "@ $shown lbs";
  }

  Future<void> _editCue(String current) async {
    final next = await _showExerciseCueSheet(context, initial: current);
    if (next == null || !mounted) return;
    final copy = adoptExerciseRationale(
      savedPrograms: widget.savedPrograms ?? widget.client.savedPrograms,
      programDays: widget.liveDays ?? widget.client.programDays,
      programId: widget.programId ?? "",
      dayId: widget.dayId ?? "",
      prescriptionId: widget.exercise.id,
      text: next,
    );
    setState(() {
      _cueDraftOn = true;
      _cueDraft = next.trim();
    });
    widget.onSaveCue?.call(copy);
  }

  Future<void> _openSwap() async {
    final catalog = ProviderScope.containerOf(context).read(exerciseCatalogProvider);
    final exercise = widget.exercise;
    final matches = catalog.where((d) =>
        (exercise.exerciseId != null && d.id == exercise.exerciseId) ||
        (exercise.exerciseId == null && d.name.toLowerCase() == exercise.name.toLowerCase()));
    final muscle = matches.isEmpty ? (exercise.group ?? "") : matches.first.primaryMuscle;
    final picked = await showExercisePickerSheet(
      context,
      initialMuscle: muscle.trim().isEmpty ? null : muscle,
      excludeId: exercise.exerciseId,
      excludeName: exercise.name,
      note: "This replaces the exercise in the program.",
    );
    if (picked == null || !mounted) return;
    widget.onSwap?.call(picked);
  }

  Widget _labelSlot(String text, double height) {
    return SizedBox(
      height: height,
      child: Align(
        alignment: Alignment.centerLeft,
        child: _RowLabel(text),
      ),
    );
  }

  Widget _setColumnsPane({
    required _SetGridMetrics metrics,
    required List<int> sets,
    required ExercisePrescription exercise,
    required bool anyPr,
    required double weightRowHeight,
  }) {
    final columns = _setColumns(
      metrics: metrics,
      sets: sets,
      exercise: exercise,
      anyPr: anyPr,
      weightRowHeight: weightRowHeight,
    );
    if (!metrics.scrollSets) {
      return Align(
        alignment: Alignment.centerLeft,
        child: columns,
      );
    }
    return Scrollbar(
      controller: _setScroll,
      interactive: true,
      thickness: 4,
      radius: const Radius.circular(2),
      child: ScrollConfiguration(
        behavior: const SlideUnderScrollBehavior(),
        child: SingleChildScrollView(
          key: const Key("exercise-set-columns-scroll"),
          controller: _setScroll,
          primary: false,
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.hardEdge,
          child: columns,
        ),
      ),
    );
  }

  /// Row-major so existing tests still see every reps field, then every
  /// weight field, in set order.
  Widget _setColumns({
    required _SetGridMetrics metrics,
    required List<int> sets,
    required ExercisePrescription exercise,
    required bool anyPr,
    required double weightRowHeight,
  }) {
    Widget row(double height, List<Widget> cells) {
      return SizedBox(
        height: height,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < cells.length; i++) ...[
              if (i > 0) SizedBox(width: metrics.columnGap),
              SizedBox(
                key: height == _SetGridMetrics.headerRowHeight ? Key("exercise-set-col-${sets[i]}") : null,
                width: metrics.setColWidth,
                height: height,
                child: cells[i],
              ),
            ],
          ],
        ),
      );
    }

    return Column(
      key: const Key("exercise-set-columns"),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        row(_SetGridMetrics.headerRowHeight, [
          for (final n in sets)
            Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  "SET $n",
                  key: Key("exercise-set-header-$n"),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: AppColors.mute,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ),
        ]),
        row(_SetGridMetrics.setRowHeight, [for (final n in sets) _targetRepsCell(exercise, n, metrics)]),
        row(_SetGridMetrics.setRowHeight, [for (final n in sets) _repsInputCell(exercise, n, metrics)]),
        row(_SetGridMetrics.setRowHeight, [for (final n in sets) _lastWeightCell(exercise, n, metrics)]),
        row(weightRowHeight, [
          for (final n in sets) _weightInputCell(exercise, n, metrics, anyPr: anyPr),
        ]),
      ],
    );
  }

  Widget _cellWrap(Widget child) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2.5),
        child: child,
      );

  Widget _targetRepsCell(ExercisePrescription exercise, int setNum, _SetGridMetrics metrics) {
    return _cellWrap(Container(
      alignment: Alignment.center,
      width: double.infinity,
      padding: EdgeInsets.symmetric(vertical: metrics.compact ? 5 : 7, horizontal: 2),
      decoration: BoxDecoration(
        color: AppColors.gold.withValues(alpha: 0.07),
        border: Border.all(color: AppColors.gold.withValues(alpha: 0.19)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          exercise.reps > 0 ? "${exercise.reps}" : "—",
          textAlign: TextAlign.center,
          maxLines: 1,
          style: TextStyle(
            fontSize: metrics.compact ? 13 : 15,
            fontWeight: FontWeight.w700,
            color: AppColors.gold,
          ),
        ),
      ),
    ));
  }

  Widget _repsInputCell(ExercisePrescription exercise, int setNum, _SetGridMetrics metrics) {
    final typed = liveLogReps(_repsControllers[setNum - 1].text);
    final draft = widget.sessionData["${exercise.name}__$setNum"];
    final reps = typed ?? draft?.reps;
    final hit = reps != null && exercise.reps > 0 && reps >= exercise.reps;
    final fill = hit ? AppColors.grn : AppColors.card;
    final fg = hit ? AppColors.onGold : AppColors.txt;
    return _cellWrap(Container(
      alignment: Alignment.center,
      width: double.infinity,
      decoration: BoxDecoration(
        color: fill,
        border: Border.all(color: hit ? AppColors.grn : AppColors.line),
        borderRadius: BorderRadius.circular(8),
      ),
      child: TextField(
        onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        controller: _repsControllers[setNum - 1],
        focusNode: _repsFocus[setNum - 1],
        keyboardType: TextInputType.number,
        textAlign: TextAlign.center,
        showCursor: true,
        cursorColor: _setFieldCursorColor(fill: fill, foreground: fg),
        style: TextStyle(
          fontSize: metrics.compact ? 13 : 15,
          fontWeight: FontWeight.w800,
          color: fg,
        ),
        decoration: InputDecoration(
          isDense: true,
          contentPadding: EdgeInsets.symmetric(vertical: metrics.compact ? 6 : 7, horizontal: 2),
          border: InputBorder.none,
          // Target reps live in the row above. A number here looks logged.
          hintText: "",
        ),
        onChanged: (v) {
          _remember("reps", setNum, v);
          widget.onSetChange(exercise.name, setNum, "reps", liveLogReps(v));
          setState(() {});
        },
      ),
    ));
  }

  /// Last weight for a swap comes from every time they logged that exercise.
  /// A row that was always in this day still uses this day's own log, so
  /// those numbers stay the same.
  LastSetData _previousSet(ExercisePrescription exercise, int setNum) {
    if (!exercise.swappedIn) {
      return getLastSetData(widget.client, exercise.name, setNum, widget.dayId);
    }
    final last = lastTimeFor(
      widget.client.workoutLogs,
      exercise.name,
      setNum,
      exerciseId: exercise.exerciseId,
    );
    if (last == null) return const LastSetData();
    return LastSetData(weight: last.weight ?? 0, reps: last.reps ?? 0);
  }

  Widget _lastWeightCell(ExercisePrescription exercise, int setNum, _SetGridMetrics metrics) {
    final last = _previousSet(exercise, setNum);
    final suggested = double.tryParse(exercise.weight ?? "");
    final label = last.weight > 0
        ? "${_displayWeight(last.weight)}×${last.reps}"
        : (suggested != null ? "Sugg. ${_displayWeight(suggested)}" : "—");
    return _cellWrap(TapHighlight(
      onTap: () => _showPlates(context, last.weight > 0 ? last.weight : parseTargetWeight(exercise.weight)),
      child: Container(
        alignment: Alignment.center,
        width: double.infinity,
        padding: EdgeInsets.symmetric(vertical: metrics.compact ? 5 : 7, horizontal: 2),
        decoration: BoxDecoration(color: AppColors.bg, border: Border.all(color: AppColors.line), borderRadius: BorderRadius.circular(8)),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 1,
            style: TextStyle(fontSize: metrics.compact ? 10 : 11, color: AppColors.mute),
          ),
        ),
      ),
    ));
  }

  Widget _weightInputCell(
    ExercisePrescription exercise,
    int setNum,
    _SetGridMetrics metrics, {
    required bool anyPr,
  }) {
    final pr = widget.showsPr?.call(setNum) ?? false;
    final draft = widget.sessionData["${exercise.name}__$setNum"];
    final weight = draft?.weight;
    final last = _previousSet(exercise, setNum);
    final hasPrev = last.weight > 0;
    final suggested = double.tryParse(exercise.weight ?? "");
    final entered = weight != null && weight > 0;
    final enteredCanonical = weight;

    Color bg = AppColors.card, border = AppColors.line, color = AppColors.txt;
    if (entered && hasPrev) {
      if (enteredCanonical! > last.weight) {
        bg = AppColors.statusGreen.withValues(alpha: 0.14);
        border = AppColors.statusGreen;
        color = AppColors.statusGreen;
      } else if (enteredCanonical == last.weight) {
        bg = AppColors.mute.withValues(alpha: 0.12);
        border = AppColors.mute;
        color = AppColors.mute;
      } else {
        bg = AppColors.danger.withValues(alpha: 0.12);
        border = AppColors.danger;
        color = AppColors.danger;
      }
    } else if (entered && suggested != null) {
      if (enteredCanonical! > suggested) {
        bg = AppColors.statusGreen.withValues(alpha: 0.14);
        border = AppColors.statusGreen;
        color = AppColors.statusGreen;
      } else if (enteredCanonical == suggested) {
        bg = AppColors.mute.withValues(alpha: 0.12);
        border = AppColors.mute;
        color = AppColors.mute;
      } else {
        bg = AppColors.danger.withValues(alpha: 0.12);
        border = AppColors.danger;
        color = AppColors.danger;
      }
    } else if (entered) {
      bg = AppColors.statusGreen.withValues(alpha: 0.14);
      border = AppColors.statusGreen;
      color = AppColors.statusGreen;
    }

    return Column(
      children: [
        if (anyPr)
          SizedBox(
            height: _SetGridMetrics.prBadgeHeight,
            child: pr
                ? Center(
                    child: Text(
                      "PR",
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: AppColors.txt,
                        letterSpacing: 0.4,
                      ),
                    ),
                  )
                : null,
          ),
        Expanded(
          child: _cellWrap(Container(
            alignment: Alignment.center,
            width: double.infinity,
            decoration: BoxDecoration(color: bg, border: Border.all(color: border), borderRadius: BorderRadius.circular(8)),
            child: TextField(
              onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
              controller: _weightControllers[setNum - 1],
              focusNode: _weightFocus[setNum - 1],
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              textAlign: TextAlign.center,
              showCursor: true,
              cursorColor: _setFieldCursorColor(fill: bg, foreground: color),
              style: TextStyle(
                fontSize: metrics.compact ? 13 : 15,
                fontWeight: FontWeight.w800,
                color: color,
              ),
              decoration: InputDecoration(
                isDense: true,
                contentPadding: EdgeInsets.symmetric(vertical: metrics.compact ? 6 : 7, horizontal: 2),
                border: InputBorder.none,
                hintText: last.weight > 0 ? _displayWeight(last.weight) : (suggested != null ? _displayWeight(suggested) : ""),
                hintStyle: TextStyle(color: AppColors.mute),
              ),
              onChanged: (v) {
                _remember("weight", setNum, _canonicalRawFromEntered(v));
                widget.onSetChange(exercise.name, setNum, "weight", _canonicalFromEntered(v));
                setState(() {});
              },
            ),
          )),
        ),
      ],
    );
  }
}

/// Caret colour for a set box. Solid fills use luminance so a white
/// hit-target square gets a black blink and a dark card gets a white one.
/// Tinted weight washes keep the digits' own colour.
Color _setFieldCursorColor({required Color fill, required Color foreground}) {
  if (fill.a >= 0.99) {
    return fill.computeLuminance() > 0.5 ? Colors.black : Colors.white;
  }
  return foreground;
}

class _RowLabel extends StatelessWidget {
  const _RowLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        style: TextStyle(fontSize: 12, color: AppColors.mute),
      ),
    );
  }
}

/// Widths for the pinned label column and the set columns.
class _SetGridMetrics {
  const _SetGridMetrics({
    required this.labelColWidth,
    required this.labelToSetsGap,
    required this.columnGap,
    required this.setColWidth,
    required this.scrollSets,
    required this.compact,
  });

  static const headerRowHeight = 22.0;
  static const setRowHeight = 40.0;
  static const prBadgeHeight = 14.0;
  static const minReadableCol = 58.0;
  static const scrollColWidth = 72.0;
  static const maxColWidth = 86.0;

  final double labelColWidth;
  final double labelToSetsGap;
  final double columnGap;
  final double setColWidth;
  final bool scrollSets;
  final bool compact;

  factory _SetGridMetrics.from({required double maxWidth, required int setCount}) {
    final width = maxWidth.isFinite && maxWidth > 0 ? maxWidth : 390.0;
    final count = setCount < 1 ? 1 : setCount;
    final labelColWidth = (width * 0.22).clamp(78.0, 92.0);
    final narrow = width < 400;
    final labelToSetsGap = narrow ? 6.0 : 8.0;
    final columnGap = narrow ? 6.0 : 8.0;
    final availableSetsWidth = (width - labelColWidth - labelToSetsGap).clamp(0.0, width);
    final gaps = count > 1 ? (count - 1) * columnGap : 0.0;
    final raw = (availableSetsWidth - gaps) / count;

    late final double setColWidth;
    late final bool scrollSets;
    if (count <= 4 && raw >= minReadableCol) {
      setColWidth = raw > maxColWidth ? maxColWidth : raw;
      scrollSets = false;
    } else if (count >= 5 && raw >= scrollColWidth) {
      setColWidth = raw > maxColWidth ? maxColWidth : raw;
      scrollSets = count * setColWidth + gaps > availableSetsWidth + 0.5;
    } else {
      setColWidth = scrollColWidth;
      scrollSets = count * setColWidth + gaps > availableSetsWidth + 0.5;
    }

    return _SetGridMetrics(
      labelColWidth: labelColWidth,
      labelToSetsGap: labelToSetsGap,
      columnGap: columnGap,
      setColWidth: setColWidth,
      scrollSets: scrollSets,
      compact: setColWidth < 70,
    );
  }
}

/// The note, with the edit control at the end of the words.
class _CueLine extends StatelessWidget {
  const _CueLine({required this.text, required this.faint, this.onEdit});

  final String text;
  final Color faint;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final edit = onEdit;
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: text,
            style: TextStyle(fontSize: 12, color: AppColors.mute, fontStyle: FontStyle.italic),
          ),
          if (edit != null)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Tooltip(
                  message: "Edit",
                  child: InkWell(
                    onTap: edit,
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: Icon(LucideIcons.pencil, size: 13, color: faint),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _AddCuesButton extends StatelessWidget {
  const _AddCuesButton({required this.faint, required this.onTap});

  final Color faint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Text(
          "Add cues",
          style: TextStyle(fontSize: 12, color: faint, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

/// Edits the cue under one exercise. Cancel returns null. Save returns the
/// trimmed text, which may be empty when the cue is being cleared.
Future<String?> _showExerciseCueSheet(BuildContext context, {required String initial}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.card,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: _CueSheet(initial: initial),
    ),
  );
}

class _CueSheet extends StatefulWidget {
  const _CueSheet({required this.initial});

  final String initial;

  @override
  State<_CueSheet> createState() => _CueSheetState();
}

class _CueSheetState extends State<_CueSheet> {
  late final TextEditingController _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: BorderSide(color: AppColors.line),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text("Cues", style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.txt)),
          const SizedBox(height: 4),
          Text("Shown under this exercise.", style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.4)),
          const SizedBox(height: 12),
          TextField(
            key: const Key("exercise-cue-editor"),
            controller: _text,
            autofocus: true,
            minLines: 3,
            maxLines: 6,
            style: TextStyle(color: AppColors.txt, fontSize: 15),
            decoration: InputDecoration(
              hintText: "Cues for this exercise",
              hintStyle: TextStyle(color: AppColors.mute),
              filled: true,
              fillColor: AppColors.bg,
              isDense: true,
              border: border,
              enabledBorder: border,
              focusedBorder: border.copyWith(borderSide: BorderSide(color: AppColors.gold)),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: BtnGhost(
                  onPressed: () => Navigator.pop(context),
                  child: const Text("Cancel"),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: BtnGold(
                  onPressed: () => Navigator.pop(context, _text.text.trim()),
                  child: const Text("Save"),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EquipmentPicture extends StatelessWidget {
  const _EquipmentPicture({required this.photoPath});

  final String? photoPath;

  @override
  Widget build(BuildContext context) {
    final path = photoPath ?? "";
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 44,
        height: 44,
        color: AppColors.card,
        alignment: Alignment.center,
        child: path.isEmpty
            ? Icon(LucideIcons.dumbbell, size: 18, color: AppColors.mute)
            : Image.network(
                SupabaseService.exercisePhotoUrl(path),
                width: 44,
                height: 44,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Icon(LucideIcons.dumbbell, size: 18, color: AppColors.mute),
              ),
      ),
    );
  }
}

class _PrescriptionFacts extends StatelessWidget {
  const _PrescriptionFacts({required this.exercise, required this.onPlates, this.weightLabel});

  final ExercisePrescription exercise;
  final void Function(double? pounds) onPlates;
  final String? weightLabel;

  @override
  Widget build(BuildContext context) {
    final weight = filledText(exercise.weight);
    final time = filledText(exercise.time);
    final distance = filledText(exercise.distance);
    final rest = filledText(exercise.rest);
    if (weight == null && time == null && distance == null && rest == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 2),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          if (weight != null)
            TapHighlight(
              onTap: () => onPlates(parseTargetWeight(weight)),
              child: Text(weightLabel ?? "@ $weight lbs", style: TextStyle(fontSize: 12, color: AppColors.txt, fontWeight: FontWeight.w600)),
            ),
          if (time != null)
            Text("Time: $time", style: TextStyle(fontSize: 12, color: AppColors.gold, fontWeight: FontWeight.w600)),
          if (distance != null)
            Text("Distance: $distance", style: TextStyle(fontSize: 12, color: AppColors.gold, fontWeight: FontWeight.w600)),
          if (rest != null)
            Text("Rest: $rest", style: TextStyle(fontSize: 12, color: AppColors.mute, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

class _LiftTrend extends StatelessWidget {
  const _LiftTrend({required this.logs, required this.exerciseName});

  final List<WorkoutLogEntry> logs;
  final String exerciseName;

  @override
  Widget build(BuildContext context) {
    final points = liftTrend(logs, exerciseName);
    if (points.length < 2) return const SizedBox.shrink();
    final minY = points.reduce((a, b) => a < b ? a : b);
    final maxY = points.reduce((a, b) => a > b ? a : b);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text("Recent weights", style: TextStyle(fontSize: 11, color: AppColors.mute, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          SizedBox(
            height: 42,
            width: double.infinity,
            child: CustomPaint(
              painter: LineChartPainter(
                series: [ChartSeries(values: points, color: AppColors.txt)],
                minY: minY,
                maxY: maxY,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

const _swipeHintKey = "exercise_tile_swipe_hint_v1";
const _swipeHintText = "Swipe right: same as last set · Swipe left: swap";

/// Shown on the first exercise, once, then remembered on this phone.
class _SwipeHint extends StatefulWidget {
  const _SwipeHint();

  @override
  State<_SwipeHint> createState() => _SwipeHintState();
}

class _SwipeHintState extends State<_SwipeHint> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_swipeHintKey) == true) return;
      await prefs.setBool(_swipeHintKey, true);
      if (!mounted) return;
      setState(() => _visible = true);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        _swipeHintText,
        style: TextStyle(fontSize: 11, color: AppColors.mute, height: 1.35),
      ),
    );
  }
}

/// Time and distance boxes for a prescribed hold or carry. Values stay as
/// typed; they are not converted with weight-logging settings.
class _LoggedMeasureRow extends StatefulWidget {
  const _LoggedMeasureRow({
    required this.exercise,
    required this.storedTime,
    required this.storedDistance,
    required this.onChanged,
  });

  final ExercisePrescription exercise;
  final String storedTime;
  final String storedDistance;
  final void Function(String field, String value) onChanged;

  @override
  State<_LoggedMeasureRow> createState() => _LoggedMeasureRowState();
}

class _LoggedMeasureRowState extends State<_LoggedMeasureRow> {
  late final TextEditingController _time;
  late final TextEditingController _distance;

  @override
  void initState() {
    super.initState();
    _time = TextEditingController(text: widget.storedTime);
    _distance = TextEditingController(text: widget.storedDistance);
  }

  @override
  void dispose() {
    _time.dispose();
    _distance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final time = (widget.exercise.time ?? "").trim();
    final distance = (widget.exercise.distance ?? "").trim();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          if (time.isNotEmpty)
            Expanded(
              child: TextField(
                key: const Key("exercise-logged-time"),
                controller: _time,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: "Time",
                  hintText: time,
                  labelStyle: TextStyle(color: AppColors.mute, fontSize: 12),
                ),
                style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w700),
                onChanged: (v) => widget.onChanged("time", v),
              ),
            ),
          if (time.isNotEmpty && distance.isNotEmpty) const SizedBox(width: 10),
          if (distance.isNotEmpty)
            Expanded(
              child: TextField(
                key: const Key("exercise-logged-distance"),
                controller: _distance,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: "Distance",
                  hintText: distance,
                  labelStyle: TextStyle(color: AppColors.mute, fontSize: 12),
                ),
                style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w700),
                onChanged: (v) => widget.onChanged("distance", v),
              ),
            ),
        ],
      ),
    );
  }
}
