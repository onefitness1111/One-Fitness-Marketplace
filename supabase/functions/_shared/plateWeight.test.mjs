import assert from "node:assert/strict";
import test from "node:test";
import { apportionFoods, gramsFromWeight, plateGramsFromBody, scaleNamedPlate } from "./plateWeight.mjs";

test("ounces, pounds, and grams convert, and a blank weight does not", () => {
  assert.equal(gramsFromWeight(8, "oz"), 226.8);
  assert.equal(gramsFromWeight(1, "lb"), 453.6);
  assert.equal(gramsFromWeight(100, "g"), 100);
  assert.equal(gramsFromWeight(8, "OZ"), 226.8);
  assert.equal(gramsFromWeight("", "oz"), null);
  assert.equal(gramsFromWeight(0, "oz"), null);
  assert.equal(gramsFromWeight(-2, "g"), null);
  assert.equal(gramsFromWeight("nope", "g"), null);
  assert.equal(gramsFromWeight(10000, "oz"), null);
});

test("a photo body without a weight stays empty, and a bad weight is refused", () => {
  assert.equal(plateGramsFromBody({}), null);
  assert.equal(plateGramsFromBody({ image: "abc" }), null);
  assert.equal(plateGramsFromBody({ totalGrams: 226.8 }), 226.8);
  assert.equal(plateGramsFromBody({ weight: 8, weightUnit: "oz" }), 226.8);
  assert.equal(plateGramsFromBody({ weight: 8 }), 226.8);
  assert.throws(() => plateGramsFromBody({ totalGrams: 0 }), /ounces, pounds, or grams/);
  assert.throws(() => plateGramsFromBody({ weight: "nope" }), /ounces, pounds, or grams/);
});

test("equal volume gives the denser food more of the weight, and the grams add up", () => {
  const plate = apportionFoods([
    { name: "Chicken", share: 0.5, density: 1.05, kcalPerGram: 1.65, proteinPerGram: 0.31, carbsPerGram: 0, fatPerGram: 0.04 },
    { name: "Salad", share: 0.5, density: 0.25, kcalPerGram: 0.25, proteinPerGram: 0.02, carbsPerGram: 0.03, fatPerGram: 0.01 },
  ], 226.8);
  assert.ok(plate);
  const grams = plate.foods.reduce((sum, food) => sum + food.grams, 0);
  assert.equal(Math.round(grams * 10) / 10, 226.8);
  const chicken = plate.foods.find((food) => food.name === "Chicken");
  const salad = plate.foods.find((food) => food.name === "Salad");
  assert.ok(chicken.grams > salad.grams);
  assert.ok(chicken.grams > 226.8 / 2);
  assert.ok(chicken.calories > salad.calories);
  assert.equal(plate.calories, chicken.calories + salad.calories);
});

test("a named plate scales to the sticker weight by typical density", () => {
  const scaled = scaleNamedPlate({ name: "Chicken", calories: 165, protein: 31, carbs: 0, fats: 3.6 }, 200);
  assert.equal(scaled.calories, 330);
  assert.equal(scaled.protein, 62);
  assert.equal(scaled.fats, 7.2);
  assert.equal(scaled.weightGrams, 200);
});

test("no foods means the split cannot be made", () => {
  assert.equal(apportionFoods([], 200), null);
  assert.equal(apportionFoods([{ name: "Air", share: 1, density: 1, kcalPerGram: 0 }], 200), null);
});
