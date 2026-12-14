import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../core/nutrition/food_log_view.dart";
import "../../../core/nutrition/ingredient_log.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/nutrition_helpers.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/food_log.dart";
import "../../../data/models/nutrition_plan.dart";
import "../../../data/providers/trainer_providers.dart";

/// Read-only food log for one client. Coaches open it from a client they
/// already have; the owner opens it for anyone. Nothing here can be edited.
///
/// The client's choice to hide calories or macros applies only on their
/// own Nutrition tab. This page always shows the full numbers.
class ClientFoodLogView extends ConsumerWidget {
  const ClientFoodLogView({super.key, required this.clientId});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final record = ref.watch(trainerClientRecordsProvider)[clientId];
    return FoodLogDayPage(
      log: record?.foodLog ?? const FoodLog(),
      nutrition: record?.nutrition,
      planMeals: record?.myMeals ?? const {},
    );
  }
}

class FoodLogDayPage extends StatefulWidget {
  const FoodLogDayPage({super.key, required this.log, this.nutrition, this.planMeals = const {}, this.initialDay});

  final FoodLog log;
  final NutritionPlan? nutrition;

  /// Meals the client picked, `client_records.data.myMeals`. Used only to
  /// fill in ingredients on older log entries that were saved without them.
  final Map<String, List<NutritionMeal>> planMeals;
  final DateTime? initialDay;

  @override
  State<FoodLogDayPage> createState() => _FoodLogDayPageState();
}

class _FoodLogDayPageState extends State<FoodLogDayPage> {
  late DateTime _day = _dateOnly(widget.initialDay ?? DateTime.now());

  @override
  Widget build(BuildContext context) {
    final summary = foodLogDaySummary(log: widget.log, date: foodLogDate(_day), nutrition: widget.nutrition);
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
      children: [
        Row(
          children: [
            IconButton(
              onPressed: () => setState(() => _day = _day.subtract(const Duration(days: 1))),
              icon: Icon(Icons.chevron_left, color: AppColors.txt),
            ),
            Expanded(
              child: Text(
                _dayLabel(_day),
                textAlign: TextAlign.center,
                style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.txt),
              ),
            ),
            IconButton(
              onPressed: () => setState(() => _day = _day.add(const Duration(days: 1))),
              icon: Icon(Icons.chevron_right, color: AppColors.txt),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _Totals(summary: summary),
        const SizedBox(height: 12),
        if (summary.isEmpty)
          const HintBox(text: "No food logged this day.")
        else
          for (final slot in summary.slots)
            if (slot.lines.isNotEmpty)
              _Slot(
                slot: slot,
                savedMeals: widget.log.myMeals,
                planMeals: [for (final meals in widget.planMeals.values) ...meals],
              ),
      ],
    );
  }
}

class _Totals extends StatelessWidget {
  const _Totals({required this.summary});

  final FoodLogDaySummary summary;

  @override
  Widget build(BuildContext context) {
    final logged = summary.logged;
    final goal = summary.targets;
    final calories = goal == null ? "${logged.calories} kcal" : "${logged.calories} of ${goal.calories} kcal";
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(calories, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.txt)),
          const SizedBox(height: 4),
          Text(_macros(logged, goal), style: TextStyle(fontSize: 12.5, color: AppColors.mute, height: 1.4)),
        ],
      ),
    );
  }
}

class _Slot extends StatelessWidget {
  const _Slot({required this.slot, required this.savedMeals, required this.planMeals});

  final FoodLogSlotLines slot;
  final List<MyMeal> savedMeals;
  final List<NutritionMeal> planMeals;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(slot.label, style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.txt)),
            for (final line in slot.lines)
              _Line(key: ValueKey(line.id), item: line, savedMeals: savedMeals, planMeals: planMeals),
          ],
        ),
      ),
    );
  }
}

class _Line extends StatefulWidget {
  const _Line({super.key, required this.item, required this.savedMeals, required this.planMeals});

  final FoodLogItem item;
  final List<MyMeal> savedMeals;
  final List<NutritionMeal> planMeals;

  @override
  State<_Line> createState() => _LineState();
}

class _LineState extends State<_Line> {
  var _open = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final view = foodLogLineView(item, savedMeals: widget.savedMeals, planMeals: widget.planMeals);
    final unit = item.unit.trim().isEmpty ? "" : " ${ingredientUnitLabel(item.unit.trim().toLowerCase())}";
    final qty = "${fmtQty(item.qty)}$unit";
    final estimated = foodLogEntryIsEstimated(item);
    final time = foodLogLoggedAtLabel(item.loggedAt);
    final note = item.note.trim();
    final canExpand = view.canExpand || note.isNotEmpty;
    final detail = "$qty · ${item.calories} kcal · P ${fmtQty(item.protein)}g · C ${fmtQty(item.carbs)}g · F ${fmtQty(item.fats)}g";
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(item.name, style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.txt))),
            if (estimated)
              Text("Estimated", style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.mute)),
            if (canExpand) ...[
              const SizedBox(width: 4),
              Icon(_open ? Icons.expand_less : Icons.expand_more, size: 18, color: AppColors.gold),
            ],
          ],
        ),
        const SizedBox(height: 2),
        Text(
          time == null ? detail : "$detail · $time",
          style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.35),
        ),
        if (_open && note.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            "Client note: $note",
            key: Key("food-log-client-note-${item.id}"),
            style: TextStyle(fontSize: 12.5, height: 1.35, fontWeight: FontWeight.w600, color: AppColors.txt),
          ),
        ],
        if (_open && view.fromSavedMeal) ...[
          const SizedBox(height: 8),
          Text(foodLogFromSavedMeal, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.gold)),
        ],
        if (_open)
          for (final line in view.lines)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(line.name, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.txt)),
                  Text(_ingredientDetail(line), style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.35)),
                ],
              ),
            ),
        if (_open && view.missing)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(foodLogIngredientsMissing, style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.35)),
          ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: canExpand
          ? InkWell(
              key: Key("food-log-meal-${item.id}"),
              onTap: () => setState(() => _open = !_open),
              child: body,
            )
          : body,
    );
  }
}

String _ingredientDetail(MyMealLine line) {
  final unit = line.unit.trim();
  final amount = unit.isEmpty ? fmtQty(line.qty) : "${fmtQty(line.qty)} ${ingredientUnitLabel(unit.toLowerCase())}";
  final fiber = line.fiber > 0 ? " · Fiber ${fmtQty(line.fiber)}g" : "";
  return "$amount · ${line.calories} kcal · P ${fmtQty(line.protein)}g · C ${fmtQty(line.carbs)}g · F ${fmtQty(line.fats)}g$fiber";
}

String _macros(MacroSnapshot logged, FoodLogTargets? goal) {
  String side(String letter, double loggedGrams, double? target) {
    final got = "${fmtQty(loggedGrams)}g";
    if (target == null) return "$letter $got";
    return "$letter $got / ${fmtQty(target)}g";
  }

  return [
    side("P", logged.protein, goal?.protein),
    side("C", logged.carbs, goal?.carbs),
    side("F", logged.fats, goal?.fats),
  ].join(" · ");
}

DateTime _dateOnly(DateTime day) => DateTime(day.year, day.month, day.day);

const _weekdays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
const _months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

String _dayLabel(DateTime day) => "${_weekdays[day.weekday - 1]} ${_months[day.month - 1]} ${day.day}";
