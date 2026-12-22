import assert from "node:assert/strict";
import test from "node:test";
import {
  budgetLine,
  fits,
  isSnackSlot,
  keepSuggestions,
  slotAllowed,
  sortByProteinFit,
  suggestionSystem,
  suggestionUser,
  wantsFullMenu,
} from "./menu.mjs";

const banned = /\b(ai|generated|automatic|automatically)\b/i;

function dish(name, calories, protein, carbs = 10, fats = 8) {
  return { name, calories, protein, carbs, fats };
}

test("breakfast, lunch, dinner, snacks, and smoothies are accepted", () => {
  for (const slot of ["breakfast", "lunch", "dinner", "snacks", "smoothies"]) {
    assert.equal(slotAllowed(slot), true);
  }
  assert.equal(slotAllowed("brunch"), false);
  assert.equal(slotAllowed(""), false);
  assert.equal(isSnackSlot("snacks"), true);
  assert.equal(isSnackSlot("smoothies"), true);
  assert.equal(isSnackSlot("lunch"), false);
});

test("positive caps keep the same limit wording", () => {
  assert.equal(
    budgetLine({ calories: 400, protein: 30, carbs: 40, fats: 12 }),
    "at or under 400 calories, at or under 30 g protein, at or under 40 g carbs, at or under 12 g fat",
  );
  assert.equal(budgetLine({}), "a normal single serving");
  assert.equal(budgetLine({ protein: 0, calories: 200 }), "at or under 200 calories, at or under 0 g protein");
});

test("over the caps is dropped and low protein stays", () => {
  const body = { calories: 500, protein: 40, carbs: 50, fats: 20 };
  assert.equal(fits(dish("Side salad", 160, 4), body), true);
  assert.equal(fits(dish("Grilled salmon", 480, 37), body), true);
  assert.equal(fits(dish("Burger combo", 800, 35), body), false);
  assert.equal(fits(dish("Protein platter", 400, 55), body), false);
  assert.equal(fits(dish("Pasta", 450, 15, 80, 8), body), false);
  assert.equal(fits(dish("Cheese plate", 450, 20, 10, 30), body), false);
  assert.equal(fits(dish("Almost", 400, 40.4), body), true);
  assert.equal(fits(dish("Empty", 0, 10), body), false);
  assert.equal(fits(dish("Chicken", 400, 30), { calories: 500 }), true);
});

test("a zero macro cap means none of that macro is left", () => {
  const body = { calories: 300, protein: 0, carbs: 40, fats: 10 };
  assert.equal(fits(dish("Chicken", 250, 20), body), false);
  assert.equal(fits(dish("Soda", 150, 0.4, 38, 0), body), true);
  assert.equal(fits(dish("Shake", 200, 2, 10, 0), body), false);
});

test("protein order puts the closest dish first and keeps the low one", () => {
  const items = [
    dish("Side salad", 160, 4),
    dish("Burger combo", 800, 35),
    dish("Turkey wrap", 420, 22),
    dish("Grilled salmon", 480, 37),
  ];
  const kept = keepSuggestions(items, { calories: 500, protein: 40, carbs: 50, fats: 20, proteinTarget: 40 });
  assert.deepEqual(kept.map((item) => item.name), ["Grilled salmon", "Turkey wrap", "Side salad"]);
});

test("the same distance prefers higher protein, then the original order", () => {
  const ordered = sortByProteinFit(
    [dish("Wrap", 400, 20), dish("Steak", 450, 40)],
    30,
  );
  assert.deepEqual(ordered.map((item) => item.name), ["Steak", "Wrap"]);

  const tied = sortByProteinFit(
    [dish("Bowl A", 400, 25), dish("Bowl B", 420, 25)],
    30,
  );
  assert.deepEqual(tied.map((item) => item.name), ["Bowl A", "Bowl B"]);
  assert.deepEqual(sortByProteinFit(tied, 0).map((item) => item.name), ["Bowl A", "Bowl B"]);
});

test("a missing protein target sorts toward the protein cap", () => {
  const kept = keepSuggestions(
    [dish("Low", 200, 8), dish("High", 300, 28)],
    { calories: 500, protein: 30 },
  );
  assert.deepEqual(kept.map((item) => item.name), ["High", "Low"]);
});

test("snack slots ask for snack-sized items, sides, or smoothies", () => {
  const place = { name: "Harbor Grill", address: "120 Market Street" };
  const body = { calories: 250, protein: 20, carbs: 30, fats: 8 };
  for (const slot of ["snacks", "smoothies"]) {
    const user = suggestionUser(place, slot, body);
    assert.match(user, /snack-sized item, a side, or a smoothie/i);
    assert.match(user, /not a full meal/i);
    assert.match(user, /at or under 250 calories/);
    assert.match(user, new RegExp(`Meal: ${slot}`));
  }
  const lunch = suggestionUser(place, "lunch", body);
  assert.match(lunch, /Meal: lunch/);
  assert.doesNotMatch(lunch, /snack-sized/);
  assert.doesNotMatch(lunch, /full meal/);

  const open = suggestionUser(place, "snacks", {});
  assert.match(open, /normal snack-sized serving/);
  assert.doesNotMatch(open, /normal single serving/);
});

test("wording a client could see does not describe how the list was made", () => {
  const place = { name: "Harbor Grill", address: "120 Market Street" };
  const slots = ["breakfast", "lunch", "dinner", "snacks", "smoothies"];
  const texts = [
    suggestionSystem(),
    suggestionSystem({ fullMenu: true }),
    "Choose breakfast, lunch, dinner, or snacks.",
    "Estimate",
    ...slots.map((slot) => suggestionUser(place, slot, { calories: 400, protein: 30, carbs: 20, fats: 10 })),
    ...slots.map((slot) => suggestionUser(place, slot, { calories: 400, protein: 30, carbs: 20, fats: 10, fullMenu: true })),
  ];
  for (const text of texts) {
    assert.equal(banned.test(text), false, text);
  }
});

test("fullMenu is off unless the phone sends true", () => {
  assert.equal(wantsFullMenu(undefined), false);
  assert.equal(wantsFullMenu({}), false);
  assert.equal(wantsFullMenu({ fullMenu: false }), false);
  assert.equal(wantsFullMenu({ fullMenu: "true" }), false);
  assert.equal(wantsFullMenu({ fullMenu: 1 }), false);
  assert.equal(wantsFullMenu({ fullMenu: true }), true);
});

test("omitted or false fullMenu still drops dishes over the caps", () => {
  const items = [
    dish("Side salad", 160, 4),
    dish("Burger combo", 800, 35),
    dish("Grilled salmon", 480, 37),
  ];
  const budget = { calories: 500, protein: 40, carbs: 50, fats: 20, proteinTarget: 40 };
  const omitted = keepSuggestions(items, budget);
  const explicit = keepSuggestions(items, { ...budget, fullMenu: false });
  assert.deepEqual(omitted.map((item) => item.name), ["Grilled salmon", "Side salad"]);
  assert.deepEqual(explicit.map((item) => item.name), omitted.map((item) => item.name));
});

test("fullMenu keeps over-budget dishes and still orders toward protein", () => {
  const items = [
    dish("Side salad", 160, 4),
    dish("Burger combo", 800, 35),
    dish("Grilled salmon", 480, 37),
    dish("Empty", 0, 10),
  ];
  const kept = keepSuggestions(items, {
    calories: 500,
    protein: 40,
    carbs: 50,
    fats: 20,
    proteinTarget: 40,
    fullMenu: true,
  });
  assert.deepEqual(kept.map((item) => item.name), ["Grilled salmon", "Burger combo", "Side salad"]);
});

test("fullMenu asks for popular items and allows going over the budget", () => {
  const place = { name: "Harbor Grill", address: "120 Market Street" };
  const body = { calories: 400, protein: 30, carbs: 20, fats: 10, fullMenu: true };
  const lunch = suggestionUser(place, "lunch", body);
  assert.match(lunch, /popular menu items/i);
  assert.match(lunch, /even if some go over that budget/);
  assert.match(lunch, /at or under 400 calories/);
  assert.doesNotMatch(lunch, /Each item must be at or under/);

  const snacks = suggestionUser(place, "snacks", body);
  assert.match(snacks, /snack-sized item, a side, or a smoothie/i);
  assert.match(snacks, /even if some go over that budget/);

  const system = suggestionSystem(body);
  assert.match(system, /including some that may go over/);
  assert.doesNotMatch(system, /Stay at or under the limits/);

  const budgetSystem = suggestionSystem({ calories: 400 });
  assert.match(budgetSystem, /Stay at or under the limits you are given/);
  const budgetLunch = suggestionUser(place, "lunch", { calories: 400, protein: 30, carbs: 20, fats: 10 });
  assert.match(budgetLunch, /Each item must be at or under 400 calories/);
});
