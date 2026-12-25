import "package:flutter/foundation.dart";
import "package:shared_preferences/shared_preferences.dart";

import "plate_math.dart";
import "weight_suggestion.dart";

/// Pounds in one kilogram. Canonical storage stays in pounds.
const lbsPerKg = 2.2046226218;

enum WeightUnit { lbs, kg }

enum BarbellLogMode { addedToBar, totalIncludingBar }

enum DumbbellLogMode { perDumbbell, totalWeight }

/// How a logged lift is entered. Canonical records stay total pounds.
enum LoadKind { barbell, bilateralDumbbell, singleDumbbell, other }

/// True for a pair of dumbbells or one dumbbell.
extension LoadKindDumbbell on LoadKind {
  bool get isDumbbell =>
      this == LoadKind.bilateralDumbbell || this == LoadKind.singleDumbbell;
}

/// Local weight-logging choices. Defaults match the previous logger:
/// pounds, total bar weight, and total dumbbell weight.
/// Bars a gym may load. Canonical storage stays total pounds.
const selectableBarWeightsLb = [15.0, 25.0, 35.0, 45.0, 55.0, 65.0];

class WeightLoggingPrefs {
  const WeightLoggingPrefs({
    this.unit = WeightUnit.lbs,
    this.barbell = BarbellLogMode.totalIncludingBar,
    this.dumbbell = DumbbellLogMode.totalWeight,
    this.barWeightLb = 45.0,
  });

  final WeightUnit unit;
  final BarbellLogMode barbell;
  final DumbbellLogMode dumbbell;

  /// Empty-bar weight used only when converting a newly typed added-to-bar
  /// entry. Saved logs keep the total that was stored.
  final double barWeightLb;

  String get unitLabel => unit == WeightUnit.kg ? "kg" : "lbs";

  WeightLoggingPrefs copyWith({
    WeightUnit? unit,
    BarbellLogMode? barbell,
    DumbbellLogMode? dumbbell,
    double? barWeightLb,
  }) {
    return WeightLoggingPrefs(
      unit: unit ?? this.unit,
      barbell: barbell ?? this.barbell,
      dumbbell: dumbbell ?? this.dumbbell,
      barWeightLb: barWeightLb ?? this.barWeightLb,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is WeightLoggingPrefs &&
        other.unit == unit &&
        other.barbell == barbell &&
        other.dumbbell == dumbbell &&
        other.barWeightLb == barWeightLb;
  }

  @override
  int get hashCode => Object.hash(unit, barbell, dumbbell, barWeightLb);
}

/// Phone-local prefs. Trainer and client each keep their own logging
/// choices; saved and displayed weights stay canonical total pounds.
class WeightLoggingStore extends ChangeNotifier {
  WeightLoggingStore({Future<SharedPreferences> Function()? preferences})
      : _preferences = preferences ?? SharedPreferences.getInstance;

  static final instance = WeightLoggingStore();

  static const unitKey = "weight_logging_unit_v1";
  static const barbellKey = "weight_logging_barbell_v1";
  static const dumbbellKey = "weight_logging_dumbbell_v1";
  static const barWeightKey = "weight_logging_bar_lb_v1";

  final Future<SharedPreferences> Function() _preferences;

  WeightLoggingPrefs _prefs = const WeightLoggingPrefs();
  Future<void>? _loading;

  WeightLoggingPrefs get prefs => _prefs;

  Future<void> load() {
    return _loading ??= _read();
  }

  Future<void> _read() async {
    try {
      final prefs = await _preferences();
      _prefs = WeightLoggingPrefs(
        unit: prefs.getString(unitKey) == "kg" ? WeightUnit.kg : WeightUnit.lbs,
        barbell: prefs.getString(barbellKey) == "added"
            ? BarbellLogMode.addedToBar
            : BarbellLogMode.totalIncludingBar,
        dumbbell: prefs.getString(dumbbellKey) == "per"
            ? DumbbellLogMode.perDumbbell
            : DumbbellLogMode.totalWeight,
        barWeightLb: _readBarWeight(prefs.getDouble(barWeightKey)),
      );
      notifyListeners();
    } catch (_) {
      _prefs = const WeightLoggingPrefs();
    }
  }

  Future<void> save(WeightLoggingPrefs next) async {
    _prefs = next;
    notifyListeners();
    try {
      final prefs = await _preferences();
      await prefs.setString(unitKey, next.unit == WeightUnit.kg ? "kg" : "lbs");
      await prefs.setString(
        barbellKey,
        next.barbell == BarbellLogMode.addedToBar ? "added" : "total",
      );
      await prefs.setString(
        dumbbellKey,
        next.dumbbell == DumbbellLogMode.perDumbbell ? "per" : "total",
      );
      await prefs.setDouble(barWeightKey, next.barWeightLb);
    } catch (_) {}
  }

  /// Tests start from a known in-memory value.
  @visibleForTesting
  void debugReset([WeightLoggingPrefs prefs = const WeightLoggingPrefs()]) {
    _prefs = prefs;
    _loading = Future.value();
    notifyListeners();
  }
}

double kgToLbs(double kg) => kg * lbsPerKg;

double lbsToKg(double lbs) => lbs / lbsPerKg;

/// Clean number for a weight field. Kilograms keep one decimal when needed.
String formatLoggedWeight(double n, {WeightUnit unit = WeightUnit.lbs}) {
  if (unit == WeightUnit.kg) {
    final rounded = (n * 10).round() / 10;
    if ((rounded - rounded.roundToDouble()).abs() < 0.001) {
      return rounded.round().toString();
    }
    return rounded.toStringAsFixed(1);
  }
  if ((n - n.roundToDouble()).abs() < 0.001) return n.round().toString();
  final one = (n * 10).round() / 10;
  if ((one - one.roundToDouble()).abs() < 0.001) return one.round().toString();
  if ((n - one).abs() < 0.001) return one.toStringAsFixed(1);
  return n.toString();
}

bool _nameHas(String name, String word) => name.toLowerCase().contains(word);

bool isDumbbellLoad({required Iterable<String> equipment, required String name}) {
  if (plateKindFor(equipment) == PlateKind.dumbbell) return true;
  return _nameHas(name, "dumbbell") || _nameHas(name, "dumbell");
}

String _normalizeLoadText(String text) => text.toLowerCase().replaceAll("-", " ");

/// True only when the equipment or name actually names a barbell, EZ bar,
/// trap/hex bar, or landmine. Mats, kettlebells, and unknown kit are not bars.
bool _textIndicatesBarbell(String text) {
  final n = _normalizeLoadText(text);
  return n.contains("barbell") ||
      n.contains("ez bar") ||
      n.contains("ezbar") ||
      n.contains("trap bar") ||
      n.contains("trapbar") ||
      n.contains("hex bar") ||
      n.contains("hexbar") ||
      n.contains("landmine");
}

bool isBarbellLoad({required Iterable<String> equipment, required String name}) {
  if (isDumbbellLoad(equipment: equipment, name: name)) return false;
  if (equipment.any(_textIndicatesBarbell)) return true;
  return _textIndicatesBarbell(name);
}

/// True when a dumbbell lift is one implement: unilateral laterality, or a
/// name that reads as goblet, single-arm, one-arm, single-DB, or a
/// Bulgarian split squat.
bool isSingleDumbbellLoad({required String name, required String laterality}) {
  if (laterality.trim().toLowerCase() == "unilateral") return true;
  final n = _normalizeLoadText(name);
  const hints = [
    "goblet",
    "single arm",
    "one arm",
    "single db",
    "single dumbbell",
    "single dumbell",
    "1 db",
    "1 dumbbell",
    "bulgarian",
  ];
  return hints.any(n.contains);
}

/// Unilateral and other one-bell dumbbells stay a single implement.
/// Only a pair is doubled.
LoadKind loadKindFor({
  required Iterable<String> equipment,
  required String name,
  required String laterality,
}) {
  if (isDumbbellLoad(equipment: equipment, name: name)) {
    if (isSingleDumbbellLoad(name: name, laterality: laterality)) {
      return LoadKind.singleDumbbell;
    }
    return LoadKind.bilateralDumbbell;
  }
  if (isBarbellLoad(equipment: equipment, name: name)) return LoadKind.barbell;
  return LoadKind.other;
}

/// Turns the number in the box into canonical total pounds.
double enteredToCanonicalLbs({
  required double entered,
  required WeightLoggingPrefs prefs,
  required LoadKind kind,
}) {
  var lbs = prefs.unit == WeightUnit.kg ? kgToLbs(entered) : entered;
  if (kind == LoadKind.barbell && prefs.barbell == BarbellLogMode.addedToBar) {
    lbs += prefs.barWeightLb;
  }
  if (kind == LoadKind.bilateralDumbbell && prefs.dumbbell == DumbbellLogMode.perDumbbell) {
    lbs *= 2;
  }
  return lbs;
}

/// Turns stored total pounds into the number the current logging toggles
/// expect. Used when converting a typed entry, never when displaying a log.
double canonicalLbsToEntered({
  required double totalLbs,
  required WeightLoggingPrefs prefs,
  required LoadKind kind,
}) {
  var lbs = totalLbs;
  if (kind == LoadKind.barbell && prefs.barbell == BarbellLogMode.addedToBar) {
    lbs = lbs - prefs.barWeightLb;
    if (lbs < 0) lbs = 0;
  }
  if (kind == LoadKind.bilateralDumbbell && prefs.dumbbell == DumbbellLogMode.perDumbbell) {
    lbs = lbs / 2;
  }
  return prefs.unit == WeightUnit.kg ? lbsToKg(lbs) : lbs;
}

/// Canonical stored pounds, formatted the same for everyone. Logging
/// settings never change a displayed or already-saved weight.
String displayLoggedWeight({
  required double totalLbs,
  required WeightLoggingPrefs prefs,
  required LoadKind kind,
}) {
  // Callers still pass prefs and kind; display ignores both so every log
  // shows the stored total, including after a mid-workout settings change.
  return formatLoggedWeight(totalLbs);
}

/// Canonical pounds as the live-log / session text.
String canonicalWeightRaw(double totalLbs) => formatLoggedWeight(totalLbs);

/// Label for the weight box. Logging settings change how a new number is
/// typed; they never change how a saved weight is shown.
String weightInputLabel({
  required WeightLoggingPrefs prefs,
  required LoadKind kind,
}) {
  final unit = prefs.unitLabel;
  if (kind == LoadKind.barbell && prefs.barbell == BarbellLogMode.addedToBar) {
    return "Add ($unit)";
  }
  if (kind == LoadKind.bilateralDumbbell && prefs.dumbbell == DumbbellLogMode.perDumbbell) {
    return "Each ($unit)";
  }
  return "Wt ($unit)";
}

double _readBarWeight(double? stored) {
  if (stored == null) return barWeightLb;
  for (final size in selectableBarWeightsLb) {
    if ((size - stored).abs() < 0.01) return size;
  }
  return barWeightLb;
}
