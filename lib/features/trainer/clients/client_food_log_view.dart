import "dart:math" as math;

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
        _DayBudget(summary: summary),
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

/// Four rings for the selected day: calories, protein, carbs, and fat.
/// Grams are whole numbers. A ring with no target shows the amount only.
class _DayBudget extends StatelessWidget {
  const _DayBudget({required this.summary});

  final FoodLogDaySummary summary;

  @override
  Widget build(BuildContext context) {
    final logged = summary.logged;
    final goal = summary.targets;
    final calorieTarget = goal == null || goal.calories <= 0 ? null : goal.calories;
    final rings = [
      _RingBudget(label: "Calories", name: "calories", logged: logged.calories, target: calorieTarget, calories: true),
      _RingBudget(label: "Protein", name: "protein", logged: _whole(logged.protein), target: _wholeTarget(goal?.protein)),
      _RingBudget(label: "Carbs", name: "carbs", logged: _whole(logged.carbs), target: _wholeTarget(goal?.carbs)),
      _RingBudget(label: "Fat", name: "fat", logged: _whole(logged.fats), target: _wholeTarget(goal?.fats)),
    ];
    return AppCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [for (final ring in rings) Expanded(child: _RingColumn(budget: ring))],
      ),
    );
  }
}

class _RingBudget {
  const _RingBudget({required this.label, required this.name, required this.logged, required this.target, this.calories = false});

  final String label;
  final String name;
  final int logged;
  final int? target;
  final bool calories;

  bool get hasTarget => target != null;
  bool get over => hasTarget && logged > target!;
  bool get onTarget => hasTarget && logged == target!;
  int get delta => hasTarget ? (logged - target!).abs() : logged;

  String _count(int n) => calories ? _commas(n) : "$n";

  String get centerNumber => _count(hasTarget && !onTarget ? delta : logged);

  String get centerCaption {
    if (!hasTarget || onTarget) return "";
    return over ? "over" : "left";
  }

  /// "1,940 / 2,200" or "142 / 165 g". No target shows the amount alone.
  String get ratioLine {
    if (!hasTarget) return calories ? "${_count(logged)} kcal" : "$logged g";
    final ratio = "${_count(logged)} / ${_count(target!)}";
    return calories ? ratio : "$ratio g";
  }

  /// "260 left", "23 g left", "40 g over", or "on target".
  String? get statusLine {
    if (!hasTarget) return null;
    if (onTarget) return "on target";
    final amount = calories ? _count(delta) : "$delta g";
    return over ? "$amount over" : "$amount left";
  }

  double get progress {
    if (!hasTarget || target! <= 0) return 0;
    return (logged / target!).clamp(0.0, 1.0);
  }

  double get overTurn {
    if (!over || target! <= 0) return 0;
    return ((logged - target!) / target!).clamp(0.0, 1.0);
  }
}

class _RingColumn extends StatelessWidget {
  const _RingColumn({required this.budget});

  final _RingBudget budget;

  @override
  Widget build(BuildContext context) {
    final over = budget.over;
    final status = budget.statusLine;
    final numberColor = over ? AppColors.statusYellow : AppColors.txt;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Column(
        children: [
          Text(
            budget.label,
            maxLines: 1,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.mute),
          ),
          const SizedBox(height: 6),
          _BudgetRing(budget: budget),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              budget.ratioLine,
              key: Key("food-log-ratio-${budget.name}"),
              maxLines: 1,
              style: TextStyle(fontSize: 10, color: AppColors.mute, height: 1.2),
            ),
          ),
          if (status != null) ...[
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                status,
                key: Key("food-log-status-${budget.name}"),
                maxLines: 1,
                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: numberColor, height: 1.2),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _BudgetRing extends StatelessWidget {
  const _BudgetRing({required this.budget});

  final _RingBudget budget;

  @override
  Widget build(BuildContext context) {
    final over = budget.over;
    final caption = budget.centerCaption;
    final numberColor = over ? AppColors.statusYellow : AppColors.txt;
    return SizedBox(
      width: 64,
      height: 64,
      child: CustomPaint(
        painter: _RingPainter(progress: budget.progress, over: budget.overTurn, stroke: 5, inset: 8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                budget.centerNumber,
                key: Key("food-log-ring-${budget.name}"),
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: numberColor, height: 1),
              ),
            ),
            if (caption.isNotEmpty)
              Text(
                caption,
                style: TextStyle(fontSize: 9, color: over ? AppColors.statusYellow : AppColors.mute, height: 1.1),
              ),
          ],
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.progress, required this.over, required this.stroke, required this.inset});

  final double progress;
  final double over;
  final double stroke;
  final double inset;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - inset;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = AppColors.line
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );
    final rect = Rect.fromCircle(center: center, radius: radius);
    const start = -math.pi / 2;
    if (progress > 0) {
      final sweep = math.pi * 2 * progress.clamp(0.0, 1.0);
      canvas.drawArc(
        rect,
        start,
        sweep,
        false,
        Paint()
          ..color = const Color(0xFFFFFFFF).withValues(alpha: 0.35)
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke + 4
          ..strokeCap = StrokeCap.round
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
      );
      canvas.drawArc(
        rect,
        start,
        sweep,
        false,
        Paint()
          ..color = const Color(0xFFFFFFFF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round,
      );
    }
    if (over > 0) {
      canvas.drawArc(
        rect,
        start,
        math.pi * 2 * over.clamp(0.0, 1.0),
        false,
        Paint()
          ..color = AppColors.statusYellow
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.progress != progress || old.over != over || old.stroke != stroke || old.inset != inset;
}

int _whole(num grams) {
  final n = grams.round();
  return n < 0 ? 0 : n;
}

int? _wholeTarget(double? grams) {
  if (grams == null) return null;
  final n = grams.round();
  return n <= 0 ? null : n;
}

String _commas(int n) {
  final raw = n.abs().toString();
  final out = StringBuffer();
  for (var i = 0; i < raw.length; i++) {
    if (i > 0 && (raw.length - i) % 3 == 0) out.write(",");
    out.write(raw[i]);
  }
  return n < 0 ? "-$out" : out.toString();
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
    final detail = "$qty · ${item.calories} kcal · P ${_whole(item.protein)}g · C ${_whole(item.carbs)}g · F ${_whole(item.fats)}g";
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
  final fiber = line.fiber > 0 ? " · Fiber ${_whole(line.fiber)}g" : "";
  return "$amount · ${line.calories} kcal · P ${_whole(line.protein)}g · C ${_whole(line.carbs)}g · F ${_whole(line.fats)}g$fiber";
}

DateTime _dateOnly(DateTime day) => DateTime(day.year, day.month, day.day);

const _weekdays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
const _months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

String _dayLabel(DateTime day) => "${_weekdays[day.weekday - 1]} ${_months[day.month - 1]} ${day.day}";
