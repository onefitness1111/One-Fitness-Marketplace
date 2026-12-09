import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/nutrition_helpers.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/nutrition_plan.dart";

/// Mirrors ScaledMealCard.jsx — one meal inside a program category: macro
/// pills, a target-match bar against the category's calorie budget,
/// per-ingredient qty override inputs (falls back to the auto-scaled qty),
/// collapsible instructions, notes, and a time-slot field.
class ScaledMealCard extends StatefulWidget {
  const ScaledMealCard({super.key, required this.meal, required this.onUpdate, required this.onRemove});

  /// Gap under the card. Swipe-to-delete insets its action by the same
  /// amount so the trash button is not taller than the card.
  static const cardMargin = EdgeInsets.only(bottom: 10);

  final NutritionMeal meal;
  final ValueChanged<NutritionMeal> onUpdate;
  final VoidCallback onRemove;

  @override
  State<ScaledMealCard> createState() => _ScaledMealCardState();
}

class _ScaledMealCardState extends State<ScaledMealCard> {
  bool _showInstructions = false;

  @override
  Widget build(BuildContext context) {
    final meal = widget.meal;
    final macros = effectiveMacros(meal);
    final ings = effectiveIngredients(meal);
    final match = meal.targetCalories != null ? targetMatchInfo(macros.calories, meal.targetCalories) : null;
    final hasOverrides = meal.overrides.isNotEmpty;
    final matchColor = match != null ? Color(0xFF000000 | match.colorHex) : null;

    return AppCard(
      margin: ScaledMealCard.cardMargin,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    Text(meal.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                    if (meal.isCustom) const Tag(text: "Custom", gold: true),
                    if (hasOverrides) const Tag(text: "Adjusted"),
                  ],
                ),
              ),
              IconButton(onPressed: widget.onRemove, icon: Icon(LucideIcons.trash2, size: 15, color: AppColors.danger)),
            ],
          ),
          if (macros.calories > 0 || macros.protein > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 10,
                runSpacing: 6,
                children: [
                  _MacroPill(label: "CAL", value: "${macros.calories}"),
                  _MacroPill(label: "PG", value: fmtQty(macros.protein)),
                  _MacroPill(label: "CG", value: fmtQty(macros.carbs)),
                  _MacroPill(label: "FG", value: fmtQty(macros.fats)),
                ],
              ),
            ),
          if (match != null) ...[
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text("Target: ${meal.targetCalories} kcal", style: TextStyle(fontSize: 11, color: AppColors.mute)),
                      Text(
                        match.delta == 0 ? "On target ✓" : "${match.delta > 0 ? "+" : ""}${match.delta} kcal (${match.pct}%)",
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: matchColor),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: (match.pct.clamp(0, 130)) / 130,
                      minHeight: 4,
                      backgroundColor: AppColors.line,
                      valueColor: AlwaysStoppedAnimation(matchColor),
                    ),
                  ),
                  if (hasOverrides)
                    Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Text("⚠ Macros are estimates after manual adjustments.", style: TextStyle(fontSize: 10, color: AppColors.mute)),
                    ),
                ],
              ),
            ),
          ],
          if (ings.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.only(top: 10),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "INGREDIENTS${meal.scaledIngredients != null ? " (SCALED)" : ""}",
                    style: TextStyle(fontSize: 10, color: AppColors.gold, fontWeight: FontWeight.w700, letterSpacing: 0.8),
                  ),
                  const SizedBox(height: 8),
                  ...ings.asMap().entries.map((entry) {
                    final i = entry.key;
                    final ing = entry.value;
                    final isOverridden = meal.overrides.containsKey(i);
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(flex: 3, child: Text(ing.item, style: TextStyle(fontSize: 12, color: AppColors.txt))),
                          SizedBox(
                            width: 64,
                            child: _IngredientQtyField(
                              value: meal.overrides[i] ?? (ing.qty != null ? fmtQty(ing.qty) : ""),
                              overridden: isOverridden,
                              onChanged: (v) {
                                final next = Map<int, String>.from(meal.overrides);
                                if (v.isEmpty) {
                                  next.remove(i);
                                } else {
                                  next[i] = v;
                                }
                                widget.onUpdate(meal.copyWith(overrides: next));
                              },
                            ),
                          ),
                          SizedBox(width: 32, child: Padding(padding: const EdgeInsets.only(left: 8), child: Text(ing.unit ?? "", style: TextStyle(fontSize: 11, color: AppColors.mute)))),
                        ],
                      ),
                    );
                  }),
                  if (hasOverrides)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: TapHighlight(
                        onTap: () => widget.onUpdate(meal.copyWith(clearOverrides: true)),
                        child: Text("Reset all to auto-scaled", style: TextStyle(fontSize: 11, color: AppColors.mute, decoration: TextDecoration.underline)),
                      ),
                    ),
                ],
              ),
            ),
          if (meal.instructions != null && meal.instructions!.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: TapHighlight(
                onTap: () => setState(() => _showInstructions = !_showInstructions),
                child: Text(
                  _showInstructions ? "Hide instructions ▲" : "Show instructions ▼",
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.gold),
                ),
              ),
            ),
            if (_showInstructions)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(meal.instructions!, style: TextStyle(fontSize: 12, color: AppColors.txt, height: 1.5)),
              ),
          ],
          if (meal.notes != null && meal.notes!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(meal.notes!, style: TextStyle(fontSize: 12, color: AppColors.mute, fontStyle: FontStyle.italic)),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: _MealTimeField(
              value: meal.time ?? "",
              onChanged: (v) => widget.onUpdate(meal.copyWith(time: v)),
            ),
          ),
        ],
      ),
    );
  }
}

class _MacroPill extends StatelessWidget {
  const _MacroPill({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(color: AppColors.bg, borderRadius: BorderRadius.circular(7)),
      constraints: const BoxConstraints(minWidth: 44),
      child: Column(
        children: [
          Text(value, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.gold)),
          Text(label, style: TextStyle(fontSize: 9, color: AppColors.mute, letterSpacing: 0.3)),
        ],
      ),
    );
  }
}

class _IngredientQtyField extends StatefulWidget {
  const _IngredientQtyField({required this.value, required this.overridden, required this.onChanged});

  final String value;
  final bool overridden;
  final ValueChanged<String> onChanged;

  @override
  State<_IngredientQtyField> createState() => _IngredientQtyFieldState();
}

class _IngredientQtyFieldState extends State<_IngredientQtyField> {
  late final SyncedTextController _text;

  @override
  void initState() {
    super.initState();
    _text = SyncedTextController(widget.value);
  }

  @override
  void didUpdateWidget(covariant _IngredientQtyField oldWidget) {
    super.didUpdateWidget(oldWidget);
    _text.sync(widget.value);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final overridden = widget.overridden;
    return TextField(
      controller: _text.controller,
      focusNode: _text.focusNode,
      textAlign: TextAlign.right,
      style: TextStyle(fontSize: 12, color: AppColors.txt),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
        filled: true,
        fillColor: overridden ? const Color(0x14D9D9D9) : AppColors.bg,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: overridden ? AppColors.goldDim : AppColors.line)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: overridden ? AppColors.goldDim : AppColors.line)),
      ),
      onChanged: widget.onChanged,
    );
  }
}

class _MealTimeField extends StatefulWidget {
  const _MealTimeField({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  State<_MealTimeField> createState() => _MealTimeFieldState();
}

class _MealTimeFieldState extends State<_MealTimeField> {
  late final SyncedTextController _text;

  @override
  void initState() {
    super.initState();
    _text = SyncedTextController(widget.value);
  }

  @override
  void didUpdateWidget(covariant _MealTimeField oldWidget) {
    super.didUpdateWidget(oldWidget);
    _text.sync(widget.value);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppField(
      kind: FieldKind.measure,
      controller: _text.controller,
      focusNode: _text.focusNode,
      placeholder: "When? (optional, e.g. 7am)",
      onChanged: widget.onChanged,
    );
  }
}
