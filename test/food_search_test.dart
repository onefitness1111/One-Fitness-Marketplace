import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/utils/food_catalog.dart";

void main() {
  List<String> names(String query) => searchFoods(query).map((food) => food.name).toList();

  test("common fruits and feta are in search, including singular and plural", () {
    expect(names("feta"), contains("Feta cheese"));
    expect(names("mango"), contains("Mango"));
    expect(names("mangoes"), contains("Mango"));
    expect(names("apples"), contains("Apple"));
    expect(names("bananas"), contains("Banana"));
    expect(names("blueberry"), contains("Blueberries"));
    expect(names("strawberry"), contains("Strawberries"));
    expect(names("grapes"), contains("Grapes"));
    expect(names("cheese"), containsAll(["Cheddar cheese", "Feta cheese"]));
  });

  test("a plural does not match a longer word that only shares the singular", () {
    expect(names("apples"), isNot(contains("Pineapple")));
    expect(names("apple"), contains("Apple"));
  });

  test("fruits and cheese stay visible on every meal filter", () {
    final mango = searchFoods("mango").first;
    final feta = searchFoods("feta").first;
    for (final meal in ["breakfast", "lunch", "dinner", "snacks"]) {
      expect(foodMatchesMeal(mango, meal), isTrue, reason: meal);
      expect(foodMatchesMeal(feta, meal), isTrue, reason: meal);
    }
    expect(foodMatchesDiet(feta, "vegan"), isFalse);
    expect(foodMatchesDiet(mango, "vegan"), isTrue);
  });
}
