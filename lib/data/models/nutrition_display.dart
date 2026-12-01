/// What the client wants to see on their own Nutrition page.
///
/// Calories and macros (protein, carbs, and fat together) can each be
/// hidden. Water is not part of this choice. A missing or unreadable value
/// shows both, which is how every existing client record behaves.
class NutritionDisplay {
  const NutritionDisplay({this.hideCalories = false, this.hideMacros = false});

  /// Stored on `client_records.data.nutritionDisplay`.
  static const jsonKey = "nutritionDisplay";

  final bool hideCalories;
  final bool hideMacros;

  bool get showCalories => !hideCalories;
  bool get showMacros => !hideMacros;

  /// Only an explicit `true` hides a group. Anything else, including a
  /// missing field, shows it.
  factory NutritionDisplay.fromJson(Object? raw) {
    if (raw is! Map) return const NutritionDisplay();
    return NutritionDisplay(
      hideCalories: raw["hideCalories"] == true,
      hideMacros: raw["hideMacros"] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    "hideCalories": hideCalories,
    "hideMacros": hideMacros,
  };

  NutritionDisplay copyWith({bool? hideCalories, bool? hideMacros}) =>
      NutritionDisplay(
        hideCalories: hideCalories ?? this.hideCalories,
        hideMacros: hideMacros ?? this.hideMacros,
      );
}
