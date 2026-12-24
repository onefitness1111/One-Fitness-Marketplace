import "package:flutter/material.dart";

import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/meal_resize.dart";
import "../../../core/utils/nearest_location.dart";
import "../../../core/utils/nutrition_helpers.dart";
import "../../../core/widgets/widgets.dart";
import "../../../core/nutrition/ingredient_log.dart";
import "../../../data/models/food_log.dart";
import "../../../core/utils/ai_visibility.dart";

/// Shown when the day's calorie target is already logged. [today] is the
/// day the suggestion would be logged on.
String restaurantRoomMessage(DateTime day) {
  final now = DateTime.now();
  final isToday =
      day.year == now.year && day.month == now.month && day.day == now.day;
  final which = isToday ? "today's calories" : "this day's calories";
  return "You've used $which. There's no room left for a restaurant suggestion.";
}

/// Shown when a menu came back with nothing inside the caps.
const restaurantEmptyMenuMessage =
    "Nothing from that menu fit this meal's budget.";

/// Shown when Full menu came back with no dishes to log.
const restaurantEmptyFullMenuMessage =
    "No menu items came back for that restaurant.";

/// Gold cue on a Full menu dish that is over this meal's calorie or macro
/// budget. The dish can still be tapped and logged.
const restaurantOverBudgetLabel = "Over meal budget";

/// Same rule as fits() in supabase/functions/recommend-restaurant/menu.mjs.
/// Over the calorie cap, or over a macro by more than half a gram, is out.
/// A cap of 0 means none of that macro is left. Low protein is kept.
bool restaurantItemFits(FoodLogItem item, SlotBudget budget) {
  if (item.calories <= 0) return false;
  final calories = budget.calories;
  if (calories != null && calories >= 0 && item.calories > calories) {
    return false;
  }
  bool over(double? cap, double value) =>
      cap != null && cap >= 0 && value > cap + 0.5;
  if (over(budget.protein, item.protein)) return false;
  if (over(budget.carbs, item.carbs)) return false;
  if (over(budget.fats, item.fats)) return false;
  return true;
}

/// Body fields for the restaurant function. A macro cap of 0 is sent on
/// purpose: it means none of that macro is left. [proteinTarget] is only
/// for ordering and is omitted when the meal has no protein allotment.
/// [fullMenu] is omitted unless it is true, so older function builds keep
/// the budget filter.
@visibleForTesting
Map<String, dynamic> restaurantBudgetBody({
  required String slot,
  required SlotBudget budget,
  double? proteinTarget,
  bool fullMenu = false,
}) => {
  "slot": slot,
  if (budget.calories != null) "calories": budget.calories,
  if (budget.protein != null) "protein": budget.protein,
  if (budget.carbs != null) "carbs": budget.carbs,
  if (budget.fats != null) "fats": budget.fats,
  if (proteinTarget != null && proteinTarget > 0)
    "proteinTarget": proteinTarget,
  if (fullMenu) "fullMenu": true,
};

/// Closest to [proteinTarget] first. The same distance prefers the higher
/// protein, then the original order. A missing target leaves the order
/// alone. Low-protein dishes stay in the list.
List<FoodLogItem> sortRestaurantItems(
  List<FoodLogItem> items,
  double? proteinTarget,
) {
  if (proteinTarget == null || proteinTarget <= 0) {
    return List<FoodLogItem>.from(items);
  }
  final target = proteinTarget;
  final indexed = <MapEntry<int, FoodLogItem>>[
    for (var i = 0; i < items.length; i++) MapEntry(i, items[i]),
  ];
  indexed.sort((a, b) {
    final distance = (a.value.protein - target).abs().compareTo(
      (b.value.protein - target).abs(),
    );
    if (distance != 0) return distance;
    final protein = b.value.protein.compareTo(a.value.protein);
    if (protein != 0) return protein;
    return a.key.compareTo(b.key);
  });
  return [for (final row in indexed) row.value];
}

/// "0.4 mi", "2.0 mi", "12 mi". Under a tenth of a mile is too small to
/// show as 0.0. Empty when there is no distance.
String restaurantMilesLabel(double? miles) {
  if (miles == null || !miles.isFinite || miles < 0) return "";
  if (miles < 0.1) return "< 0.1 mi";
  if (miles < 10) return "${miles.toStringAsFixed(1)} mi";
  return "${miles.round()} mi";
}

bool _pointOk(double? lat, double? lng) {
  if (lat == null || lng == null) return false;
  if (!lat.isFinite || !lng.isFinite) return false;
  return lat >= -90 && lat <= 90 && lng >= -180 && lng <= 180;
}

/// The phone's position when it is usable, otherwise the home point the
/// client already saved. Null when neither is available — the search then
/// runs with no point, as it always has.
({double lat, double lng})? restaurantOrigin({
  ({double lat, double lng})? device,
  double? homeLat,
  double? homeLng,
}) {
  if (device != null && _pointOk(device.lat, device.lng)) {
    return (lat: device.lat, lng: device.lng);
  }
  if (_pointOk(homeLat, homeLng)) return (lat: homeLat!, lng: homeLng!);
  return null;
}

/// Lat and lng for one search, or nothing. A half point is never sent.
Map<String, dynamic> restaurantLocationFields(
  ({double lat, double lng})? origin,
) {
  if (origin == null) return const {};
  return {"lat": origin.lat, "lng": origin.lng};
}

/// Nearest first. A place with no usable distance stays after the ones
/// that have one, in the order it arrived. Nothing is removed.
List<T> sortByMiles<T>(List<T> items, double? Function(T item) miles) {
  final indexed = <({int index, T item})>[
    for (var i = 0; i < items.length; i++) (index: i, item: items[i]),
  ];
  indexed.sort((a, b) {
    final da = miles(a.item);
    final db = miles(b.item);
    final aOk = da != null && da.isFinite && da >= 0;
    final bOk = db != null && db.isFinite && db >= 0;
    if (aOk && bOk) {
      final byDistance = da.compareTo(db);
      if (byDistance != 0) return byDistance;
    } else if (aOk != bOk) {
      return aOk ? -1 : 1;
    }
    return a.index.compareTo(b.index);
  });
  return [for (final row in indexed) row.item];
}

/// One row in the place list. Widget tests build the sheet from these
/// so a screenshot does not call the restaurant search.
@visibleForTesting
class RestaurantPlacePreview {
  const RestaurantPlacePreview({
    required this.name,
    this.address = "",
    this.miles,
  });

  final String name;
  final String address;
  final double? miles;
}

/// Search a restaurant by its map name and pick a suggestion that fits
/// this meal. The numbers are labeled Estimate.
///
/// [budget] is the cap to send: the smaller of the meal's allotment and
/// what is left in the day. [proteinTarget] is the meal's own protein
/// grams, used only to order the list.
///
/// When [nothingLeft] is set, the sheet explains that the day's calories
/// are already used. "Fits my budget" does not search. "Full menu" still
/// lets the client search and log an off-plan meal.
Future<FoodLogItem?> showRestaurantSheet(
  BuildContext context, {
  required String slot,
  required String label,
  required SlotBudget budget,
  double? proteinTarget,
  bool nothingLeft = false,
  String? nothingLeftMessage,
  double? homeLat,
  double? homeLng,
}) {
  return showFluidSheet<FoodLogItem>(
    context: context,
    background: AppColors.card,
    builder: (ctx) => SizedBox(
      height: sheetFillHeight(
        ctx,
        fraction: MediaQuery.viewInsetsOf(ctx).bottom > 0 ? 0.88 : 0.78,
      ),
      child: _RestaurantBody(
          slot: slot,
          label: label,
          budget: budget,
          proteinTarget: proteinTarget,
          nothingLeft: nothingLeft,
          nothingLeftMessage: nothingLeftMessage,
          homeLat: homeLat,
          homeLng: homeLng,
      ),
    ),
  );
}

/// The sheet, with sample dishes already on screen. Widget tests use this
/// so a screenshot does not call the restaurant search.
@visibleForTesting
class RestaurantSheetPreview extends StatelessWidget {
  const RestaurantSheetPreview({
    super.key,
    required this.slot,
    required this.label,
    required this.budget,
    this.proteinTarget,
    this.nothingLeft = false,
    this.nothingLeftMessage,
    this.placeName,
    this.placeAddress = "",
    this.items = const [],
    this.places = const [],
  });

  final String slot;
  final String label;
  final SlotBudget budget;
  final double? proteinTarget;
  final bool nothingLeft;
  final String? nothingLeftMessage;
  final String? placeName;
  final String placeAddress;
  final List<FoodLogItem> items;
  final List<RestaurantPlacePreview> places;

  @override
  Widget build(BuildContext context) {
    return _RestaurantBody(
      slot: slot,
      label: label,
      budget: budget,
      proteinTarget: proteinTarget,
      nothingLeft: nothingLeft,
      nothingLeftMessage: nothingLeftMessage,
      previewPlace: placeName == null
          ? null
          : _Place(id: "preview", name: placeName!, address: placeAddress),
      previewItems: items,
      previewPlaces: places,
    );
  }
}

class _Place {
  const _Place({
    required this.id,
    required this.name,
    required this.address,
    this.miles,
  });
  final String id;
  final String name;
  final String address;
  final double? miles;
}

class _RestaurantBody extends StatefulWidget {
  const _RestaurantBody({
    required this.slot,
    required this.label,
    required this.budget,
    this.proteinTarget,
    this.nothingLeft = false,
    this.nothingLeftMessage,
    this.homeLat,
    this.homeLng,
    this.previewPlace,
    this.previewItems = const [],
    this.previewPlaces = const [],
  });

  final String slot;
  final String label;
  final SlotBudget budget;
  final double? proteinTarget;
  final bool nothingLeft;
  final String? nothingLeftMessage;
  final double? homeLat;
  final double? homeLng;
  final _Place? previewPlace;
  final List<FoodLogItem> previewItems;
  final List<RestaurantPlacePreview> previewPlaces;

  @override
  State<_RestaurantBody> createState() => _RestaurantBodyState();
}

class _RestaurantBodyState extends State<_RestaurantBody> {
  final _query = TextEditingController();
  var _busy = false;
  String? _error;
  List<_Place> _places = const [];
  _Place? _picked;
  List<FoodLogItem> _items = const [];
  var _fullMenu = false;

  bool get _budgetLocked => widget.nothingLeft && !_fullMenu;

  @override
  void initState() {
    super.initState();
    final place = widget.previewPlace;
    if (place != null) {
      _picked = place;
      _items = List<FoodLogItem>.from(widget.previewItems);
    }
    if (widget.previewPlaces.isNotEmpty) {
      _places = [
        for (final place in widget.previewPlaces)
          _Place(
            id: "preview-${place.name}",
            name: place.name,
            address: place.address,
            miles: place.miles,
          ),
      ];
    }
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  double? get _sortTarget {
    final target = widget.proteinTarget;
    if (target != null && target > 0) return target;
    final cap = widget.budget.protein;
    if (cap != null && cap > 0) return cap;
    return null;
  }

  List<FoodLogItem> get _shown {
    final visible = _fullMenu
        ? _items.where((item) => item.name.isNotEmpty && item.calories > 0)
        : _items.where((item) => restaurantItemFits(item, widget.budget));
    return sortRestaurantItems(visible.toList(), _sortTarget);
  }

  List<_Place> get _shownPlaces => sortByMiles(_places, (place) => place.miles);

  Map<String, dynamic> get _budgetBody => restaurantBudgetBody(
    slot: widget.slot,
    budget: widget.budget,
    proteinTarget: widget.proteinTarget,
    fullMenu: _fullMenu,
  );

  String _safe(Object e) {
    final text = e.toString().replaceFirst("Exception: ", "");
    return clientSafeText(text, fallback: "That didn't work. Try again.");
  }

  void _remember(List<_Place> places, List<FoodLogItem> items) {
    final picked = places.length == 1 ? places.first : _picked;
    _places = places;
    _picked = picked;
    _items = items;
    if (places.isEmpty) {
      _error = "No restaurant matched that name.";
    } else if (picked != null && items.isEmpty) {
      _error = _fullMenu
          ? restaurantEmptyFullMenuMessage
          : restaurantEmptyMenuMessage;
    }
  }

  Future<void> _setFullMenu(bool next) async {
    if (_fullMenu == next) return;
    setState(() {
      _fullMenu = next;
      _error = null;
    });
    final picked = _picked;
    if (picked == null || widget.previewPlace != null || _budgetLocked) {
      return;
    }
    await _choose(picked);
  }

  Future<void> _search() async {
    if (_budgetLocked) return;
    final name = _query.text.trim();
    if (name.length < 2) {
      setState(() => _error = "Type the restaurant's name.");
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _picked = null;
      _items = const [];
    });
    try {
      // The phone's position when the client allows it, otherwise the
      // saved home point. A refusal or a failed fix does not stop the
      // search and is not shown as an error. The point is not stored.
      final origin = restaurantOrigin(
        device: await devicePoint(timeLimit: const Duration(seconds: 15)),
        homeLat: widget.homeLat,
        homeLng: widget.homeLng,
      );
      final res = await SupabaseService.recommendRestaurant({
        "query": name,
        ..._budgetBody,
        ...restaurantLocationFields(origin),
      });
      if (res["ok"] != true) {
        throw Exception(res["error"] ?? "Couldn't search right now.");
      }
      final places = _placesFrom(res["places"]);
      final items = _itemsFrom(res["items"]);
      if (!mounted) return;
      setState(() => _remember(places, items));
    } catch (e) {
      if (mounted) setState(() => _error = _safe(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _choose(_Place place) async {
    if (_budgetLocked) return;
    setState(() {
      _busy = true;
      _error = null;
      _picked = place;
      _items = const [];
    });
    try {
      final res = await SupabaseService.recommendRestaurant({
        "placeId": place.id,
        "placeName": place.name,
        "address": place.address,
        ..._budgetBody,
      });
      if (res["ok"] != true) {
        throw Exception(res["error"] ?? "Couldn't find menu items.");
      }
      if (!mounted) return;
      final items = _itemsFrom(res["items"]);
      setState(() => _remember([place], items));
    } catch (e) {
      if (mounted) setState(() => _error = _safe(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<_Place> _placesFrom(dynamic raw) {
    if (raw is! List) return const [];
    return [
      for (final row in raw)
        if (row is Map)
          _Place(
            id: row["id"]?.toString() ?? "",
            name: row["name"]?.toString() ?? "",
            address: row["address"]?.toString() ?? "",
            miles: _milesFrom(row["miles"]),
          ),
    ].where((p) => p.name.isNotEmpty).toList();
  }

  double? _milesFrom(Object? raw) {
    if (raw is! num) return null;
    final miles = raw.toDouble();
    if (!miles.isFinite || miles < 0) return null;
    return miles;
  }

  Widget _placeCard(_Place place, {VoidCallback? onTap}) {
    final miles = restaurantMilesLabel(place.miles);
    return AppCard(
      key: Key("restaurant-place-${place.name}-${place.address}"),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  place.name,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              if (miles.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  miles,
                  key: Key("restaurant-miles-${place.name}-${place.address}"),
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.gold,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ],
          ),
          if (place.address.isNotEmpty)
            Text(
              place.address,
              style: TextStyle(fontSize: 12, color: AppColors.mute),
            ),
        ],
      ),
    );
  }

  List<FoodLogItem> _itemsFrom(dynamic raw) {
    if (raw is! List) return const [];
    return [
      for (final row in raw)
        if (row is Map) restaurantFoodLogItem(row),
    ].where((item) {
      if (item.name.isEmpty) return false;
      if (_fullMenu) return item.calories > 0;
      return restaurantItemFits(item, widget.budget);
    }).toList();
  }

  Widget _modeToggle() {
    return SegmentedToggle(
      key: const Key("restaurant-menu-toggle"),
      labels: const ["Fits my budget", "Full menu"],
      itemKeys: const [
        Key("restaurant-mode-budget"),
        Key("restaurant-mode-full"),
      ],
      index: _fullMenu ? 1 : 0,
      onChanged: (value) => _setFullMenu(value == 1),
    );
  }

  Widget _overBudgetBadge(FoodLogItem item) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        restaurantOverBudgetLabel,
        key: Key("restaurant-over-budget-${item.name}"),
        style: TextStyle(
          fontSize: 11,
          color: AppColors.gold,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final message =
        widget.nothingLeftMessage ?? restaurantRoomMessage(DateTime.now());
    if (_budgetLocked) {
      return Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionLabel("Restaurant · ${widget.label}"),
            _modeToggle(),
            const SizedBox(height: 12),
            Text(
              "No room left",
              style: TextStyle(
                color: AppColors.gold,
                fontWeight: FontWeight.w800,
                fontSize: 15,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              message,
              key: const Key("restaurant-nothing-left"),
              style: TextStyle(fontSize: 13, color: AppColors.txt, height: 1.4),
            ),
          ],
        ),
      );
    }

    final budget = widget.budget.calories;
    final shown = _shown;
    final hint = _fullMenu
        ? (budget == null
              ? "Search the restaurant by its map name. The full menu for this meal is shown."
              : "Search the restaurant by its map name. The full menu for this meal is shown, including items over $budget kcal.")
        : (budget == null
              ? "Search the restaurant by its map name."
              : "Search the restaurant by its map name. Suggestions stay around $budget kcal.");
    return Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionLabel("Restaurant · ${widget.label}"),
          _modeToggle(),
          const SizedBox(height: 10),
          Text(
            hint,
            style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.35),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: AppField(
                  kind: FieldKind.search,
                  controller: _query,
                  placeholder: "Restaurant name",
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) {
                    if (_busy) return;
                    _search();
                  },
                ),
              ),
              const SizedBox(width: 8),
              BtnGold(
                onPressed: _busy ? null : _search,
                child: const Text("Search"),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(color: AppColors.danger, fontSize: 12.5),
            ),
          ],
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(top: 16),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.zero,
              children: [
                if (_picked == null)
                  ..._shownPlaces.map(
                    (place) => _placeCard(
                      place,
                      onTap: _busy ? null : () => _choose(place),
                    ),
                  ),
                if (_picked != null) ...[
                  Text(
                    _picked!.name,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                  if (_picked!.address.isNotEmpty)
                    Text(
                      _picked!.address,
                      style: TextStyle(fontSize: 12, color: AppColors.mute),
                    ),
                  if (restaurantMilesLabel(_picked!.miles).isNotEmpty)
                    Text(
                      restaurantMilesLabel(_picked!.miles),
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.gold,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  const SizedBox(height: 8),
                  Text(
                    "Estimate",
                    style: TextStyle(
                      fontSize: 11,
                      color: AppColors.gold,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  ...shown.map(
                    (item) => AppCard(
                      key: Key("restaurant-item-${item.name}"),
                      onTap: () => Navigator.of(context).pop(
                        item.copyWith(
                          id: "rest-${DateTime.now().microsecondsSinceEpoch}",
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.name,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            "${item.calories} kcal · P ${fmtQty(item.protein)} · C ${fmtQty(item.carbs)} · F ${fmtQty(item.fats)}",
                            style: TextStyle(
                              fontSize: 12,
                              color: AppColors.mute,
                            ),
                          ),
                          if (_fullMenu &&
                              !restaurantItemFits(item, widget.budget))
                            _overBudgetBadge(item),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
