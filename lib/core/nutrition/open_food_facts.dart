import "dart:async";
import "dart:convert";

import "package:http/http.dart" as http;

import "../../data/models/food_log.dart";

/// Sent with every Open Food Facts request. They ask for an app name and
/// a way to reach the operator. No API key.
const openFoodFactsUserAgent = "ONEFitnessMarketplace/1.1.4 (onefitnessworkout@gmail.com)";

/// What a barcode lookup came back as.
sealed class BarcodeLookup {
  const BarcodeLookup();
}

class BarcodeFound extends BarcodeLookup {
  const BarcodeFound(this.food);
  final ScannedFood food;
}

class BarcodeMissing extends BarcodeLookup {
  const BarcodeMissing();
}

class BarcodeOffline extends BarcodeLookup {
  const BarcodeOffline();
}

/// One packaged food, with numbers for one serving or for 100 g.
class ScannedFood {
  const ScannedFood({
    required this.code,
    required this.name,
    required this.perServing,
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fat,
    required this.servingGrams,
  });

  final String code;
  final String name;

  /// True when [calories] and the grams are for one labeled serving.
  /// False when they are for 100 g.
  final bool perServing;
  final double calories;
  final double protein;
  final double carbs;
  final double fat;

  /// Grams in the labeled serving, or 100 when the package only lists per 100 g.
  final double servingGrams;

  /// Totals for [quantity] servings of [servingGrams] each.
  ///
  /// The line stores the amount already multiplied, the same way a typed
  /// food does.
  FoodLogItem logged({
    required double quantity,
    required double servingGrams,
    String? id,
  }) {
    final portion = perServing
        ? (this.servingGrams <= 0 ? 1.0 : servingGrams / this.servingGrams)
        : servingGrams / 100;
    final factor = portion * quantity;
    final grams = servingGrams * quantity;
    return FoodLogItem(
      id: id ?? "log-${DateTime.now().microsecondsSinceEpoch}",
      name: name,
      qty: perServing ? quantity : grams,
      unit: perServing ? "serving" : "g",
      calories: (calories * factor).round(),
      protein: protein * factor,
      carbs: carbs * factor,
      fats: fat * factor,
    );
  }
}

/// Reads an Open Food Facts v2 product document.
///
/// Serving numbers win. Without them, the per-100 g numbers are used and
/// [ScannedFood.servingGrams] is the package serving, or 100 g.
ScannedFood? scannedFoodFromOpenFoodFacts(Map<String, dynamic> json, {required String code}) {
  if (json["status"] != 1) return null;
  final rawProduct = json["product"];
  if (rawProduct is! Map) return null;
  final product = rawProduct.cast<String, dynamic>();
  final name = _productName(product);
  if (name.isEmpty) return null;
  final rawNutrients = product["nutriments"];
  if (rawNutrients is! Map) return null;
  final nutrients = rawNutrients.cast<String, dynamic>();

  final kcalServing = _nutrient(nutrients, "energy-kcal_serving");
  final perServing = kcalServing != null && kcalServing > 0;
  final kcal = perServing ? kcalServing : (_nutrient(nutrients, "energy-kcal_100g") ?? _nutrient(nutrients, "energy-kcal"));
  if (kcal == null || kcal <= 0) return null;

  final suffix = perServing ? "_serving" : "_100g";
  final servingQuantity = (product["serving_quantity"] as num?)?.toDouble();
  final grams = servingQuantity != null && servingQuantity > 0 && servingQuantity.isFinite
      ? servingQuantity
      : (perServing ? 0.0 : 100.0);

  return ScannedFood(
    code: code,
    name: name,
    perServing: perServing,
    calories: kcal,
    protein: _nutrient(nutrients, "proteins$suffix") ?? 0,
    carbs: _nutrient(nutrients, "carbohydrates$suffix") ?? 0,
    fat: _nutrient(nutrients, "fat$suffix") ?? 0,
    servingGrams: grams > 0 ? grams : 1,
  );
}

String _productName(Map<String, dynamic> product) {
  for (final key in ["product_name", "product_name_en", "generic_name", "generic_name_en"]) {
    final value = (product[key] as String?)?.trim() ?? "";
    if (value.isNotEmpty) return value;
  }
  return "";
}

double? _nutrient(Map<String, dynamic> nutrients, String key) {
  final value = nutrients[key];
  if (value is! num || !value.isFinite || value < 0) return null;
  return value.toDouble();
}

/// Looks up [code] on Open Food Facts. A thrown network error is offline,
/// not a crash. [client] is for tests.
Future<BarcodeLookup> lookupOpenFoodFacts(String code, {http.Client? client}) async {
  final clean = code.trim();
  if (clean.isEmpty) return const BarcodeMissing();
  final httpClient = client ?? http.Client();
  final ownsClient = client == null;
  try {
    final uri = Uri.parse("https://world.openfoodfacts.org/api/v2/product/${Uri.encodeComponent(clean)}.json");
    final response = await httpClient
        .get(uri, headers: {"User-Agent": openFoodFactsUserAgent, "Accept": "application/json"})
        .timeout(const Duration(seconds: 12));
    if (response.statusCode == 404) return const BarcodeMissing();
    if (response.statusCode != 200) return const BarcodeOffline();
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) return const BarcodeMissing();
    final food = scannedFoodFromOpenFoodFacts(decoded.cast<String, dynamic>(), code: clean);
    if (food == null) return const BarcodeMissing();
    return BarcodeFound(food);
  } on FormatException {
    return const BarcodeMissing();
  } on TimeoutException {
    return const BarcodeOffline();
  } on http.ClientException {
    return const BarcodeOffline();
  } finally {
    if (ownsClient) httpClient.close();
  }
}
