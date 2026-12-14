import "dart:math" as math;

import "../utils/ai_visibility.dart";

/// Shown on a barcode that is not in the product catalog, next to the
/// photo and manual options.
const hotBarPhotoTip =
    "Hot bar or deli label? Snap a photo of your plate instead. $platePhotoVisibilityHint";

/// Shown beside the optional weight on the plate photo screen.
const platePhotoVisibilityHint = "Make sure all foods are visible, best if separated.";

/// Section heading for the sticker weight. Same style as the plate photo heading.
const plateWeightLabel = "(Optional) Total weight";

/// Under the weight field. The heading already says this is optional.
const plateWeightOptionalHint = "Use the total on the container sticker.";

/// Section heading under the plate photo. Blank is left off the estimate request.
const plateNoteLabel = "(Optional) Anything we can't see? / Anything we should know?";
const plateNoteHint = "e.g. 6 oz chicken, 2 tbsp ranch, rice under the chicken";

/// Keep in step with `PLATE_NOTE_MAX` in `supabase/functions/_shared/plateNote.mjs`.
const plateNoteMaxChars = 300;

const plateWeightInvalidMessage = "Enter a weight in ounces, pounds, or grams.";

const plateWeightUnits = ["oz", "lb", "g"];
const plateWeightDefaultUnit = "oz";

/// Avoirdupois ounce and pound. Keep in step with
/// `supabase/functions/_shared/plateWeight.mjs`.
const gramsPerOunce = 28.349523125;
const gramsPerPound = 453.59237;

const _maxPlateGrams = 20000.0;

/// Grams for a sticker weight, or null when it is blank, not a number,
/// zero, or too large to be a plate. Rounded to a tenth of a gram so the
/// phone and the estimate function agree.
double? gramsFromWeight(num? amount, String unit) {
  if (amount == null) return null;
  final n = amount.toDouble();
  if (!n.isFinite || n <= 0) return null;
  final double? grams = switch (unit.trim().toLowerCase()) {
    "oz" || "ounce" || "ounces" => n * gramsPerOunce,
    "lb" || "lbs" || "pound" || "pounds" => n * gramsPerPound,
    "g" || "gram" || "grams" => n,
    _ => null,
  };
  if (grams == null) return null;
  final rounded = _round1(grams);
  if (rounded <= 0 || rounded > _maxPlateGrams) return null;
  return rounded;
}

/// Parses the weight field. Blank is null, which means "don't send a weight".
double? parsePlateWeight(String raw, String unit) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  return gramsFromWeight(double.tryParse(text), unit);
}

/// What the photo screen hands to the estimate. [grams] is null when the
/// field was left blank. [note] is null when that field was left blank.
class PlatePhotoSubmission {
  const PlatePhotoSubmission({this.grams, this.unit = plateWeightDefaultUnit, this.amountLabel, this.note});

  final double? grams;
  final String unit;
  final String? amountLabel;
  final String? note;

  bool get hasWeight => grams != null && grams! > 0;
}

/// Trims a client note and caps it. Blank, including spaces only, is empty.
String plateNoteText(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return "";
  if (text.length <= plateNoteMaxChars) return text;
  return text.substring(0, plateNoteMaxChars);
}

PlatePhotoSubmission platePhotoSubmissionFrom(String raw, String unit, {String note = ""}) {
  final chosen = plateWeightUnits.contains(unit) ? unit : plateWeightDefaultUnit;
  final cleaned = plateNoteText(note);
  final stored = cleaned.isEmpty ? null : cleaned;
  final grams = parsePlateWeight(raw, chosen);
  if (grams == null) return PlatePhotoSubmission(unit: chosen, note: stored);
  final n = double.parse(raw.trim());
  return PlatePhotoSubmission(
    grams: grams,
    unit: chosen,
    amountLabel: "${trimPlateNumber(n)} $chosen",
    note: stored,
  );
}

/// Body for `estimate-plate`. A blank weight omits `totalGrams`, and a
/// blank note omits `note`. Either one left blank is the request the app
/// sent before that field existed.
Map<String, dynamic> plateEstimatePayload(String image, {double? totalGrams, String? note}) {
  final cleaned = plateNoteText(note ?? "");
  return {
    "image": image,
    if (totalGrams != null && totalGrams > 0) "totalGrams": totalGrams,
    if (cleaned.isNotEmpty) "note": cleaned,
  };
}

/// One food after the plate's weight has been split.
class PlateFoodPortion {
  const PlateFoodPortion({
    required this.name,
    required this.grams,
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fats,
  });

  final String name;
  final double grams;
  final int calories;
  final double protein;
  final double carbs;
  final double fats;
}

/// Totals the confirm screen starts from.
class SettledPlateEstimate {
  const SettledPlateEstimate({
    required this.name,
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fats,
    this.foods = const [],
    this.matchedToWeight = false,
    this.scaledOnDevice = false,
  });

  final String name;
  final int calories;
  final double protein;
  final double carbs;
  final double fats;
  final List<PlateFoodPortion> foods;

  /// True when the numbers were fit to a sticker weight.
  final bool matchedToWeight;

  /// True when this phone did the fit because the estimate function did not.
  final bool scaledOnDevice;
}

/// Typical cooked energy density, kcal per gram. Used only when the
/// estimate function ignores the sticker weight. Keep in step with
/// `energyDensityKcalPerGram` in `plateWeight.mjs`.
double energyDensityKcalPerGram(String name) {
  final n = name.toLowerCase();
  const table = <(List<String>, double)>[
    (["salad", "lettuce", "greens", "spinach"], 0.25),
    (["vegetable", "veggie", "broccoli", "asparagus"], 0.45),
    (["fruit", "apple", "berry"], 0.55),
    (["soup", "broth"], 0.40),
    (["rice", "pasta", "noodle", "potato", "quinoa", "grain"], 1.30),
    (["chicken", "turkey", "fish", "shrimp", "tofu"], 1.65),
    (["beef", "steak", "pork"], 2.10),
    (["cheese"], 3.50),
  ];
  final hits = <double>[];
  for (final (keys, kcal) in table) {
    if (keys.any((key) => n.contains(key))) hits.add(kcal);
  }
  if (hits.isEmpty) return 1.30;
  return hits.reduce((a, b) => a + b) / hits.length;
}

/// True when this response already used [targetGrams]. An older deployed
/// function leaves the flag off, and the phone scales instead.
bool plateWeightWasApplied(Map response, double targetGrams) {
  if (response["weightApplied"] != true) return false;
  final raw = response["weightGrams"];
  if (raw is! num) return true;
  final grams = raw.toDouble();
  if (!grams.isFinite || grams <= 0) return true;
  final tol = math.max(1.0, targetGrams * 0.02);
  return (grams - targetGrams).abs() <= tol;
}

/// Fits a plate estimate to [targetGrams].
///
/// No weight: the numbers come back unchanged, including when the response
/// happens to list foods.
///
/// A response that already applied the weight is passed through.
///
/// Otherwise the phone scales. Foods that already have grams keep their
/// shares and are stretched to the sticker weight. A single total is scaled
/// by typical density for the food name, so 200 g of chicken is not treated
/// like 200 g of salad.
SettledPlateEstimate settlePlateEstimate(Map response, {double? targetGrams}) {
  final name = _safeName(response["name"]?.toString() ?? "", fallback: "Plate");
  final calories = _calories(response["calories"]);
  final protein = _nonNeg(response["protein"]);
  final carbs = _nonNeg(response["carbs"]);
  final fats = _nonNeg(response["fats"]);
  if (targetGrams == null || targetGrams <= 0) {
    return SettledPlateEstimate(
      name: name,
      calories: calories,
      protein: protein,
      carbs: carbs,
      fats: fats,
    );
  }
  final foods = _foodsFrom(response["foods"]);
  if (plateWeightWasApplied(response, targetGrams)) {
    return SettledPlateEstimate(
      name: name,
      calories: calories,
      protein: protein,
      carbs: carbs,
      fats: fats,
      foods: foods,
      matchedToWeight: true,
    );
  }
  if (foods.length >= 2 && foods.every((food) => food.grams > 0)) {
    return _scaleFoods(foods, targetGrams, fallbackName: name);
  }
  return _scaleNamed(
    name: name,
    calories: calories,
    protein: protein,
    carbs: carbs,
    fats: fats,
    targetGrams: targetGrams,
  );
}

String formatFoodPortion(double grams, String unit) {
  final shown = switch (unit) {
    "lb" => grams / gramsPerPound,
    "oz" => grams / gramsPerOunce,
    _ => grams,
  };
  final label = plateWeightUnits.contains(unit) ? unit : "g";
  return "${trimPlateNumber(shown)} $label";
}

String trimPlateNumber(double value) {
  if (!value.isFinite) return "0";
  final rounded = _round1(value);
  if (rounded == rounded.roundToDouble()) return rounded.round().toString();
  return rounded.toStringAsFixed(1);
}

SettledPlateEstimate _scaleNamed({
  required String name,
  required int calories,
  required double protein,
  required double carbs,
  required double fats,
  required double targetGrams,
}) {
  if (calories <= 0) {
    return SettledPlateEstimate(
      name: name,
      calories: 0,
      protein: 0,
      carbs: 0,
      fats: 0,
      matchedToWeight: true,
      scaledOnDevice: true,
    );
  }
  final implied = calories / energyDensityKcalPerGram(name);
  final factor = implied <= 0 ? 1.0 : targetGrams / implied;
  return SettledPlateEstimate(
    name: name,
    calories: (calories * factor).round(),
    protein: _round1(protein * factor),
    carbs: _round1(carbs * factor),
    fats: _round1(fats * factor),
    matchedToWeight: true,
    scaledOnDevice: true,
  );
}

SettledPlateEstimate _scaleFoods(List<PlateFoodPortion> foods, double targetGrams, {required String fallbackName}) {
  final sum = foods.fold<double>(0, (total, food) => total + food.grams);
  if (sum <= 0) {
    return _scaleNamed(
      name: fallbackName,
      calories: foods.fold<int>(0, (total, food) => total + food.calories),
      protein: foods.fold<double>(0, (total, food) => total + food.protein),
      carbs: foods.fold<double>(0, (total, food) => total + food.carbs),
      fats: foods.fold<double>(0, (total, food) => total + food.fats),
      targetGrams: targetGrams,
    );
  }
  final factor = targetGrams / sum;
  var used = 0.0;
  final scaled = <PlateFoodPortion>[];
  for (var i = 0; i < foods.length; i++) {
    final food = foods[i];
    final grams = i == foods.length - 1 ? _round1(targetGrams - used) : _round1(food.grams * factor);
    used = _round1(used + grams);
    final share = food.grams <= 0 ? 0.0 : grams / food.grams;
    scaled.add(PlateFoodPortion(
      name: food.name,
      grams: grams < 0 ? 0 : grams,
      calories: (food.calories * share).round(),
      protein: _round1(food.protein * share),
      carbs: _round1(food.carbs * share),
      fats: _round1(food.fats * share),
    ));
  }
  final joined = scaled.map((food) => food.name).join(", ");
  return SettledPlateEstimate(
    name: joined.isEmpty ? fallbackName : joined,
    calories: scaled.fold<int>(0, (total, food) => total + food.calories),
    protein: _round1(scaled.fold<double>(0, (total, food) => total + food.protein)),
    carbs: _round1(scaled.fold<double>(0, (total, food) => total + food.carbs)),
    fats: _round1(scaled.fold<double>(0, (total, food) => total + food.fats)),
    foods: scaled,
    matchedToWeight: true,
    scaledOnDevice: true,
  );
}

List<PlateFoodPortion> _foodsFrom(dynamic raw) {
  if (raw is! List) return const [];
  final foods = <PlateFoodPortion>[];
  for (final item in raw) {
    if (item is! Map) continue;
    final name = _safeName(item["name"]?.toString() ?? "", fallback: "");
    if (name.isEmpty) continue;
    final grams = _nonNeg(item["grams"]);
    foods.add(PlateFoodPortion(
      name: name,
      grams: grams,
      calories: _calories(item["calories"]),
      protein: _nonNeg(item["protein"]),
      carbs: _nonNeg(item["carbs"]),
      fats: _nonNeg(item["fats"] ?? item["fat"]),
    ));
    if (foods.length >= 6) break;
  }
  return foods;
}

String _safeName(String raw, {required String fallback}) {
  final text = raw.trim();
  if (text.isEmpty || mentionsAi(text)) return fallback;
  return text;
}

int _calories(dynamic value) {
  if (value is! num) return 0;
  final n = value.round();
  if (n < 0) return 0;
  return n;
}

double _nonNeg(dynamic value) {
  if (value is! num) return 0;
  final n = value.toDouble();
  if (!n.isFinite || n < 0) return 0;
  return n;
}

double _round1(double value) {
  if (!value.isFinite) return 0;
  return (value * 10).round() / 10;
}
