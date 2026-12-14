import "widget_board.dart";

/// How the client arranges Log Progress > Overview.
///
/// Each wearable stat, the health flags, the trends, and the synced
/// workouts is its own block. The order and the ones they have hidden
/// live on `client_records.data.healthDisplay`. A missing object is
/// today's order with nothing hidden. The coach's view does not read this.
class HealthDisplay {
  const HealthDisplay({
    this.widgetOrder = HealthWidgets.defaultOrder,
    this.hiddenWidgets = const [],
    this.rowPairs = const [],
  });

  /// Stored on `client_records.data.healthDisplay`.
  static const jsonKey = "healthDisplay";

  /// Every Overview block, including ones that are hidden or have nothing
  /// to draw. Hidden blocks stay in this list so showing one puts it back
  /// where it was.
  final List<String> widgetOrder;

  /// Blocks the client has hidden.
  final List<String> hiddenWidgets;

  /// Shared rows, each `[left, right]`.
  final List<List<String>> rowPairs;

  bool get layoutIsDefault {
    if (hiddenWidgets.isNotEmpty || rowPairs.isNotEmpty) return false;
    return _sameIds(widgetOrder, HealthWidgets.defaultOrder);
  }

  /// A missing layout is today's order with nothing hidden. Unknown ids
  /// are dropped. A known id left out of [order] is appended, so an older
  /// saved list still shows a block added later.
  factory HealthDisplay.fromJson(Object? raw) {
    if (raw is! Map) return const HealthDisplay();
    final layout = raw["layout"];
    return HealthDisplay(
      widgetOrder: HealthWidgets.orderFrom(layout),
      hiddenWidgets: HealthWidgets.hiddenFrom(layout),
      rowPairs: pairsFrom(layout, known: HealthWidgets.known, canShare: HealthWidgets.canShareRow),
    );
  }

  /// The layout key is omitted while the client is still on the default,
  /// so a record that has never been rearranged is not rewritten. Once
  /// they have moved or hidden a block, the whole object is written — the
  /// server replaces `healthDisplay` rather than merging inside it.
  Map<String, dynamic> toJson() => {
    if (!layoutIsDefault)
      "layout": {"order": widgetOrder, "hidden": hiddenWidgets, if (rowPairs.isNotEmpty) "pairs": rowPairs},
  };

  HealthDisplay copyWith({List<String>? widgetOrder, List<String>? hiddenWidgets, List<List<String>>? rowPairs}) =>
      HealthDisplay(
        widgetOrder: widgetOrder ?? this.widgetOrder,
        hiddenWidgets: hiddenWidgets ?? this.hiddenWidgets,
        rowPairs: rowPairs ?? this.rowPairs,
      );

  HealthDisplay hiding(String id) {
    if (!HealthWidgets.known.contains(id)) return this;
    if (hiddenWidgets.contains(id)) return this;
    return copyWith(hiddenWidgets: [...hiddenWidgets, id]);
  }

  HealthDisplay showing(String id) => copyWith(
    hiddenWidgets: [
      for (final hidden in hiddenWidgets)
        if (hidden != id) hidden,
    ],
  );
}

/// The Overview blocks, in the order they had before a client could move
/// them. The six stats used to be tiles in one grid, in this order.
abstract final class HealthWidgets {
  static const flags = "flags";
  static const steps = "steps";
  static const activeCal = "activeCal";
  static const restingHr = "restingHr";
  static const sleep = "sleep";
  static const recovery = "recovery";
  static const strain = "strain";
  static const sleepPerformance = "sleepPerformance";
  static const hrv = "hrv";
  static const heartRate = "heartRate";
  static const trends = "trends";
  static const workouts = "workouts";

  static const defaultOrder = <String>[
    flags,
    steps,
    activeCal,
    restingHr,
    sleep,
    recovery,
    strain,
    sleepPerformance,
    hrv,
    heartRate,
    trends,
    workouts,
  ];

  static bool canShareRow(String id) => known.contains(id);

  static const known = <String>{
    flags,
    steps,
    activeCal,
    restingHr,
    sleep,
    recovery,
    strain,
    sleepPerformance,
    hrv,
    heartRate,
    trends,
    workouts,
  };

  static String labelOf(String id) => switch (id) {
    flags => "Health flags",
    steps => "Steps",
    activeCal => "Active cal",
    restingHr => "Resting HR",
    sleep => "Sleep",
    recovery => "Recovery",
    strain => "Strain",
    sleepPerformance => "Sleep performance",
    hrv => "HRV",
    heartRate => "Heart rate",
    trends => "Trends",
    workouts => "Synced workouts",
    _ => "Widget",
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
List<String> visibleHealthWidgetIds({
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

/// Applies a drag reported by a reorderable list's onReorderItem.
///
/// [oldIndex] and [newIndex] are indexes in the on-screen list. [newIndex]
/// is already the slot the block should land in after it is lifted out.
/// Hidden blocks and blocks with nothing to draw stay in [order] so they
/// reappear in the same place.
List<String> applyHealthLayoutReorder({
  required List<String> order,
  required List<String> visible,
  required int oldIndex,
  required int newIndex,
}) {
  if (oldIndex < 0 ||
      oldIndex >= visible.length ||
      newIndex < 0 ||
      newIndex >= visible.length ||
      oldIndex == newIndex) {
    return order;
  }
  final nextVisible = [...visible];
  final moved = nextVisible.removeAt(oldIndex);
  nextVisible.insert(newIndex, moved);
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
