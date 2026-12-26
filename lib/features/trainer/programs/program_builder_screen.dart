import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/boxing/boxing_blocks.dart";
import "../../../core/boxing/boxing_rounds.dart";
import "../../../core/navigation/local_back_stack.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/boxing_program.dart";
import "../../../data/models/client_record.dart";
import "../../../data/models/exercise_prescription.dart";
import "../../../data/models/program_day.dart";
import "../../../data/models/saved_program.dart";
import "../../../data/providers/boxing_templates_provider.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/platform_settings_provider.dart";
import "../../../data/providers/trainer_providers.dart";
import "../../../core/programs/client_tips.dart";
import "../../../core/programs/exchange_exercise.dart";
import "../../../core/programs/exercise_rationale.dart";
import "../../../core/programs/plan_template.dart";
import "../../../core/programs/ordered_save.dart";
import "../../../core/programs/program_edit.dart";
import "../../../core/programs/rationale_queue.dart";
import "../../../core/widgets/swipe_reveal.dart";
import "../../../data/providers/program_edit_focus.dart";
import "boxing_setup_sheet.dart";
import "client_tips_field.dart";
import "plan_template_flow.dart";
import "exercise_picker_sheet.dart";
import "exercise_prescription_editor.dart";

String _uid() => DateTime.now().microsecondsSinceEpoch.toString();

String _copyName(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return "";
  if (trimmed.endsWith("(copy)")) return trimmed;
  return "$trimmed (copy)";
}

String _exerciseNumber(int i) => (i + 1).toString().padLeft(2, "0");

/// Writes a built program for a client (live split + saved program + library
/// copy) or, with no client, a library template. Save and Save as new both
/// come through here so the two stores cannot land as different programs.
Future<String> persistBuiltProgram({
  required WidgetRef ref,
  required String? clientId,
  required List<ProgramDay> days,
  required String name,
  required bool asNew,
  required String? programId,
  SavedProgram? libraryEntry,
  String? sourceTemplateId,
  bool forceNew = false,
  String? tips,
}) async {
  final trainerAuth = ref.read(trainerAuthProvider);
  final isOwner = trainerAuth == "owner";
  final trainers = ref.read(trainersProvider);
  final me = trainers.where((t) => t.id == trainerAuth);
  final coachName = isOwner ? "Owner" : (me.isNotEmpty ? me.first.displayTitle : "Coach");
  final clientName = clientId != null
      ? ref.read(trainerRosterProvider).where((c) => c.id == clientId).map((c) => c.name).firstOrElse(null)
      : null;
  final now = stamp();
  if (clientId == null) {
    final editing = libraryEntry;
    final entry = SavedProgram(
      id: (asNew || editing == null) ? _uid() : editing.id,
      name: name,
      status: "active",
      coachName: asNew ? coachName : (editing?.coachName ?? coachName),
      createdAt: (asNew || editing == null) ? now : (editing.createdAt ?? now),
      modifiedAt: now,
      programDays: days,
      source: asNew ? null : editing?.source,
      programNote: asNew ? null : editing?.programNote,
      suggestedNote: asNew ? null : editing?.suggestedNote,
      stepsNote: asNew ? null : editing?.stepsNote,
      goalPhrase: asNew ? null : editing?.goalPhrase,
      suggestionsHidden: asNew ? false : (editing?.suggestionsHidden ?? false),
      extra: asNew ? const {} : (editing?.extra ?? const {}),
      repGoalWarning: asNew ? null : editing?.repGoalWarning,
      tips: clientProgramTips(tips),
    );
    await SupabaseService.upsertProgramLibraryEntry(entry);
    ref.read(programsLibraryProvider.notifier).upsert(entry);
    return entry.id;
  }

  final record = ref.read(trainerClientRecordsProvider)[clientId];
  final edit = applyProgramEdit(
    programs: record?.savedPrograms ?? const [],
    library: ref.read(programsLibraryProvider),
    previousDays: (record?.programDays.isNotEmpty ?? false) ? record!.programDays : days,
    nextDays: days,
    preferredId: asNew ? null : (programId ?? libraryEntry?.id),
    createNew: asNew || forceNew,
    createIfMissing: true,
    publishLibrary: true,
    name: name,
    coachName: coachName,
    clientId: clientId,
    clientName: clientName,
    newId: _uid(),
    modifiedAt: now,
    createdAt: now,
    sourceTemplateId: sourceTemplateId,
    tips: tips,
    updateTips: true,
  );
  // Saving or activating a program always stores its days on the live split
  // in the same patch as the saved-program list.
  final savedDays = edit.updated != null && edit.updated!.status == "active" ? edit.updated!.programDays : null;
  final daysToStore = edit.persistDays ? edit.days : savedDays;
  if (edit.persistDays || edit.persistPrograms || daysToStore != null) {
    await SupabaseService.updateClientWorkoutProgram(
      clientId,
      programDays: daysToStore,
      savedPrograms: edit.persistPrograms ? edit.programs : null,
    );
    ref.read(trainerClientRecordsProvider.notifier).update(clientId, (r) {
      return r.copyWith(
        programDays: daysToStore ?? r.programDays,
        savedPrograms: edit.persistPrograms ? edit.programs : r.savedPrograms,
      );
    });
    // A new program only. An edit of the one they already have does not
    // email again. The note is sent after the save and cannot fail it.
    if (edit.created && edit.updated != null) {
      SupabaseService.notifyProgramReady(clientId: clientId, kind: "workout", programId: edit.updated!.id);
    }
  }
  final libraryUpdate = edit.libraryUpdate;
  if (libraryUpdate != null) {
    await SupabaseService.upsertProgramLibraryEntry(libraryUpdate);
    ref.read(programsLibraryProvider.notifier).upsert(libraryUpdate);
  }
  return edit.updated?.id ?? programId ?? "";
}

/// Mirrors ProgramBuilder.jsx — day list + a per-day scrolling exercise
/// editor (sets/reps/weight/rest/notes, superset coupling, laterality).
/// When [clientId] is set this edits that client's live split
/// (client_records.data.programDays) and the current saved program, keeping
/// the same id. A new program is created only by Save as new, or by the
/// first Save when the client has none. Save writes the live split, the
/// saved program, and the library copy together. Save as new lives in the
/// overflow menu so it is not the button next to Save. When [clientId] is
/// null (drawer "Build Workout Program") it's a template-only builder.
class ProgramBuilderScreen extends ConsumerStatefulWidget {
  const ProgramBuilderScreen({
    super.key,
    this.clientId,
    this.libraryEntry,
    this.onSaved,
    this.seedDays,
    this.seedTemplateId,
    this.seedName,
  });

  final String? clientId;

  /// Template mode only: the library program being edited. Its days seed the
  /// builder and saving updates it in place rather than adding another.
  final SavedProgram? libraryEntry;

  /// Template mode only: called after a library save so the page that
  /// opened this builder can return to its list.
  final VoidCallback? onSaved;

  /// Days copied from a structure template. Used only with [seedTemplateId].
  /// They stay on this screen until Save, so the client's current program
  /// is not replaced early.
  final List<ProgramDay>? seedDays;

  /// Set when this screen was opened with Start from template.
  final String? seedTemplateId;

  /// Title copied from the template. The coach can change it before saving.
  final String? seedName;

  @override
  ConsumerState<ProgramBuilderScreen> createState() =>
      _ProgramBuilderScreenState();
}

class _ProgramBuilderScreenState extends ConsumerState<ProgramBuilderScreen> {
  late List<ProgramDay> _days = widget.seedTemplateId != null
      ? (widget.seedDays?.toList() ?? <ProgramDay>[])
      : _initialDays();
  final _programName = TextEditingController();
  final _tips = TextEditingController();
  String? _saveError;
  bool _committing = false;
  final _autosave = OrderedProgramSave();

  /// Structure template this edit was copied from. Null for an ordinary program.
  String? _templateOrigin;

  /// True when the sheet opened from "Save as new program" rather than Save.
  bool _sheetAsNew = false;

  List<ProgramDay> _initialDays() {
    final clientId = widget.clientId;
    if (clientId == null) return widget.libraryEntry?.programDays.toList() ?? [];
    final record = ref.read(trainerClientRecordsProvider)[clientId];
    if (record == null) return [];
    if (record.programDays.isNotEmpty) return record.programDays.toList();
    // The live split was never filled in. Show the active program anyway
    // so Training does not read as "No days yet" while one is saved.
    final focus = ref.read(programEditFocusProvider);
    if (focus != null && focus.clientId == clientId) {
      for (final program in record.savedPrograms) {
        if (program.id == focus.programId && program.programDays.isNotEmpty) {
          return program.programDays.toList();
        }
      }
    }
    final active = currentWorkoutProgram(programs: record.savedPrograms, liveDays: const []);
    return active?.programDays.toList() ?? [];
  }

  String? _activeDayId;

  /// The day list and the open day each have their own scroll, both starting
  /// at the top. They do not join the route's primary controller, so another
  /// page's offset cannot reopen this program part-way down.
  final ScrollController _listScroll = ScrollController(keepScrollOffset: false);
  final ScrollController _dayScroll = ScrollController(keepScrollOffset: false);

  void _scrollEditorTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (final scroll in [_listScroll, _dayScroll]) {
        if (!scroll.hasClients || scroll.offset == 0) continue;
        scroll.jumpTo(0);
      }
    });
  }

  void _openDay(String? id) {
    setState(() => _activeDayId = id);
    _scrollEditorTop();
  }

  bool _renaming = false;
  bool _saving = false;
  bool _confirmClear = false;
  bool _confirmDeleteDay = false;
  String? _confirmDeleteDayId;
  String? _roundError;
  final Set<String> _rationalePending = {};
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

  @override
  void dispose() {
    _listScroll.dispose();
    _dayScroll.dispose();
    _programName.dispose();
    _tips.dispose();
    _rationales.dispose();
    super.dispose();
  }

  /// Saved program this builder is editing. Set from Review & Edit / Assign,
  /// or from the program the last edit updated.
  String? _programId;

  @override
  void initState() {
    super.initState();
    _programId = widget.libraryEntry?.id;
    final clientId = widget.clientId;
    if (clientId != null && _programId == null) {
      final focus = ref.read(programEditFocusProvider);
      if (focus != null && focus.clientId == clientId) _programId = focus.programId;
      if (_programId == null) {
        final record = ref.read(trainerClientRecordsProvider)[clientId];
        _programId = currentWorkoutProgram(
          programs: record?.savedPrograms ?? const [],
          liveDays: record?.programDays ?? const [],
        )?.id;
      }
    }
    syncControllerText(_programName, widget.libraryEntry?.name ?? _editingName() ?? "");
    syncControllerText(_tips, widget.libraryEntry?.tips ?? _editingTips() ?? "");
    if (widget.seedTemplateId != null) {
      _programId = null;
      _templateOrigin = widget.seedTemplateId;
      syncControllerText(_tips, "");
      final seeded = widget.seedName?.trim() ?? "";
      if (seeded.isNotEmpty) syncControllerText(_programName, seeded);
    } else {
      _templateOrigin = _originFromRecord();
    }
  }

  String? _originFromRecord() {
    final clientId = widget.clientId;
    if (clientId == null) return null;
    final record = ref.read(trainerClientRecordsProvider)[clientId];
    if (record == null) return null;
    return currentProgram(
      programs: record.savedPrograms,
      liveDays: record.programDays,
      preferredId: _programId,
    )?.sourceTemplateId;
  }

  ProgramDay? get _activeDay {
    final id = _activeDayId;
    if (id == null) return null;
    final matches = _days.where((d) => d.id == id);
    return matches.isNotEmpty ? matches.first : null;
  }

  /// Every edit updates the days on screen immediately. For a client, the
  /// same list is written onto the current program (same id) and, when that
  /// program has a library row, onto that row. An empty list is not written
  /// over a split that already has days unless [explicitClear] is set.
  void _saveDays(List<ProgramDay> next, {bool explicitClear = false}) {
    final clientId = widget.clientId;
    if (clientId == null) {
      setState(() => _days = next);
      return;
    }
    // A template copy is not written onto the client until it has its own
    // id and the blank times and rest have been filled in.
    if (_templateOrigin != null && (_programId == null || !templateFill(next).canSave)) {
      setState(() => _days = next);
      return;
    }
    final record = ref.read(trainerClientRecordsProvider)[clientId];
    if (record == null) {
      setState(() => _days = next);
      return;
    }
    final edit = applyProgramEdit(
      programs: record.savedPrograms,
      library: ref.read(programsLibraryProvider),
      previousDays: _liveDays(record),
      nextDays: next,
      preferredId: _programId,
      explicitClear: explicitClear,
      modifiedAt: stamp(),
      tips: _tips.text,
      updateTips: true,
    );
    if (edit.updated != null) _programId = edit.updated!.id;
    setState(() => _days = edit.days);
    _persistEdit(clientId, edit, allowEmpty: explicitClear);
  }

  /// Writes the tips field onto the program already saved for this client.
  /// A program that does not exist yet keeps the text until Save.
  void _saveTips() {
    final clientId = widget.clientId;
    if (clientId == null) return;
    final record = ref.read(trainerClientRecordsProvider)[clientId];
    if (record == null) return;
    final edit = applyProgramEdit(
      programs: record.savedPrograms,
      library: ref.read(programsLibraryProvider),
      previousDays: _liveDays(record),
      nextDays: _days,
      preferredId: _programId,
      modifiedAt: stamp(),
      tips: _tips.text,
      updateTips: true,
    );
    if (edit.updated == null) return;
    _programId = edit.updated!.id;
    _persistEdit(clientId, edit, allowEmpty: false);
  }

  List<ProgramDay> _liveDays(ClientRecord? record) {
    final stored = record?.programDays ?? const <ProgramDay>[];
    if (stored.isNotEmpty) return stored;
    return _days;
  }

  String? _editingName() {
    if (widget.libraryEntry != null) return widget.libraryEntry!.name;
    final clientId = widget.clientId;
    if (clientId == null) return null;
    final record = ref.read(trainerClientRecordsProvider)[clientId];
    return currentProgram(
      programs: record?.savedPrograms ?? const [],
      liveDays: _days,
      preferredId: _programId,
    )?.name;
  }

  String? _editingTips() {
    if (widget.libraryEntry != null) return widget.libraryEntry!.tips;
    final clientId = widget.clientId;
    if (clientId == null) return null;
    final record = ref.read(trainerClientRecordsProvider)[clientId];
    return currentProgram(
      programs: record?.savedPrograms ?? const [],
      liveDays: _days,
      preferredId: _programId,
    )?.tips;
  }

  Future<void> _saveCurrent() async {
    final name = _programName.text.trim();
    if (name.isEmpty) {
      setState(() => _saveError = "Give the program a name first.");
      return;
    }
    if (!_readyToSave()) return;
    await _commit(name: name, asNew: false);
  }

  bool _readyToSave() {
    if (_templateOrigin == null) return true;
    final fill = templateFill(_days);
    if (fill.canSave) return true;
    setState(() => _saveError = fill.summary);
    return false;
  }

  bool _openField(String? value) =>
      _templateOrigin != null && (value == null || value.trim().isEmpty);

  bool _needsClock(String? value) => _openField(value);

  bool _blankValue(String? value) => _openField(value);

  String _dayCountLine(ProgramDay day) {
    final count = day.exercises.length;
    final noun = day.isBoxingDay ? "item" : "exercise";
    final plural = count == 1 ? "" : "s";
    if (!day.isBoxingDay) return "$count $noun$plural";
    final rounds = day.boxing == null ? "" : " · ${day.boxing!.totalRounds} rounds";
    final blank = day.boxingClocksUnset ? " · times blank" : "";
    return "Boxing$rounds · $count $noun$plural$blank";
  }

  String _boxingSummary(ProgramDay day) {
    final boxing = day.boxing;
    final used = roundsUsed(day.exercises);
    final clocksBlank = day.boxingClocksUnset ||
        (boxing != null && boxing.blocks.any((block) => block.workUnset || block.restUnset));
    if (boxing == null || clocksBlank) {
      final total = boxing == null ? "" : "$used/${boxing.totalRounds} rounds · ";
      return "${total}Round length and rest still blank";
    }
    return "${boxingDayClockLine(boxing)} · $used/${boxing.totalRounds} rounds";
  }

  Widget _templateBanner() {
    if (_templateOrigin == null) return const SizedBox.shrink();
    final text = templateFillBanner(templateFill(_days));
    if (text.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.bg,
          border: Border.all(color: AppColors.goldDim),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(text, style: TextStyle(fontSize: 12, color: AppColors.txt, height: 1.4)),
      ),
    );
  }

  Future<void> _saveAsTemplate() async {
    await saveProgramDaysAsTemplate(context: context, ref: ref, days: _days);
  }

  Future<void> _promptSaveAsNew() async {
    final controller = TextEditingController(text: _copyName(_programName.text));
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text("Save as new program"),
        content: AppField(kind: FieldKind.name, controller: controller, placeholder: "Program name"),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text("Cancel")),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text("Save"),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || name == null || name.isEmpty) return;
    if (!_readyToSave()) return;
    await _commit(name: name, asNew: true);
  }

  Future<void> _commit({required String name, required bool asNew}) async {
    setState(() {
      _committing = true;
      _saveError = null;
    });
    try {
      final id = await persistBuiltProgram(
        ref: ref,
        clientId: widget.clientId,
        days: _days,
        name: name,
        asNew: asNew,
        programId: asNew ? null : _programId,
        libraryEntry: asNew ? null : widget.libraryEntry,
        sourceTemplateId: _templateOrigin,
        forceNew: !asNew && _templateOrigin != null && _programId == null,
        tips: _tips.text,
      );
      if (!mounted) return;
      setState(() {
        _committing = false;
        if (id.isNotEmpty) _programId = id;
        if (!asNew) syncControllerText(_programName, name);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(asNew ? "Saved as a new program." : "Saved.")),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _committing = false;
        _saveError = "Couldn't save — check your connection and try again.";
      });
    }
  }

  void _persistEdit(String clientId, ProgramWrite edit, {required bool allowEmpty}) {
    if (!edit.persistDays && !edit.persistPrograms && edit.libraryUpdate == null) return;
    if (edit.persistDays || edit.persistPrograms) {
      ref.read(trainerClientRecordsProvider.notifier).update(clientId, (record) {
        return record.copyWith(
          programDays: edit.persistDays ? edit.days : record.programDays,
          savedPrograms: edit.persistPrograms ? edit.programs : record.savedPrograms,
        );
      });
      unawaited(_autosave.enqueue(
        snapshot: edit.days,
        work: () => SupabaseService.updateClientWorkoutProgram(
          clientId,
          programDays: edit.persistDays ? edit.days : null,
          savedPrograms: edit.persistPrograms ? edit.programs : null,
          allowEmptyDays: allowEmpty,
        ),
      ).then((ok) {
        if (!mounted) return;
        if (!ok && _autosave.lastError != null) {
          setState(() => _saveError = "Couldn't save — your latest edits are still here.");
        } else if (ok) {
          setState(() => _saveError = null);
        }
      }));
    }
    final libraryUpdate = edit.libraryUpdate;
    if (libraryUpdate == null) return;
    unawaited(_autosave.enqueue(
      snapshot: libraryUpdate,
      work: () => SupabaseService.upsertProgramLibraryEntry(libraryUpdate),
    ).then((ok) {
      if (!mounted) return;
      if (!ok && _autosave.lastError != null) {
        setState(() => _saveError = "Couldn't save — your latest edits are still here.");
      }
    }));
    if (libraryUpdate.id.isNotEmpty) {
      ref.read(programsLibraryProvider.notifier).upsert(libraryUpdate);
    }
  }

  void _addDay() {
    final d = ProgramDay(id: _uid(), title: "Day ${_days.length + 1}");
    _saveDays([..._days, d]);
    _openDay(d.id);
  }

  void _renameDay(String id, String title) => _saveDays(
    _days.map((d) => d.id == id ? d.copyWith(title: title) : d).toList(),
  );

  void _removeDay(String id) {
    _saveDays(_days.where((d) => d.id != id).toList());
    if (_activeDayId == id) _openDay(null);
  }

  /// Drops a day at an absolute position. The arrows below step one place
  /// at a time through this same path, so the two agree on what they save.
  void _reorderDays(int oldIndex, int newIndex) {
    final target = newIndex.clamp(0, _days.length - 1);
    if (oldIndex < 0 || oldIndex >= _days.length || target == oldIndex) return;
    final next = [..._days];
    next.insert(target, next.removeAt(oldIndex));
    _saveDays(next);
  }

  void _moveDay(String id, int dir) {
    final i = _days.indexWhere((d) => d.id == id);
    if (i < 0) return;
    _reorderDays(i, i + dir);
  }

  void _updateExercises(List<ExercisePrescription> exercises) {
    final dayId = _activeDayId;
    if (dayId == null) return;
    _saveDays(
      _days
          .map((d) => d.id == dayId ? d.copyWith(exercises: exercises) : d)
          .toList(),
    );
  }

  Future<void> _exchangeExercise(ExercisePrescription current) async {
    final dayId = _activeDayId;
    if (dayId == null) return;
    final picked = await showExercisePickerSheet(context);
    if (picked == null || !mounted) return;
    final next = exchangeExerciseOnDay(
      days: _days,
      dayId: dayId,
      prescriptionId: current.id,
      name: picked.name,
      exerciseId: picked.id,
      group: picked.primaryMuscle,
    );
    _saveDays(next);
    final replaced = next.expand((day) => day.exercises).where((exercise) => exercise.id == current.id);
    if (replaced.isEmpty || !mounted) return;
    final swapped = replaced.first;
    final day = next.where((item) => item.id == dayId);
    if (day.isNotEmpty) _askRationale(day.first, swapped);
    final edited = await showExercisePrescriptionEditor(context, swapped);
    if (edited == null || !mounted) return;
    _updateItem(current.id, (existing) => _keepArrivedRationale(existing, edited));
  }

  /// The editor was opened before the sentence came back. Saving it must
  /// not wipe a line that has since been stored, and must not touch notes
  /// the coach just typed.
  ExercisePrescription _keepArrivedRationale(ExercisePrescription existing, ExercisePrescription edited) {
    if (edited.rationaleByCoach) return edited;
    final arrived = filledText(existing.rationale);
    final editedLine = filledText(edited.rationale);
    if (arrived == null || editedLine != null) return edited;
    if (existing.exerciseId != edited.exerciseId || existing.name != edited.name) return edited;
    return edited.copyWith(
      setRationale: true,
      rationale: existing.rationale,
      rationaleExerciseId: existing.rationaleExerciseId,
      rationaleExerciseName: existing.rationaleExerciseName,
    );
  }

  void _askRationale(ProgramDay day, ExercisePrescription exercise) {
    if (exercise.boxingDrill || exercise.rationaleByCoach) return;
    final dayId = day.id;
    final catalogId = exercise.exerciseId;
    final name = exercise.name;
    _rationales.schedule(
      key: exercise.id,
      request: RationaleAsk(
        clientId: widget.clientId,
        dayId: day.id,
        dayTitle: day.title,
        exerciseId: exercise.exerciseId,
        exerciseName: exercise.name,
        muscle: exercise.group,
        neighbors: [
          for (final other in day.exercises)
            if (other.id != exercise.id) other.name,
        ],
      ),
      onPending: () {
        if (!mounted) return;
        setState(() => _rationalePending.add(exercise.id));
      },
      onSentence: (sentence) {
        if (!mounted) return;
        setState(() => _rationalePending.remove(exercise.id));
        if (sentence == null) return;
        _saveDays([
          for (final current in _days)
            if (current.id != dayId)
              current
            else
              current.copyWith(
                exercises: [
                  for (final row in current.exercises)
                    if (row.id != exercise.id || row.exerciseId != catalogId || row.name != name)
                      row
                    else
                      withGeneratedRationale(row, sentence),
                ],
              ),
        ]);
      },
    );
  }

  Future<void> _addExercise() async {
    final picked = await showExercisePickerSheet(context, boxingToggle: true);
    if (picked == null || !mounted) return;
    final day = _activeDay;
    if (day == null) return;
    if (day.boxing == null && picked.isBoxingDrill) {
      setState(() => _roundError = "Tap New boxing program and save the rounds first, then add boxing drills.");
      return;
    }
    if (day.boxing != null) {
      final message = roundsFitMessage(
        total: day.boxing!.totalRounds,
        used: roundsUsed(day.exercises) + 1,
      );
      if (message != null) {
        setState(() => _roundError = message);
        return;
      }
    }
    setState(() => _roundError = null);
    final added = ExercisePrescription(
      id: _uid(),
      exerciseId: picked.id,
      name: picked.name,
      group: picked.primaryMuscle,
      rounds: day.boxing == null ? null : 1,
      boxingDrill: picked.isBoxingDrill,
    );
    _updateExercises([...day.exercises, added]);
    _askRationale(day, added);
  }

  void _setRounds(ExercisePrescription item, int next) {
    final day = _activeDay;
    final program = day?.boxing;
    if (day == null || program == null) return;
    if (next < 1) {
      setState(() => _roundError = "Each drill needs at least 1 round.");
      return;
    }
    final others = roundsUsed(day.exercises) - (item.rounds ?? 0);
    final message = roundsFitMessage(total: program.totalRounds, used: others + next);
    if (message != null) {
      setState(() => _roundError = message);
      return;
    }
    setState(() => _roundError = null);
    _updateItem(item.id, (e) => e.copyWith(rounds: next));
  }

  Future<List<BoxingTemplate>> _loadTemplates() async {
    try {
      final remote = await SupabaseService.loadBoxingTemplates();
      ref.read(boxingTemplatesProvider.notifier).setAll(remote);
      return remote;
    } catch (_) {
      return ref.read(boxingTemplatesProvider);
    }
  }

  Future<String?> _saveTemplate(BoxingTemplate template) async {
    try {
      await SupabaseService.upsertBoxingTemplate(template);
    } catch (_) {
      return "Couldn't save the template — check your connection and try again.";
    }
    ref.read(boxingTemplatesProvider.notifier).upsert(template);
    return null;
  }

  /// Writes the boxing setup onto this day of the client's current program.
  /// It does not create another program.
  Future<void> _editBoxingProgram() async {
    final day = _activeDay;
    if (day == null) return;
    final result = await showBoxingSetupSheet(
      context,
      existing: day.boxing,
      items: day.exercises,
      loadTemplates: _loadTemplates,
      saveTemplate: _saveTemplate,
      clocksUnset: day.boxingClocksUnset,
    );
    if (result == null || !mounted) return;
    final current = _activeDay;
    if (current == null || current.id != day.id) return;
    setState(() => _roundError = null);
    _saveDays(
      _days
          .map((d) => d.id == day.id ? d.copyWith(boxing: result.program, exercises: result.items) : d)
          .toList(),
    );
  }

  ShownExerciseNote _shownNote(ExercisePrescription ex) {
    final record = widget.clientId == null
        ? null
        : ref.watch(trainerClientRecordsProvider)[widget.clientId!];
    return shownExerciseNote(
      exercise: ex,
      peers: [
        for (final day in _days) ...day.exercises,
        if (record != null)
          for (final program in record.savedPrograms)
            for (final day in program.programDays) ...day.exercises,
      ],
      catalog: [
        for (final item in ref.watch(exerciseCatalogProvider))
          ExerciseLabel(id: item.id, name: item.name, muscle: item.primaryMuscle),
      ],
    );
  }

  /// The notes box is the coach's cue. A generated sentence stays out of it,
  /// and a sentence left behind by the previous movement shows as empty.
  String _notesFieldText(ExercisePrescription ex) {
    final shown = _shownNote(ex);
    if (ex.notesByCoach) return shown.coachNote ?? "";
    if (filledText(ex.rationale) != null) return "";
    return shown.rationale ?? "";
  }

  void _updateItem(
    String id,
    ExercisePrescription Function(ExercisePrescription) f,
  ) {
    final day = _activeDay;
    if (day == null) return;
    _updateExercises(day.exercises.map((e) => e.id == id ? f(e) : e).toList());
  }

  void _removeExercise(String id) {
    final day = _activeDay;
    if (day == null) return;
    _updateExercises(day.exercises.where((e) => e.id != id).toList());
  }

  void _resolveFlag(String id) =>
      _updateItem(id, (e) => e.copyWith(clearClientNote: true));

  /// Same arrangement as [_reorderDays], for the exercises inside a day.
  ///
  /// Superset grouping rides along untouched: `supersetId` lives on each
  /// exercise, and ProgramBuilder only treats CONSECUTIVE matching ids as a
  /// real pairing — so dragging one half of a superset away from the other
  /// breaks the pair, which is exactly what the coach just asked for.
  void _reorderExercises(int oldIndex, int newIndex) {
    final day = _activeDay;
    if (day == null) return;
    final target = newIndex.clamp(0, day.exercises.length - 1);
    if (oldIndex < 0 || oldIndex >= day.exercises.length || target == oldIndex) return;
    final next = [...day.exercises];
    next.insert(target, next.removeAt(oldIndex));
    _updateExercises(next);
  }

  void _moveExercise(int idx, int dir) => _reorderExercises(idx, idx + dir);

  void _coupleWithNext(int idx) {
    final day = _activeDay;
    if (day == null) return;
    final groupId = day.exercises[idx].supersetId ?? _uid();
    _updateExercises([
      for (var i = 0; i < day.exercises.length; i++)
        if (i == idx || i == idx + 1)
          day.exercises[i].copyWith(supersetId: groupId)
        else
          day.exercises[i],
    ]);
  }

  void _uncouple(String supersetId) {
    final day = _activeDay;
    if (day == null) return;
    _updateExercises(
      day.exercises
          .map(
            (e) => e.supersetId == supersetId
                ? e.copyWith(clearSupersetId: true)
                : e,
          )
          .toList(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isOwner = ref.watch(trainerAuthProvider) == "owner";
    final canEdit = isOwner || ref.watch(platformSettingsProvider).coachCanEditClientWorkouts;
    if (!canEdit) {
      return const Padding(
        padding: EdgeInsets.all(18),
        child: HintBox(
          text:
              "Only the owner can build, approve, or assign workout programs.",
        ),
      );
    }
    if (_activeDay == null) {
      return Stack(
        children: [
          SingleChildScrollView(
            key: const ValueKey("program-editor-scroll"),
            controller: _listScroll,
            primary: false,
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.clientId != null) ...[
                  const SectionLabel("Program"),
                  const SizedBox(height: 8),
                  AppField(
                    kind: FieldKind.name,
                    controller: _programName,
                    placeholder: "Program name",
                    onChanged: (_) {
                      if (_saveError != null) setState(() => _saveError = null);
                    },
                  ),
                  if (_saveError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(_saveError!, style: TextStyle(color: AppColors.statusYellow, fontSize: 12)),
                    ),
                  _templateBanner(),
                  const SizedBox(height: 14),
                ],
                ClientTipsField(controller: _tips, onChanged: (_) => _saveTips()),
                const SizedBox(height: 14),
                const SectionLabel("Workout Split"),
                if (_days.isEmpty)
                  const HintBox(
                    text:
                        "No days yet. Add Day 1 to start building this client's split (e.g. Push / Pull / Legs).",
                  ),
                if (_days.length > 1)
                  Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text(
                      "Press and hold a day to drag it into place.",
                      style: TextStyle(fontSize: 11, color: AppColors.mute, fontStyle: FontStyle.italic),
                    ),
                  ),
                ReorderableColumn(
                  itemCount: _days.length,
                  keyOf: (i) => _days[i].id,
                  enabled: _days.length > 1 && _confirmDeleteDayId == null,
                  onReorder: _reorderDays,
                  itemBuilder: (context, i) {
                  final day = _days[i];
                  return AppCard(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: _confirmDeleteDayId == day.id
                        ? _InlineDeleteConfirm(
                            label: 'Delete "${day.title}"?',
                            onConfirm: () {
                              _removeDay(day.id);
                              setState(() => _confirmDeleteDayId = null);
                            },
                            onCancel: () =>
                                setState(() => _confirmDeleteDayId = null),
                          )
                        : Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: TapHighlight(
                                  onTap: () => _openDay(day.id),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              day.title,
                                              style: TextStyle(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 15,
                                                color: AppColors.gold,
                                              ),
                                            ),
                                            Text(
                                              _dayCountLine(day),
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: AppColors.mute,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Icon(
                                        LucideIcons.chevronRight,
                                        size: 16,
                                        color: AppColors.mute,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _ReorderButton(
                                    icon: LucideIcons.chevronUp,
                                    disabled: i == 0,
                                    onTap: () => _moveDay(day.id, -1),
                                  ),
                                  const SizedBox(height: 2),
                                  _ReorderButton(
                                    icon: LucideIcons.chevronDown,
                                    disabled: i == _days.length - 1,
                                    onTap: () => _moveDay(day.id, 1),
                                  ),
                                ],
                              ),
                              IconButton(
                                onPressed: () => setState(
                                  () => _confirmDeleteDayId = day.id,
                                ),
                                icon: Icon(
                                  LucideIcons.trash2,
                                  size: 15,
                                  color: AppColors.danger,
                                ),
                              ),
                            ],
                          ),
                  );
                  },
                ),
                BtnGold(
                  full: true,
                  onPressed: _addDay,
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(LucideIcons.plus, size: 15),
                      SizedBox(width: 6),
                      Text("Add day"),
                    ],
                  ),
                ),
                if (_days.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          flex: 2,
                          child: OutlinedButton(
                            onPressed: _committing
                                ? null
                                : (widget.clientId != null
                                    ? _saveCurrent
                                    : () => setState(() {
                                        _sheetAsNew = false;
                                        _saving = true;
                                      })),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.gold,
                              side: BorderSide(color: AppColors.goldDim),
                              padding: const EdgeInsets.symmetric(vertical: 10),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(LucideIcons.save, size: 14),
                                const SizedBox(width: 6),
                                Text(
                                  _committing
                                      ? "Saving…"
                                      : (widget.clientId != null ? "Save" : "Save program"),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OriginPopupMenuButton<String>(
                          key: const Key("builder-program-menu"),
                          tooltip: "More",
                          icon: Icon(LucideIcons.ellipsis, size: 18, color: AppColors.gold),
                          onSelected: (value) {
                            if (_committing) return;
                            if (value == "template") {
                              _saveAsTemplate();
                              return;
                            }
                            if (value != "new") return;
                            if (widget.clientId != null) {
                              _promptSaveAsNew();
                              return;
                            }
                            setState(() {
                              _sheetAsNew = true;
                              _saving = true;
                            });
                          },
                          itemBuilder: (context) => [
                            const PopupMenuItem(value: "new", child: Text("Save as new program")),
                            if (widget.clientId != null)
                              const PopupMenuItem(value: "template", child: Text("Save as template")),
                          ],
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _confirmClear
                              ? Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton(
                                        onPressed: () {
                                          _saveDays(const [], explicitClear: true);
                                          setState(() {
                                            _activeDayId = null;
                                            _confirmClear = false;
                                          });
                                          _scrollEditorTop();
                                        },
                                        style: OutlinedButton.styleFrom(
                                          backgroundColor: const Color(
                                            0xFF6B3B3B,
                                          ),
                                          foregroundColor: const Color(
                                            0xFFF5A0A0,
                                          ),
                                          side: BorderSide.none,
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 10,
                                          ),
                                        ),
                                        child: const Text(
                                          "Yes",
                                          style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Expanded(
                                      child: OutlinedButton(
                                        onPressed: () => setState(
                                          () => _confirmClear = false,
                                        ),
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: AppColors.mute,
                                          side: BorderSide(
                                            color: AppColors.line,
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 10,
                                          ),
                                        ),
                                        child: const Text(
                                          "Cancel",
                                          style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                )
                              : OutlinedButton(
                                  onPressed: () =>
                                      setState(() => _confirmClear = true),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppColors.mute,
                                    side: BorderSide(
                                      color: AppColors.line,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 10,
                                    ),
                                  ),
                                  child: const Text(
                                    "Clear",
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (_saving)
            _SaveProgramSheet(
              clientId: widget.clientId,
              days: _days,
              libraryEntry: widget.libraryEntry,
              programId: _programId,
              asNew: _sheetAsNew,
              initialName: _sheetAsNew ? _copyName(_editingName() ?? "") : _editingName(),
              tips: _tips.text,
              onDone: () => setState(() => _saving = false),
              onProgramId: (id) => _programId = id,
              onSaveComplete: () {
                if (widget.onSaved != null) {
                  // A library page opened this builder — hand control back
                  // to its list. The days stay; Close does not wipe them.
                  widget.onSaved!();
                  return;
                }
                setState(() {
                  _confirmDeleteDay = false;
                  _saving = false;
                });
              },
            ),
        ],
      );
    }

    final activeDay = _activeDay!;
    void backToAllDays() {
      setState(() {
        _activeDayId = null;
        _confirmDeleteDay = false;
      });
      _scrollEditorTop();
    }
    return LocalBackScope(
      isOpen: true,
      onBack: backToAllDays,
      child: SingleChildScrollView(
        key: const ValueKey("program-day-scroll"),
        controller: _dayScroll,
        primary: false,
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextButton.icon(
              onPressed: backToAllDays,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.mute,
                padding: EdgeInsets.zero,
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: Icon(LucideIcons.chevronLeft, size: 15),
              label: const Text("All days", style: TextStyle(fontSize: 13)),
            ),
            const SizedBox(height: 14),
            if (_renaming)
              Row(
                children: [
                  Expanded(
                    child: _DayTitleField(
                      title: activeDay.title,
                      onChanged: (v) => _renameDay(activeDay.id, v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () => setState(() => _renaming = false),
                    child: const Text("Done"),
                  ),
                ],
              )
            else if (_confirmDeleteDay)
              _InlineDeleteConfirm(
                label: 'Delete "${activeDay.title}"?',
                onConfirm: () {
                  _removeDay(activeDay.id);
                  setState(() => _confirmDeleteDay = false);
                },
                onCancel: () => setState(() => _confirmDeleteDay = false),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: Text(
                      activeDay.title,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => setState(() => _renaming = true),
                    icon: Icon(
                      LucideIcons.edit3,
                      size: 15,
                      color: AppColors.mute,
                    ),
                  ),
                  IconButton(
                    onPressed: () => setState(() => _confirmDeleteDay = true),
                    icon: Icon(
                      LucideIcons.trash2,
                      size: 15,
                      color: AppColors.danger,
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 4),
            if (activeDay.isBoxingDay)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  _boxingSummary(activeDay),
                  style: TextStyle(
                    fontSize: 13,
                    color: activeDay.boxingClocksUnset ? AppColors.gold : AppColors.mute,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            _templateBanner(),
            if (activeDay.exercises.isEmpty)
              HintBox(
                text: !activeDay.isBoxingDay
                    ? 'No exercises yet for ${activeDay.title}. Tap "Add exercise" to pull from the library.'
                    : activeDay.boxing == null
                        ? 'No drills yet. Open Boxing setup to set the rounds, the round length, and the rest.'
                        : 'No drills yet. Tap "Add exercise" and choose gym exercises or boxing drills. Each one takes some of the ${activeDay.boxing!.totalRounds} rounds.',
              ),
            if (activeDay.exercises.isNotEmpty && widget.clientId != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  "Swipe an exercise left to exchange it.",
                  style: TextStyle(fontSize: 11, color: AppColors.mute),
                ),
              ),
            if (activeDay.exercises.length > 1)
              Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  "Press and hold an exercise to drag it into place.",
                  style: TextStyle(fontSize: 11, color: AppColors.mute, fontStyle: FontStyle.italic),
                ),
              ),
            ReorderableColumn(
              itemCount: activeDay.exercises.length,
              keyOf: (i) => activeDay.exercises[i].id,
              enabled: activeDay.exercises.length > 1,
              onReorder: _reorderExercises,
              itemBuilder: (context, i) {
              final ex = activeDay.exercises[i];
              final isSuperset = ex.supersetId != null;
              final groupContinues =
                  isSuperset &&
                  i + 1 < activeDay.exercises.length &&
                  activeDay.exercises[i + 1].supersetId == ex.supersetId;
              final canCouple =
                  i < activeDay.exercises.length - 1 && !isSuperset;
              final flagged = ex.clientNoteText != null;
              // Shared with the swipe action so the Exchange panel is the
              // same box as the card, corners included. The gap under the
              // card is not part of that box.
              final cardRadius = BorderRadius.circular(10);
              final cardMargin = EdgeInsets.only(bottom: groupContinues ? 4 : 12);
              final card = Container(
                margin: cardMargin,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.card,
                  border: Border.all(
                    color: flagged
                        ? const Color(0xFFA8632F)
                        : (isSuperset ? AppColors.gold : AppColors.line),
                  ),
                  borderRadius: cardRadius,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (flagged)
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0x1AC9784A),
                          border: Border.all(color: const Color(0xFFA8632F)),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: EdgeInsets.only(top: 1),
                              child: Icon(
                                LucideIcons.flag,
                                size: 14,
                                color: AppColors.warning,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    "Client flagged this${ex.clientNoteAt != null ? " — ${ex.clientNoteAt}" : ""}",
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: AppColors.warning,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    ex.clientNoteText ?? "",
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: AppColors.txt,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            TextButton(
                              onPressed: () => _resolveFlag(ex.id),
                              style: TextButton.styleFrom(
                                foregroundColor: AppColors.mute,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                minimumSize: Size.zero,
                              ),
                              child: const Text(
                                "Resolve",
                                style: TextStyle(fontSize: 11),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (isSuperset)
                      Padding(
                        padding: EdgeInsets.only(bottom: 6),
                        child: Text(
                          "SUPERSET",
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: AppColors.gold,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _exerciseNumber(i),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.gold,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                ex.name,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                ),
                              ),
                              if (_rationalePending.contains(ex.id))
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    "Writing a line…",
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: AppColors.mute,
                                      fontStyle: FontStyle.italic,
                                    ),
                                  ),
                                )
                              else if (filledText(ex.rationale) != null && _shownNote(ex).rationale != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    _shownNote(ex).rationale!,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: AppColors.mute,
                                      fontStyle: FontStyle.italic,
                                      height: 1.35,
                                    ),
                                  ),
                                ),
                              if (ex.group != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Tag(text: ex.group!, gold: true),
                                ),
                            ],
                          ),
                        ),
                        _ReorderButton(
                          icon: LucideIcons.chevronUp,
                          disabled: i == 0,
                          onTap: () => _moveExercise(i, -1),
                        ),
                        const SizedBox(width: 4),
                        _ReorderButton(
                          icon: LucideIcons.chevronDown,
                          disabled: i == activeDay.exercises.length - 1,
                          onTap: () => _moveExercise(i, 1),
                        ),
                        IconButton(
                          onPressed: () => _removeExercise(ex.id),
                          icon: Icon(
                            LucideIcons.trash2,
                            size: 15,
                            color: AppColors.danger,
                          ),
                        ),
                      ],
                    ),
                    if (activeDay.boxing != null) ...[
                      const SizedBox(height: 8),
                      _RoundsBox(
                        rounds: ex.rounds ?? 1,
                        total: activeDay.boxing!.totalRounds,
                        onChanged: (n) => _setRounds(ex, n),
                      ),
                    ],
                    if (!ex.boxingDrill) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: MiniField(kind: FieldKind.integer,
                            label: "Sets",
                            value: "${ex.sets}",
                            ph: "3",
                            onChange: (v) => _updateItem(
                              ex.id,
                              (e) =>
                                  e.copyWith(sets: int.tryParse(v) ?? e.sets),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: MiniField(kind: FieldKind.integer,
                            label: "Reps",
                            value: "${ex.reps}",
                            ph: "10",
                            onChange: (v) => _updateItem(
                              ex.id,
                              (e) =>
                                  e.copyWith(reps: int.tryParse(v) ?? e.reps),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: MiniField(kind: FieldKind.measure,
                            label: "Weight",
                            value: ex.weight ?? "",
                            ph: _blankValue(ex.weight) ? "Add weight" : "lbs",
                            attention: _blankValue(ex.weight),
                            onChange: (v) => _updateItem(
                              ex.id,
                              (e) => e.copyWith(weight: v),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: MiniField(kind: FieldKind.measure,
                            label: "Time",
                            value: ex.time ?? "",
                            ph: _needsClock(ex.time) ? "Needed" : "30s or 5m",
                            attention: _needsClock(ex.time),
                            onChange: (v) =>
                                _updateItem(ex.id, (e) => e.copyWith(time: v)),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: MiniField(kind: FieldKind.measure,
                            label: "Distance",
                            value: ex.distance ?? "",
                            ph: _blankValue(ex.distance) ? "Add distance" : "e.g. 1 mi",
                            attention: _blankValue(ex.distance),
                            onChange: (v) => _updateItem(
                              ex.id,
                              (e) => e.copyWith(distance: v),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: MiniField(kind: FieldKind.measure,
                            label: "Rest",
                            value: ex.rest ?? "",
                            ph: _needsClock(ex.rest) ? "Needed" : "60s or 3m",
                            attention: _needsClock(ex.rest),
                            onChange: (v) =>
                                _updateItem(ex.id, (e) => e.copyWith(rest: v)),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    _ExerciseNotesField(
                      key: ValueKey("notes-${ex.id}-${ex.exerciseId ?? ""}-${ex.name}"),
                      text: _notesFieldText(ex),
                      onChanged: (v) {
                        final text = v.trim();
                        _updateItem(
                          ex.id,
                          (e) => e.copyWith(
                            setNotes: true,
                            notes: text.isEmpty ? null : v,
                            notesByCoach: text.isNotEmpty,
                            setNotesSource: true,
                            notesExerciseId: e.exerciseId ?? e.id,
                            notesExerciseName: e.name,
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            color: AppColors.bg,
                            border: Border.all(color: AppColors.line),
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children:
                                [
                                  ("bilateral", "Bilateral"),
                                  ("unilateral", "Unilateral"),
                                ].map((opt) {
                                  final on = (ex.laterality) == opt.$1;
                                  return TapHighlight(
                                    onTap: () => _updateItem(
                                      ex.id,
                                      (e) => e.copyWith(laterality: opt.$1),
                                    ),
                                    borderRadius: BorderRadius.circular(5),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: on
                                            ? AppColors.gold
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: Text(
                                        opt.$2,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: on
                                              ? AppColors.onGold
                                              : AppColors.mute,
                                        ),
                                      ),
                                    ),
                                  );
                                }).toList(),
                          ),
                        ),
                        if (canCouple)
                          _MiniActionButton(
                            label: "Couple with next (superset)",
                            onTap: () => _coupleWithNext(i),
                          ),
                        if (isSuperset)
                          _MiniActionButton(
                            label: "Remove from superset",
                            onTap: () => _uncouple(ex.supersetId!),
                          ),
                      ],
                    ),
                    ],
                  ],
                ),
              );
              if (widget.clientId == null) return card;
              return SwipeReveal(
                borderRadius: cardRadius,
                actionMargin: cardMargin,
                onExchange: () => _exchangeExercise(ex),
                child: card,
              );
              },
            ),
            if (_roundError != null) ...[
              Text(
                _roundError!,
                style: TextStyle(color: AppColors.danger, fontSize: 13, fontWeight: FontWeight.w700, height: 1.35),
              ),
              const SizedBox(height: 8),
            ],
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _editBoxingProgram,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.gold,
                      side: BorderSide(color: AppColors.goldDim),
                      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        activeDay.isBoxingDay ? "Boxing setup" : "+ New boxing program",
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: BtnGold(
                    full: true,
                    onPressed: _addExercise,
                    child: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(LucideIcons.plus, size: 15),
                          SizedBox(width: 6),
                          Text("Add exercise"),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ReorderButton extends StatelessWidget {
  const _ReorderButton({
    required this.icon,
    required this.disabled,
    required this.onTap,
  });
  final IconData icon;
  final bool disabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TapHighlight(
      onTap: disabled ? null : onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.line),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Icon(
          icon,
          size: 13,
          color: disabled ? AppColors.line : AppColors.mute,
        ),
      ),
    );
  }
}

class _MiniActionButton extends StatelessWidget {
  const _MiniActionButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TapHighlight(
      onTap: onTap,
      borderRadius: BorderRadius.circular(7),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.line),
          borderRadius: BorderRadius.circular(7),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: AppColors.mute,
          ),
        ),
      ),
    );
  }
}

class _InlineDeleteConfirm extends StatelessWidget {
  const _InlineDeleteConfirm({
    required this.label,
    required this.onConfirm,
    required this.onCancel,
  });
  final String label;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 13, color: AppColors.errorText),
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton(
          onPressed: onConfirm,
          style: OutlinedButton.styleFrom(
            backgroundColor: AppColors.danger,
            foregroundColor: const Color(0xFFF5A0A0),
            side: BorderSide.none,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          ),
          child: const Text(
            "Delete",
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(width: 6),
        OutlinedButton(
          onPressed: onCancel,
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.mute,
            side: BorderSide(color: AppColors.line),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          ),
          child: const Text(
            "Cancel",
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

/// Mirrors SaveProgramDialog.jsx — snapshots the current day list under a
/// name into client.savedPrograms (+ the shared library), shown as a
/// bottom sheet over the day-list view.
class _SaveProgramSheet extends ConsumerStatefulWidget {
  const _SaveProgramSheet({
    required this.clientId,
    required this.days,
    required this.onDone,
    required this.onSaveComplete,
    required this.onProgramId,
    this.libraryEntry,
    this.programId,
    this.asNew = false,
    this.initialName,
    this.tips,
  });

  final String? clientId;
  final List<ProgramDay> days;
  final SavedProgram? libraryEntry;

  /// The program Review & Edit or a previous save is editing.
  final String? programId;

  /// Opened from the overflow menu. Save itself never mints a second program.
  final bool asNew;
  final String? initialName;

  /// Tips currently typed on the builder. Not taken from any other note.
  final String? tips;
  final VoidCallback onDone;
  final VoidCallback onSaveComplete;
  final ValueChanged<String> onProgramId;

  @override
  ConsumerState<_SaveProgramSheet> createState() => _SaveProgramSheetState();
}

class _SaveProgramSheetState extends ConsumerState<_SaveProgramSheet> {
  late final _name = TextEditingController(text: widget.initialName ?? widget.libraryEntry?.name ?? "");
  String? _err;
  bool _saved = false;
  bool _busy = false;

  /// The next save mints a new program. Save program itself does not.
  late bool _asNew = widget.asNew;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _err = "Give the program a name first.");
      return;
    }
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      final id = await persistBuiltProgram(
        ref: ref,
        clientId: widget.clientId,
        days: widget.days,
        name: name,
        asNew: _asNew,
        programId: _asNew ? null : widget.programId,
        libraryEntry: _asNew ? null : widget.libraryEntry,
        tips: widget.tips,
      );
      if (id.isNotEmpty) widget.onProgramId(id);
    } catch (e) {
      if (mounted) {
        setState(
          () => _err = "Couldn't save — check your connection and try again.",
        );
      }
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted) {
      setState(() {
        _saved = true;
        _asNew = false;
      });
    }
  }

  void _doReset() => widget.onSaveComplete();

  @override
  Widget build(BuildContext context) {
    final clientId = widget.clientId;
    final clientName = clientId != null
        ? ref
              .watch(trainerRosterProvider)
              .where((c) => c.id == clientId)
              .map((c) => c.name)
              .firstOrElse(null)
        : null;

    return Stack(
      children: [
        Positioned.fill(
          child: TapHighlight(
            onTap: _saved ? null : widget.onDone,
            child: Container(color: Colors.black54),
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
            ),
            child: SafeArea(
              top: false,
              child: _saved
                  ? _successContent(
                      name: _name.text.trim(),
                      clientName: clientName,
                    )
                  : _formContent(clientName: clientName),
            ),
          ),
        ),
      ],
    );
  }

  Widget _formContent({String? clientName}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          "Save Workout Program",
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
        ),
        const SizedBox(height: 4),
        if (clientName != null)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0x14D9D9D9),
              border: Border.all(color: AppColors.goldDim),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(LucideIcons.user, size: 13, color: AppColors.gold),
                const SizedBox(width: 8),
                Expanded(
                  child: RichText(
                    text: TextSpan(
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.mute,
                      ),
                      children: [
                        const TextSpan(text: "Will be assigned to "),
                        TextSpan(
                          text: clientName,
                          style: TextStyle(
                            color: AppColors.txt,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const TextSpan(
                          text: " and saved to the Programs Library.",
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          )
        else
          Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text(
              "Saving as a reusable template in the Programs Library — no client assigned yet.",
              style: TextStyle(fontSize: 13, color: AppColors.mute),
            ),
          ),
        AppField(kind: FieldKind.name, controller: _name, placeholder: "e.g. Push / Pull / Legs"),
        if (_err != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _err!,
              style: TextStyle(color: AppColors.errorText, fontSize: 12),
            ),
          ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: BtnGhost(
                onPressed: _busy ? null : widget.onDone,
                child: const Text("Cancel"),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: FluidActionButton(
                busy: _busy,
                onPressed: _save,
                child: const Text("Save program"),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _successContent({required String name, String? clientName}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 12),
        const Text("✓", style: TextStyle(fontSize: 36)),
        const SizedBox(height: 12),
        Text(
          '"$name" saved!',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 17,
            color: AppColors.grn,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          "Saved to ${clientName != null ? "$clientName's profile" : "Programs Library"}. You can keep editing — nothing has been reset.",
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: AppColors.mute),
        ),
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed: _doReset,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.mute,
              side: BorderSide(color: AppColors.line),
              padding: const EdgeInsets.symmetric(vertical: 11),
            ),
            child: const Text(
              "Close",
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            ),
          ),
        ),
      ],
    );
  }
}

extension _FirstOrElse<T> on Iterable<T> {
  T? firstOrElse(T? fallback) => isNotEmpty ? first : fallback;
}

/// Day title on the open program day. The controller lives for as long as
/// the field does, and the model is copied in only while the field is idle,
/// so a letter typed at the start does not send the caret to the end.
class _DayTitleField extends StatefulWidget {
  const _DayTitleField({required this.title, required this.onChanged});

  final String title;
  final ValueChanged<String> onChanged;

  @override
  State<_DayTitleField> createState() => _DayTitleFieldState();
}

class _DayTitleFieldState extends State<_DayTitleField> {
  late final SyncedTextController _text;

  @override
  void initState() {
    super.initState();
    _text = SyncedTextController(widget.title);
  }

  @override
  void didUpdateWidget(covariant _DayTitleField oldWidget) {
    super.didUpdateWidget(oldWidget);
    _text.sync(widget.title);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppField(
      kind: FieldKind.name,
      controller: _text.controller,
      focusNode: _text.focusNode,
      onChanged: widget.onChanged,
    );
  }
}

/// Exercise notes on a program day. A new controller used to be built on
/// every keystroke, which moved the caret.
class _ExerciseNotesField extends StatefulWidget {
  const _ExerciseNotesField({super.key, required this.text, required this.onChanged});

  final String text;
  final ValueChanged<String> onChanged;

  @override
  State<_ExerciseNotesField> createState() => _ExerciseNotesFieldState();
}

class _ExerciseNotesFieldState extends State<_ExerciseNotesField> {
  late final SyncedTextController _text;

  @override
  void initState() {
    super.initState();
    _text = SyncedTextController(widget.text);
  }

  @override
  void didUpdateWidget(covariant _ExerciseNotesField oldWidget) {
    super.didUpdateWidget(oldWidget);
    _text.sync(widget.text);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppField(
      controller: _text.controller,
      focusNode: _text.focusNode,
      placeholder: "Exercise notes / form cues (optional)",
      onChanged: widget.onChanged,
    );
  }
}

/// "[ 5 ] / 15 rounds" — the coach's allocation for one drill or exercise.
class _RoundsBox extends StatelessWidget {
  const _RoundsBox({required this.rounds, required this.total, required this.onChanged});

  final int rounds;
  final int total;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text("Rounds", style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.mute)),
        const SizedBox(width: 8),
        SizedBox(
          width: 64,
          child: MiniField(
            kind: FieldKind.integer,
            label: "",
            value: "$rounds",
            ph: "1",
            onChange: (v) {
              final n = int.tryParse(v);
              if (n == null) return;
              onChanged(n);
            },
          ),
        ),
        const SizedBox(width: 8),
        Text("/ $total rounds", style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
      ],
    );
  }
}
