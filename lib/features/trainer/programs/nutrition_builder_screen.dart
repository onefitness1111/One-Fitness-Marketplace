import "dart:convert";

import "package:file_picker/file_picker.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/programs/client_tips.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/ai_visibility.dart";
import "../../../core/utils/notification_triggers.dart";
import "../../../core/utils/nutrition_helpers.dart";
import "../../../core/utils/water_liters.dart";
import "../../../core/widgets/swipe_to_delete.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/nutrition_library_entry.dart";
import "../../../data/models/nutrition_plan.dart";
import "../../../data/providers/platform_settings_provider.dart";
import "../../../data/providers/program_build.dart";
import "../../../data/providers/trainer_providers.dart";
import "calorie_budget_panel.dart";
import "client_tips_field.dart";
import "meal_picker_sheet.dart";
import "scaled_meal_card.dart";

const _mealCategories = [("breakfast", "Breakfast"), ("lunch", "Lunch"), ("dinner", "Dinner"), ("snacks", "Snacks"), ("smoothies", "Smoothies")];

String _uid() => DateTime.now().microsecondsSinceEpoch.toString();

/// Mirrors NutritionBuilder.jsx — training/rest day macro targets (with the
/// protein/carb/fat % match bar), a per-category calorie-budget panel, the
/// AI-draft generate/regenerate/apply/discard flow, the 5 meal-category
/// editors (each meal auto-scaled to its category's budget, with
/// per-ingredient override inputs), an auto-built grocery list, PDF
/// document attachments, and guidelines. When [clientId] is set, every
/// edit auto-saves to that client's real ClientRecord.nutrition, same as
/// the web's `save()` being called on every change; otherwise (drawer
/// "Build Nutrition Program") it's a template-only builder that writes
/// into the shared library on "Save nutrition program".
class NutritionBuilderScreen extends ConsumerStatefulWidget {
  const NutritionBuilderScreen({super.key, this.clientId, this.existing, this.libraryEntry, this.onSaved});

  final String? clientId;
  final NutritionPlan? existing;

  /// Template mode only: the library entry being edited. Saving updates it
  /// in place rather than adding another.
  final NutritionLibraryEntry? libraryEntry;

  /// Template mode only: called once a library save has gone through, so
  /// the page that opened this builder can return to its list.
  final VoidCallback? onSaved;

  @override
  ConsumerState<NutritionBuilderScreen> createState() => _NutritionBuilderScreenState();
}

class _NutritionBuilderScreenState extends ConsumerState<NutritionBuilderScreen> {
  late MacroTargets _training = (widget.existing?.trainingTargets ?? const MacroTargets()).withWaterLiters();
  late MacroTargets _rest = (widget.existing?.restTargets ?? const MacroTargets()).withWaterLiters();
  late DaySplit<Map<String, String>> _mealBudgets = widget.existing?.mealBudgets ?? const DaySplit(training: {}, rest: {});
  late List<NutritionMeal> _breakfast = [...(widget.existing?.breakfast ?? [])];
  late List<NutritionMeal> _lunch = [...(widget.existing?.lunch ?? [])];
  late List<NutritionMeal> _dinner = [...(widget.existing?.dinner ?? [])];
  late List<NutritionMeal> _snacks = [...(widget.existing?.snacks ?? [])];
  late List<NutritionMeal> _smoothies = [...(widget.existing?.smoothies ?? [])];
  late final _guidelines = TextEditingController(text: widget.existing?.guidelines ?? "");
  late final _tips = TextEditingController(text: clientProgramTips(widget.existing?.tips) ?? "");
  late final _extraGroceryItems = TextEditingController(text: widget.existing?.extraGroceryItems ?? "");
  late List<NutritionAttachment> _attachments = [...(widget.existing?.attachments ?? [])];
  String _budgetDayType = "training";
  bool _saving = false;
  late final bool _nutritionWasBuilt = nutritionPlanIsBuilt(widget.existing);
  bool _announcedNutrition = false;
  bool _copied = false;
  String? _error;
  String? _fileErr;

  List<NutritionMeal> _listFor(String cat) => switch (cat) {
        "breakfast" => _breakfast,
        "lunch" => _lunch,
        "dinner" => _dinner,
        "snacks" => _snacks,
        _ => _smoothies,
      };

  void _setListFor(String cat, List<NutritionMeal> list) {
    setState(() {
      switch (cat) {
        case "breakfast":
          _breakfast = list;
        case "lunch":
          _lunch = list;
        case "dinner":
          _dinner = list;
        case "snacks":
          _snacks = list;
        default:
          _smoothies = list;
      }
    });
    _persist();
  }

  Future<void> _addMeal(String cat) async {
    final picked = await showMealPickerSheet(context, cat);
    if (picked == null) return;
    final dayBudget = _budgetDayType == "training" ? _mealBudgets.training : _mealBudgets.rest;
    final calTarget = int.tryParse(dayBudget[cat] ?? "");
    final scaling = scaleMeal(picked, calTarget);
    _setListFor(cat, [
      ..._listFor(cat),
      NutritionMeal(
        id: _uid(),
        name: picked.name,
        time: "",
        calories: picked.calories,
        protein: picked.protein,
        carbs: picked.carbs,
        fats: picked.fats,
        ingredients: picked.ingredients,
        instructions: picked.instructions,
        notes: picked.notes,
        isCustom: picked.isCustom,
        targetCalories: calTarget,
        scale: scaling?.scale,
        scaledIngredients: scaling?.scaledIngredients,
        scaledMacros: scaling?.scaledMacros,
      ),
    ]);
  }

  /// One note per newly published plan on this screen. Applying a draft and
  /// then hitting Save must not send two.
  void _announceNutrition(String programId) {
    if (_announcedNutrition) return;
    final clientId = widget.clientId;
    if (clientId == null || clientId.isEmpty) return;
    _announcedNutrition = true;
    SupabaseService.notifyProgramReady(clientId: clientId, kind: "nutrition", programId: programId);
  }

  NutritionPlan _buildPlan() => NutritionPlan(
        trainingTargets: _training.withWaterLiters(),
        restTargets: _rest.withWaterLiters(),
        mealBudgets: _mealBudgets,
        breakfast: _breakfast,
        lunch: _lunch,
        dinner: _dinner,
        snacks: _snacks,
        smoothies: _smoothies,
        guidelines: _guidelines.text.trim().isEmpty ? null : _guidelines.text.trim(),
        tips: clientProgramTips(_tips.text),
        extraGroceryItems: _extraGroceryItems.text.trim().isEmpty ? null : _extraGroceryItems.text.trim(),
        attachments: _attachments,
      );

  /// Mirrors NutritionBuilder.jsx's `save(n) = persist({...client, nutrition: n})`
  /// — fires on every single edit. A template build (no clientId) stays
  /// purely local until "Save nutrition program".
  void _persist() {
    final clientId = widget.clientId;
    if (clientId == null) return;
    final plan = _buildPlan();
    SupabaseService.updateClientNutrition(clientId, plan).catchError((Object _) {});
    ref.read(trainerClientRecordsProvider.notifier).update(clientId, (r) => r.copyWith(nutrition: plan));
  }

  Future<bool> _confirm(String message) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text("Cancel")),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text("Draft fresh targets")),
        ],
      ),
    );
    return result ?? false;
  }

  void _generateNutritionDraft() {
    final id = widget.clientId;
    if (id == null) return;
    ref.read(programBuildProvider.notifier).start(clientId: id, kind: "nutrition");
  }

  Future<void> _regenerateNutritionDraft() async {
    final ok = await _confirm(
      "Draft fresh targets from this client's current Nutrition Intake answers? This creates a new draft to review — nothing on this page changes until you apply it.",
    );
    if (!ok) return;
    final id = widget.clientId;
    if (id == null) return;
    ref.read(programBuildProvider.notifier).start(
          clientId: id,
          kind: "nutrition",
          forceRegenerate: true,
        );
  }

  Future<void> _applyNutritionDraft(NutritionProgramEntry draft) async {
    setState(() {
      _training = draft.trainingTargets.withWaterLiters();
      _rest = draft.restTargets.withWaterLiters();
      _mealBudgets = draft.mealBudgets;
      if (draft.guidelines != null && draft.guidelines!.isNotEmpty) syncControllerText(_guidelines, draft.guidelines!);
      final draftTips = clientProgramTips(draft.tips);
      if (draftTips != null) syncControllerText(_tips, draftTips);
      _saving = true;
      _error = null;
    });
    try {
      final record = ref.read(trainerClientRecordsProvider)[widget.clientId];
      final nextPrograms = (record?.savedNutritionPrograms ?? const <NutritionProgramEntry>[])
          .map((p) => p.id == draft.id
              ? p.copyWith(status: "active", createdBy: createdByAfterApproval(p.createdBy), updateCreatedBy: true)
              : p)
          .toList();
      await SupabaseService.updateClientNutrition(widget.clientId!, _buildPlan());
      await SupabaseService.updateClientSavedNutritionPrograms(widget.clientId!, nextPrograms);
      ref.read(trainerClientRecordsProvider.notifier).update(
            widget.clientId!,
            (r) => r.copyWith(nutrition: _buildPlan(), savedNutritionPrograms: nextPrograms),
          );
      _announceNutrition(draft.id);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = "Couldn't apply this draft — check your connection and try again.");
    }
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _discardNutritionDraft(String id) async {
    setState(() => _saving = true);
    try {
      final record = ref.read(trainerClientRecordsProvider)[widget.clientId];
      final nextPrograms = (record?.savedNutritionPrograms ?? const <NutritionProgramEntry>[]).where((p) => p.id != id).toList();
      await SupabaseService.updateClientSavedNutritionPrograms(widget.clientId!, nextPrograms);
      ref.read(trainerClientRecordsProvider.notifier).update(widget.clientId!, (r) => r.copyWith(savedNutritionPrograms: nextPrograms));
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = "Couldn't discard this draft — check your connection and try again.");
    }
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _save() async {
    final plan = _buildPlan();
    if (widget.clientId != null) {
      setState(() {
        _saving = true;
        _error = null;
      });
      try {
        await SupabaseService.updateClientNutrition(widget.clientId!, plan);
        ref.read(trainerClientRecordsProvider.notifier).update(widget.clientId!, (r) => r.copyWith(nutrition: plan));
        if (!_nutritionWasBuilt && nutritionPlanIsBuilt(plan)) _announceNutrition("live");
        if (mounted) Navigator.of(context).maybePop();
      } catch (e) {
        if (!mounted) return;
        setState(() => _error = "Couldn't save — check your connection and try again.");
      }
      if (mounted) setState(() => _saving = false);
      return;
    }
    final name = await _promptName(context, initial: widget.libraryEntry?.name);
    if (name == null || name.trim().isEmpty) return;
    final entry = NutritionLibraryEntry(id: widget.libraryEntry?.id ?? _uid(), name: name.trim(), plan: plan);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      // Written to programs_library — this used to go into a provider
      // only, so every template was gone after a restart.
      await SupabaseService.upsertNutritionLibraryEntry(entry);
      ref.read(nutritionLibraryProvider.notifier).upsert(entry);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('"${entry.name}" saved to the nutrition library.')));
      if (widget.onSaved != null) {
        widget.onSaved!();
      } else {
        Navigator.of(context).maybePop();
      }
    } catch (e) {
      if (mounted) setState(() => _error = "Couldn't save — check your connection and try again.");
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _copyGroceryList(List<GroceryCategory> categories) async {
    final text = groceryListAsText(categories, _extraGroceryItems.text);
    await Clipboard.setData(ClipboardData(text: text));
    setState(() => _copied = true);
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _pickAttachment() async {
    setState(() => _fileErr = null);
    final result = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ["pdf"], withData: true);
    final file = result?.files.firstOrNull;
    if (file == null) return;
    if (file.bytes == null) {
      setState(() => _fileErr = "Couldn't read that file.");
      return;
    }
    if (file.size > 2 * 1024 * 1024) {
      setState(() => _fileErr = "That PDF is too large — please keep it under 2MB.");
      return;
    }
    final dataUrl = "data:application/pdf;base64,${base64Encode(file.bytes!)}";
    setState(() => _attachments = [..._attachments, NutritionAttachment(id: _uid(), name: file.name, dataUrl: dataUrl, size: file.size)]);
    _persist();
  }

  void _removeAttachment(String id) {
    setState(() => _attachments = _attachments.where((a) => a.id != id).toList());
    _persist();
  }

  @override
  void dispose() {
    _guidelines.dispose();
    _tips.dispose();
    _extraGroceryItems.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isOwner = ref.watch(trainerAuthProvider) == "owner";
    final canEdit = isOwner || ref.watch(platformSettingsProvider).coachCanEditClientWorkouts;
    if (!canEdit) {
      return const Padding(padding: EdgeInsets.all(18), child: HintBox(text: "Only the owner can build, approve, or assign nutrition programs."));
    }
    final clientId = widget.clientId;
    final record = clientId != null ? ref.watch(trainerClientRecordsProvider)[clientId] : null;
    final nutritionIntakeComplete = record?.intake["nutritional"]?.completed ?? false;
    final aiDrafts = (record?.savedNutritionPrograms ?? const <NutritionProgramEntry>[])
        .where((p) => p.source == "ai" && p.status == "draft")
        .toList();
    final hasAnyAiNutrition = (record?.savedNutritionPrograms ?? const <NutritionProgramEntry>[]).any((p) => p.source == "ai");
    final buildStatus = clientId != null ? ref.watch(programBuildProvider)[clientId] : null;
    final building = buildStatus?.running == true;
    final buildingNutrition = building && buildStatus?.kind == "nutrition";
    final failedNutrition = buildStatus != null && !buildStatus.running && !buildStatus.ok && buildStatus.kind == "nutrition";
    final refAnswers = record?.intake["nutritional"]?.answers;
    final refItems = refAnswers == null
        ? const <(String, String)>[]
        : [
            ("Height", refAnswers["height"]),
            ("Current Weight", refAnswers["weight"]),
            ("Goal Weight", refAnswers["goalWeight"]),
            ("Goal", refAnswers["mainGoal"]),
            ("Diet", refAnswers["dietaryStyle"]),
            ("Allergies", refAnswers["allergies"]),
            ("Dislikes", refAnswers["dislikes"]),
            ("Enjoys", refAnswers["enjoy"]),
          ]
              .where((e) => e.$2 != null && (e.$2 is! List || (e.$2 as List).isNotEmpty))
              .map((e) => (e.$1, e.$2 is List ? (e.$2 as List).join(", ") : e.$2.toString()))
              .toList();

    final dayBudget = _budgetDayType == "training" ? _mealBudgets.training : _mealBudgets.rest;
    final dailyCalTarget = int.tryParse((_budgetDayType == "training" ? _training.calories : _rest.calories) ?? "") ?? 0;
    final groceryCategories = buildGroceryList(_buildPlan());

    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (refItems.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(12),
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: AppColors.gold.withValues(alpha: 0.06),
                border: Border.all(color: AppColors.goldDim),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text("FROM THEIR ASSESSMENT", style: TextStyle(fontSize: 10, color: AppColors.gold, fontWeight: FontWeight.w700, letterSpacing: 1)),
                  const SizedBox(height: 6),
                  ...refItems.map((e) => Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: RichText(
                          text: TextSpan(
                            style: TextStyle(fontSize: 12, color: AppColors.mute),
                            children: [
                              TextSpan(text: "${e.$1}: ", style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w600)),
                              TextSpan(text: e.$2),
                            ],
                          ),
                        ),
                      )),
                ],
              ),
            ),

          if (isOwner && clientId != null && (aiDrafts.isEmpty || buildingNutrition) && nutritionIntakeComplete)
            Container(
              padding: const EdgeInsets.all(14),
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: AppColors.gold.withValues(alpha: 0.08),
                border: Border.all(color: AppColors.goldDim),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          hasAnyAiNutrition ? "Regenerate from their Nutrition Intake" : "Draft calorie and macro targets",
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    hasAnyAiNutrition
                        ? "If this client has updated their Nutrition Intake answers since their targets were last set, draft a fresh set from their current answers. You'll review it here before anything on this page changes."
                        : "This client's Nutrition Intake is complete but no draft has been created yet. Draft Training and Rest Day targets, water in liters, a calorie budget, and coaching notes from their intake answers — you'll review it here before anything is applied.",
                    style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.5),
                  ),
                  const SizedBox(height: 10),
                  if (isOwner)
                    ButtonToProgressBar(
                      full: true,
                      running: buildingNutrition,
                      failed: failedNutrition,
                      startedAt: buildStatus?.startedAt,
                      onPressed: building
                          ? null
                          : (hasAnyAiNutrition ? _regenerateNutritionDraft : _generateNutritionDraft),
                      child: Text(hasAnyAiNutrition ? "Regenerate targets" : "Draft nutrition targets"),
                    )
                  else
                    Text("Only the owner can draft a program.", style: TextStyle(fontSize: 12, color: AppColors.mute, fontStyle: FontStyle.italic)),
                ],
              ),
            ),

          if (isOwner && (buildingNutrition || aiDrafts.isNotEmpty))
            ProgramBuildPlaceholder(
              running: buildingNutrition,
              failed: failedNutrition,
              kind: ProgramSkeletonKind.nutrition,
              child: Column(
                children: [
                  for (final p in aiDrafts)
            Container(
              padding: const EdgeInsets.all(14),
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: AppColors.gold.withValues(alpha: 0.08),
                border: Border.all(color: AppColors.goldDim),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text("Calorie and macro targets are ready", style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                  const SizedBox(height: 6),
                  Text(
                    "Training: ${p.trainingTargets.calories ?? "—"} kcal · ${p.trainingTargets.protein ?? "—"}/${p.trainingTargets.carbs ?? "—"}/${p.trainingTargets.fats ?? "—"}% P/C/F · Water ${formatWaterTarget(p.trainingTargets.water)}",
                    style: TextStyle(fontSize: 12, color: AppColors.mute),
                  ),
                  Text(
                    "Rest: ${p.restTargets.calories ?? "—"} kcal · ${p.restTargets.protein ?? "—"}/${p.restTargets.carbs ?? "—"}/${p.restTargets.fats ?? "—"}% P/C/F · Water ${formatWaterTarget(p.restTargets.water)}",
                    style: TextStyle(fontSize: 12, color: AppColors.mute),
                  ),
                  if (p.mealBudgets.training.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        "Training budget: ${p.mealBudgets.training["breakfast"] ?? "—"}/${p.mealBudgets.training["lunch"] ?? "—"}/${p.mealBudgets.training["dinner"] ?? "—"}/${p.mealBudgets.training["snacks"] ?? "—"} kcal (B/L/D/S)",
                        style: TextStyle(fontSize: 12, color: AppColors.mute),
                      ),
                    ),
                  if (p.guidelines != null && p.guidelines!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text('"${p.guidelines}"', style: TextStyle(fontSize: 12, color: AppColors.mute, fontStyle: FontStyle.italic)),
                    ),
                  const SizedBox(height: 8),
                  const HintBox(text: "Applying fills in the Training/Rest Day Targets, water in liters, Calorie Budget, and Guidelines & Notes below with this draft — your meals and grocery list are untouched. Review it first if you'd like to adjust anything."),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: BtnGold(onPressed: _saving ? null : () => _applyNutritionDraft(p), child: const Text("Apply to this plan")),
                      ),
                      if (isOwner) ...[
                        const SizedBox(width: 6),
                        Expanded(
                          child: ButtonToProgressBar(
                            ghost: true,
                            full: true,
                            running: buildingNutrition,
                            failed: failedNutrition,
                            startedAt: buildStatus?.startedAt,
                            onPressed: building ? null : _regenerateNutritionDraft,
                            child: const Text("Regenerate"),
                          ),
                        ),
                      ],
                      const SizedBox(width: 6),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _saving ? null : () => _discardNutritionDraft(p.id),
                          style: OutlinedButton.styleFrom(side: BorderSide(color: AppColors.danger), foregroundColor: AppColors.errorText),
                          child: const Text("Discard"),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
                ],
              ),
            ),

          if (_error != null) ...[
            Text(_error!, style: TextStyle(color: AppColors.errorText, fontSize: 12)),
            const SizedBox(height: 10),
          ],

          const SectionLabel("Training Day Targets"),
          _TargetsCard(targets: _training, onChange: (t) {
            setState(() => _training = t);
            _persist();
          }),
          const SizedBox(height: 4),
          const SectionLabel("Rest Day Targets"),
          _TargetsCard(targets: _rest, onChange: (t) {
            setState(() => _rest = t);
            _persist();
          }),

          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(3),
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(8), border: Border.all(color: AppColors.line)),
            child: Row(
              children: [
                Expanded(child: _DayTypeTab(label: "Training Day", selected: _budgetDayType == "training", onTap: () => setState(() => _budgetDayType = "training"))),
                Expanded(child: _DayTypeTab(label: "Rest Day", selected: _budgetDayType == "rest", onTap: () => setState(() => _budgetDayType = "rest"))),
              ],
            ),
          ),
          CalorieBudgetPanel(
            mealBudgets: dayBudget,
            dailyCalTarget: dailyCalTarget,
            onChange: (mb) {
              setState(() => _mealBudgets = _budgetDayType == "training" ? _mealBudgets.copyWith(training: mb) : _mealBudgets.copyWith(rest: mb));
              _persist();
            },
          ),

          for (final cat in _mealCategories) ...[
            const SizedBox(height: 20),
            SectionLabel("${cat.$2}${(int.tryParse(dayBudget[cat.$1] ?? "") ?? 0) > 0 ? " — ${dayBudget[cat.$1]} kcal target" : ""}"),
            if (_listFor(cat.$1).isEmpty) const HintBox(text: "None yet."),
            ..._listFor(cat.$1).asMap().entries.map((entry) {
              void remove() {
                final list = [..._listFor(cat.$1)];
                if (entry.key >= list.length || list[entry.key].id != entry.value.id) {
                  final index = list.indexWhere((meal) => meal.id == entry.value.id);
                  if (index < 0) return;
                  final removed = list.removeAt(index);
                  _setListFor(cat.$1, list);
                  showDeleteUndo(context, label: removed.name, onUndo: () {
                    final back = [..._listFor(cat.$1)];
                    back.insert(index.clamp(0, back.length), removed);
                    _setListFor(cat.$1, back);
                  });
                  return;
                }
                final removed = list.removeAt(entry.key);
                _setListFor(cat.$1, list);
                showDeleteUndo(context, label: removed.name, onUndo: () {
                  final back = [..._listFor(cat.$1)];
                  back.insert(entry.key.clamp(0, back.length), removed);
                  _setListFor(cat.$1, back);
                });
              }

              return SwipeToDelete(
                borderRadius: AppCard.radius,
                actionMargin: ScaledMealCard.cardMargin,
                onDelete: remove,
                child: ScaledMealCard(
                  meal: entry.value,
                  onRemove: remove,
                  onUpdate: (m) => _setListFor(cat.$1, [for (final e in _listFor(cat.$1)) e.id == m.id ? m : e]),
                ),
              );
            }),
            BtnGold(full: true, onPressed: () => _addMeal(cat.$1), child: Text("+ Add ${cat.$2.toLowerCase()}")),
          ],

          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const SectionLabel("Grocery List"),
              if (groceryCategories.isNotEmpty)
                OutlinedButton(
                  onPressed: () => _copyGroceryList(groceryCategories),
                  style: OutlinedButton.styleFrom(foregroundColor: AppColors.gold, side: BorderSide(color: AppColors.line), padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5)),
                  child: Text(_copied ? "Copied!" : "Copy list", style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                ),
            ],
          ),
          if (groceryCategories.isEmpty)
            const HintBox(text: "Add meals above and the grocery list builds itself — combined, deduplicated, and organized by category.")
          else
            ...groceryCategories.map((cat) => AppCard(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(cat.label.toUpperCase(), style: TextStyle(fontSize: 10, color: AppColors.gold, fontWeight: FontWeight.w700, letterSpacing: 1)),
                      const SizedBox(height: 8),
                      ...cat.items.asMap().entries.map((entry) => Container(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            decoration: entry.key < cat.items.length - 1 ? BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))) : null,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(entry.value.item, style: TextStyle(fontSize: 13, color: AppColors.txt)),
                                Text("${fmtQty(entry.value.qty)} ${entry.value.unit ?? ""}".trim(), style: TextStyle(fontSize: 13, color: AppColors.mute)),
                              ],
                            ),
                          )),
                    ],
                  ),
                )),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: AppField(
              controller: _extraGroceryItems,
              placeholder: "Additional items not covered above (optional) — e.g. protein powder, vitamins",
              onChanged: (_) => _persist(),
            ),
          ),

          const SizedBox(height: 20),
          const SectionLabel("Documents"),
          if (_attachments.isEmpty) const HintBox(text: "No documents yet."),
          ..._attachments.map((doc) => AppCard(
                margin: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Icon(LucideIcons.fileText, size: 18, color: AppColors.gold),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(doc.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                          Text("${(doc.size / 1024).toStringAsFixed(0)} KB", style: TextStyle(fontSize: 11, color: AppColors.mute)),
                        ],
                      ),
                    ),
                    IconButton(onPressed: () => _removeAttachment(doc.id), icon: Icon(LucideIcons.trash2, size: 14, color: AppColors.danger)),
                  ],
                ),
              )),
          TapHighlight(
            onTap: _pickAttachment,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(border: Border.all(color: AppColors.goldDim), borderRadius: BorderRadius.circular(10)),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [Icon(LucideIcons.plus, size: 15, color: AppColors.gold), SizedBox(width: 6), Text("Upload PDF", style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.gold))],
              ),
            ),
          ),
          if (_fileErr != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_fileErr!, style: TextStyle(color: AppColors.errorText, fontSize: 12))),

          const SizedBox(height: 20),
          ClientTipsField(controller: _tips, onChanged: (_) => _persist()),
          const SizedBox(height: 20),
          const SectionLabel("Guidelines & Notes"),
          Text(
            "Only you see this.",
            style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.35),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key("guidelines-notes"),
            controller: _guidelines,
            maxLines: 4,
            style: TextStyle(color: AppColors.txt, fontSize: 13),
            onChanged: (_) => _persist(),
            decoration: InputDecoration(
              hintText: "Only you see this. Hydration, supplements, dos and don'ts.",
              hintStyle: TextStyle(color: AppColors.mute),
              filled: true,
              fillColor: AppColors.card,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: AppColors.line)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: AppColors.line)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: AppColors.gold)),
            ),
          ),
          const SizedBox(height: 12),
          BtnGhost(
            full: true,
            onPressed: _saving ? null : _save,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [const Icon(LucideIcons.save, size: 14), const SizedBox(width: 7), Text(_saving ? "Saving…" : "Save nutrition program")],
            ),
          ),
        ],
      ),
    );
  }
}

Future<String?> _promptName(BuildContext context, {String? initial}) {
  final controller = TextEditingController(text: initial ?? "");
  return showKeyboardSheet<String>(
    context,
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text("Nutrition program name", style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        const SizedBox(height: 12),
        AppField(kind: FieldKind.name, controller: controller, placeholder: "e.g. Cutting Phase — 1800 kcal"),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(child: BtnGhost(onPressed: () => Navigator.of(ctx).pop(), child: const Text("Cancel"))),
            const SizedBox(width: 8),
            Expanded(child: BtnGold(onPressed: () => Navigator.of(ctx).pop(controller.text), child: const Text("Save"))),
          ],
        ),
      ],
    ),
  );
}

class _DayTypeTab extends StatelessWidget {
  const _DayTypeTab({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TapHighlight(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 7),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: selected ? AppColors.gold : Colors.transparent, borderRadius: BorderRadius.circular(6)),
        child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: selected ? AppColors.onGold : AppColors.mute)),
      ),
    );
  }
}

class _TargetsCard extends StatelessWidget {
  const _TargetsCard({required this.targets, required this.onChange});
  final MacroTargets targets;
  final ValueChanged<MacroTargets> onChange;

  @override
  Widget build(BuildContext context) {
    final p = double.tryParse(targets.protein ?? "") ?? 0;
    final c = double.tryParse(targets.carbs ?? "") ?? 0;
    final f = double.tryParse(targets.fats ?? "") ?? 0;
    final total = p + c + f;
    final ok = total == 100;

    return AppCard(
      child: Column(
        children: [
          Row(
            children: [
              Expanded(child: MiniField(label: "Calories (kcal)", value: targets.calories ?? "", onChange: (v) => onChange(MacroTargets(calories: v, protein: targets.protein, carbs: targets.carbs, fats: targets.fats, water: targets.water)))),
              const SizedBox(width: 6),
              Expanded(child: MiniField(label: "Protein % (%)", value: targets.protein ?? "", onChange: (v) => onChange(MacroTargets(calories: targets.calories, protein: v, carbs: targets.carbs, fats: targets.fats, water: targets.water)))),
              const SizedBox(width: 6),
              Expanded(child: MiniField(label: "Carbs % (%)", value: targets.carbs ?? "", onChange: (v) => onChange(MacroTargets(calories: targets.calories, protein: targets.protein, carbs: v, fats: targets.fats, water: targets.water)))),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(child: MiniField(label: "Fat % (%)", value: targets.fats ?? "", onChange: (v) => onChange(MacroTargets(calories: targets.calories, protein: targets.protein, carbs: targets.carbs, fats: v, water: targets.water)))),
              const SizedBox(width: 6),
              Expanded(child: MiniField(kind: FieldKind.decimal, label: "Water (L)", value: targets.water ?? "", onChange: (v) => onChange(MacroTargets(calories: targets.calories, protein: targets.protein, carbs: targets.carbs, fats: targets.fats, water: v)))),
              const SizedBox(width: 6),
              const Expanded(child: SizedBox()),
            ],
          ),
          if (total > 0)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: SizedBox(
                        height: 5,
                        child: Row(
                          children: [
                            for (final seg in [(p, AppColors.grn), (c, AppColors.mute), (f, AppColors.warning), (100 - total, AppColors.line)])
                              if (seg.$1 > 0) Expanded(flex: seg.$1.round().clamp(1, 1000), child: Container(color: seg.$2)),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    "${total.round()}%${ok ? " ✓" : ""}",
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: ok ? AppColors.grn : AppColors.errorText),
                  ),
                ],
              ),
            ),
          if (total > 0 && !ok)
            Padding(
              padding: EdgeInsets.only(top: 2),
              child: Align(alignment: Alignment.centerRight, child: Text("← should equal 100%", style: TextStyle(fontSize: 10, color: AppColors.errorText))),
            ),
        ],
      ),
    );
  }
}
