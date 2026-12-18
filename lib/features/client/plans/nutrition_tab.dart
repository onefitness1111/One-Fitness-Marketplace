import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/meal_resize.dart";
import "../../../core/utils/nutrition_utils.dart";
import "../../../core/utils/water_liters.dart";
import "../../../core/widgets/swipe_to_delete.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/client_record.dart";
import "../../../data/models/food_log.dart";
import "../../../data/models/ingredient_grocery_item.dart";
import "../../../data/models/meal_def.dart";
import "../../../data/models/nutrition_display.dart";
import "../../../data/models/widget_board.dart";
import "../hidden_widgets.dart";
import "../widget_board.dart";
import "../../../data/models/nutrition_plan.dart";
import "program_tips_card.dart";
import "../../../data/providers/client_providers.dart";
import "../../../core/legal/health_sources.dart";
import "../../../core/widgets/source_citations.dart";
import "../../../core/utils/nutrition_helpers.dart"
    show effectiveIngredients, effectiveMacros;
import "add_meal_screen.dart";
import "food_log_section.dart";
import "meal_fold.dart";
import "meal_ingredient_editor.dart";
import "client_meal_picker.dart";
import "restaurant_sheet.dart";

/// Client nutrition page. One day and one training/rest toggle drive the
/// targets, the reference calorie budget, and the food log. On Log food
/// the client can press and hold a block to drag it, or triple tap a
/// block to hide it. Meals and the grocery list stay on their own tabs.
class NutritionTab extends ConsumerStatefulWidget {
  const NutritionTab({super.key, this.estimateIngredient});

  /// Quick Add uses this instead of the server. Tests pass a stand-in.
  final Future<Map<String, dynamic>> Function(String name, double quantity, String unit)? estimateIngredient;

  @override
  ConsumerState<NutritionTab> createState() => _NutritionTabState();
}

class _NutritionTabState extends ConsumerState<NutritionTab> {
  DateTime _day = DateTime.now();
  String _dayType = "training";
  bool _copied = false;

  /// 0 log, 1 uploaded meals, 2 grocery list.
  int _panel = 0;

  String get _dateLabel {
    final now = DateTime.now();
    if (_day.year == now.year &&
        _day.month == now.month &&
        _day.day == now.day) {
      return "Today";
    }
    return "${_day.month}/${_day.day}";
  }

  /// Saves the client's own picks for one category, and keeps the screen in
  /// step whether or not the write reaches the server.
  Future<void> _saveChoices(String category, List<NutritionMeal> meals, {bool quiet = false}) async {
    final id = ref.read(clientInfoProvider).id;
    final next = {...ref.read(clientRecordProvider).myMeals, category: meals};
    ref
        .read(clientRecordProvider.notifier)
        .update((r) => r.copyWith(myMeals: next));
    try {
      await SupabaseService.updateClientChosenMeals(id, next);
    } catch (e) {
      if (!quiet && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              "Couldn't save your meal — check your connection and try again.",
            ),
          ),
        );
      }
    }
  }

  /// Room for one more meal in [category]. [ignoreMealId] is the meal being
  /// replaced, so its calories go back into the slot.
  MealFitRoom _roomFor(String category, {String? ignoreMealId}) {
    final record = ref.read(clientRecordProvider);
    final n = record.nutrition;
    if (n == null) return const MealFitRoom();
    final training = _dayType == "training";
    final targets = training ? n.trainingTargets : n.restTargets;
    final budgets = training ? n.mealBudgets.training : n.mealBudgets.rest;
    final chosen = record.myMeals[category] ?? const <NutritionMeal>[];
    var chosenCal = 0;
    for (final meal in chosen) {
      if (ignoreMealId != null && meal.id == ignoreMealId) continue;
      chosenCal += effectiveMacros(meal).calories;
    }
    return mealFitRoom(
      slotCalories: int.tryParse(budgets[category] ?? ""),
      chosenCalories: chosenCal,
      dayCalories: int.tryParse(targets.calories ?? ""),
      loggedCalories: record.foodLog.totalsFor(foodLogDate(DateTime.now())).calories,
      proteinPct: targets.protein,
      carbsPct: targets.carbs,
      fatsPct: targets.fats,
    );
  }

  void _doesNotFit() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text("This doesn't fit this meal.")),
    );
  }

  bool _slotHas(
    String category, {
    required String id,
    required String name,
    String? ignoreMealId,
  }) {
    final record = ref.read(clientRecordProvider);
    final plan = record.nutrition;
    final lists = <List<NutritionMeal>>[
      record.myMeals[category] ?? const [],
      if (plan != null) _planMeals(plan, category),
    ];
    for (final list in lists) {
      for (final meal in list) {
        if (ignoreMealId != null && meal.id == ignoreMealId) continue;
        if (sameRecipe(id, name, meal)) return true;
      }
    }
    return false;
  }

  Future<bool> _confirmAddAgain(
    String category, {
    required String id,
    required String name,
    String? ignoreMealId,
  }) async {
    if (!_slotHas(category, id: id, name: name, ignoreMealId: ignoreMealId)) {
      return true;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text("Already in this meal. Add it again?"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text("Cancel", style: TextStyle(color: AppColors.mute)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text("Add again", style: TextStyle(color: AppColors.gold, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<bool> _confirmRemove(String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text("Remove this meal?"),
        content: Text(name),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text("Cancel", style: TextStyle(color: AppColors.mute)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text("Remove", style: TextStyle(color: AppColors.danger, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    return ok == true;
  }

  NutritionMeal _withFreeId(String category, NutritionMeal meal, {String? ignoreMealId}) {
    final current = ref.read(clientRecordProvider).myMeals[category] ?? const <NutritionMeal>[];
    final taken = current.any((m) => m.id == meal.id && m.id != ignoreMealId);
    if (!taken) return meal;
    return meal.copyWith(id: "again-${DateTime.now().microsecondsSinceEpoch}");
  }

  Future<void> _pickMeal(String category, String label) async {
    final room = _roomFor(category);
    if (room.noRoom) {
      _doesNotFit();
      return;
    }
    final picked = await showClientMealPicker(
      context,
      ref,
      category: category,
      label: label,
      budget: room.budget,
    );
    if (picked == null || !mounted) return;
    await _addPicked(category, picked);
  }

  Future<void> _addOwnMeal(String category, String label) async {
    final room = _roomFor(category);
    if (room.noRoom) {
      _doesNotFit();
      return;
    }
    final created = await Navigator.of(context).push<MealDef>(
      MaterialPageRoute(
        builder: (_) => AddMealScreen(mealType: category, label: label),
      ),
    );
    if (created == null || !mounted) return;
    await _addPicked(category, created);
  }

  Future<void> _addPicked(String category, MealDef picked, {String? ignoreMealId}) async {
    if (!await _confirmAddAgain(category, id: picked.id, name: picked.name, ignoreMealId: ignoreMealId)) {
      return;
    }
    if (!mounted) return;
    final room = _roomFor(category, ignoreMealId: ignoreMealId);
    if (room.noRoom) {
      _doesNotFit();
      return;
    }
    final fitted = mealFittedToBudget(picked, room.budget);
    if (fitted == null) {
      _doesNotFit();
      return;
    }
    final meal = _withFreeId(category, fitted, ignoreMealId: ignoreMealId);
    final current = ref.read(clientRecordProvider).myMeals[category] ?? const <NutritionMeal>[];
    await _saveChoices(category, [...current, meal]);
  }

  /// Copies a coach meal into the client's own list and fits the portions.
  /// The meal on the program is left as it was uploaded. Portions start
  /// from the coach's scaled amounts.
  Future<void> _fitUploaded(String category, NutritionMeal meal) async {
    final macros = effectiveMacros(meal);
    final source = MealDef(
      id: "fit-${DateTime.now().microsecondsSinceEpoch}",
      name: meal.name,
      mealType: category,
      calories: macros.calories,
      protein: macros.protein,
      carbs: macros.carbs,
      fats: macros.fats,
      ingredients: effectiveIngredients(meal),
      instructions: meal.instructions,
      notes: meal.notes,
      isCustom: meal.isCustom,
      photoDataUrl: meal.photoDataUrl,
    );
    await _addPicked(category, source, ignoreMealId: meal.id);
  }

  Future<void> _replaceChoice(String category, String label, NutritionMeal meal) async {
    final room = _roomFor(category, ignoreMealId: meal.id);
    if (room.noRoom) {
      _doesNotFit();
      return;
    }
    final picked = await showClientMealPicker(
      context,
      ref,
      category: category,
      label: label,
      budget: room.budget,
    );
    if (picked == null || !mounted) return;
    if (!await _confirmAddAgain(category, id: picked.id, name: picked.name, ignoreMealId: meal.id)) {
      return;
    }
    if (!mounted) return;
    final fresh = _roomFor(category, ignoreMealId: meal.id);
    if (fresh.noRoom) {
      _doesNotFit();
      return;
    }
    final fitted = mealFittedToBudget(picked, fresh.budget);
    if (fitted == null) {
      _doesNotFit();
      return;
    }
    final current = [
      ...(ref.read(clientRecordProvider).myMeals[category] ?? const <NutritionMeal>[]),
    ];
    final index = current.indexWhere((m) => m.id == meal.id);
    if (index < 0) return;
    final taken = current.any((m) => m.id == fitted.id && m.id != meal.id);
    final nextMeal = taken ? fitted.copyWith(id: "again-${DateTime.now().microsecondsSinceEpoch}") : fitted;
    final previous = current[index];
    current[index] = nextMeal;
    await _saveChoices(category, current);
    if (!mounted) return;
    showDeleteUndo(
      context,
      label: previous.name,
      message: "Replaced ${previous.name}",
      onUndo: () {
        final latest = [
          ...(ref.read(clientRecordProvider).myMeals[category] ?? const <NutritionMeal>[]),
        ];
        final at = latest.indexWhere((m) => m.id == nextMeal.id);
        if (at < 0) {
          latest.insert(index.clamp(0, latest.length), previous);
        } else {
          latest[at] = previous;
        }
        _saveChoices(category, latest, quiet: true);
      },
    );
  }

  Future<void> _replacePlanMeal(String category, String label, NutritionMeal meal) async {
    final room = _roomFor(category);
    if (room.noRoom) {
      _doesNotFit();
      return;
    }
    final picked = await showClientMealPicker(
      context,
      ref,
      category: category,
      label: label,
      budget: room.budget,
    );
    if (picked == null || !mounted) return;
    if (!await _confirmAddAgain(category, id: picked.id, name: picked.name, ignoreMealId: meal.id)) {
      return;
    }
    if (!mounted) return;
    final plan = ref.read(clientRecordProvider).nutrition;
    if (plan == null) return;
    final fresh = _roomFor(category);
    if (fresh.noRoom) {
      _doesNotFit();
      return;
    }
    final fitted = mealFittedToBudget(picked, fresh.budget);
    if (fitted == null) {
      _doesNotFit();
      return;
    }
    final current = [..._planMeals(plan, category)];
    final index = current.indexWhere((m) => m.id == meal.id);
    if (index < 0) return;
    final taken = current.any((m) => m.id == fitted.id && m.id != meal.id);
    final nextMeal = taken ? fitted.copyWith(id: "again-${DateTime.now().microsecondsSinceEpoch}") : fitted;
    final previous = current[index];
    current[index] = nextMeal;
    await _savePlan(_withPlanMeals(plan, category, current));
    if (!mounted) return;
    showDeleteUndo(
      context,
      label: previous.name,
      message: "Replaced ${previous.name}",
      onUndo: () {
        final latest = ref.read(clientRecordProvider).nutrition;
        if (latest == null) return;
        final restored = [..._planMeals(latest, category)];
        final at = restored.indexWhere((m) => m.id == nextMeal.id);
        if (at < 0) {
          restored.insert(index.clamp(0, restored.length), previous);
        } else {
          restored[at] = previous;
        }
        _savePlan(_withPlanMeals(latest, category, restored));
      },
    );
  }

  /// Same day type as the targets on this page. The meal is logged on
  /// today's date, so the cap uses food already logged today.
  RestaurantRequest _restaurantRequest(String category) {
    final record = ref.read(clientRecordProvider);
    return restaurantRequestForPlan(
      plan: record.nutrition,
      dayType: _dayType,
      slot: category,
      logged: record.foodLog.totalsFor(foodLogDate(DateTime.now())),
    );
  }

  Future<void> _restaurant(String category, String label) async {
    final request = _restaurantRequest(category);
    final home = ref.read(clientInfoProvider);
    final item = await showRestaurantSheet(
      context,
      slot: category,
      label: label,
      budget: request.budget,
      proteinTarget: request.proteinTarget,
      nothingLeft: request.nothingLeft,
      nothingLeftMessage: restaurantRoomMessage(DateTime.now()),
      homeLat: home.homeLat,
      homeLng: home.homeLng,
    );
    if (item == null) return;
    final id = ref.read(clientInfoProvider).id;
    final today = foodLogDate(DateTime.now());
    final next = ref
        .read(clientRecordProvider)
        .foodLog
        .add(today, category, item);
    ref
        .read(clientRecordProvider.notifier)
        .update((r) => r.copyWith(foodLog: next));
    try {
      await SupabaseService.updateClientFoodLog(id, next);
      try {
        final fresh = await SupabaseService.loadMeritBadgesFor(id);
        ref.read(earnedBadgesProvider.notifier).replaceForClient(id, fresh);
      } catch (_) {}
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Couldn't save that. Try again.")),
      );
    }
  }

  /// Lets the client change how much of each ingredient is in a meal they
  /// picked. Saved as per-ingredient overrides, so the original recipe is
  /// never overwritten and the totals recompute from the new amounts.
  Future<void> _editMeal(String category, NutritionMeal meal) async {
    final n = ref.read(clientRecordProvider).nutrition;
    final budget = int.tryParse(
      ((_dayType == "training"
                  ? n?.mealBudgets.training
                  : n?.mealBudgets.rest) ??
              const {})[category] ??
          "",
    );
    final updated = await showMealIngredientEditor(
      context,
      meal: meal,
      budget: budget,
    );
    if (updated == null) return;
    final current =
        ref.read(clientRecordProvider).myMeals[category] ??
        const <NutritionMeal>[];
    await _saveChoices(
      category,
      current.map((m) => m.id == updated.id ? updated : m).toList(),
    );
  }

  Future<void> _removeChoice(String category, NutritionMeal meal) async {
    final current = [
      ...(ref.read(clientRecordProvider).myMeals[category] ?? const <NutritionMeal>[]),
    ];
    final index = current.indexWhere((m) => m.id == meal.id);
    if (index < 0) return;
    current.removeAt(index);
    await _saveChoices(category, current, quiet: true);
    if (!mounted) return;
    showDeleteUndo(context, label: meal.name, onUndo: () {
      final latest = [
        ...(ref.read(clientRecordProvider).myMeals[category] ?? const <NutritionMeal>[]),
      ];
      latest.insert(index.clamp(0, latest.length), meal);
      _saveChoices(category, latest, quiet: true);
    });
  }

  List<NutritionMeal> _planMeals(NutritionPlan plan, String category) => switch (category) {
        "breakfast" => plan.breakfast,
        "lunch" => plan.lunch,
        "dinner" => plan.dinner,
        "snacks" => plan.snacks,
        _ => plan.smoothies,
      };

  NutritionPlan _withPlanMeals(NutritionPlan plan, String category, List<NutritionMeal> meals) => switch (category) {
        "breakfast" => plan.copyWith(breakfast: meals),
        "lunch" => plan.copyWith(lunch: meals),
        "dinner" => plan.copyWith(dinner: meals),
        "snacks" => plan.copyWith(snacks: meals),
        _ => plan.copyWith(smoothies: meals),
      };

  /// Removes one meal the coach put on this slot. The client's own picks
  /// are a different list. Undo puts this meal back in the same place.
  Future<void> _removePlanMeal(String category, NutritionMeal meal) async {
    final plan = ref.read(clientRecordProvider).nutrition;
    if (plan == null) return;
    final current = [..._planMeals(plan, category)];
    final index = current.indexWhere((m) => m.id == meal.id);
    if (index < 0) return;
    current.removeAt(index);
    await _savePlan(_withPlanMeals(plan, category, current));
    if (!mounted) return;
    showDeleteUndo(context, label: meal.name, onUndo: () {
      final latest = ref.read(clientRecordProvider).nutrition;
      if (latest == null) return;
      final restored = [..._planMeals(latest, category)];
      restored.insert(index.clamp(0, restored.length), meal);
      _savePlan(_withPlanMeals(latest, category, restored));
    });
  }

  Future<void> _savePlan(NutritionPlan plan) async {
    final id = ref.read(clientInfoProvider).id;
    ref.read(clientRecordProvider.notifier).update((r) => r.copyWith(nutrition: plan));
    try {
      await SupabaseService.updateClientNutrition(id, plan);
    } catch (_) {}
  }

  void _copyGrocery(List<IngredientGroceryItem> grocery) {
    final text = grocery
        .map(
          (it) =>
              "- ${it.item}${it.qty != null ? " (${fmtQty(it.qty)}${it.unit != null ? ' ${it.unit}' : ''})" : ""}",
        )
        .join("\n");
    Clipboard.setData(ClipboardData(text: text));
    setState(() => _copied = true);
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  bool _hasLogContent(String id, ClientRecord client) {
    final n = client.nutrition;
    final targets = n == null
        ? const <String, String?>{}
        : (_dayType == "training"
              ? n.trainingTargets.asMap()
              : n.restTargets.asMap());
    final hasTargets = targets.values.any((v) => v != null && v.isNotEmpty);
    return switch (id) {
      NutritionLogWidgets.targets => hasTargets,
      NutritionLogWidgets.budget => hasTargets,
      NutritionLogWidgets.ring => true,
      NutritionLogWidgets.macros => true,
      NutritionLogWidgets.meals => true,
      _ => false,
    };
  }

  List<String> _visibleLogIds(ClientRecord client) {
    final display = client.nutritionDisplay.adoptingLegacyHides();
    return visibleNutritionLogIds(
      order: display.widgetOrder,
      hidden: display.hiddenWidgets,
      hasContent: (id) => _hasLogContent(id, client),
    );
  }

  bool _legacyScheduled = false;

  void _scheduleLegacyAdoption(NutritionDisplay raw) {
    if (!raw.hideCalories && !raw.hideMacros) return;
    if (_legacyScheduled) return;
    _legacyScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final current = ref.read(clientRecordProvider).nutritionDisplay;
      if (!current.hideCalories && !current.hideMacros) return;
      _persistLayout(current.adoptingLegacyHides());
    });
  }

  void _persistLayout(NutritionDisplay next) {
    _saveNutritionDisplay(context, ref, next);
  }

  /// One Log food block, without the drag grip. The grip is added only on
  /// the Log food list, so Meals and Grocery keep the look they have today.
  Widget _logBlock(String id, ClientRecord client, {bool compact = false}) {
    final n = client.nutrition;
    switch (id) {
      case NutritionLogWidgets.targets:
        final targets = _dayType == "training"
            ? n!.trainingTargets.asMap()
            : n!.restTargets.asMap();
        final title =
            "${_dayType == 'training' ? 'Training' : 'Rest'} Day Targets";
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            compact
                ? Text(
                    title.toUpperCase(),
                    style: TextStyle(
                      color: AppColors.mute,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                      height: 1.2,
                    ),
                  )
                : SectionLabel(title),
            _TargetStrip(targets: targets, compact: compact),
          ],
        );
      case NutritionLogWidgets.budget:
        final plan = n!;
        final targets = _dayType == "training"
            ? plan.trainingTargets.asMap()
            : plan.restTargets.asMap();
        final budgets = _dayType == "training"
            ? plan.mealBudgets.training
            : plan.mealBudgets.rest;
        return _CalorieBudgetPanel(
          mealBudgets: budgets,
          dailyCalTarget: int.tryParse(targets["calories"] ?? "") ?? 0,
          compact: compact,
        );
      case NutritionLogWidgets.ring:
        return FoodLogSection(
          day: _day,
          dayType: _dayType,
          part: FoodLogPart.dial,
          compact: compact,
          estimateIngredient: widget.estimateIngredient,
        );
      case NutritionLogWidgets.macros:
        return FoodLogSection(
          day: _day,
          dayType: _dayType,
          part: FoodLogPart.macros,
          compact: compact,
          estimateIngredient: widget.estimateIngredient,
        );
      case NutritionLogWidgets.meals:
        return FoodLogSection(
          day: _day,
          dayType: _dayType,
          part: FoodLogPart.meals,
          compact: compact,
          estimateIngredient: widget.estimateIngredient,
        );
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _logReorder(ClientRecord client, {required bool includeSwitch}) {
    final display = client.nutritionDisplay.adoptingLegacyHides();
    final visible = _visibleLogIds(client);
    final units = boardUnits(
      visible: visible,
      pairs: display.rowPairs,
      fixedBefore: includeSwitch ? NutritionLogWidgets.logNative : const {},
    );
    return ClientWidgetBoard(
      units: units,
      canShare: NutritionLogWidgets.canShareRow,
      itemBuilder: (id, {required compact}) =>
          _logBlock(id, client, compact: compact),
      onHide: (id) => _persistLayout(display.hiding(id)),
      onMove: (id, gap) {
        final next = moveWidgetToGap(
          order: display.widgetOrder,
          visible: visible,
          pairs: display.rowPairs,
          units: units,
          id: id,
          gapIndex: gap,
        );
        if (_sameOrder(next.order, display.widgetOrder) &&
            _samePairs(next.pairs, display.rowPairs))
          return;
        _persistLayout(
          display.copyWith(widgetOrder: next.order, rowPairs: next.pairs),
        );
      },
      onDrop: (dragged, onto) {
        final next = dropWidgetOnto(
          order: display.widgetOrder,
          visible: visible,
          pairs: display.rowPairs,
          units: units,
          dragged: dragged,
          onto: onto,
          canShare: NutritionLogWidgets.canShareRow,
        );
        if (_sameOrder(next.order, display.widgetOrder) &&
            _samePairs(next.pairs, display.rowPairs))
          return;
        _persistLayout(
          display.copyWith(widgetOrder: next.order, rowPairs: next.pairs),
        );
      },
      onFullWidth: (id) {
        final next = unpairWidget(
          order: display.widgetOrder,
          pairs: display.rowPairs,
          id: id,
        );
        _persistLayout(display.copyWith(rowPairs: next.pairs));
      },
      dragKey: (id) => Key("nutrition-drag-$id"),
      itemKey: (id) => Key("nutrition-widget-$id"),
      fullWidthKey: (id) => Key("nutrition-full-$id"),
      fixedBuilder: includeSwitch
          ? (context) => Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: _SegmentedToggle(
                key: const Key("nutrition-log-switch"),
                index: _panel,
                onChanged: (value) => setState(() => _panel = value),
              ),
            )
          : null,
    );
  }

  void _openHiddenWidgets() {
    showHiddenWidgetsSheet(
      context: context,
      readIds: (ref) => ref
          .watch(clientRecordProvider)
          .nutritionDisplay
          .adoptingLegacyHides()
          .hiddenWidgets,
      labelOf: NutritionLogWidgets.labelOf,
      showKeyFor: (id) => Key("nutrition-sheet-show-$id"),
      onShow: (ref, id) {
        final display = ref
            .read(clientRecordProvider)
            .nutritionDisplay
            .adoptingLegacyHides();
        _saveNutritionDisplay(context, ref, display.showing(id));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final client = ref.watch(clientRecordProvider);
    final n = client.nutrition;
    final dayHeader = _DayHeader(
      label: _dateLabel,
      onPrevious: () =>
          setState(() => _day = _day.subtract(const Duration(days: 1))),
      onNext: () => setState(() => _day = _day.add(const Duration(days: 1))),
    );

    _scheduleLegacyAdoption(client.nutritionDisplay);
    final hidden = client.nutritionDisplay.adoptingLegacyHides().hiddenWidgets;
    final visible = _visibleLogIds(client);
    final logEmpty = visible.isEmpty && hidden.isNotEmpty;

    if (n == null) {
      return ListView(
        padding: const EdgeInsets.all(18),
        children: [
          dayHeader,
          const WidgetLayoutHint(),
          if (logEmpty)
            HiddenWidgetsPrompt(
              buttonKey: const Key("nutrition-add-widget"),
              onAdd: _openHiddenWidgets,
            ),
          const SizedBox(height: 12),
          _logReorder(client, includeSwitch: false),
          const HintBox(
            text:
                "Complete your Nutritional Assessment (under Forms) so your coach can build your nutrition program. It'll show up here. You can still log food above.",
          ),
          if (!logEmpty) const _ShowHiddenControls(),
        ],
      );
    }

    final budgets = _dayType == "training"
        ? n.mealBudgets.training
        : n.mealBudgets.rest;

    // Only meals the client chose (including a fitted copy of a coach meal).
    // The program menu stays on the Meals tab and does not fill this list.
    final chosenMeals = [for (final meals in client.myMeals.values) ...meals];
    final grocery = buildGroceryList(chosenMeals);
    final aboveSwitch = _idsAboveSwitch(
      visible,
      client.nutritionDisplay.adoptingLegacyHides().rowPairs,
    );
    final showEmpty = _panel == 0 && logEmpty;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          dayHeader,
          const SizedBox(height: 4),
          ProgramTipsCard(tips: n.tips),
          _DayTypeToggle(
            dayType: _dayType,
            onChanged: (value) => setState(() => _dayType = value),
          ),
          const WidgetLayoutHint(),
          const SizedBox(height: 12),
          if (_panel == 0) ...[
            if (showEmpty)
              HiddenWidgetsPrompt(
                buttonKey: const Key("nutrition-add-widget"),
                onAdd: _openHiddenWidgets,
              ),
            _logReorder(client, includeSwitch: true),
          ] else ...[
            for (final id in aboveSwitch) ...[
              _logBlock(id, client),
              const SizedBox(height: 16),
            ],
            _SegmentedToggle(
              key: const Key("nutrition-log-switch"),
              index: _panel,
              onChanged: (value) => setState(() => _panel = value),
            ),
            const SizedBox(height: 14),
            if (_panel == 1) _mealsPanel(client, budgets),
            if (_panel == 2)
              _GroceryBlock(
                grocery: grocery,
                copied: _copied,
                onCopy: () => _copyGrocery(grocery),
              ),
          ],
          // Guideline 1.4.1 wants the citations easy to find: the first two
          // sources and the short disclaimer are always visible, and the
          // rest open in place. Shown whenever there is a program — the
          // targets are themselves a health recommendation, with or without
          // written guidelines. The hidden-widgets list follows them so a
          // client looking for a hidden block finds it at the bottom.
          const SourceCitations(
            sources: kNutritionSources,
            disclaimer: kNutritionDisclaimer,
            initiallyVisible: 2,
          ),
          if (!showEmpty) const _ShowHiddenControls(),
        ],
      ),
    );
  }

  List<String> _idsAboveSwitch(List<String> visible, List<List<String>> pairs) {
    final units = boardUnits(
      visible: visible,
      pairs: pairs,
      fixedBefore: NutritionLogWidgets.logNative,
    );
    final above = <String>[];
    for (final unit in units) {
      if (unit.fixed) break;
      above.addAll(unit.ids);
    }
    return above;
  }

  /// The Meals tab. Choosing, fitting, adding, and restaurants are unchanged.
  Widget _mealsPanel(ClientRecord client, Map<String, String> budgets) {
    final n = client.nutrition;
    if (n == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // The client picks their own meals for every category, alongside
        // whatever their coach suggested. Snacks and smoothies
        // used to be one read-only section that disappeared entirely when
        // the program suggested none — so a client could never add their
        // own. Each category is now separately choosable and always shown.
        //
        // Choosing is never gated on the program having calorie budgets:
        // a budget makes the picker smarter (it can sort and filter by
        // "fits this meal"), but its absence is no reason to stop someone
        // deciding what they eat.
        for (final c in const [
          ("breakfast", "Breakfast"),
          ("lunch", "Lunch"),
          ("dinner", "Dinner"),
          ("snacks", "Snacks"),
          ("smoothies", "Smoothies"),
        ])
          _MealSection(
            userId: ref.read(clientInfoProvider).id,
            slot: c.$1,
            title: c.$2,
            meals: switch (c.$1) {
              "breakfast" => n.breakfast,
              "lunch" => n.lunch,
              "dinner" => n.dinner,
              "snacks" => n.snacks,
              _ => n.smoothies,
            },
            chosen: client.myMeals[c.$1] ?? const [],
            budget: int.tryParse(budgets[c.$1] ?? ""),
            onChoose: () => _pickMeal(c.$1, c.$2),
            onAddMeal: () => _addOwnMeal(c.$1, c.$2),
            onRestaurant: () => _restaurant(c.$1, c.$2),
            onRemoveChoice: (meal) => _removeChoice(c.$1, meal),
            onRemoveUploaded: (meal) => _removePlanMeal(c.$1, meal),
            onConfirmRemoveChoice: (meal) async {
              if (await _confirmRemove(meal.name) && mounted) {
                await _removeChoice(c.$1, meal);
              }
            },
            onConfirmRemoveUploaded: (meal) async {
              if (await _confirmRemove(meal.name) && mounted) {
                await _removePlanMeal(c.$1, meal);
              }
            },
            onReplaceChoice: (meal) => _replaceChoice(c.$1, c.$2, meal),
            onReplaceUploaded: (meal) => _replacePlanMeal(c.$1, c.$2, meal),
            onEditMeal: (meal) => _editMeal(c.$1, meal),
            onFitUploaded: (meal) => _fitUploaded(c.$1, meal),
            showCalories: true,
            showMacros: true,
          ),
      ],
    );
  }
}

bool _sameOrder(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _samePairs(List<List<String>> a, List<List<String>> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!_sameOrder(a[i], b[i])) return false;
  }
  return true;
}

class _ShowHiddenControls extends ConsumerWidget {
  const _ShowHiddenControls();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hidden = ref
        .watch(clientRecordProvider)
        .nutritionDisplay
        .adoptingLegacyHides()
        .hiddenWidgets;
    return HiddenWidgetsList(
      ids: hidden,
      labelOf: NutritionLogWidgets.labelOf,
      showKeyFor: (id) => Key("nutrition-show-$id"),
      onShow: (id) {
        final display = ref
            .read(clientRecordProvider)
            .nutritionDisplay
            .adoptingLegacyHides();
        _saveNutritionDisplay(context, ref, display.showing(id));
      },
    );
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader({
    required this.label,
    required this.onPrevious,
    required this.onNext,
  });
  final String label;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          onPressed: onPrevious,
          icon: Icon(Icons.chevron_left, color: AppColors.txt),
        ),
        Expanded(
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 16,
              color: AppColors.txt,
            ),
          ),
        ),
        IconButton(
          onPressed: onNext,
          icon: Icon(Icons.chevron_right, color: AppColors.txt),
        ),
      ],
    );
  }
}

class _DayTypeToggle extends StatelessWidget {
  const _DayTypeToggle({required this.dayType, required this.onChanged});
  final String dayType;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          _DayTypeButton(
            label: "Training Day",
            selected: dayType == "training",
            onTap: () => onChanged("training"),
          ),
          _DayTypeButton(
            label: "Rest Day",
            selected: dayType == "rest",
            onTap: () => onChanged("rest"),
          ),
        ],
      ),
    );
  }
}

class _SegmentedToggle extends StatelessWidget {
  const _SegmentedToggle({
    super.key,
    required this.index,
    required this.onChanged,
  });
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    const labels = ["Log food", "Meals", "Grocery list"];
    const keys = [
      "nutrition-segment-log",
      "nutrition-segment-meals",
      "nutrition-segment-grocery",
    ];
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            _DayTypeButton(
              key: Key(keys[i]),
              label: labels[i],
              selected: index == i,
              onTap: () => onChanged(i),
              fontSize: 11,
            ),
        ],
      ),
    );
  }
}

class _DayTypeButton extends StatelessWidget {
  const _DayTypeButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.fontSize = 12,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: TapHighlight(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? AppColors.gold : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.fade,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w700,
              color: selected ? AppColors.onGold : AppColors.mute,
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _saveNutritionDisplay(
  BuildContext context,
  WidgetRef ref,
  NutritionDisplay next,
) async {
  final id = ref.read(clientInfoProvider).id;
  ref
      .read(clientRecordProvider.notifier)
      .update((r) => r.copyWith(nutritionDisplay: next));
  if (!SupabaseService.isReady || id.isEmpty) return;
  try {
    await SupabaseService.updateClientNutritionDisplay(id, next);
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          "Couldn't save that. Check your connection and try again.",
        ),
      ),
    );
  }
}

class _TargetStrip extends StatelessWidget {
  const _TargetStrip({required this.targets, this.compact = false});
  final Map<String, String?> targets;
  final bool compact;

  static const _fields = [
    ("calories", "CAL", false),
    ("protein", "PG", true),
    ("carbs", "CG", true),
    ("fats", "FG", true),
    ("water", "H2O", false),
  ];

  @override
  Widget build(BuildContext context) {
    final fields = _fields;
    if (compact) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final width = (constraints.maxWidth - 4) / 2;
          return Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final field in fields)
                SizedBox(
                  width: width,
                  child: _TargetTile(
                    label: field.$2,
                    value: _value(field.$1, targets[field.$1], field.$3),
                  ),
                ),
            ],
          );
        },
      );
    }
    return Row(
      key: const Key("nutrition-targets"),
      children: [
        for (var i = 0; i < fields.length; i++)
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(left: i == 0 ? 0 : 4),
              child: _TargetTile(
                label: fields[i].$2,
                value: _value(fields[i].$1, targets[fields[i].$1], fields[i].$3),
              ),
            ),
          ),
      ],
    );
  }

  static String _value(String key, String? raw, bool percent) {
    final v = (raw ?? "").trim();
    if (v.isEmpty) return "—";
    if (percent) return "$v%";
    if (key == "water") return formatWaterTarget(v);
    return v;
  }
}

class _TargetTile extends StatelessWidget {
  const _TargetTile({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        children: [
          SizedBox(
            height: 18,
            width: double.infinity,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: AppColors.txt,
                ),
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            softWrap: false,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 9,
              color: AppColors.mute,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }
}

class _GroceryBlock extends StatelessWidget {
  const _GroceryBlock({
    required this.grocery,
    required this.copied,
    required this.onCopy,
  });
  final List<IngredientGroceryItem> grocery;
  final bool copied;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    if (grocery.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          "Nothing on the list yet.",
          style: TextStyle(fontSize: 13, color: AppColors.mute),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const SectionLabel("Grocery List"),
            OutlinedButton(
              onPressed: onCopy,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.gold,
                side: BorderSide(color: AppColors.line),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                copied ? "Copied!" : "Copy",
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: grocery
                .map(
                  (it) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            it.item,
                            style: TextStyle(
                              fontSize: 13,
                              color: AppColors.txt,
                            ),
                          ),
                        ),
                        Text(
                          "${fmtQty(it.qty)}${it.unit != null ? ' ${it.unit}' : ''}",
                          style: TextStyle(fontSize: 13, color: AppColors.mute),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
        ),
      ],
    );
  }
}

class _CalorieBudgetPanel extends StatelessWidget {
  const _CalorieBudgetPanel({
    required this.mealBudgets,
    required this.dailyCalTarget,
    this.compact = false,
  });
  final Map<String, String> mealBudgets;
  final int dailyCalTarget;
  final bool compact;

  static const _slots = [
    ("breakfast", "Breakfast"),
    ("lunch", "Lunch"),
    ("dinner", "Dinner"),
    ("snacks", "Snacks & Smoothies"),
  ];

  @override
  Widget build(BuildContext context) {
    // Smoothies have no box of their own. They still count in the total,
    // same as before.
    final allocated = [
      "breakfast",
      "lunch",
      "dinner",
      "snacks",
      "smoothies",
    ].fold<int>(0, (s, k) => s + (int.tryParse(mealBudgets[k] ?? "") ?? 0));
    final remaining = dailyCalTarget - allocated;
    final over = remaining < 0;
    final allGood = dailyCalTarget > 0 && !over && remaining.abs() < 10;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 16,
            width: double.infinity,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                "CALORIE BUDGET · REFERENCE ONLY",
                style: TextStyle(
                  fontSize: 11,
                  color: AppColors.gold,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (compact)
            for (final slot in _slots)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        slot.$2,
                        style: TextStyle(
                          fontSize: 11,
                          color: AppColors.mute,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      mealBudgets[slot.$1] ?? "—",
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: AppColors.txt,
                      ),
                    ),
                  ],
                ),
              )
          else ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final slot in _slots)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Text(
                        slot.$2,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        style: TextStyle(
                          fontSize: 10,
                          height: 1.15,
                          color: AppColors.mute,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                for (final slot in _slots)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: _BudgetValue(value: mealBudgets[slot.$1]),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          if (compact)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "Total: $allocated kcal",
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.txt,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (dailyCalTarget > 0)
                  Text(
                    allGood
                        ? "✓ On target"
                        : (over
                              ? "${remaining.abs()} kcal over"
                              : "$remaining kcal left"),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: allGood
                          ? AppColors.statusGreen
                          : (over ? AppColors.errorText : AppColors.gold),
                    ),
                  ),
              ],
            )
          else
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: RichText(
                    text: TextSpan(
                      style: TextStyle(fontSize: 12, color: AppColors.mute),
                      children: [
                        const TextSpan(text: "Total: "),
                        TextSpan(
                          text: "$allocated kcal",
                          style: TextStyle(
                            color: AppColors.txt,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (dailyCalTarget > 0)
                  Text(
                    allGood
                        ? "✓ On target"
                        : (over
                              ? "${remaining.abs()} kcal over"
                              : "$remaining kcal left"),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: allGood
                          ? AppColors.statusGreen
                          : (over ? AppColors.errorText : AppColors.gold),
                    ),
                  ),
              ],
            ),
          if (dailyCalTarget > 0) ...[
            const SizedBox(height: 5),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: (allocated / dailyCalTarget).clamp(0.0, 1.0),
                minHeight: 3,
                backgroundColor: AppColors.line,
                valueColor: AlwaysStoppedAnimation(
                  over ? AppColors.errorText : AppColors.gold,
                ),
              ),
            ),
          ],
          const SizedBox(height: 4),
          Text(
            "Daily target: ${dailyCalTarget > 0 ? '$dailyCalTarget kcal' : 'not set'}",
            style: TextStyle(fontSize: 12, color: AppColors.mute),
          ),
        ],
      ),
    );
  }
}

class _BudgetValue extends StatelessWidget {
  const _BudgetValue({this.value});
  final String? value;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
      decoration: BoxDecoration(
        color: AppColors.bg,
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        value ?? "—",
        textAlign: TextAlign.center,
        maxLines: 1,
        softWrap: false,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: value != null ? AppColors.gold : AppColors.mute,
        ),
      ),
    );
  }
}

class _MealSection extends StatelessWidget {
  const _MealSection({
    required this.userId,
    required this.slot,
    required this.title,
    required this.meals,
    this.chosen = const [],
    this.budget,
    this.onChoose,
    this.onAddMeal,
    this.onRestaurant,
    this.onRemoveChoice,
    this.onRemoveUploaded,
    this.onConfirmRemoveChoice,
    this.onConfirmRemoveUploaded,
    this.onReplaceChoice,
    this.onReplaceUploaded,
    this.onEditMeal,
    this.onFitUploaded,
    this.showCalories = true,
    this.showMacros = true,
  });
  final String userId;
  final String slot;
  final String title;
  final List<NutritionMeal> meals;

  /// Meals the client picked themselves for this category.
  final List<NutritionMeal> chosen;

  /// The calorie budget for this meal, when the program set one — shown on
  /// the picker so a client can pick something that fits.
  final int? budget;
  final VoidCallback? onChoose;
  final VoidCallback? onAddMeal;
  final VoidCallback? onRestaurant;
  final ValueChanged<NutritionMeal>? onRemoveChoice;
  final ValueChanged<NutritionMeal>? onRemoveUploaded;
  final ValueChanged<NutritionMeal>? onConfirmRemoveChoice;
  final ValueChanged<NutritionMeal>? onConfirmRemoveUploaded;
  final ValueChanged<NutritionMeal>? onReplaceChoice;
  final ValueChanged<NutritionMeal>? onReplaceUploaded;

  /// Opens the ingredient editor for one of the client's own picks. Null on
  /// the coach's suggested meals, which stay as prescribed.
  final ValueChanged<NutritionMeal>? onEditMeal;
  final ValueChanged<NutritionMeal>? onFitUploaded;
  final bool showCalories;
  final bool showMacros;

  bool _addedTwice(NutritionMeal meal) => showsAddedTwice(chosen, meal);

  @override
  Widget build(BuildContext context) {
    if (meals.isEmpty && chosen.isEmpty && onChoose == null) {
      return const SizedBox.shrink();
    }
    final picked = [
      for (final meal in chosen)
        (name: meal.name, calories: effectiveMacros(meal).calories),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: MealFold(
        storageKey: mealFoldStorageKey(userId: userId, surface: "meals", slot: slot),
        tapKey: Key("meal-fold-meals-$slot"),
        title: title.toUpperCase(),
        titleStyle: TextStyle(
          color: AppColors.mute,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.5,
        ),
        lines: mealCategoryFoldLines(
          budgetKcal: budget,
          showCalories: showCalories,
          picked: picked,
          optionCount: meals.length,
        ),
        trailing: onChoose == null
            ? null
            : TextButton.icon(
                onPressed: onChoose,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.gold,
                  padding: EdgeInsets.zero,
                ),
                icon: const Icon(Icons.add, size: 15),
                label: Text(
                  showCalories && budget != null ? "Choose (~$budget kcal)" : "Choose",
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
          // The client's own picks first — they're what that person actually
          // plans to eat; the coach's suggestions stay below.
          ...chosen.map(
            (meal) => SwipeToDelete(
              borderRadius: AppCard.radius,
              actionMargin: AppCard.defaultMargin,
              enabled: onRemoveChoice != null,
              onDelete: () => onRemoveChoice?.call(meal),
              child: AppCard(
              borderColor: AppColors.gold,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              meal.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                              ),
                            ),
                            if (_addedTwice(meal))
                              const Padding(
                                padding: EdgeInsets.only(top: 4),
                                child: _AddedTwiceBadge(),
                              ),
                            Text(
                              meal.scale != null && (meal.scale! - 1).abs() > 0.02
                                  ? "Portion sized to your plan"
                                  : "Your pick",
                              style: TextStyle(
                                fontSize: 11,
                                color: AppColors.gold,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                      _MealMenu(
                        mealId: meal.id,
                        onReplace: onReplaceChoice == null ? null : () => onReplaceChoice!(meal),
                        onRemove: onConfirmRemoveChoice == null ? null : () => onConfirmRemoveChoice!(meal),
                      ),
                    ],
                  ),
                  // Recomputed from the ingredient quantities, so changing
                  // an amount moves these numbers straight away.
                  Builder(
                    builder: (context) {
                      final m = effectiveMacros(meal);
                      return _NutritionChipRow(
                        showCalories: showCalories,
                        showMacros: showMacros,
                        calories: m.calories,
                        protein: m.protein,
                        carbs: m.carbs,
                        fats: m.fats,
                      );
                    },
                  ),
                  ...effectiveIngredients(meal).map(
                    (ing) => Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              ing.item,
                              style: TextStyle(
                                fontSize: 13,
                                color: AppColors.txt,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            "${fmtQty(ing.qty)}${ing.unit != null ? ' ${ing.unit}' : ''}",
                            style: TextStyle(
                              fontSize: 13,
                              color: AppColors.mute,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (onEditMeal != null)
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        TextButton.icon(
                          onPressed: () => onEditMeal!(meal),
                          style: TextButton.styleFrom(
                            foregroundColor: AppColors.gold,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 6,
                            ),
                            minimumSize: Size.zero,
                          ),
                          icon: const Icon(Icons.tune, size: 15),
                          label: Text(
                            meal.overrides.isEmpty
                                ? "Adjust ingredients"
                                : "Adjusted · edit again",
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () {
                            Clipboard.setData(
                              ClipboardData(
                                text: ingredientListAsText(
                                  effectiveIngredients(meal),
                                ),
                              ),
                            );
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text("Ingredient list copied."),
                              ),
                            );
                          },
                          style: TextButton.styleFrom(
                            foregroundColor: AppColors.mute,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 6,
                            ),
                            minimumSize: Size.zero,
                          ),
                          icon: const Icon(Icons.copy, size: 14),
                          label: const Text(
                            "Copy ingredients",
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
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
          ...meals.map(
            (meal) => SwipeToDelete(
              borderRadius: AppCard.radius,
              actionMargin: AppCard.defaultMargin,
              enabled: onRemoveUploaded != null,
              onDelete: () => onRemoveUploaded?.call(meal),
              child: AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          meal.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                      ),
                      if (meal.time != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            meal.time!,
                            style: TextStyle(fontSize: 12, color: AppColors.gold),
                          ),
                        ),
                      _MealMenu(
                        mealId: meal.id,
                        onReplace: onReplaceUploaded == null ? null : () => onReplaceUploaded!(meal),
                        onRemove: onConfirmRemoveUploaded == null ? null : () => onConfirmRemoveUploaded!(meal),
                      ),
                    ],
                  ),
                  Builder(
                    builder: (context) {
                      final m = effectiveMacros(meal);
                      if ((m.calories <= 0 && m.protein <= 0) || (!showCalories && !showMacros)) {
                        return const SizedBox.shrink();
                      }
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: _NutritionChipRow(
                          showCalories: showCalories,
                          showMacros: showMacros,
                          calories: m.calories,
                          protein: m.protein,
                          carbs: m.carbs,
                          fats: m.fats,
                        ),
                      );
                    },
                  ),
                  ...effectiveIngredients(meal).map(
                    (ing) => Container(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(color: AppColors.line),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              ing.item,
                              style: TextStyle(
                                fontSize: 13,
                                color: AppColors.txt,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            "${fmtQty(ing.qty)}${ing.unit != null ? ' ${ing.unit}' : ''}",
                            style: TextStyle(
                              fontSize: 13,
                              color: AppColors.mute,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (meal.notes != null && meal.notes!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        meal.notes!,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.mute,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      TextButton.icon(
                        onPressed: () {
                          Clipboard.setData(
                            ClipboardData(
                              text: ingredientListAsText(effectiveIngredients(meal)),
                            ),
                          );
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text("Ingredient list copied."),
                            ),
                          );
                        },
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.mute,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 6,
                          ),
                          minimumSize: Size.zero,
                        ),
                        icon: const Icon(Icons.copy, size: 14),
                        label: const Text(
                          "Copy ingredients",
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (onFitUploaded != null)
                        TextButton(
                          onPressed: () => onFitUploaded!(meal),
                          style: TextButton.styleFrom(
                            foregroundColor: AppColors.gold,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 6,
                            ),
                            minimumSize: Size.zero,
                          ),
                          child: const Text(
                            "Fit a serving to my budget",
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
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
          if (onAddMeal != null || onRestaurant != null)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (onAddMeal != null)
                  OutlinedButton(
                    onPressed: onAddMeal,
                    child: const Text("Add a meal"),
                  ),
                if (onRestaurant != null)
                  OutlinedButton(
                    onPressed: onRestaurant,
                    child: Text("Restaurant for ${title.toLowerCase()}"),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AddedTwiceBadge extends StatelessWidget {
  const _AddedTwiceBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.goldDim),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        "Added twice",
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.gold),
      ),
    );
  }
}

class _MealMenu extends StatelessWidget {
  const _MealMenu({required this.mealId, required this.onReplace, required this.onRemove});

  final String mealId;
  final VoidCallback? onReplace;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    if (onReplace == null && onRemove == null) return const SizedBox.shrink();
    return OriginPopupMenuButton<String>(
      key: Key("meal-more-$mealId"),
      tooltip: "Meal actions",
      padding: EdgeInsets.zero,
      iconSize: 22,
      icon: Icon(Icons.more_horiz, color: AppColors.gold),
      color: AppColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: AppColors.goldDim),
      ),
      onSelected: (value) {
        if (value == "replace") onReplace?.call();
        if (value == "remove") onRemove?.call();
      },
      itemBuilder: (context) => [
        if (onReplace != null)
          const PopupMenuItem(value: "replace", child: Text("Replace meal")),
        if (onRemove != null)
          PopupMenuItem(
            value: "remove",
            child: Text(
              "Remove meal",
              style: TextStyle(color: AppColors.danger, fontWeight: FontWeight.w700),
            ),
          ),
      ],
    );
  }
}

class _NutritionChipRow extends StatelessWidget {
  const _NutritionChipRow({
    required this.showCalories,
    required this.showMacros,
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fats,
  });

  final bool showCalories;
  final bool showMacros;
  final int calories;
  final num protein;
  final num carbs;
  final num fats;

  @override
  Widget build(BuildContext context) {
    final chips = <Widget>[
      if (showCalories) _MacroChip(label: "Cal", value: "$calories"),
      if (showMacros) ...[
        _MacroChip(label: "Pg", value: "${protein.toInt()}"),
        _MacroChip(label: "Cg", value: "${carbs.toInt()}"),
        _MacroChip(label: "Fg", value: "${fats.toInt()}"),
      ],
    ];
    if (chips.isEmpty) return const SizedBox.shrink();
    return Wrap(spacing: 8, runSpacing: 6, children: chips);
  }
}

class _MacroChip extends StatelessWidget {
  const _MacroChip({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 44),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: AppColors.bg,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: AppColors.gold,
            ),
          ),
          Text(
            label,
            style: TextStyle(
              fontSize: 9,
              color: AppColors.mute,
              letterSpacing: 0.3,
            ),
          ),
        ],
      ),
    );
  }
}
