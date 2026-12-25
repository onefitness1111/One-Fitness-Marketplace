import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "../../../core/boxing/boxing_drills.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/exercise_def.dart";
import "../../../data/providers/trainer_providers.dart";
import "boxing_drill_form.dart";

/// Mirrors ExercisePicker.jsx — search/browse-by-muscle-group over the
/// exercise catalog, with a "Custom exercise" free-text fallback.
///
/// [boxingToggle] adds Gym exercises | Boxing drills at the top. Add
/// exercise on a training day passes true. Swapping one lift does not.
///
/// [initialMuscle] selects that chip to start. All and the other muscles
/// stay available. [excludeId] and [excludeName] leave out the exercise
/// being replaced. [note] sits under the title.
Future<ExerciseDef?> showExercisePickerSheet(
  BuildContext context, {
  bool boxingToggle = false,
  String? initialMuscle,
  String? excludeId,
  String? excludeName,
  String? note,
}) {
  return showFluidSheet<ExerciseDef>(
    context: context,
    background: AppColors.card,
    builder: (ctx) => SizedBox(
      height: keyboardSheetHeight(ctx),
      child: _ExercisePickerBody(
        boxingToggle: boxingToggle,
        initialMuscle: initialMuscle,
        excludeId: excludeId,
        excludeName: excludeName,
        note: note,
      ),
    ),
  );
}

class _ExercisePickerBody extends ConsumerStatefulWidget {
  const _ExercisePickerBody({
    required this.boxingToggle,
    this.initialMuscle,
    this.excludeId,
    this.excludeName,
    this.note,
  });

  final bool boxingToggle;
  final String? initialMuscle;
  final String? excludeId;
  final String? excludeName;
  final String? note;

  @override
  ConsumerState<_ExercisePickerBody> createState() =>
      _ExercisePickerBodyState();
}

class _ExercisePickerBodyState extends ConsumerState<_ExercisePickerBody> {
  final _search = TextEditingController();
  String? _muscleFilter;
  bool _custom = false;
  bool _boxing = false;
  bool _creatingDrill = false;
  final _customName = TextEditingController();
  String _customGroup = kMuscleGroups.first;

  @override
  void initState() {
    super.initState();
    _muscleFilter = _chipFor(widget.initialMuscle);
  }

  /// The chip label for [raw], so the list opens on that muscle and the
  /// person can still tap All or any other group.
  String? _chipFor(String? raw) {
    final muscle = raw?.trim();
    if (muscle == null || muscle.isEmpty) return null;
    for (final group in kMuscleGroups) {
      if (group.toLowerCase() == muscle.toLowerCase()) return group;
    }
    return muscle;
  }

  bool _excluded(ExerciseDef exercise) {
    final skipId = widget.excludeId;
    if (skipId != null && skipId.isNotEmpty && exercise.id == skipId)
      return true;
    final skipName = widget.excludeName?.trim().toLowerCase();
    if (skipName != null &&
        skipName.isNotEmpty &&
        exercise.name.trim().toLowerCase() == skipName)
      return true;
    return false;
  }

  List<Widget> _note() {
    final note = widget.note?.trim();
    if (note == null || note.isEmpty) return const [];
    return [
      Text(
        note,
        style: TextStyle(color: AppColors.mute, fontSize: 12, height: 1.4),
      ),
      const SizedBox(height: 10),
    ];
  }

  @override
  void dispose() {
    _search.dispose();
    _customName.dispose();
    super.dispose();
  }

  Future<void> _saveDrill(ExerciseDef drill) async {
    await SupabaseService.upsertExercise(drill);
    ref.read(exerciseCatalogProvider.notifier).upsert(drill);
    if (!mounted) return;
    setState(() => _creatingDrill = false);
  }

  @override
  Widget build(BuildContext context) {
    if (_creatingDrill) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) setState(() => _creatingDrill = false);
        },
        child: BoxingDrillForm(
          onCancel: () => setState(() => _creatingDrill = false),
          onSave: _saveDrill,
        ),
      );
    }
    if (_custom) {
      // A sub-view inside a real showModalBottomSheet — the shell's own
      // back handling (LocalBackScope) can't see into a Navigator route,
      // so without this PopScope, hardware back/an OS edge-swipe would
      // dismiss the whole sheet instead of just backing out of this form.
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) setState(() => _custom = false);
        },
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: _pickerPadding(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              BackBar(
                onBack: () => setState(() => _custom = false),
                title: "Custom Exercise",
              ),
              const SizedBox(height: 12),
              FieldLabeled(
                label: "Name",
                child: AppField(
                  kind: FieldKind.name,
                  controller: _customName,
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                "MUSCLE GROUP",
                style: TextStyle(
                  fontSize: 10,
                  color: AppColors.mute,
                  letterSpacing: 1,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: kMuscleGroups.map((g) {
                  final selected = _customGroup == g;
                  return TapHighlight(
                    onTap: () => setState(() => _customGroup = g),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? AppColors.selectedOverlay
                            : AppColors.bg,
                        border: Border.all(
                          color: selected
                              ? AppColors.statusYellow
                              : AppColors.line,
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        g,
                        style: TextStyle(
                          fontSize: 11,
                          color: selected ? AppColors.txt : AppColors.mute,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              BtnGold(
                full: true,
                onPressed: _customName.text.trim().isEmpty
                    ? null
                    : () => Navigator.of(context).pop(
                        ExerciseDef(
                          id: "custom-${DateTime.now().microsecondsSinceEpoch}",
                          name: _customName.text.trim(),
                          movementPattern: "Isolation",
                          primaryMuscle: _customGroup,
                        ),
                      ),
                child: const Text("Add"),
              ),
            ],
          ),
        ),
      );
    }

    final catalog = ref.watch(exerciseCatalogProvider);
    final q = _search.text.trim().toLowerCase();
    if (_boxing) {
      final drills = boxingDrillLibrary(catalog).where((e) {
        if (_excluded(e)) return false;
        if (q.isEmpty) return true;
        return e.name.toLowerCase().contains(q) ||
            (e.description ?? "").toLowerCase().contains(q);
      }).toList();
      return Padding(
        padding: _pickerPadding(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.boxingToggle) ...[
              SegmentedToggle(
                labels: const ["Gym exercises", "Boxing drills"],
                index: 1,
                onChanged: (i) => setState(() => _boxing = i == 1),
              ),
              const SizedBox(height: 12),
            ],
            Row(
              children: [
                const Expanded(child: SectionLabel("Boxing drills")),
                TextButton(
                  onPressed: () => setState(() => _creatingDrill = true),
                  child: Text(
                    "Create boxing drill",
                    style: TextStyle(
                      color: AppColors.statusYellow,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            ..._note(),
            AppField(
              kind: FieldKind.search,
              controller: _search,
              placeholder: "Search drills…",
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.zero,
                children: drills
                    .map(
                      (e) => AppCard(
                        onTap: () => Navigator.of(context).pop(e),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              e.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                            if ((e.description ?? "").isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 3),
                                child: Text(
                                  e.description!,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: AppColors.mute,
                                    height: 1.3,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    )
                    .toList(),
              ),
            ),
          ],
        ),
      );
    }

    final visible = catalog.where((e) {
      if (e.isBoxingDrill || _excluded(e)) return false;
      if (_muscleFilter != null && e.primaryMuscle != _muscleFilter)
        return false;
      if (q.isEmpty) return true;
      return e.name.toLowerCase().contains(q) ||
          e.movementPattern.toLowerCase().contains(q) ||
          e.primaryMuscle.toLowerCase().contains(q) ||
          e.equipment.any((eq) => eq.toLowerCase().contains(q));
    }).toList();

    return Padding(
      padding: _pickerPadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.boxingToggle) ...[
            SegmentedToggle(
              labels: const ["Gym exercises", "Boxing drills"],
              index: 0,
              onChanged: (i) => setState(() {
                _boxing = i == 1;
                _search.clear();
              }),
            ),
            const SizedBox(height: 12),
          ],
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const SectionLabel("Pick an Exercise"),
              TextButton(
                onPressed: () => setState(() => _custom = true),
                child: Text(
                  "Custom",
                  style: TextStyle(
                    color: AppColors.statusYellow,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          ..._note(),
          AppField(
            kind: FieldKind.search,
            controller: _search,
            placeholder: "Search…",
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 32,
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.zero,
              children: [
                _MuscleChip(
                  label: "All",
                  selected: _muscleFilter == null,
                  onTap: () => setState(() => _muscleFilter = null),
                ),
                ...kMuscleGroups.map(
                  (g) => _MuscleChip(
                    label: g,
                    selected: _muscleFilter == g,
                    onTap: () => setState(() => _muscleFilter = g),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: visible.isEmpty
                ? const HintBox(
                    text: "No exercises match — try Custom to add one.",
                  )
                : ListView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.zero,
                    children: visible
                        .map(
                          (e) => AppCard(
                            onTap: () => Navigator.of(context).pop(e),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        e.name,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13,
                                        ),
                                      ),
                                      Text(
                                        e.primaryMuscle,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: AppColors.mute,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                        .toList(),
                  ),
          ),
        ],
      ),
    );
  }
}

EdgeInsets _pickerPadding(BuildContext context) {
  final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
  return keyboardOpen
      ? const EdgeInsets.fromLTRB(14, 4, 14, 8)
      : const EdgeInsets.all(18);
}

class _MuscleChip extends StatelessWidget {
  const _MuscleChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: TapHighlight(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? AppColors.selectedOverlay : AppColors.bg,
            border: Border.all(
              color: selected ? AppColors.statusYellow : AppColors.line,
            ),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              color: selected ? AppColors.txt : AppColors.mute,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
