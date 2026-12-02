/// One row on a client screen that can be rearranged.
///
/// A [fixed] row is not a widget. Log food uses it for the
/// Log food / Meals / Grocery switch, which is never saved.
class BoardUnit {
  const BoardUnit.row(this.ids) : fixed = false;
  const BoardUnit.fixed() : ids = const [], fixed = true;

  final List<String> ids;
  final bool fixed;

  bool get isPair => ids.length == 2;
}

/// The order and the shared rows after a drag.
class BoardChange {
  const BoardChange(this.order, this.pairs);

  final List<String> order;
  final List<List<String>> pairs;
}

/// Reads saved pairs. A pair that names an unknown widget, names the same
/// widget twice, or names a widget that cannot share a row is dropped.
/// Each widget is in at most one pair.
List<List<String>> pairsFrom(
  Object? layout, {
  required Set<String> known,
  required bool Function(String id) canShare,
}) {
  if (layout is! Map || layout["pairs"] is! List) return const [];
  final used = <String>{};
  final pairs = <List<String>>[];
  for (final item in layout["pairs"] as List) {
    if (item is! List || item.length != 2) continue;
    final left = item[0]?.toString() ?? "";
    final right = item[1]?.toString() ?? "";
    if (left == right) continue;
    if (!known.contains(left) || !known.contains(right)) continue;
    if (!canShare(left) || !canShare(right)) continue;
    if (used.contains(left) || used.contains(right)) continue;
    used.add(left);
    used.add(right);
    pairs.add([left, right]);
  }
  return pairs;
}

/// Visible widgets, with a shared row taking the place of whichever of
/// the two comes first. A pair is drawn only when both widgets are on
/// screen. [fixedBefore] inserts one fixed row immediately before the
/// first widget in that set (the Log food switch).
List<BoardUnit> boardUnits({
  required List<String> visible,
  required List<List<String>> pairs,
  Set<String> fixedBefore = const {},
}) {
  final visibleSet = visible.toSet();
  final pairOf = <String, List<String>>{};
  for (final pair in pairs) {
    if (pair.length != 2) continue;
    final left = pair[0];
    final right = pair[1];
    if (!visibleSet.contains(left) || !visibleSet.contains(right)) continue;
    if (pairOf.containsKey(left) || pairOf.containsKey(right)) continue;
    pairOf[left] = pair;
    pairOf[right] = pair;
  }
  final consumed = <String>{};
  final units = <BoardUnit>[];
  for (final id in visible) {
    if (consumed.contains(id)) continue;
    final pair = pairOf[id];
    if (pair != null) {
      units.add(BoardUnit.row(pair));
      consumed.add(pair[0]);
      consumed.add(pair[1]);
    } else {
      units.add(BoardUnit.row([id]));
    }
  }
  if (fixedBefore.isEmpty) return units;
  final anchor = units.indexWhere((unit) => unit.ids.any(fixedBefore.contains));
  if (anchor < 0) return [...units, const BoardUnit.fixed()];
  return [
    ...units.take(anchor),
    const BoardUnit.fixed(),
    ...units.skip(anchor),
  ];
}

/// Drops [id] in the gap [gapIndex]. Gaps are counted on [units], including
/// the fixed row: gap 0 is above the first row, and the last gap is below
/// the last row. Sharing a row is cleared for [id]. Widgets that are
/// hidden or have nothing to draw stay where they are in [order].
BoardChange moveWidgetToGap({
  required List<String> order,
  required List<String> visible,
  required List<List<String>> pairs,
  required List<BoardUnit> units,
  required String id,
  required int gapIndex,
}) {
  if (gapIndex < 0 || gapIndex > units.length) {
    return BoardChange(order, pairs);
  }
  final nextUnits = <BoardUnit>[];
  for (final unit in units) {
    if (unit.fixed) {
      nextUnits.add(unit);
      continue;
    }
    final ids = [
      for (final item in unit.ids)
        if (item != id) item,
    ];
    if (ids.isEmpty) continue;
    nextUnits.add(BoardUnit.row(ids));
  }
  var insertAt = nextUnits.length;
  if (gapIndex < units.length) {
    insertAt = 0;
    for (var i = 0; i < gapIndex; i++) {
      final unit = units[i];
      final survives = unit.fixed || unit.ids.any((item) => item != id);
      if (survives) insertAt++;
    }
  }
  nextUnits.insert(insertAt.clamp(0, nextUnits.length), BoardUnit.row([id]));
  return _fromUnits(
    order: order,
    visible: visible,
    previousPairs: pairs,
    units: nextUnits,
    broken: {id},
  );
}

/// Drops [dragged] on [onto]. When both can share a row, they become one
/// row with [onto] on the left. Otherwise [dragged] moves to the gap above
/// [onto]. A widget that cannot share a row (the meal log) never becomes
/// half width.
BoardChange dropWidgetOnto({
  required List<String> order,
  required List<String> visible,
  required List<List<String>> pairs,
  required List<BoardUnit> units,
  required String dragged,
  required String onto,
  required bool Function(String id) canShare,
}) {
  if (dragged == onto) return BoardChange(order, pairs);
  final already = pairs.any(
    (pair) => pair.length == 2 && pair.contains(dragged) && pair.contains(onto),
  );
  if (already) return BoardChange(order, pairs);
  if (!canShare(dragged) || !canShare(onto)) {
    final gap = units.indexWhere((unit) => unit.ids.contains(onto));
    if (gap < 0) return BoardChange(order, pairs);
    return moveWidgetToGap(
      order: order,
      visible: visible,
      pairs: pairs,
      units: units,
      id: dragged,
      gapIndex: gap,
    );
  }
  final nextUnits = <BoardUnit>[];
  for (final unit in units) {
    if (unit.fixed) {
      nextUnits.add(unit);
      continue;
    }
    if (unit.ids.contains(dragged) && !unit.ids.contains(onto)) {
      final ids = [
        for (final item in unit.ids)
          if (item != dragged) item,
      ];
      if (ids.isNotEmpty) nextUnits.add(BoardUnit.row(ids));
      continue;
    }
    if (unit.ids.contains(onto)) {
      final leftover = [
        for (final item in unit.ids)
          if (item != onto && item != dragged) item,
      ];
      if (leftover.isNotEmpty) nextUnits.add(BoardUnit.row(leftover));
      nextUnits.add(BoardUnit.row([onto, dragged]));
      continue;
    }
    nextUnits.add(unit);
  }
  return _fromUnits(
    order: order,
    visible: visible,
    previousPairs: pairs,
    units: nextUnits,
    broken: {dragged, onto},
  );
}

/// Takes [id] back to its own row. Its partner does too. Order is unchanged.
BoardChange unpairWidget({
  required List<String> order,
  required List<List<String>> pairs,
  required String id,
}) {
  return BoardChange(order, [
    for (final pair in pairs)
      if (pair.length != 2 || !pair.contains(id)) pair,
  ]);
}

BoardChange _fromUnits({
  required List<String> order,
  required List<String> visible,
  required List<List<String>> previousPairs,
  required List<BoardUnit> units,
  required Set<String> broken,
}) {
  final nextVisible = <String>[
    for (final unit in units)
      for (final id in unit.ids) id,
  ];
  final visibleSet = visible.toSet();
  var seen = 0;
  final nextOrder = <String>[
    for (final id in order)
      if (visibleSet.contains(id)) nextVisible[seen++] else id,
  ];
  final nextPairs = <List<String>>[
    for (final pair in previousPairs)
      if (pair.length == 2 &&
          !pair.any(broken.contains) &&
          (!visibleSet.contains(pair[0]) || !visibleSet.contains(pair[1])))
        pair,
    for (final unit in units)
      if (unit.ids.length == 2) [unit.ids[0], unit.ids[1]],
  ];
  return BoardChange(nextOrder, nextPairs);
}
