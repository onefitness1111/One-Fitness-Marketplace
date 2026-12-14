import "nutrition_plan.dart";

/// One food the client added themselves, saved per ounce.
///
/// Search multiplies these numbers by a new amount. The list lives inside
/// the food log object, which is already one allowlisted key on the client
/// record, so remembering a food does not need its own database key.
class MyFood {
  const MyFood({
    required this.name,
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fats,
    this.fiber = 0,
    this.unit = "oz",
  });

  final String name;

  /// Calories and grams for one [unit].
  final double calories;
  final double protein;
  final double carbs;
  final double fats;
  final double fiber;
  final String unit;

  Map<String, dynamic> toJson() => {
        "name": name,
        "unit": unit,
        "calories": calories,
        "protein": protein,
        "carbs": carbs,
        "fats": fats,
        if (fiber != 0) "fiber": fiber,
      };

  static MyFood? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final j = raw.cast<String, dynamic>();
    final name = (j["name"] as String? ?? "").trim();
    if (name.isEmpty) return null;
    double grams(String key) {
      final n = (j[key] as num?)?.toDouble() ?? 0;
      if (!n.isFinite || n < 0) return 0;
      return n;
    }

    final unit = (j["unit"] as String? ?? "oz").trim();
    return MyFood(
      name: name,
      unit: unit.isEmpty ? "oz" : unit,
      calories: grams("calories"),
      protein: grams("protein"),
      carbs: grams("carbs"),
      fats: grams("fats"),
      fiber: grams("fiber"),
    );
  }
}

/// One line inside a meal the client built and saved.
class MyMealLine {
  const MyMealLine({
    required this.name,
    required this.qty,
    required this.unit,
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fats,
    this.fiber = 0,
  });

  final String name;
  final double qty;
  final String unit;
  final int calories;
  final double protein;
  final double carbs;
  final double fats;
  final double fiber;

  MyMealLine scaled(double qty) {
    if (this.qty <= 0 || qty == this.qty) {
      return MyMealLine(
        name: name,
        qty: qty,
        unit: unit,
        calories: qty == this.qty ? calories : 0,
        protein: qty == this.qty ? protein : 0,
        carbs: qty == this.qty ? carbs : 0,
        fats: qty == this.qty ? fats : 0,
        fiber: qty == this.qty ? fiber : 0,
      );
    }
    final factor = qty / this.qty;
    return MyMealLine(
      name: name,
      qty: qty,
      unit: unit,
      calories: (calories * factor).round(),
      protein: protein * factor,
      carbs: carbs * factor,
      fats: fats * factor,
      fiber: fiber * factor,
    );
  }

  Map<String, dynamic> toJson() => {
        "name": name,
        "qty": qty,
        "unit": unit,
        "calories": calories,
        "protein": protein,
        "carbs": carbs,
        "fats": fats,
        if (fiber != 0) "fiber": fiber,
      };

  static MyMealLine? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final j = raw.cast<String, dynamic>();
    final name = (j["name"] as String? ?? "").trim();
    final qty = (j["qty"] as num?)?.toDouble() ?? 0;
    if (name.isEmpty || !qty.isFinite || qty <= 0) return null;
    double grams(String key) {
      final n = (j[key] as num?)?.toDouble() ?? 0;
      if (!n.isFinite || n < 0) return 0;
      return n;
    }

    return MyMealLine(
      name: name,
      qty: qty,
      unit: (j["unit"] as String? ?? "whole").trim(),
      calories: (j["calories"] as num?)?.round() ?? 0,
      protein: grams("protein"),
      carbs: grams("carbs"),
      fats: grams("fats"),
      fiber: grams("fiber"),
    );
  }
}

/// A meal the client built from ingredients, so she can log it again.
class MyMeal {
  const MyMeal({required this.name, required this.lines});

  final String name;
  final List<MyMealLine> lines;

  int get calories => lines.fold(0, (sum, line) => sum + line.calories);
  double get protein => lines.fold(0, (sum, line) => sum + line.protein);
  double get carbs => lines.fold(0, (sum, line) => sum + line.carbs);
  double get fats => lines.fold(0, (sum, line) => sum + line.fats);
  double get fiber => lines.fold(0, (sum, line) => sum + line.fiber);

  Map<String, dynamic> toJson() => {
        "name": name,
        "lines": lines.map((line) => line.toJson()).toList(),
      };

  static MyMeal? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final j = raw.cast<String, dynamic>();
    final name = (j["name"] as String? ?? "").trim();
    final rawLines = j["lines"];
    if (name.isEmpty || rawLines is! List) return null;
    final lines = rawLines.map(MyMealLine.fromJson).whereType<MyMealLine>().toList();
    if (lines.isEmpty) return null;
    return MyMeal(name: name, lines: lines);
  }
}

/// What the add-food sheet hands back: the line to log, ingredients to
/// remember, and a meal to save when she asked for one.
class LoggedSelection {
  const LoggedSelection({required this.item, this.remember = const [], this.meal});

  final FoodLogItem item;
  final List<FoodLogItem> remember;
  final MyMeal? meal;

  factory LoggedSelection.only(FoodLogItem item) => LoggedSelection(item: item);
}

/// One line in the client's own food log. Totals are for this line as
/// logged (quantity already applied), not per single unit.
///
/// [lines] are the ingredients when this entry is a meal. Older entries
/// omit them and still load. [loggedAt] is when it was logged, when known.
/// [note] is a comment the client typed with a plate photo. Older entries
/// omit it and still load.
class FoodLogItem {
  const FoodLogItem({
    required this.id,
    required this.name,
    required this.qty,
    required this.unit,
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fats,
    this.fiber = 0,
    this.lines = const [],
    this.loggedAt,
    this.note = "",
  });

  final String id;
  final String name;
  final double qty;
  final String unit;
  final int calories;
  final double protein;
  final double carbs;
  final double fats;
  final double fiber;

  /// Ingredients for a meal. Empty on a single food and on entries saved
  /// before ingredients were kept.
  final List<MyMealLine> lines;

  /// When this line was logged. Null on entries saved before this was kept.
  final DateTime? loggedAt;

  /// Details the client added with a plate photo, such as a hidden food or
  /// an amount the photo does not show. Empty when they left it blank.
  final String note;

  FoodLogItem copyWith({String? id, DateTime? loggedAt, List<MyMealLine>? lines, String? note}) => FoodLogItem(
        id: id ?? this.id,
        name: name,
        qty: qty,
        unit: unit,
        calories: calories,
        protein: protein,
        carbs: carbs,
        fats: fats,
        fiber: fiber,
        lines: lines ?? this.lines,
        loggedAt: loggedAt ?? this.loggedAt,
        note: note ?? this.note,
      );

  Map<String, dynamic> toJson() => {
        "id": id,
        "name": name,
        "qty": qty,
        "unit": unit,
        "calories": calories,
        "protein": protein,
        "carbs": carbs,
        "fats": fats,
        if (fiber != 0) "fiber": fiber,
        if (lines.isNotEmpty) "lines": lines.map((line) => line.toJson()).toList(),
        if (loggedAt != null) "loggedAt": loggedAt!.toUtc().toIso8601String(),
        if (note.trim().isNotEmpty) "note": note.trim(),
      };

  static FoodLogItem? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final j = raw.cast<String, dynamic>();
    final name = (j["name"] as String? ?? "").trim();
    if (name.isEmpty) return null;
    final rawLines = j["lines"];
    return FoodLogItem(
      id: j["id"]?.toString() ?? "",
      name: name,
      qty: (j["qty"] as num?)?.toDouble() ?? 1,
      unit: j["unit"] as String? ?? "",
      calories: (j["calories"] as num?)?.round() ?? 0,
      protein: (j["protein"] as num?)?.toDouble() ?? 0,
      carbs: (j["carbs"] as num?)?.toDouble() ?? 0,
      fats: (j["fats"] as num?)?.toDouble() ?? 0,
      fiber: (j["fiber"] as num?)?.toDouble() ?? 0,
      lines: rawLines is List
          ? [for (final line in rawLines) if (MyMealLine.fromJson(line) case final item?) item]
          : const [],
      loggedAt: _loggedAt(j["loggedAt"]),
      note: _foodLogNote(j["note"]),
    );
  }
}

// Keep in step with plateNoteMaxChars in plate_weight.dart. A stored note
// longer than this is cut so an old or oversized value cannot grow without
// a bound.
const _foodLogNoteMax = 300;

String _foodLogNote(dynamic raw) {
  if (raw is! String) return "";
  final text = raw.trim();
  if (text.isEmpty) return "";
  if (text.length <= _foodLogNoteMax) return text;
  return text.substring(0, _foodLogNoteMax);
}

DateTime? _loggedAt(dynamic raw) {
  if (raw is! String) return null;
  final parsed = DateTime.tryParse(raw.trim());
  if (parsed == null) return null;
  return parsed.toUtc();
}

/// The client's food log only. It never holds a coach's meal plan.
///
/// [days] is `yyyy-MM-dd` -> slot (`breakfast`, `lunch`, `dinner`,
/// `snacks`, `smoothies`) -> lines. [recents] is the newest foods first.
/// [myFoods] is ingredients the client added, newest first, per one unit.
/// [myMeals] is meals she built from those ingredients.
class FoodLog {
  const FoodLog({
    this.days = const {},
    this.recents = const [],
    this.myFoods = const [],
    this.myMeals = const [],
  });

  final Map<String, Map<String, List<FoodLogItem>>> days;
  final List<FoodLogItem> recents;
  final List<MyFood> myFoods;
  final List<MyMeal> myMeals;

  List<FoodLogItem> lines(String date, String slot) => days[date]?[slot] ?? const [];

  MacroSnapshot totalsFor(String date) {
    var calories = 0;
    var protein = 0.0, carbs = 0.0, fats = 0.0;
    for (final slot in days[date]?.values ?? const <List<FoodLogItem>>[]) {
      for (final line in slot) {
        calories += line.calories;
        protein += line.protein;
        carbs += line.carbs;
        fats += line.fats;
      }
    }
    return MacroSnapshot(calories: calories, protein: protein, carbs: carbs, fats: fats);
  }

  double fiberFor(String date) {
    var fiber = 0.0;
    for (final slot in days[date]?.values ?? const <List<FoodLogItem>>[]) {
      for (final line in slot) {
        fiber += line.fiber;
      }
    }
    return fiber;
  }

  MacroSnapshot totalsForSlot(String date, String slot) {
    var calories = 0;
    var protein = 0.0, carbs = 0.0, fats = 0.0;
    for (final line in lines(date, slot)) {
      calories += line.calories;
      protein += line.protein;
      carbs += line.carbs;
      fats += line.fats;
    }
    return MacroSnapshot(calories: calories, protein: protein, carbs: carbs, fats: fats);
  }

  FoodLog add(String date, String slot, FoodLogItem item) {
    final stamped = item.copyWith(loggedAt: DateTime.now().toUtc());
    final day = {...?days[date]};
    day[slot] = [...?day[slot], stamped];
    final recents = [
      stamped,
      ...this.recents.where((r) => r.name.toLowerCase() != item.name.toLowerCase()),
    ].take(15).toList();
    return FoodLog(days: {...days, date: day}, recents: recents, myFoods: myFoods, myMeals: myMeals);
  }

  FoodLog remove(String date, String slot, String id) {
    final day = {...?days[date]};
    day[slot] = [...?day[slot]].where((line) => line.id != id).toList();
    return FoodLog(days: {...days, date: day}, recents: recents, myFoods: myFoods, myMeals: myMeals);
  }

  /// Puts a removed line back. [index] is where it sat before the delete.
  FoodLog insertAt(String date, String slot, int index, FoodLogItem item) {
    final existing = [...lines(date, slot)];
    existing.insert(index.clamp(0, existing.length), item);
    final day = {...?days[date]};
    day[slot] = existing;
    return FoodLog(days: {...days, date: day}, recents: recents, myFoods: myFoods, myMeals: myMeals);
  }

  /// Keeps this ingredient for the next search. The logged line is the
  /// amount eaten; the remembered food is that line divided down to one
  /// ounce. The same name replaces the older copy.
  FoodLog rememberIngredient(FoodLogItem logged) {
    final ounces = logged.qty;
    final name = logged.name.trim();
    if (name.isEmpty || !ounces.isFinite || ounces <= 0) return this;
    final unit = logged.unit.trim().toLowerCase();
    if (unit.isEmpty || unit == "meal" || unit == "plate" || unit == "serving") return this;
    final mine = MyFood(
      name: name,
      unit: unit,
      calories: _perOunce(logged.calories.toDouble(), ounces),
      protein: _perOunce(logged.protein, ounces),
      carbs: _perOunce(logged.carbs, ounces),
      fats: _perOunce(logged.fats, ounces),
      fiber: _perOunce(logged.fiber, ounces),
    );
    final next = [
      mine,
      ...myFoods.where((food) => food.name.toLowerCase() != name.toLowerCase()),
    ].take(40).toList();
    return FoodLog(days: days, recents: recents, myFoods: next, myMeals: myMeals);
  }

  /// Keeps a built meal under its name. The same name replaces the older copy.
  FoodLog rememberMeal(MyMeal meal) {
    final name = meal.name.trim();
    if (name.isEmpty || meal.lines.isEmpty) return this;
    final next = [
      MyMeal(name: name, lines: meal.lines),
      ...myMeals.where((saved) => saved.name.toLowerCase() != name.toLowerCase()),
    ].take(40).toList();
    return FoodLog(days: days, recents: recents, myFoods: myFoods, myMeals: next);
  }

  Map<String, dynamic> toJson() => {
        "days": {
          for (final day in days.entries)
            day.key: {
              for (final slot in day.value.entries) slot.key: slot.value.map((e) => e.toJson()).toList(),
            },
        },
        "recents": recents.map((e) => e.toJson()).toList(),
        if (myFoods.isNotEmpty) "myFoods": myFoods.map((e) => e.toJson()).toList(),
        if (myMeals.isNotEmpty) "myMeals": myMeals.map((e) => e.toJson()).toList(),
      };

  static FoodLog fromJson(dynamic raw) {
    if (raw is! Map) return const FoodLog();
    final j = raw.cast<String, dynamic>();
    final daysRaw = j["days"];
    final days = <String, Map<String, List<FoodLogItem>>>{};
    if (daysRaw is Map) {
      for (final day in daysRaw.entries) {
        if (day.value is! Map) continue;
        final slots = <String, List<FoodLogItem>>{};
        for (final slot in (day.value as Map).entries) {
          if (slot.value is! List) continue;
          slots[slot.key.toString()] = [
            for (final line in slot.value as List)
              if (FoodLogItem.fromJson(line) case final item?) item,
          ];
        }
        days[day.key.toString()] = slots;
      }
    }
    final recentsRaw = j["recents"];
    final mineRaw = j["myFoods"];
    final mealsRaw = j["myMeals"];
    return FoodLog(
      days: days,
      recents: recentsRaw is List
          ? recentsRaw.map(FoodLogItem.fromJson).whereType<FoodLogItem>().toList()
          : const [],
      myFoods: mineRaw is List ? mineRaw.map(MyFood.fromJson).whereType<MyFood>().toList() : const [],
      myMeals: mealsRaw is List ? mealsRaw.map(MyMeal.fromJson).whereType<MyMeal>().toList() : const [],
    );
  }
}

double _perOunce(double total, double ounces) {
  if (!total.isFinite || total <= 0 || ounces <= 0) return 0;
  return total / ounces;
}

String foodLogDate(DateTime day) {
  final y = day.year.toString().padLeft(4, "0");
  final m = day.month.toString().padLeft(2, "0");
  final d = day.day.toString().padLeft(2, "0");
  return "$y-$m-$d";
}
