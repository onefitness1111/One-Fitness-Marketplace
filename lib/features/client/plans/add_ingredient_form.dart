import "package:flutter/material.dart";

import "../../../core/nutrition/ingredient_log.dart";
import "../../../core/nutrition/quick_add_macros.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/widgets/widgets.dart";

/// Builds a logged food from ingredients. Calories are calculated from the
/// amount and the macros. The client does not type a calorie count.
class AddIngredientForm extends StatefulWidget {
  const AddIngredientForm({super.key, this.estimateIngredient});

  /// Empty uses the signed-in estimate. Tests pass a stand-in.
  /// Arguments are name, quantity, and unit.
  final Future<Map<String, dynamic>> Function(String name, double quantity, String unit)? estimateIngredient;

  @override
  State<AddIngredientForm> createState() => AddIngredientFormState();
}

class AddIngredientFormState extends State<AddIngredientForm> {
  final _name = TextEditingController();
  final _amount = TextEditingController();
  final _p = TextEditingController();
  final _c = TextEditingController();
  final _f = TextEditingController();
  final _fiber = TextEditingController();
  final _mealName = TextEditingController();
  final _lines = <IngredientLine>[];
  String _unit = "oz";
  String? _editingId;
  bool _busy = false;
  bool _failed = false;
  bool _review = false;
  bool _saveMeal = false;
  bool _aiP = false;
  bool _aiC = false;
  bool _aiF = false;
  bool _aiFiber = false;
  bool _aiCal = false;
  String? _notice;

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    _p.dispose();
    _c.dispose();
    _f.dispose();
    _fiber.dispose();
    _mealName.dispose();
    super.dispose();
  }

  bool get _canAdd => _name.text.trim().isNotEmpty && readIngredientAmount(_amount.text) != null;

  /// New lines use the kitchen list. An older line measured in grams keeps
  /// "g" on the menu so editing it does not rename the unit.
  List<String> get _choices => _unit == "g" ? [...ingredientUnits, "g"] : ingredientUnits;

  bool get _needsEstimate {
    if (_review) return false;
    return readQuickAddMacro(_p.text) == null ||
        readQuickAddMacro(_c.text) == null ||
        readQuickAddMacro(_f.text) == null ||
        readQuickAddMacro(_fiber.text) == null;
  }

  void _clearForm() {
    _name.clear();
    _amount.clear();
    _p.clear();
    _c.clear();
    _f.clear();
    _fiber.clear();
    _unit = "oz";
    _editingId = null;
    _review = false;
    _failed = false;
    _notice = null;
    _aiP = _aiC = _aiF = _aiFiber = _aiCal = false;
  }

  void _commitLine({required bool estimated}) {
    final name = _name.text.trim();
    final amount = readIngredientAmount(_amount.text);
    if (name.isEmpty || amount == null) return;
    final per = mergeIngredientMacros(
      protein: readQuickAddMacro(_p.text) ?? 0,
      carbs: readQuickAddMacro(_c.text) ?? 0,
      fats: readQuickAddMacro(_f.text) ?? 0,
      fiber: readQuickAddMacro(_fiber.text) ?? 0,
      ai: null,
    );
    final line = IngredientLine(
      id: _editingId ?? "${DateTime.now().microsecondsSinceEpoch}",
      name: name,
      qty: amount,
      unit: _unit,
      protein: per.protein,
      carbs: per.carbs,
      fats: per.fats,
      fiber: per.fiber,
      calories: caloriesFromMacros(per.protein, per.carbs, per.fats),
      estimated: estimated,
    );
    setState(() {
      final index = _lines.indexWhere((item) => item.id == line.id);
      if (index >= 0) {
        _lines[index] = line;
      } else {
        _lines.add(line);
      }
      _clearForm();
    });
  }

  Future<void> _submit() async {
    if (_busy || !_canAdd) return;
    if (_review) {
      _commitLine(estimated: _aiP || _aiC || _aiF || _aiFiber || _aiCal);
      return;
    }
    final protein = readQuickAddMacro(_p.text);
    final carbs = readQuickAddMacro(_c.text);
    final fats = readQuickAddMacro(_f.text);
    final fiber = readQuickAddMacro(_fiber.text);
    if (protein != null && carbs != null && fats != null && fiber != null) {
      _commitLine(estimated: false);
      return;
    }
    setState(() {
      _busy = true;
      _failed = false;
      _review = false;
      _notice = null;
    });
    try {
      final response = await (widget.estimateIngredient ?? _server)(
        _name.text.trim(),
        readIngredientAmount(_amount.text)!,
        ingredientEstimateUnit(_unit),
      );
      if (!mounted) return;
      if (response["ok"] != true) {
        _fail();
        return;
      }
      final merged = mergeIngredientMacros(
        protein: protein,
        carbs: carbs,
        fats: fats,
        fiber: fiber,
        ai: response,
      );
      _show(merged);
    } catch (_) {
      if (!mounted) return;
      _fail();
    }
  }

  Future<Map<String, dynamic>> _server(String name, double quantity, String unit) {
    return SupabaseService.estimateIngredientMacros(name: name, quantity: quantity, unit: unit);
  }

  void _show(IngredientNumbers numbers) {
    if (readQuickAddMacro(_p.text) == null) syncControllerText(_p, formatQuickAddGrams(numbers.protein));
    if (readQuickAddMacro(_c.text) == null) syncControllerText(_c, formatQuickAddGrams(numbers.carbs));
    if (readQuickAddMacro(_f.text) == null) syncControllerText(_f, formatQuickAddGrams(numbers.fats));
    if (readQuickAddMacro(_fiber.text) == null) syncControllerText(_fiber, formatQuickAddGrams(numbers.fiber));
    setState(() {
      _busy = false;
      _failed = false;
      _review = true;
      _notice = null;
      _aiP = numbers.proteinFromAi;
      _aiC = numbers.carbsFromAi;
      _aiF = numbers.fatsFromAi;
      _aiFiber = numbers.fiberFromAi;
      _aiCal = numbers.caloriesFromAi;
    });
  }

  void _fail() {
    setState(() {
      _busy = false;
      _failed = true;
      _review = false;
      _aiP = _aiC = _aiF = _aiFiber = _aiCal = false;
      _notice = ingredientEstimateFailedMessage;
    });
  }

  void _logMeal() {
    if (_lines.isEmpty || _busy) return;
    if (_saveMeal && _mealName.text.trim().isEmpty) {
      setState(() => _notice = "Name the meal to save it, or turn saving off.");
      return;
    }
    Navigator.pop(
      context,
      selectionFromLines(
        lines: List<IngredientLine>.from(_lines),
        mealName: _saveMeal ? _mealName.text : null,
        idSuffix: "${DateTime.now().microsecondsSinceEpoch}",
      ),
    );
  }

  void _edit(IngredientLine line) {
    setState(() {
      _editingId = line.id;
      syncControllerText(_name, line.name);
      syncControllerText(_amount, formatQuickAddGrams(line.qty));
      _unit = ingredientUnitChoice(line.unit);
      syncControllerText(_p, formatQuickAddGrams(line.protein));
      syncControllerText(_c, formatQuickAddGrams(line.carbs));
      syncControllerText(_f, formatQuickAddGrams(line.fats));
      syncControllerText(_fiber, formatQuickAddGrams(line.fiber));
      _review = false;
      _failed = false;
      _aiP = _aiC = _aiF = _aiFiber = _aiCal = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final totals = ingredientTotals(_lines);
    final shownCalories = _review || !_needsEstimate
        ? caloriesFromMacros(
            readQuickAddMacro(_p.text) ?? 0,
            readQuickAddMacro(_c.text) ?? 0,
            readQuickAddMacro(_f.text) ?? 0,
          )
        : null;
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionLabel(_lines.isEmpty ? "Add ingredient" : "Build a meal"),
          Text(
            "Add each food, then add another, and log them together as one meal. Leave protein, carbs, fat, or fiber blank and we'll estimate them. Calories are calculated.",
            style: TextStyle(fontSize: 12.5, color: AppColors.mute, height: 1.35),
          ),
          if (_lines.isNotEmpty) ...[
            const SizedBox(height: 10),
            RollingNumber.formatted(
              ingredientTotalLabel(totals),
              key: const Key("ingredient-meal-total"),
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.txt),
            ),
            const SizedBox(height: 6),
            SmoothListColumn(
              children: [
                for (final line in _lines)
                  SmoothListEntry(
                    id: line.id,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(line.label, style: TextStyle(fontSize: 13, color: AppColors.txt)),
                        ),
                        RollingNumber(
                          value: line.calories,
                          suffix: " kcal",
                          style: TextStyle(fontSize: 12, color: AppColors.mute),
                        ),
                        IconButton(
                          key: Key("ingredient-edit-${line.name}"),
                          onPressed: () => _edit(line),
                          icon: Icon(Icons.edit, size: 16, color: AppColors.mute),
                          visualDensity: VisualDensity.compact,
                        ),
                        IconButton(
                          key: Key("ingredient-remove-${line.name}"),
                          onPressed: () => setState(() => _lines.removeWhere((item) => item.id == line.id)),
                          icon: Icon(Icons.close, size: 16, color: AppColors.mute),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            TextButton(
              key: const Key("add-another-ingredient"),
              onPressed: () => setState(_clearForm),
              child: Text("Add another ingredient", style: TextStyle(color: AppColors.gold, fontWeight: FontWeight.w800)),
            ),
          ],
          const SizedBox(height: 8),
          IgnorePointer(
            ignoring: _busy,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _box("Name", AppField(
                  key: const Key("ingredient-name"),
                  kind: FieldKind.name,
                  controller: _name,
                  placeholder: "Name, such as Feta cheese",
                  textInputAction: TextInputAction.next,
                  onChanged: (_) => setState(() {}),
                )),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _box("Amount", AppField(
                        key: const Key("ingredient-amount"),
                        controller: _amount,
                        placeholder: "Amount",
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        textInputAction: TextInputAction.next,
                        onChanged: (_) => setState(() {}),
                      )),
                    ),
                    const SizedBox(width: 8),
                    _box("Unit", SizedBox(width: 136, child: _unitMenu(context))),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  "Quantity is a count, such as 2 peaches.",
                  style: TextStyle(fontSize: 11.5, color: AppColors.mute),
                ),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: _macro("ingredient-protein", "protein", _p, "Protein (g)", _aiP, "p")),
                    const SizedBox(width: 8),
                    Expanded(child: _macro("ingredient-carbs", "carbs", _c, "Carbs (g)", _aiC, "c")),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: _macro("ingredient-fat", "fat", _f, "Fat (g)", _aiF, "f")),
                    const SizedBox(width: 8),
                    Expanded(child: _macro("ingredient-fiber", "fiber", _fiber, "Fiber (g)", _aiFiber, "fiber")),
                  ],
                ),
                if (shownCalories != null) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text(
                        "Calories · $shownCalories",
                        key: const Key("ingredient-calories"),
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.txt),
                      ),
                      if (_aiCal) ...[
                        const SizedBox(width: 8),
                        const _AiEstimatedTag(tag: "calories"),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),
          if (_notice != null) ...[
            const SizedBox(height: 10),
            Text(_notice!, style: TextStyle(fontSize: 13, color: AppColors.txt, height: 1.35)),
          ],
          if (_busy) ...[
            const SizedBox(height: 10),
            Text("Estimating the missing numbers.", style: TextStyle(fontSize: 13, color: AppColors.mute)),
          ],
          const SizedBox(height: 12),
          FluidActionButton(
            key: const Key("ingredient-submit"),
            full: true,
            busy: _busy,
            failed: _failed,
            onPressed: !_canAdd ? null : _submit,
            child: Text(_review ? "Add to meal" : _needsEstimate ? "Estimate" : (_editingId == null ? "Add to meal" : "Update ingredient")),
          ),
          if (_failed && !_busy) ...[
            const SizedBox(height: 8),
            BtnGhost(
              full: true,
              onPressed: _canAdd ? () => _commitLine(estimated: false) : null,
              child: const Text("Add what I entered"),
            ),
          ],
          if (_lines.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                ElasticSwitch(
                  key: const Key("save-meal-toggle"),
                  value: _saveMeal,
                  activeThumbColor: AppColors.gold,
                  onChanged: (value) => setState(() => _saveMeal = value),
                ),
                Expanded(child: Text("Save this meal", style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w700))),
              ],
            ),
            if (_saveMeal)
              AppField(
                key: const Key("saved-meal-name"),
                kind: FieldKind.name,
                controller: _mealName,
                placeholder: "Meal name, such as Feta omelet",
                textInputAction: TextInputAction.go,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _logMeal(),
              ),
            const SizedBox(height: 8),
            FluidActionButton(
              key: const Key("log-meal"),
              full: true,
              onPressed: _logMeal,
              child: const Text("Log meal"),
            ),
          ],
        ],
      ),
    );
  }

  Widget _box(String label, Widget field, {bool optional = false}) {
    final style = TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.mute);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(children: [
            TextSpan(text: label, style: style),
            if (optional) TextSpan(text: "  optional", style: style.copyWith(fontWeight: FontWeight.w500)),
          ]),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 4),
        field,
      ],
    );
  }

  /// The menu's own text style does not inherit a font. Without a family,
  /// the letters are drawn as solid blocks. Naming the screen font fixes
  /// the closed box and the open list.
  TextStyle _menuStyle(BuildContext context) {
    final inherited = DefaultTextStyle.of(context).style;
    return TextStyle(
      color: AppColors.txt,
      fontSize: 14,
      fontWeight: FontWeight.w700,
      fontFamily: inherited.fontFamily ?? "Roboto",
      height: 1.2,
    );
  }

  Widget _unitMenu(BuildContext context) {
    final style = _menuStyle(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.line),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            key: const Key("ingredient-unit"),
            value: _unit,
            isExpanded: true,
            dropdownColor: AppColors.card,
            style: style,
            items: [
              for (final unit in _choices)
                DropdownMenuItem(
                  value: unit,
                  child: Text(ingredientUnitLabel(unit), style: style),
                ),
            ],
            onChanged: _busy ? null : (value) => setState(() => _unit = value ?? _unit),
          ),
        ),
      ),
    );
  }

  Widget _macro(String keyName, String tag, TextEditingController controller, String label, bool ai, String which) {
    return _box(
      label,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppField(
            key: Key(keyName),
            controller: controller,
            placeholder: "grams",
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textInputAction: which == "fiber" ? TextInputAction.go : TextInputAction.next,
            onSubmitted: which == "fiber"
                ? (_) {
                    if (_busy || !_canAdd) return;
                    _submit();
                  }
                : null,
            onChanged: (_) => setState(() {
              if (which == "p") _aiP = false;
              if (which == "c") _aiC = false;
              if (which == "f") _aiF = false;
              if (which == "fiber") _aiFiber = false;
              _aiCal = _aiP || _aiC || _aiF;
            }),
          ),
          if (ai) ...[
            const SizedBox(height: 4),
            _AiEstimatedTag(tag: tag),
          ],
        ],
      ),
      optional: true,
    );
  }
}

class _AiEstimatedTag extends StatelessWidget {
  const _AiEstimatedTag({required this.tag});

  final String tag;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: Key("ai-tag-$tag"),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppColors.goldDim),
      ),
      child: Text(
        "AI estimated",
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: AppColors.txt,
          letterSpacing: 0.2,
          fontFamily: DefaultTextStyle.of(context).style.fontFamily ?? "Roboto",
        ),
      ),
    );
  }
}
