import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/navigation/local_back_stack.dart";
import "../../../core/programs/plan_template.dart";
import "../../../core/programs/program_edit.dart";
import "../../../core/programs/suggested_days.dart";
import "../../../core/programs/suggested_days_view.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/ai_visibility.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/utils/notification_triggers.dart";
import "../../../core/utils/write_failure.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/client_record.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/models/nutrition_plan.dart";
import "../../../data/models/program_day.dart";
import "../../../data/models/saved_program.dart";
import "../../../data/providers/platform_settings_provider.dart";
import "../../../data/providers/program_draft_request.dart";
import "../../../data/providers/program_edit_focus.dart";
import "../../../data/providers/trainer_providers.dart";
import "../dashboard/live_workouts_card.dart";
import "../programs/nutrition_builder_screen.dart";
import "../programs/plan_template_flow.dart";
import "../programs/program_builder_screen.dart";
import "../schedule/client_search_picker.dart";
import "client_food_log_view.dart";

/// Owners keep a drafting error as written. Coaches and clients never see
/// the word AI in it.
String staffDraftText(String message, {required bool isOwner}) {
  if (isOwner) return message;
  final safe = ownerOnlyAiText(message, isOwner: false);
  if (safe.isEmpty) return "Couldn't draft this program right now.";
  return safe;
}

/// Writes the saved-program list and the live split in one patch, then
/// mirrors both onto the in-memory record when that client is loaded.
Future<void> saveClientProgramAndSplit({
  required WidgetRef ref,
  required String clientId,
  required List<SavedProgram> programs,
  List<ProgramDay>? days,
  bool allowEmptyDays = false,
}) async {
  final writeDays = days != null && (days.isNotEmpty || allowEmptyDays);
  await SupabaseService.updateClientWorkoutProgram(
    clientId,
    savedPrograms: programs,
    programDays: writeDays ? days : null,
    allowEmptyDays: allowEmptyDays,
  );
  if (!ref.read(trainerClientRecordsProvider).containsKey(clientId)) return;
  ref.read(trainerClientRecordsProvider.notifier).update(clientId, (r) {
    return r.copyWith(
      savedPrograms: programs,
      programDays: writeDays ? days : r.programDays,
    );
  });
}

/// Puts [program] on another client and makes it that client's live split.
Future<void> copyWorkoutOntoClient({
  required WidgetRef ref,
  required String clientId,
  required String clientName,
  required String? email,
  required SavedProgram program,
}) async {
  final targetRecord = await SupabaseService.loadClientRecord(clientId);
  final assigned = assignLibraryProgram(
    programs: targetRecord.savedPrograms,
    template: program,
    modifiedAt: stamp(),
    clientId: clientId,
    clientName: clientName,
  );
  await saveClientProgramAndSplit(
    ref: ref,
    clientId: clientId,
    programs: assigned.programs,
    days: assigned.program.programDays,
  );
  notifyPlanAssigned(toEmail: email ?? "", toName: clientName, kind: "workout", profileId: clientId);
  if (assigned.created) {
    SupabaseService.notifyProgramReady(clientId: clientId, kind: "workout", programId: assigned.program.id);
  }
}

/// Mirrors PlansArea.jsx — 3 sub-tabs: Training (the client's one current
/// program), Nutrition, Programs (drafts, nutrition, and the library).
/// inline — no separate "build" gate), Nutrition (NutritionBuilder),
/// Programs (this client's AI drafts + saved programs + the shared
/// template library — see ProgramsPanel.jsx). Owner-only, no exceptions —
/// generating, approving, or assigning a workout/nutrition program is a
/// hard owner-exclusive capability, same as Reports/Memberships/Waivers.
class PlansTab extends ConsumerStatefulWidget {
  const PlansTab({super.key, required this.clientId, required this.sub, required this.onSubChanged});

  final String clientId;

  /// Which of training / nutrition / programs is showing. Owned by
  /// TrainerView rather than here, so the sub-tab is part of the same back
  /// history as the client's main tabs — back from Nutrition goes to
  /// Training, not straight out of the client.
  final String sub;
  final ValueChanged<String> onSubChanged;

  @override
  ConsumerState<PlansTab> createState() => _PlansTabState();
}

class _PlansTabState extends ConsumerState<PlansTab> {
  String get _sub => widget.sub;

  Widget _planTabs() {
    const tabs = [("training", "Training"), ("nutrition", "Nutrition"), ("programs", "Programs"), ("food", "Food log")];
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: AppColors.card, border: Border.all(color: AppColors.line), borderRadius: BorderRadius.circular(10)),
      child: Row(
        children: [
          for (final t in tabs)
            Expanded(
              child: TapHighlight(
                onTap: () => widget.onSubChanged(t.$1),
                borderRadius: BorderRadius.circular(7),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: _sub == t.$1 ? AppColors.txt : Colors.transparent, borderRadius: BorderRadius.circular(7)),
                  child: Text(
                    t.$2,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _sub == t.$1 ? AppColors.bg : AppColors.mute),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final records = ref.watch(trainerClientRecordsProvider);
    final record = records[widget.clientId];
    if (record == null) return const SizedBox.shrink();

    final isOwner = ref.watch(trainerAuthProvider) == "owner";
    final canEdit = isOwner || ref.watch(platformSettingsProvider).coachCanEditClientWorkouts;
    final logButton = Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
      child: BtnGold(
        full: true,
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => LiveWorkoutPage(
              clientId: widget.clientId,
              clientName: ref.read(trainerRosterProvider).where((c) => c.id == widget.clientId).map((c) => c.name).firstOrNull ?? "Client",
            ),
          ),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.play, size: 14),
            SizedBox(width: 6),
            Text("Log workout"),
          ],
        ),
      ),
    );
    // Logging a workout is not editing the program. The button stays even
    // when a coach is not allowed to build or assign programs.
    if (!canEdit && _sub != "food") {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          logButton,
          _planTabs(),
          const Expanded(
            child: Padding(
              padding: EdgeInsets.all(18),
              child: HintBox(
                text: "Only the owner can build, approve, or assign workout and nutrition programs.",
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        logButton,
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
          child: _planTabs(),
        ),
        Expanded(
          child: switch (_sub) {
            "training" => _CurrentProgramPage(clientId: widget.clientId),
            "nutrition" => NutritionBuilderScreen(clientId: widget.clientId, existing: record.nutrition),
            "food" => ClientFoodLogView(clientId: widget.clientId),
            _ => SingleChildScrollView(
                padding: const EdgeInsets.all(18),
                child: _ProgramsPanel(
                  clientId: widget.clientId,
                  record: record,
                  onEditWorkout: () => widget.onSubChanged("training"),
                  onEditNutrition: () => widget.onSubChanged("nutrition"),
                ),
              ),
          },
        ),
      ],
    );
  }
}

/// Mirrors ProgramsPanel.jsx — AI draft review, this client's nutrition
/// programs, and the shared template library. The current workout program
/// is on the Training tab.
class _ProgramsPanel extends ConsumerStatefulWidget {
  const _ProgramsPanel({required this.clientId, required this.record, required this.onEditWorkout, required this.onEditNutrition});

  final String clientId;
  final ClientRecord record;
  final VoidCallback onEditWorkout;
  final VoidCallback onEditNutrition;

  @override
  ConsumerState<_ProgramsPanel> createState() => _ProgramsPanelState();
}

class _ProgramsPanelState extends ConsumerState<_ProgramsPanel> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final next = ref.read(programDraftRequestProvider);
      if (next == null || next.clientId != widget.clientId) return;
      ref.read(programDraftRequestProvider.notifier).clear();
      _draftFromRefresh(next.kind);
    });
  }

  bool _generatingWorkoutDraft = false;
  bool _regeneratingWorkoutDraft = false;
  bool _generatingNutritionDraft = false;
  bool _regeneratingNutritionDraft = false;
  bool _busy = false;
  String? _error;
  String _libraryTab = "training";

  /// Library sub-tabs visited, so back steps through them before leaving
  /// the Plans tab.
  final List<String> _libraryTabHistory = [];

  ClientRecord get _record => ref.watch(trainerClientRecordsProvider)[widget.clientId] ?? widget.record;

  String _staffText(String message) =>
      staffDraftText(message, isOwner: ref.read(trainerAuthProvider) == "owner");

  void _showAlert(String message) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        content: Text(message),
        actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text("OK"))],
      ),
    );
  }

  Future<bool> _confirm(String message, {String confirmLabel = "Confirm"}) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text("Cancel")),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(confirmLabel)),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _refreshClient() async {
    try {
      final fresh = await SupabaseService.loadClientRecord(widget.clientId);
      ref.read(trainerClientRecordsProvider.notifier).update(widget.clientId, (_) => fresh);
    } catch (_) {}
  }

  // ── Workout AI draft ────────────────────────────────────────────────

  /// O3: rebuild the program from the newest intake. Owner only, here and
  /// on the server (the generate functions refuse anyone else).
  Future<void> _draftFromRefresh(String kind) async {
    if (ref.read(trainerAuthProvider) != "owner") return;
    final nutrition = kind == "nutrition";
    final hasProgram = nutrition
        ? _record.savedNutritionPrograms.isNotEmpty
        : _record.savedPrograms.isNotEmpty;
    try {
      final res = nutrition
          ? await SupabaseService.generateAiNutritionProgram(widget.clientId, forceRegenerate: hasProgram)
          : await SupabaseService.generateAiWorkoutProgram(widget.clientId, forceRegenerate: hasProgram);
      if (res["ok"] == false) {
        _showAlert(res["reason"] == "intakes-incomplete" || res["reason"] == "nutrition-intake-incomplete"
            ? "That intake isn't marked complete yet."
            : "Couldn't rebuild the program from the new intake.");
        return;
      }
      await SupabaseService.clearProgramRefresh(widget.clientId, kind);
      ref.read(trainerClientRecordsProvider.notifier).update(widget.clientId, (r) {
        final flags = Map<String, String>.from(r.programRefresh)..remove(kind);
        return r.copyWith(programRefresh: flags);
      });
    } catch (e) {
      _showAlert(_staffText(e.toString().replaceFirst("Exception: ", "")));
    }
    await _refreshClient();
  }

  Future<void> _generateWorkoutDraft() async {
    setState(() => _generatingWorkoutDraft = true);
    try {
      final res = await SupabaseService.generateAiWorkoutProgram(widget.clientId);
      if (res["ok"] == false) {
        _showAlert(res["reason"] == "intakes-incomplete" ? "The Personalized Training Intake isn't marked complete yet." : "A workout program already exists for this client.");
      }
    } catch (e) {
      _showAlert(_staffText(e.toString().replaceFirst("Exception: ", "")));
    }
    await _refreshClient();
    if (mounted) setState(() => _generatingWorkoutDraft = false);
  }

  Future<void> _regenerateWorkoutDraft() async {
    final ok = await _confirm(
      "Draft a fresh workout program from this client's current Personalized Training Intake answers? This creates a new draft to review — nothing changes until you approve it.",
      confirmLabel: "Draft fresh workout",
    );
    if (!ok) return;
    setState(() => _regeneratingWorkoutDraft = true);
    try {
      await SupabaseService.generateAiWorkoutProgram(widget.clientId, forceRegenerate: true);
    } catch (e) {
      _showAlert(_staffText(e.toString().replaceFirst("Exception: ", "")));
    }
    await _refreshClient();
    if (mounted) setState(() => _regeneratingWorkoutDraft = false);
  }

  Future<void> _approveWorkoutDraft(SavedProgram draft) async {
    if (!await _confirmReplaceLiveSplit()) return;
    final next = _record.savedPrograms.map((p) => p.id == draft.id ? withApprovedLabel(p) : p).toList();
    final active = next.firstWhere((p) => p.id == draft.id);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // One patch: the program becomes active and the live split becomes
      // its days, so Training and the client show the same program.
      await saveClientProgramAndSplit(
        ref: ref,
        clientId: widget.clientId,
        programs: next,
        days: active.programDays,
      );
      ref.read(programEditFocusProvider.notifier).set(widget.clientId, active.id);
    } catch (e) {
      if (mounted) {
        setState(() => _error = writeFailureMessage(e, whatFailed: "Couldn't assign this program"));
      }
      if (mounted) setState(() => _busy = false);
      return;
    }
    if (mounted) setState(() => _busy = false);
    await SupabaseService.clearProgramRefresh(widget.clientId, "training");
    ref.read(trainerClientRecordsProvider.notifier).update(widget.clientId, (r) {
      final flags = Map<String, String>.from(r.programRefresh)..remove("training");
      return r.copyWith(programRefresh: flags);
    });
    _notifyClientPlanAssigned("workout");
    SupabaseService.notifyProgramReady(clientId: widget.clientId, kind: "workout", programId: draft.id);
  }

  Future<void> _discardWorkoutDraft(SavedProgram draft) async {
    await _writeSavedPrograms(_record.savedPrograms.where((p) => p.id != draft.id).toList());
    await _clearLiveSplitIfItMirrors(draft);
  }

  /// "Review & Edit" copies a program's days verbatim into the client's live
  /// split ([_editWorkout] below), which is what the Training sub-tab shows
  /// and the client's own plan reads. Deleting the program therefore has to
  /// clear that copy too — otherwise the Training tab (and the client) keep
  /// showing a program that no longer exists anywhere else.
  ///
  /// Matched on the exact set of day ids: ids are unique per program (the
  /// generator and the builder both mint fresh ones), so this reliably
  /// catches a loaded copy — including one whose exercises the coach has
  /// since edited, since editing exercises never changes a day's id — while
  /// never touching a split the coach built independently.
  Future<void> _clearLiveSplitIfItMirrors(SavedProgram p) async {
    if (!_liveSplitMirrors(p)) return;
    try {
      await SupabaseService.updateClientProgramDays(widget.clientId, const [], allowEmpty: true);
      ref.read(trainerClientRecordsProvider.notifier).update(widget.clientId, (r) => r.copyWith(programDays: const []));
    } catch (_) {
      if (mounted) setState(() => _error = "Deleted, but the working copy in the Training tab couldn't be cleared — check your connection and try again.");
    }
  }

  bool _liveSplitMirrors(SavedProgram p) {
    final liveIds = _record.programDays.map((d) => d.id).toSet();
    if (liveIds.isEmpty) return false;
    final programIds = p.programDays.map((d) => d.id).toSet();
    return liveIds.length == programIds.length && liveIds.containsAll(programIds);
  }

  Future<void> _editWorkout(SavedProgram p) async {
    setState(() => _busy = true);
    ref.read(programEditFocusProvider.notifier).set(widget.clientId, p.id);
    await _loadIntoLiveSplit(p);
    if (mounted) setState(() => _busy = false);
    widget.onEditWorkout();
  }

  /// Copies [p]'s days into the client's live split — what the Training
  /// sub-tab shows.
  ///
  /// Assigning a program and approving an AI draft both used to write only
  /// `savedPrograms`, leaving `programDays` untouched. The program appeared
  /// under Programs while the Training tab still read "No days yet. Add Day
  /// 1 to start building this client's split", which looks exactly like the
  /// assignment having failed. Only "Review & Edit" ever filled it in.
  Future<bool> _loadIntoLiveSplit(SavedProgram p) async {
    try {
      await SupabaseService.updateClientProgramDays(widget.clientId, p.programDays);
      ref.read(trainerClientRecordsProvider.notifier).update(widget.clientId, (r) => r.copyWith(programDays: p.programDays));
      return true;
    } catch (e) {
      if (mounted) {
        setState(() => _error = writeFailureMessage(e, whatFailed: "Assigned, but the Training tab couldn't be updated"));
      }
      return false;
    }
  }

  /// Asks before replacing a split the coach has built but not saved as a
  /// program — those days exist nowhere else, so overwriting them silently
  /// would throw away work with no way back.
  Future<bool> _confirmReplaceLiveSplit() async {
    final live = _record.programDays;
    if (live.isEmpty) return true;
    // A split that mirrors a program they already hold is a loaded copy, not
    // unsaved work — replacing that needs no ceremony.
    if (_record.savedPrograms.any(_liveSplitMirrors)) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        content: Text(
          "The Training tab has ${live.length} day${live.length == 1 ? "" : "s"} that isn't saved as a program. "
          "Assigning this one replaces it.\n\nSave it as a program first if you want to keep it.",
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text("Cancel")),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text("Replace")),
        ],
      ),
    );
    return ok == true;
  }

  /// Push (and text, when the client opted in) that a plan was assigned.
  /// The ready email is a separate once-per-program note. Looked up fresh
  /// off the roster each call rather than cached, since this tab can stay
  /// open across a roster refresh.
  void _notifyClientPlanAssigned(String kind) {
    final matches = ref.read(trainerRosterProvider).where((c) => c.id == widget.clientId);
    if (matches.isEmpty) return;
    final info = matches.first;
    notifyPlanAssigned(toEmail: info.email ?? "", toName: info.name, kind: kind, profileId: info.id);
  }

  Future<void> _writeSavedPrograms(List<SavedProgram> next) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await SupabaseService.updateClientSavedPrograms(widget.clientId, next);
      ref.read(trainerClientRecordsProvider.notifier).update(widget.clientId, (r) => r.copyWith(savedPrograms: next));
    } catch (e) {
      if (mounted) setState(() => _error = "Couldn't save — check your connection and try again.");
    }
    if (mounted) setState(() => _busy = false);
  }

  // ── Nutrition AI draft ──────────────────────────────────────────────

  Future<void> _generateNutritionDraft() async {
    setState(() => _generatingNutritionDraft = true);
    try {
      final res = await SupabaseService.generateAiNutritionProgram(widget.clientId);
      if (res["ok"] == false) {
        _showAlert(res["reason"] == "nutrition-intake-incomplete" ? "The Nutrition Intake isn't marked complete yet." : "A draft already exists for this client.");
      }
    } catch (e) {
      _showAlert(_staffText(e.toString().replaceFirst("Exception: ", "")));
    }
    await _refreshClient();
    if (mounted) setState(() => _generatingNutritionDraft = false);
  }

  Future<void> _regenerateNutritionDraft() async {
    final ok = await _confirm(
      "Draft fresh targets from this client's current Nutrition Intake answers? This creates a new draft to review — nothing changes until you apply it.",
      confirmLabel: "Draft fresh targets",
    );
    if (!ok) return;
    setState(() => _regeneratingNutritionDraft = true);
    try {
      await SupabaseService.generateAiNutritionProgram(widget.clientId, forceRegenerate: true);
    } catch (e) {
      _showAlert(_staffText(e.toString().replaceFirst("Exception: ", "")));
    }
    await _refreshClient();
    if (mounted) setState(() => _regeneratingNutritionDraft = false);
  }

  Future<void> _approveNutritionDraft(NutritionProgramEntry draft) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final nextPrograms = _record.savedNutritionPrograms
          .map((p) => p.id == draft.id
              ? p.copyWith(status: "active", createdBy: createdByAfterApproval(p.createdBy), updateCreatedBy: true)
              : p)
          .toList();
      final nextPlan = (_record.nutrition ?? const NutritionPlan()).copyWith(
        trainingTargets: draft.trainingTargets,
        restTargets: draft.restTargets,
        mealBudgets: draft.mealBudgets,
        guidelines: draft.guidelines,
      );
      await SupabaseService.updateClientNutrition(widget.clientId, nextPlan);
      await SupabaseService.updateClientSavedNutritionPrograms(widget.clientId, nextPrograms);
      ref.read(trainerClientRecordsProvider.notifier).update(widget.clientId, (r) {
        final flags = Map<String, String>.from(r.programRefresh)..remove("nutrition");
        return r.copyWith(nutrition: nextPlan, savedNutritionPrograms: nextPrograms, programRefresh: flags);
      });
      await SupabaseService.clearProgramRefresh(widget.clientId, "nutrition");
      _notifyClientPlanAssigned("nutrition");
      SupabaseService.notifyProgramReady(clientId: widget.clientId, kind: "nutrition", programId: draft.id);
    } catch (e) {
      if (mounted) setState(() => _error = "Couldn't apply this draft — check your connection and try again.");
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _discardNutritionDraft(String id) => _writeSavedNutritionPrograms(_record.savedNutritionPrograms.where((p) => p.id != id).toList());

  /// The nutrition counterpart of [_clearLiveSplitIfItMirrors]. Approving a
  /// draft copies its targets into the client's live nutrition plan (see
  /// [_approveNutritionDraft]) — what the Nutrition sub-tab and the client's
  /// own plan read — so deleting the program has to clear those copied
  /// values too. Only the fields the program actually owns are reset; meals,
  /// grocery items and attachments are the coach's separate work and are
  /// left untouched.
  Future<void> _clearLiveNutritionIfItMirrors(NutritionProgramEntry p) async {
    final live = _record.nutrition;
    if (live == null) return;
    // An entry with nothing set would "match" any empty plan — only act when
    // the program genuinely carries targets.
    final hasTargets = p.trainingTargets.asMap().values.any((v) => v != null && v.isNotEmpty) ||
        p.restTargets.asMap().values.any((v) => v != null && v.isNotEmpty);
    if (!hasTargets) return;
    if (!_sameTargets(live.trainingTargets, p.trainingTargets) || !_sameTargets(live.restTargets, p.restTargets)) return;
    final next = NutritionPlan(
      breakfast: live.breakfast,
      lunch: live.lunch,
      dinner: live.dinner,
      snacks: live.snacks,
      smoothies: live.smoothies,
      extraGroceryItems: live.extraGroceryItems,
      attachments: live.attachments,
    );
    try {
      await SupabaseService.updateClientNutrition(widget.clientId, next);
      ref.read(trainerClientRecordsProvider.notifier).update(widget.clientId, (r) => r.copyWith(nutrition: next));
    } catch (_) {
      if (mounted) setState(() => _error = "Deleted, but this client's live targets couldn't be cleared — check your connection and try again.");
    }
  }

  bool _sameTargets(MacroTargets a, MacroTargets b) {
    final am = a.asMap();
    final bm = b.asMap();
    return am.keys.every((k) => am[k] == bm[k]);
  }

  Future<void> _writeSavedNutritionPrograms(List<NutritionProgramEntry> next) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await SupabaseService.updateClientSavedNutritionPrograms(widget.clientId, next);
      ref.read(trainerClientRecordsProvider.notifier).update(widget.clientId, (r) => r.copyWith(savedNutritionPrograms: next));
    } catch (e) {
      if (mounted) setState(() => _error = "Couldn't save — check your connection and try again.");
    }
    if (mounted) setState(() => _busy = false);
  }

  // ── Assign to another client ────────────────────────────────────────

  Future<void> _assignNutritionElsewhere(NutritionProgramEntry p) async {
    final target = await _pickClient();
    if (target == null) return;
    setState(() => _busy = true);
    try {
      final targetRecord = await SupabaseService.loadClientRecord(target.id);
      final copy = NutritionProgramEntry(
        id: "${DateTime.now().microsecondsSinceEpoch}",
        name: p.name,
        status: "active",
        source: "coach",
        trainingTargets: p.trainingTargets,
        restTargets: p.restTargets,
        mealBudgets: p.mealBudgets,
        guidelines: p.guidelines,
        createdAt: stamp(),
      );
      await SupabaseService.updateClientSavedNutritionPrograms(target.id, [...targetRecord.savedNutritionPrograms, copy]);
      notifyPlanAssigned(toEmail: target.email ?? "", toName: target.name, kind: "nutrition", profileId: target.id);
      SupabaseService.notifyProgramReady(clientId: target.id, kind: "nutrition", programId: copy.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Assigned to ${target.name}.")));
      }
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't assign — check your connection and try again.")));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<dynamic> _pickClient() {
    final roster = ref.read(trainerRosterProvider);
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom, left: 18, right: 18, top: 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SectionLabel("Assign to another client"),
            const SizedBox(height: 8),
            ClientSearchPicker(roster: roster, exclude: [widget.clientId], onSelect: (c) => Navigator.of(ctx).pop(c)),
          ],
        ),
      ),
    );
  }

  String _trainingMeta(ClientTrainingProgramLine line, bool isOwner) {
    final count = "${line.program.programDays.length} day split";
    final who = visibleProgramAttribution(line.program.coachName, status: line.program.status, isOwner: isOwner);
    if (who.isEmpty) return count;
    return "$count · $who";
  }

  List<Widget> _trainingProgramList(ClientRecord record, bool isOwner) {
    final lines = clientTrainingProgramLines(programs: record.savedPrograms, liveDays: record.programDays);
    if (lines.isEmpty) {
      return const [
        Padding(padding: EdgeInsets.only(bottom: 16), child: HintBox(text: "No training programs assigned yet.")),
      ];
    }
    return [
      for (final line in lines)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: AppCard(
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(line.program.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                      const SizedBox(height: 2),
                      Text(_trainingMeta(line, isOwner), style: TextStyle(fontSize: 12, color: AppColors.mute)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Tag(text: line.label, gold: line.isCurrent),
              ],
            ),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final isOwner = ref.watch(trainerAuthProvider) == "owner";
    final record = _record;
    final workoutDrafts = record.savedPrograms.where((p) => p.source == "ai" && p.status == "draft").toList();
    final nutritionDrafts = record.savedNutritionPrograms.where((p) => p.source == "ai" && p.status == "draft").toList();
    final nutritionPrograms = record.savedNutritionPrograms.where((p) => !(p.source == "ai" && p.status == "draft")).toList();
    final hasAnyAiWorkout = record.savedPrograms.any((p) => p.source == "ai");
    final hasAnyAiNutrition = record.savedNutritionPrograms.any((p) => p.source == "ai");
    final workoutLibrary = ref.watch(programsLibraryProvider);
    final nutritionLibrary = ref.watch(nutritionLibraryProvider);

    return LocalBackScope(
      isOpen: _libraryTabHistory.isNotEmpty,
      onBack: () => setState(() => _libraryTab = _libraryTabHistory.removeLast()),
      child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_error != null)
          Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_error!, style: TextStyle(color: AppColors.errorText, fontSize: 12))),

        // ── AI workout draft ──
        if (isOwner && workoutDrafts.isEmpty)
          Container(
            padding: const EdgeInsets.all(14),
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(color: AppColors.card, border: Border.all(color: AppColors.line), borderRadius: BorderRadius.circular(12)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(hasAnyAiWorkout ? "Regenerate from their Training Intake" : "Draft a workout", style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  hasAnyAiWorkout
                      ? "If this client has updated their Personalized Training Intake answers, draft a fresh split from their current answers. You'll review it here before anything changes."
                      : "This client's Personalized Training Intake is complete but no draft has been created yet. Draft a weekly split from their intake answers — you'll review it here before assigning it.",
                  style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.5),
                ),
                const SizedBox(height: 10),
                if (isOwner)
                  BtnGold(
                    full: true,
                    onPressed: (_generatingWorkoutDraft || _regeneratingWorkoutDraft) ? null : (hasAnyAiWorkout ? _regenerateWorkoutDraft : _generateWorkoutDraft),
                    child: Text(_generatingWorkoutDraft || _regeneratingWorkoutDraft
                        ? "Generating…"
                        : hasAnyAiWorkout
                            ? "Regenerate draft"
                            : "Draft a workout"),
                  )
                else
                  Text("Only the owner can draft a program.", style: TextStyle(fontSize: 12, color: AppColors.mute, fontStyle: FontStyle.italic)),
              ],
            ),
          ),
        if (isOwner)
        for (final p in workoutDrafts)
          Container(
            padding: const EdgeInsets.all(14),
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(color: AppColors.gold.withValues(alpha: 0.08), border: Border.all(color: AppColors.goldDim), borderRadius: BorderRadius.circular(12)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                const SizedBox(height: 6),
                Text(
                  coachDraftCount(p),
                  style: TextStyle(fontSize: 12, color: AppColors.mute),
                ),
                if (p.repGoalWarning != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    key: Key("rep-goal-warning-${p.id}"),
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: AppColors.gold.withValues(alpha: 0.14),
                      border: Border.all(color: AppColors.gold),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Icon(LucideIcons.triangleAlert, size: 14, color: AppColors.gold),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            p.repGoalWarning!,
                            style: TextStyle(fontSize: 12, height: 1.4, fontWeight: FontWeight.w600, color: AppColors.txt),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (p.programNote != null) ...[
                  const SizedBox(height: 8),
                  _DraftNote(icon: LucideIcons.info, text: p.programNote!),
                ],
                if (p.suggestedNote != null) ...[
                  const SizedBox(height: 8),
                  _DraftNote(icon: LucideIcons.sparkles, text: p.suggestedNote!),
                ],
                const SizedBox(height: 8),
                const HintBox(text: "Not visible to this client until you approve it. Review the days, edit anything that needs a coach's touch, then approve to assign it."),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: BtnGold(onPressed: _busy ? null : () => _editWorkout(p), child: const Text("Review & Edit"))),
                    const SizedBox(width: 6),
                    Expanded(child: BtnGold(onPressed: _busy ? null : () => _approveWorkoutDraft(p), child: const Text("Approve & Assign"))),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    if (isOwner) ...[
                      Expanded(
                        child: BtnGhost(
                          onPressed: _regeneratingWorkoutDraft ? null : _regenerateWorkoutDraft,
                          child: Text(_regeneratingWorkoutDraft ? "Regenerating…" : "Regenerate"),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _busy ? null : () => _discardWorkoutDraft(p),
                        style: OutlinedButton.styleFrom(side: BorderSide(color: AppColors.danger), foregroundColor: AppColors.errorText),
                        child: const Text("Discard"),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

        // ── AI nutrition draft ──
        if (isOwner && nutritionDrafts.isEmpty)
          Container(
            padding: const EdgeInsets.all(14),
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(color: AppColors.card, border: Border.all(color: AppColors.line), borderRadius: BorderRadius.circular(12)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(hasAnyAiNutrition ? "Regenerate Nutrition Targets from Intake" : "Draft nutrition targets", style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                const SizedBox(height: 6),
                Text(
                  hasAnyAiNutrition
                      ? "If this client has updated their Nutrition Intake answers since their targets were last set, draft a fresh set from their current answers. You'll review it here before anything changes."
                      : "This client's Nutrition Intake is complete but no draft has been created yet. Draft whole-number Training/Rest Day targets from their intake answers — you'll review it here before anything is applied.",
                  style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.5),
                ),
                const SizedBox(height: 10),
                if (isOwner)
                  BtnGold(
                    full: true,
                    onPressed: (_generatingNutritionDraft || _regeneratingNutritionDraft) ? null : (hasAnyAiNutrition ? _regenerateNutritionDraft : _generateNutritionDraft),
                    child: Text(_generatingNutritionDraft || _regeneratingNutritionDraft
                        ? "Generating…"
                        : hasAnyAiNutrition
                            ? "Regenerate targets"
                            : "Draft nutrition targets"),
                  )
                else
                  Text("Only the owner can draft a program.", style: TextStyle(fontSize: 12, color: AppColors.mute, fontStyle: FontStyle.italic)),
              ],
            ),
          ),
        if (isOwner)
        for (final p in nutritionDrafts)
          Container(
            padding: const EdgeInsets.all(14),
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(color: AppColors.gold.withValues(alpha: 0.08), border: Border.all(color: AppColors.goldDim), borderRadius: BorderRadius.circular(12)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text("Calorie and macro targets are ready", style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
                  ],
                ),
                const SizedBox(height: 6),
                Text("Training: ${p.trainingTargets.calories ?? "—"} kcal", style: TextStyle(fontSize: 12, color: AppColors.mute)),
                Text("Rest: ${p.restTargets.calories ?? "—"} kcal", style: TextStyle(fontSize: 12, color: AppColors.mute)),
                const SizedBox(height: 8),
                const HintBox(text: "Approving fills in this client's Training/Rest Day Targets and Calorie Budget from this draft. Review it first if you'd like to adjust anything."),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: BtnGold(onPressed: _busy ? null : () => widget.onEditNutrition(), child: const Text("Review & Edit"))),
                    const SizedBox(width: 6),
                    Expanded(child: BtnGold(onPressed: _busy ? null : () => _approveNutritionDraft(p), child: const Text("Approve & Assign"))),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    if (isOwner) ...[
                      Expanded(
                        child: BtnGhost(
                          onPressed: _regeneratingNutritionDraft ? null : _regenerateNutritionDraft,
                          child: Text(_regeneratingNutritionDraft ? "Regenerating…" : "Regenerate"),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _busy ? null : () => _discardNutritionDraft(p.id),
                        style: OutlinedButton.styleFrom(side: BorderSide(color: AppColors.danger), foregroundColor: AppColors.errorText),
                        child: const Text("Discard"),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

        const SectionLabel("This Client's Training Programs"),
        const SizedBox(height: 8),
        ..._trainingProgramList(record, isOwner),
        const SectionLabel("This Client's Nutrition Programs"),
        const SizedBox(height: 8),
        if (nutritionPrograms.isEmpty) const Padding(padding: EdgeInsets.only(bottom: 16), child: HintBox(text: "No nutrition programs assigned yet."))
        else
          ...nutritionPrograms.map((p) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _ProgramCard(
                  name: p.name,
                  meta: "${p.trainingTargets.calories ?? "—"} kcal/day"
                      "${() { final who = visibleProgramAttribution(p.createdBy, status: p.status, isOwner: isOwner); return who.isEmpty ? "" : " · $who"; }()}"
                      "${p.createdAt != null ? " · ${p.createdAt}" : ""}",
                  assigned: p.status == "active",
                  archived: p.status == "archived",
                  busy: _busy,
                  onEdit: () => widget.onEditNutrition(),
                  onArchiveToggle: () => _writeSavedNutritionPrograms(
                    _record.savedNutritionPrograms.map((x) => x.id == p.id ? x.copyWith(status: x.status == "archived" ? "active" : "archived") : x).toList(),
                  ),
                  onDuplicate: () async {
                    final id = "${DateTime.now().microsecondsSinceEpoch}";
                    await _writeSavedNutritionPrograms([
                      ..._record.savedNutritionPrograms,
                      NutritionProgramEntry(
                        id: id,
                        name: "${p.name} (copy)",
                        status: "active",
                        source: "coach",
                        trainingTargets: p.trainingTargets,
                        restTargets: p.restTargets,
                        mealBudgets: p.mealBudgets,
                        guidelines: p.guidelines,
                        createdAt: stamp(),
                      ),
                    ]);
                    if (_error != null) return;
                    _notifyClientPlanAssigned("nutrition");
                    SupabaseService.notifyProgramReady(clientId: widget.clientId, kind: "nutrition", programId: id);
                  },
                  onAssign: () => _assignNutritionElsewhere(p),
                  onDelete: () async {
                    if (!await _confirm("Delete \"${p.name}\"? This can't be undone.", confirmLabel: "Delete")) return;
                    await _writeSavedNutritionPrograms(_record.savedNutritionPrograms.where((x) => x.id != p.id).toList());
                    await _clearLiveNutritionIfItMirrors(p);
                  },
                ),
              )),

        // ── Programs Library ──
        const SizedBox(height: 6),
        const SectionLabel("Programs Library"),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(3),
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(color: AppColors.card, border: Border.all(color: AppColors.line), borderRadius: BorderRadius.circular(10)),
          child: Row(
            children: [("training", "Training"), ("nutrition", "Nutrition")]
                .map((t) => Expanded(
                      child: TapHighlight(
                        onTap: () => setState(() {
                          if (_libraryTab == t.$1) return;
                          _libraryTabHistory.add(_libraryTab);
                          _libraryTab = t.$1;
                        }),
                        borderRadius: BorderRadius.circular(7),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: _libraryTab == t.$1 ? AppColors.gold : Colors.transparent, borderRadius: BorderRadius.circular(7)),
                          child: Text(t.$2, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _libraryTab == t.$1 ? AppColors.onGold : AppColors.mute)),
                        ),
                      ),
                    ))
                .toList(),
          ),
        ),
        if (_libraryTab == "training") ...[
          if (workoutLibrary.isEmpty) const HintBox(text: "No saved templates yet. Build a program and it'll appear here too."),
          ...workoutLibrary.map((p) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _LibraryCard(
                  name: p.name,
                  onAssign: () async {
                    if (!await _confirmReplaceLiveSplit()) return;
                    final clientName = ref.read(trainerRosterProvider).where((c) => c.id == widget.clientId).map((c) => c.name).firstOrNull;
                    final assigned = assignLibraryProgram(
                      programs: _record.savedPrograms,
                      template: p,
                      modifiedAt: stamp(),
                      clientId: widget.clientId,
                      clientName: clientName,
                    );
                    setState(() {
                      _busy = true;
                      _error = null;
                    });
                    try {
                      await saveClientProgramAndSplit(
                        ref: ref,
                        clientId: widget.clientId,
                        programs: assigned.programs,
                        days: assigned.program.programDays,
                      );
                      ref.read(programEditFocusProvider.notifier).set(widget.clientId, assigned.program.id);
                      _notifyClientPlanAssigned("workout");
                      if (assigned.created) {
                        SupabaseService.notifyProgramReady(clientId: widget.clientId, kind: "workout", programId: assigned.program.id);
                      }
                    } catch (e) {
                      if (mounted) {
                        setState(() => _error = writeFailureMessage(e, whatFailed: "Couldn't assign this program"));
                      }
                    }
                    if (mounted) setState(() => _busy = false);
                  },
                  onDuplicate: () async {
                    final copy = p.copyWith(name: "${p.name} (copy)");
                    try {
                      await SupabaseService.upsertProgramLibraryEntry(SavedProgram(id: "${DateTime.now().microsecondsSinceEpoch}", name: copy.name, programDays: copy.programDays));
                      ref.read(programsLibraryProvider.notifier).add(copy);
                    } catch (_) {}
                  },
                  onDelete: () async {
                    if (!await _confirm("Delete template \"${p.name}\"? This can't be undone.", confirmLabel: "Delete")) return;
                    try {
                      await SupabaseService.deleteProgramLibraryEntry(p.id);
                      ref.read(programsLibraryProvider.notifier).remove(p.id);
                    } catch (_) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't delete — check your connection and try again.")));
                    }
                  },
                ),
              )),
        ] else ...[
          if (nutritionLibrary.isEmpty) const HintBox(text: "No saved nutrition templates yet."),
          ...nutritionLibrary.map((e) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _LibraryCard(
                  name: e.name,
                  onAssign: () {
                    final hadPlan = nutritionPlanIsBuilt(_record.nutrition);
                    SupabaseService.updateClientNutrition(widget.clientId, e.plan).then((_) {
                      ref.read(trainerClientRecordsProvider.notifier).update(widget.clientId, (r) => r.copyWith(nutrition: e.plan));
                      _notifyClientPlanAssigned("nutrition");
                      if (!hadPlan && nutritionPlanIsBuilt(e.plan)) {
                        SupabaseService.notifyProgramReady(clientId: widget.clientId, kind: "nutrition", programId: "live");
                      }
                    }).catchError((Object _) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't assign — check your connection and try again.")));
                      }
                    });
                  },
                  onDuplicate: null,
                  onDelete: () async {
                    if (!await _confirm("Delete template \"${e.name}\"? This can't be undone.", confirmLabel: "Delete")) return;
                    ref.read(nutritionLibraryProvider.notifier).remove(e.id);
                  },
                ),
              )),
        ],
      ],
      ),
    );
  }
}

/// The client's one current workout. Edit opens the builder; Save there
/// writes the live split, the saved program, and the library copy.
class _CurrentProgramPage extends ConsumerStatefulWidget {
  const _CurrentProgramPage({required this.clientId});

  final String clientId;

  @override
  ConsumerState<_CurrentProgramPage> createState() => _CurrentProgramPageState();
}

class _CurrentProgramPageState extends ConsumerState<_CurrentProgramPage> {
  bool _editing = false;

  /// The program the coach or owner is viewing. Its scroll starts at the top
  /// on each open and does not reuse another page's offset.
  final ScrollController _programScroll = ScrollController(keepScrollOffset: false);
  bool _cancelHydrate = false;
  bool _busy = false;
  String? _error;
  List<ProgramDay>? _seedDays;
  String? _seedTemplateId;
  String? _seedName;

  ClientRecord? get _record => ref.watch(trainerClientRecordsProvider)[widget.clientId];

  @override
  void dispose() {
    _programScroll.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    final focus = ref.read(programEditFocusProvider);
    if (focus != null && focus.clientId == widget.clientId) _editing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _hydrateEmptySplit());
  }

  /// Training opened onto an empty live split. Copy the active program in
  /// so the next open does not depend on this fallback.
  Future<void> _hydrateEmptySplit() async {
    if (!mounted || _cancelHydrate || _editing) return;
    final record = ref.read(trainerClientRecordsProvider)[widget.clientId];
    if (record == null || record.programDays.isNotEmpty) return;
    final active = currentWorkoutProgram(programs: record.savedPrograms, liveDays: const []);
    if (active == null || active.programDays.isEmpty) return;
    try {
      await SupabaseService.updateClientProgramDays(widget.clientId, active.programDays);
    } catch (_) {
      return;
    }
    if (!mounted) return;
    final latest = ref.read(trainerClientRecordsProvider)[widget.clientId];
    if (_cancelHydrate || _editing) {
      final live = latest?.programDays ?? const <ProgramDay>[];
      if (live.isNotEmpty && !sameProgramDays(live, active.programDays)) {
        try {
          await SupabaseService.updateClientProgramDays(widget.clientId, live);
        } catch (_) {}
      }
      return;
    }
    if (latest == null || latest.programDays.isNotEmpty) return;
    ref.read(trainerClientRecordsProvider.notifier).update(
          widget.clientId,
          (r) => r.programDays.isNotEmpty ? r : r.copyWith(programDays: active.programDays),
        );
  }

  Future<void> _openEditor(SavedProgram? program) async {
    _cancelHydrate = true;
    if (program != null) {
      ref.read(programEditFocusProvider.notifier).set(widget.clientId, program.id);
      final live = ref.read(trainerClientRecordsProvider)[widget.clientId]?.programDays ?? const <ProgramDay>[];
      if (!sameProgramDays(live, program.programDays)) {
        try {
          await SupabaseService.updateClientProgramDays(widget.clientId, program.programDays);
        } catch (_) {}
        if (!mounted) return;
        ref.read(trainerClientRecordsProvider.notifier).update(
              widget.clientId,
              (r) => r.copyWith(programDays: program.programDays),
            );
      }
    }
    if (mounted) {
      setState(() {
        _seedDays = null;
        _seedTemplateId = null;
        _seedName = null;
        _editing = true;
      });
    }
  }

  void _closeEditor() {
    setState(() {
      _editing = false;
      _seedDays = null;
      _seedTemplateId = null;
      _seedName = null;
    });
  }

  Future<void> _reloadRecord() async {
    final fresh = await SupabaseService.loadClientRecord(widget.clientId);
    if (!mounted) return;
    ref.read(trainerClientRecordsProvider.notifier).update(widget.clientId, (_) => fresh);
  }

  Future<void> _createDaysDraft() async {
    await _run(() async {
      final res = await SupabaseService.generateAiWorkoutProgram(
        widget.clientId,
        forceRegenerate: true,
        mode: "resize",
      );
      if (res["ok"] == false) {
        throw Exception(res["reason"] == "not-an-upgrade"
            ? "This program already has as many days as the plan supports."
            : "Couldn't create the draft.");
      }
      await _reloadRecord();
    }, whatFailed: "Couldn't create the draft");
  }

  Future<void> _refreshSuggestions() async {
    final ok = await _confirm(
      "Draft a suggestions-only refresh? Committed days, weights, and history stay. Nothing changes until you approve the draft.",
      confirmLabel: "Create draft",
    );
    if (!ok) return;
    await _run(() async {
      final res = await SupabaseService.generateAiWorkoutProgram(
        widget.clientId,
        forceRegenerate: true,
        mode: "suggestions",
      );
      if (res["ok"] == false) {
        throw Exception("Couldn't refresh the suggested days.");
      }
      await _reloadRecord();
    }, whatFailed: "Couldn't refresh the suggested days");
  }

  Future<void> _startFromTemplate() async {
    final template = await pickPlanTemplate(context: context, ref: ref);
    if (template == null || !mounted) return;
    var n = 0;
    final program = programFromPlanTemplate(
      template: template,
      programId: "pending",
      newId: () => "copy-${DateTime.now().microsecondsSinceEpoch}-${n++}",
    );
    _cancelHydrate = true;
    setState(() {
      _seedDays = program.programDays;
      _seedTemplateId = template.id;
      _seedName = template.name;
      _editing = true;
    });
  }

  Future<void> _saveAsTemplate(List<ProgramDay> days) async {
    await saveProgramDaysAsTemplate(context: context, ref: ref, days: days);
  }

  Future<bool> _confirm(String message, {String confirmLabel = "Confirm"}) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text("Cancel")),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(confirmLabel)),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _run(Future<void> Function() action, {String whatFailed = "Couldn't save this program"}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) {
        final text = writeFailureMessage(e, whatFailed: whatFailed);
        final owner = ref.read(trainerAuthProvider) == "owner";
        setState(() => _error = staffDraftText(text, isOwner: owner));
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  void _notify(String kind, {String? email, String? name, String? profileId}) {
    final id = profileId ?? widget.clientId;
    final matches = ref.read(trainerRosterProvider).where((c) => c.id == id);
    final info = matches.isEmpty ? null : matches.first;
    notifyPlanAssigned(
      toEmail: email ?? info?.email ?? "",
      toName: name ?? info?.name ?? "",
      kind: kind,
      profileId: id,
    );
  }

  Future<void> _duplicate(SavedProgram p) async {
    final copy = SavedProgram(
      id: "${DateTime.now().microsecondsSinceEpoch}",
      name: "${p.name} (copy)",
      status: "active",
      coachName: p.coachName,
      programDays: p.programDays,
      createdAt: stamp(),
      programNote: p.programNote,
      suggestedNote: p.suggestedNote,
      stepsNote: p.stepsNote,
      goalPhrase: p.goalPhrase,
      suggestionsHidden: p.suggestionsHidden,
      extra: p.extra,
      repGoalWarning: p.repGoalWarning,
    );
    await _run(() => saveClientProgramAndSplit(
          ref: ref,
          clientId: widget.clientId,
          programs: [copy, ...(_record?.savedPrograms ?? const [])],
          days: copy.programDays,
        ));
    if (_error == null) {
      _notify("workout");
      SupabaseService.notifyProgramReady(clientId: widget.clientId, kind: "workout", programId: copy.id);
    }
  }

  Future<void> _archive(SavedProgram p) async {
    final record = _record;
    if (record == null) return;
    final next = record.savedPrograms.map((x) => x.id == p.id ? x.copyWith(status: "archived") : x).toList();
    final replacement = currentWorkoutProgram(programs: next, liveDays: const []);
    final showing = record.programDays.isNotEmpty && sameProgramDays(record.programDays, p.programDays);
    await _run(() => saveClientProgramAndSplit(
          ref: ref,
          clientId: widget.clientId,
          programs: next,
          days: replacement?.programDays ?? (showing ? const <ProgramDay>[] : null),
          allowEmptyDays: replacement == null && showing,
        ));
  }

  Future<void> _makeCurrent(SavedProgram p) async {
    final record = _record;
    if (record == null) return;
    if (!await _confirmReplace(record)) return;
    final next = record.savedPrograms.map((x) => x.id == p.id ? x.copyWith(status: "active") : x).toList();
    final active = next.firstWhere((x) => x.id == p.id);
    await _run(() async {
      await saveClientProgramAndSplit(
        ref: ref,
        clientId: widget.clientId,
        programs: next,
        days: active.programDays,
      );
      ref.read(programEditFocusProvider.notifier).set(widget.clientId, active.id);
    });
    if (_error == null) _notify("workout");
  }

  Future<void> _delete(SavedProgram p) async {
    final record = _record;
    if (record == null) return;
    if (!await _confirm('Delete "${p.name}"? This can\'t be undone.', confirmLabel: "Delete")) return;
    final next = record.savedPrograms.where((x) => x.id != p.id).toList();
    final replacement = currentWorkoutProgram(programs: next, liveDays: const []);
    final showing = record.programDays.isEmpty || sameProgramDays(record.programDays, p.programDays);
    await _run(() => saveClientProgramAndSplit(
          ref: ref,
          clientId: widget.clientId,
          programs: next,
          days: showing ? (replacement?.programDays ?? const <ProgramDay>[]) : null,
          allowEmptyDays: showing && replacement == null,
        ));
  }

  Future<void> _copyElsewhere(SavedProgram p) async {
    final roster = ref.read(trainerRosterProvider);
    final target = await showModalBottomSheet<dynamic>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom, left: 18, right: 18, top: 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SectionLabel("Copy to another client"),
            const SizedBox(height: 8),
            ClientSearchPicker(roster: roster, exclude: [widget.clientId], onSelect: (c) => Navigator.of(ctx).pop(c)),
          ],
        ),
      ),
    );
    if (target == null) return;
    await _run(
      () => copyWorkoutOntoClient(
        ref: ref,
        clientId: target.id as String,
        clientName: target.name as String,
        email: target.email as String?,
        program: p,
      ),
      whatFailed: "Couldn't copy this program",
    );
    if (_error == null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Copied to ${target.name}.")));
    }
  }

  Future<void> _approveDraft(SavedProgram draft) async {
    final record = _record;
    if (record == null) return;
    if (!await _confirmReplace(record)) return;
    final next = [for (final program in record.savedPrograms) program.id == draft.id ? withApprovedLabel(program) : program];
    final active = next.firstWhere((program) => program.id == draft.id);
    await _run(() async {
      await saveClientProgramAndSplit(
        ref: ref,
        clientId: widget.clientId,
        programs: next,
        days: active.programDays,
      );
      ref.read(programEditFocusProvider.notifier).set(widget.clientId, active.id);
    });
    if (_error != null) return;
    await SupabaseService.clearProgramRefresh(widget.clientId, "training");
    ref.read(trainerClientRecordsProvider.notifier).update(widget.clientId, (r) {
      final flags = Map<String, String>.from(r.programRefresh)..remove("training");
      return r.copyWith(programRefresh: flags);
    });
    _notify("workout");
    SupabaseService.notifyProgramReady(clientId: widget.clientId, kind: "workout", programId: draft.id);
  }

  Future<bool> _confirmReplace(ClientRecord record) async {
    final live = record.programDays;
    if (live.isEmpty) return true;
    final mirrors = record.savedPrograms.any((p) => sameProgramDays(p.programDays, live));
    if (mirrors) return true;
    return _confirm(
      "The Training tab has ${live.length} day${live.length == 1 ? "" : "s"} that isn't saved as a program. "
      "Using this one replaces it.\n\nSave it as a program first if you want to keep it.",
      confirmLabel: "Replace",
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_editing) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _closeEditor,
              icon: Icon(Icons.chevron_left, color: AppColors.txt),
              label: Text("Program", style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w700)),
            ),
          ),
          Expanded(
            child: ProgramBuilderScreen(
              key: ValueKey(_seedTemplateId ?? "current"),
              clientId: widget.clientId,
              seedDays: _seedDays,
              seedTemplateId: _seedTemplateId,
              seedName: _seedName,
            ),
          ),
        ],
      );
    }

    final record = _record;
    if (record == null) return const SizedBox.shrink();
    final isOwner = ref.watch(trainerAuthProvider) == "owner";
    final current = currentWorkoutProgram(programs: record.savedPrograms, liveDays: record.programDays);
    // Same days the client trains from when a program is assigned. The live
    // split is shown only when nothing is assigned (a draft or unsaved work).
    final days = visibleTrainingDays(programs: record.savedPrograms, liveDays: record.programDays, forClient: false);
    final draftLive = liveDraftAwaitingApproval(programs: record.savedPrograms, liveDays: record.programDays);
    final focus = ref.watch(programEditFocusProvider);
    final preferred = focus != null && focus.clientId == widget.clientId ? focus.programId : current?.id;
    final picked = currentProgram(
          programs: record.savedPrograms,
          liveDays: days,
          preferredId: preferred,
        ) ??
        current;
    // The card names the program whose days are on it. When a program is
    // assigned, that is the one the client sees, even if a draft is loaded
    // into the live split.
    final named = (current != null && current.programDays.isNotEmpty) ? current : picked;
    final past = [
      for (final program in record.savedPrograms)
        if (!(program.source == "ai" && program.status == "draft") && program.id != named?.id) program,
    ];
    final title = (named?.name.trim().isNotEmpty ?? false) ? named!.name : "Program";
    final committedN = committedDayTotal(days);
    final suggestedN = countedSuggestedDays(days);
    final countText = (named?.suggestionsHidden ?? false) || (suggestedN == 0 && committedN < 5)
        ? (days.isEmpty ? "No days yet" : "$committedN day split")
        : suggestedMeterLabel(committed: committedN, suggested: suggestedN);
    final who = visibleProgramAttribution(named?.coachName, status: named?.status ?? "", isOwner: isOwner);
    final info = ref.watch(trainerRosterProvider).where((c) => c.id == widget.clientId).firstOrNull;
    final plan = info == null ? null : ref.watch(membershipPlansProvider.notifier).byId(info.membershipPlanId);
    final stated = record.intake["personalTraining"]?.answers["daysPerWeek"]?.toString();
    final supported = resolveCommittedDays(stated: stated, kind: plan?.kind.name, maxSessions: plan?.maxSessions);

    return ListView(
      key: const ValueKey("client-profile-program-scroll"),
      controller: _programScroll,
      primary: false,
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
      children: [
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(_error!, style: TextStyle(color: AppColors.errorText, fontSize: 12)),
          ),
        const SectionLabel("Current program"),
        const SizedBox(height: 8),
        PlanDaysBanner(
          supported: supported,
          programmed: committedN,
          owner: isOwner,
          busy: _busy,
          onCreateDraft: _createDaysDraft,
        ),
        if (days.isEmpty && named == null)
          const HintBox(text: "No current program. Build one here, or assign a template from the Programs library.")
        else
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
                    if (named != null && named.status == "active") ...[
                      const Tag(text: "Assigned", gold: true),
                      const SizedBox(width: 4),
                    ],
                    if (named != null && named.status == "active")
                      PopupMenuButton<String>(
                        key: const Key("current-program-menu"),
                        tooltip: "More",
                        enabled: !_busy,
                        icon: Icon(LucideIcons.ellipsis, size: 18, color: AppColors.gold),
                        onSelected: (value) {
                          switch (value) {
                            case "duplicate":
                              _duplicate(named);
                            case "archive":
                              _archive(named);
                            case "copy":
                              _copyElsewhere(named);
                            case "template":
                              _saveAsTemplate(days);
                            case "delete":
                              _delete(named);
                          }
                        },
                        itemBuilder: (context) => [
                          const PopupMenuItem(value: "duplicate", child: Text("Duplicate")),
                          const PopupMenuItem(value: "archive", child: Text("Archive")),
                          const PopupMenuItem(value: "copy", child: Text("Copy to another client")),
                          const PopupMenuItem(value: "template", child: Text("Save as template")),
                          PopupMenuItem(
                            value: "delete",
                            child: Text("Delete", style: TextStyle(color: AppColors.errorText)),
                          ),
                        ],
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  days.isEmpty ? "No days yet" : (who.isEmpty ? countText : "$countText · $who"),
                  style: TextStyle(fontSize: 12, color: AppColors.mute),
                ),
                if (named?.modifiedAt != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text("Modified ${named!.modifiedAt}", style: TextStyle(fontSize: 11, color: AppColors.mute)),
                  ),
              ],
            ),
          ),
        if (draftLive != null) ...[
          const SizedBox(height: 8),
          Container(
            key: const Key("draft-not-visible-note"),
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.gold.withValues(alpha: 0.08),
              border: Border.all(color: AppColors.goldDim),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "Draft, not visible to client yet. Approve & Assign to send it.",
                  style: TextStyle(fontSize: 13, height: 1.4, fontWeight: FontWeight.w600, color: AppColors.txt),
                ),
                const SizedBox(height: 10),
                BtnGold(
                  key: const Key("approve-assign-live-draft"),
                  full: true,
                  onPressed: _busy ? null : () => _approveDraft(draftLive),
                  child: const Text("Approve & Assign"),
                ),
              ],
            ),
          ),
        ],
        if (days.isNotEmpty)
          for (var i = 0; i < days.length; i++)
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text("Day ${i + 1}", style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.mute)),
                  const SizedBox(height: 2),
                  Text(days[i].title, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: AppColors.gold)),
                  Text(
                    !days[i].isBoxingDay
                        ? "${days[i].exercises.length} exercise${days[i].exercises.length == 1 ? "" : "s"}"
                        : "Boxing${days[i].boxing == null ? "" : " · ${days[i].boxing!.totalRounds} rounds"}${days[i].boxingClocksUnset ? " · times blank" : ""}",
                    style: TextStyle(fontSize: 12, color: AppColors.mute),
                  ),
                ],
              ),
            ),
        const SizedBox(height: 4),
        BtnGold(
          full: true,
          onPressed: _busy ? null : () => _openEditor(named),
          child: Text(days.isEmpty && named == null ? "Build program" : "Edit"),
        ),
        const SizedBox(height: 8),
        BtnGhost(
          full: true,
          onPressed: _busy ? null : _startFromTemplate,
          child: const Text("Start from template"),
        ),
        if (isOwner && named != null) ...[
          const SizedBox(height: 8),
          BtnGhost(
            full: true,
            onPressed: _busy ? null : _refreshSuggestions,
            child: const Text("Refresh suggested days"),
          ),
        ],
        if (days.isNotEmpty) ...[
          const SizedBox(height: 8),
          BtnGhost(
            full: true,
            onPressed: _busy ? null : () => _saveAsTemplate(days),
            child: const Text("Save as template"),
          ),
        ],
        if (past.isNotEmpty) ...[
          const SizedBox(height: 22),
          const SectionLabel("Past programs"),
          const SizedBox(height: 8),
          for (final program in past)
            AppCard(
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(child: Text(program.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
                            if (program.status == "archived") ...[
                              const SizedBox(width: 8),
                              const Tag(text: "Archived"),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          "${program.programDays.length} day split",
                          style: TextStyle(fontSize: 12, color: AppColors.mute),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: "More",
                    enabled: !_busy,
                    icon: Icon(LucideIcons.ellipsis, size: 18, color: AppColors.gold),
                    onSelected: (value) {
                      switch (value) {
                        case "current":
                          _makeCurrent(program);
                        case "copy":
                          _copyElsewhere(program);
                        case "template":
                          _saveAsTemplate(program.programDays);
                        case "delete":
                          _delete(program);
                      }
                    },
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: "current",
                        child: Text(program.status == "archived" ? "Restore" : "Make current"),
                      ),
                      const PopupMenuItem(value: "copy", child: Text("Copy to another client")),
                      const PopupMenuItem(value: "template", child: Text("Save as template")),
                      PopupMenuItem(
                        value: "delete",
                        child: Text("Delete", style: TextStyle(color: AppColors.errorText)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

class _ProgramCard extends StatelessWidget {
  const _ProgramCard({
    required this.name,
    required this.meta,
    required this.assigned,
    required this.archived,
    required this.busy,
    required this.onEdit,
    required this.onArchiveToggle,
    required this.onDuplicate,
    required this.onAssign,
    required this.onDelete,
  });

  final String name;
  final String meta;
  final bool assigned;
  final bool archived;
  final bool busy;
  final VoidCallback onEdit;
  final VoidCallback onArchiveToggle;
  final VoidCallback onDuplicate;
  final VoidCallback onAssign;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: archived ? 0.6 : 1,
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
                if (assigned) const Tag(text: "Assigned", gold: true),
                if (archived) const Tag(text: "Archived"),
              ],
            ),
            Padding(padding: const EdgeInsets.only(top: 2), child: Text(meta, style: TextStyle(fontSize: 11, color: AppColors.mute))),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _ActionChip(label: "Edit", onTap: busy ? null : onEdit),
                _ActionChip(label: archived ? "Unarchive" : "Archive", onTap: busy ? null : onArchiveToggle),
                _ActionChip(label: "Duplicate", onTap: busy ? null : onDuplicate),
                _ActionChip(label: "Assign", onTap: busy ? null : onAssign),
                _ActionChip(label: "Delete", danger: true, onTap: busy ? null : onDelete),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _LibraryCard extends StatelessWidget {
  const _LibraryCard({required this.name, required this.onAssign, required this.onDuplicate, required this.onDelete});

  final String name;
  final VoidCallback onAssign;
  final VoidCallback? onDuplicate;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _ActionChip(label: "Assign", onTap: onAssign),
              if (onDuplicate != null) _ActionChip(label: "Duplicate", onTap: onDuplicate),
              _ActionChip(label: "Delete", danger: true, onTap: onDelete),
            ],
          ),
        ],
      ),
    );
  }
}

class _ActionChip extends StatelessWidget {
  const _ActionChip({required this.label, required this.onTap, this.danger = false});
  final String label;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final color = danger ? AppColors.errorText : AppColors.gold;
    return TapHighlight(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: onTap == null ? AppColors.line : color.withValues(alpha: 0.5)),
        ),
        child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: onTap == null ? AppColors.mute : color)),
      ),
    );
  }
}

/// One line of the generator's own reasoning on an AI draft card.
///
/// These exist so a coach can read why a draft looks the way it does instead
/// of guessing — most usefully when a program came back with no suggested
/// days at all, which otherwise looks like the feature failing rather than
/// the recovery rules doing their job.
class _DraftNote extends StatelessWidget {
  const _DraftNote({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 13, color: AppColors.gold),
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 11.5, color: AppColors.mute, height: 1.45),
          ),
        ),
      ],
    );
  }
}
