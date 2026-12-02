import "widget_board.dart";

/// What the client wants to see on their own Nutrition page.
///
/// The Log food page is arranged here: the order of the blocks, which of
/// them the client has pressed and held to hide, and which two share a
/// row. All of that lives in the same `nutritionDisplay` object the server
/// already accepts.
///
/// [hideCalories] and [hideMacros] are the older switches. The page no
/// longer shows those switches. [adoptingLegacyHides] turns a saved `true`
/// into hidden blocks so the client can bring each one back.
class NutritionDisplay {
  const NutritionDisplay({
    this.hideCalories = false,
    this.hideMacros = false,
    this.widgetOrder = NutritionLogWidgets.defaultOrder,
    this.hiddenWidgets = const [],
    this.rowPairs = const [],
  });

  /// Stored on `client_records.data.nutritionDisplay`.
  static const jsonKey = "nutritionDisplay";

  final bool hideCalories;
  final bool hideMacros;

  /// Every Log food block, including ones that are hidden or have nothing
  /// to draw. Hidden blocks stay in this list so showing one puts it back
  /// where it was.
  final List<String> widgetOrder;

  /// Blocks the client pressed and held.
  final List<String> hiddenWidgets;

  /// Shared rows, each `[left, right]`. A block that cannot share a row
  /// (the meal log) is never stored here.
  final List<List<String>> rowPairs;

  bool get showCalories => !hideCalories;
  bool get showMacros => !hideMacros;

  bool get layoutIsDefault {
    if (hiddenWidgets.isNotEmpty || rowPairs.isNotEmpty) return false;
    return _sameIds(widgetOrder, NutritionLogWidgets.defaultOrder);
  }

  /// A saved Hide calories / Hide macros choice becomes hidden blocks.
  /// Calories hide the calorie budget and the calorie dial. Macros hide
  /// the protein, carbs, and fats block. The flags are cleared so the
  /// client can show each block again. The targets row and the meal log
  /// keep their numbers, because those blocks are hidden only as a whole.
  NutritionDisplay adoptingLegacyHides() {
    if (!hideCalories && !hideMacros) return this;
    var next = this;
    if (hideCalories) {
      next = next
          .hiding(NutritionLogWidgets.budget)
          .hiding(NutritionLogWidgets.ring);
    }
    if (hideMacros) {
      next = next.hiding(NutritionLogWidgets.macros);
    }
    return next.copyWith(hideCalories: false, hideMacros: false);
  }

  /// Only an explicit `true` hides a group. Anything else, including a
  /// missing field, shows it. A missing layout is today's order with
  /// nothing hidden.
  factory NutritionDisplay.fromJson(Object? raw) {
    if (raw is! Map) return const NutritionDisplay();
    final layout = raw["logLayout"];
    return NutritionDisplay(
      hideCalories: raw["hideCalories"] == true,
      hideMacros: raw["hideMacros"] == true,
      widgetOrder: NutritionLogWidgets.orderFrom(layout),
      hiddenWidgets: NutritionLogWidgets.hiddenFrom(layout),
      rowPairs: pairsFrom(
        layout,
        known: NutritionLogWidgets.known,
        canShare: NutritionLogWidgets.canShareRow,
      ),
    );
  }

  /// Layout keys are omitted while the client is still on the default, so
  /// a hide-calories save does not invent a layout. Once they have moved
  /// or hidden a block, the whole object is written — the server replaces
  /// `nutritionDisplay` rather than merging inside it, and leaving the
  /// layout out would wipe it.
  Map<String, dynamic> toJson() => {
    "hideCalories": hideCalories,
    "hideMacros": hideMacros,
    if (!layoutIsDefault)
      "logLayout": {
        "order": widgetOrder,
        "hidden": hiddenWidgets,
        if (rowPairs.isNotEmpty) "pairs": rowPairs,
      },
  };

  NutritionDisplay copyWith({
    bool? hideCalories,
    bool? hideMacros,
    List<String>? widgetOrder,
    List<String>? hiddenWidgets,
    List<List<String>>? rowPairs,
  }) => NutritionDisplay(
    hideCalories: hideCalories ?? this.hideCalories,
    hideMacros: hideMacros ?? this.hideMacros,
    widgetOrder: widgetOrder ?? this.widgetOrder,
    hiddenWidgets: hiddenWidgets ?? this.hiddenWidgets,
    rowPairs: rowPairs ?? this.rowPairs,
  );

  NutritionDisplay hiding(String id) {
    if (!NutritionLogWidgets.known.contains(id)) return this;
    if (hiddenWidgets.contains(id)) return this;
    return copyWith(hiddenWidgets: [...hiddenWidgets, id]);
  }

  NutritionDisplay showing(String id) => copyWith(
    hiddenWidgets: [
      for (final hidden in hiddenWidgets)
        if (hidden != id) hidden,
    ],
  );
}

/// The six blocks on Log food, in the order they had before a client
/// could move them.
abstract final class NutritionLogWidgets {
  static const targets = "targets";
  static const budget = "budget";
  static const guidelines = "guidelines";
  static const ring = "ring";
  static const macros = "macros";
  static const meals = "meals";

  static const defaultOrder = <String>[
    targets,
    budget,
    guidelines,
    ring,
    macros,
    meals,
  ];

  /// Blocks that used to sit under the Log food / Meals / Grocery switch.
  /// The switch stays just above the first of these so the page does not
  /// jump until the client moves something.
  static const logNative = <String>{ring, macros, meals};

  static const known = <String>{
    targets,
    budget,
    guidelines,
    ring,
    macros,
    meals,
  };

  /// The meal log stays full width. The slots, the add buttons, and the
  /// logged lines do not fit in half a row.
  static bool canShareRow(String id) => known.contains(id) && id != meals;

  static String labelOf(String id) => switch (id) {
    targets => "Training day targets",
    budget => "Calorie budget",
    guidelines => "My guidelines",
    ring => "Calorie dial",
    macros => "Protein, carbs, and fats",
    meals => "Meals",
    _ => "Section",
  };

  static List<String> orderFrom(Object? layout) {
    final seen = <String>[];
    if (layout is Map && layout["order"] is List) {
      for (final item in layout["order"] as List) {
        final id = item?.toString() ?? "";
        if (known.contains(id) && !seen.contains(id)) seen.add(id);
      }
    }
    for (final id in defaultOrder) {
      if (!seen.contains(id)) seen.add(id);
    }
    return seen;
  }

  static List<String> hiddenFrom(Object? layout) {
    if (layout is! Map || layout["hidden"] is! List) return const [];
    final hidden = <String>[];
    for (final item in layout["hidden"] as List) {
      final id = item?.toString() ?? "";
      if (known.contains(id) && !hidden.contains(id)) hidden.add(id);
    }
    return hidden;
  }
}

/// Ids that are actually on screen, in saved order. A hidden block and a
/// block with nothing to draw are both left out, so neither leaves a gap.
List<String> visibleNutritionLogIds({
  required List<String> order,
  required List<String> hidden,
  required bool Function(String id) hasContent,
}) {
  final hiddenSet = hidden.toSet();
  return [
    for (final id in order)
      if (!hiddenSet.contains(id) && hasContent(id)) id,
  ];
}

/// [visible] plus a null where the Log food / Meals / Grocery switch sits.
/// The switch is not a block and is not saved. It stays immediately before
/// the first calorie dial, macro bars, or meals block.
List<String?> nutritionLogVisualOrder(
  List<String> visible, {
  required bool includeSwitch,
}) {
  if (!includeSwitch) return [...visible];
  final anchor = visible.indexWhere(NutritionLogWidgets.logNative.contains);
  if (anchor < 0) return [...visible, null];
  return [...visible.take(anchor), null, ...visible.skip(anchor)];
}

/// Applies a drag reported by a reorderable list's onReorderItem.
///
/// [oldIndex] and [newIndex] are indexes in the on-screen list, including
/// the switch slot. [newIndex] is already the slot the block should land
/// in after it is lifted out. Dropping the switch does nothing. Hidden
/// blocks and blocks with nothing to draw stay in [order] so they
/// reappear in the same place.
List<String> applyNutritionLogReorder({
  required List<String> order,
  required List<String> visible,
  required bool includeSwitch,
  required int oldIndex,
  required int newIndex,
}) {
  final visual = nutritionLogVisualOrder(visible, includeSwitch: includeSwitch);
  if (oldIndex < 0 ||
      oldIndex >= visual.length ||
      newIndex < 0 ||
      newIndex >= visual.length) {
    return order;
  }
  if (visual[oldIndex] == null || oldIndex == newIndex) return order;
  final nextVisual = [...visual];
  final moved = nextVisual.removeAt(oldIndex);
  nextVisual.insert(newIndex, moved);
  final nextVisible = <String>[for (final id in nextVisual) ?id];
  final visibleSet = visible.toSet();
  var seen = 0;
  return [
    for (final id in order)
      if (visibleSet.contains(id)) nextVisible[seen++] else id,
  ];
}

bool _sameIds(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
