// Sticker weight for a plate photo. Keep the conversions and the density
// table identical to lib/core/nutrition/plate_weight.dart.
//
// A blank weight is null. The photo estimate then stays the single-plate
// path. When a weight is present, foods are split by visual share times
// typical density so the grams add up to that weight.

const OZ = 28.349523125;
const LB = 453.59237;
const MAX_GRAMS = 20000;

function round1(n) {
  if (!Number.isFinite(n)) return 0;
  return Math.round(n * 10) / 10;
}

export function gramsFromWeight(amount, unit) {
  const n = typeof amount === "string" ? Number(String(amount).trim()) : Number(amount);
  if (!Number.isFinite(n) || n <= 0) return null;
  const u = String(unit ?? "oz").trim().toLowerCase();
  let grams = null;
  if (u === "oz" || u === "ounce" || u === "ounces") grams = n * OZ;
  else if (u === "lb" || u === "lbs" || u === "pound" || u === "pounds") grams = n * LB;
  else if (u === "g" || u === "gram" || u === "grams") grams = n;
  if (grams == null) return null;
  const rounded = round1(grams);
  if (rounded <= 0 || rounded > MAX_GRAMS) return null;
  return rounded;
}

/// Grams from a photo request, or null when no weight was sent.
/// Throws when a weight was sent but cannot be used.
export function plateGramsFromBody(body) {
  if (!body || typeof body !== "object") return null;
  const hasTotal = body.totalGrams != null && body.totalGrams !== "";
  const hasWeight = body.weight != null && body.weight !== "";
  if (!hasTotal && !hasWeight) return null;
  const grams = hasTotal
    ? gramsFromWeight(body.totalGrams, "g")
    : gramsFromWeight(body.weight, body.weightUnit ?? body.unit ?? "oz");
  if (grams == null) throw new Error("Enter a weight in ounces, pounds, or grams.");
  return grams;
}

const DENSITY = [
  [["salad", "lettuce", "greens", "spinach"], 0.25],
  [["vegetable", "veggie", "broccoli", "asparagus"], 0.45],
  [["fruit", "apple", "berry"], 0.55],
  [["soup", "broth"], 0.40],
  [["rice", "pasta", "noodle", "potato", "quinoa", "grain"], 1.30],
  [["chicken", "turkey", "fish", "shrimp", "tofu"], 1.65],
  [["beef", "steak", "pork"], 2.10],
  [["cheese"], 3.50],
];

export function energyDensityKcalPerGram(name) {
  const n = String(name ?? "").toLowerCase();
  const hits = [];
  for (const [keys, kcal] of DENSITY) {
    if (keys.some((key) => n.includes(key))) hits.push(kcal);
  }
  if (!hits.length) return 1.30;
  return hits.reduce((sum, kcal) => sum + kcal, 0) / hits.length;
}

function clampPer(value, max) {
  const n = Number(value);
  if (!Number.isFinite(n) || n < 0) return 0;
  return Math.min(n, max);
}

function densityOf(value) {
  const n = Number(value);
  if (!Number.isFinite(n) || n <= 0) return 1;
  return Math.min(n, 2.5);
}

/// Splits [targetGrams] across foods. [share] is visual volume (they do
/// not have to sum to 1). [density] is grams per milliliter. Heavier foods
/// get more of the weight than an equal-looking pile of something light.
/// Returns null when there is nothing to split.
export function apportionFoods(raw, targetGrams) {
  const target = round1(Number(targetGrams));
  if (!(target > 0) || target > MAX_GRAMS) return null;
  const list = Array.isArray(raw) ? raw : [];
  const foods = [];
  for (const item of list) {
    if (!item || typeof item !== "object") continue;
    const name = String(item.name ?? "").trim();
    if (!name) continue;
    const share = Number(item.share);
    foods.push({
      name: name.slice(0, 40),
      share: Number.isFinite(share) && share > 0 ? share : 0,
      density: densityOf(item.density),
      kcalPerGram: clampPer(item.kcalPerGram, 9),
      proteinPerGram: clampPer(item.proteinPerGram, 1),
      carbsPerGram: clampPer(item.carbsPerGram, 1),
      fatPerGram: clampPer(item.fatPerGram ?? item.fatsPerGram, 1),
    });
  }
  if (!foods.length) return null;
  foods.sort((a, b) => b.share - a.share);
  if (foods.length > 6) foods.length = 6;
  const shareSum = foods.reduce((sum, food) => sum + food.share, 0);
  if (shareSum <= 0) {
    for (const food of foods) food.share = 1;
  }
  const masses = foods.map((food) => food.share * food.density);
  const massSum = masses.reduce((sum, mass) => sum + mass, 0);
  if (!(massSum > 0)) return null;

  let used = 0;
  const settled = foods.map((food, index) => {
    const grams = index === foods.length - 1
      ? round1(target - used)
      : round1((target * masses[index]) / massSum);
    const portion = grams < 0 ? 0 : grams;
    used = round1(used + portion);
    return {
      name: food.name,
      grams: portion,
      calories: Math.round(portion * food.kcalPerGram),
      protein: round1(portion * food.proteinPerGram),
      carbs: round1(portion * food.carbsPerGram),
      fats: round1(portion * food.fatPerGram),
    };
  });
  const calories = settled.reduce((sum, food) => sum + food.calories, 0);
  if (calories <= 0) return null;
  const name = settled.map((food) => food.name).join(", ").slice(0, 80).replace(/,\s*$/, "").trim();
  return {
    name: name || "Plate",
    calories,
    protein: round1(settled.reduce((sum, food) => sum + food.protein, 0)),
    carbs: round1(settled.reduce((sum, food) => sum + food.carbs, 0)),
    fats: round1(settled.reduce((sum, food) => sum + food.fats, 0)),
    foods: settled,
  };
}

/// Scales one combined estimate so its calories match [targetGrams], using
/// typical density for the name. This is the phone's fallback, and the
/// function's fallback when the food list cannot be read.
export function scaleNamedPlate(plate, targetGrams) {
  const target = round1(Number(targetGrams));
  const calories = Math.max(0, Math.round(Number(plate?.calories) || 0));
  const protein = Math.max(0, Number(plate?.protein) || 0);
  const carbs = Math.max(0, Number(plate?.carbs) || 0);
  const fats = Math.max(0, Number(plate?.fats) || 0);
  if (!(target > 0)) return { calories, protein: round1(protein), carbs: round1(carbs), fats: round1(fats) };
  if (calories <= 0) return { calories: 0, protein: 0, carbs: 0, fats: 0, weightGrams: target };
  const implied = calories / energyDensityKcalPerGram(plate?.name);
  const factor = implied > 0 ? target / implied : 1;
  return {
    calories: Math.round(calories * factor),
    protein: round1(protein * factor),
    carbs: round1(carbs * factor),
    fats: round1(fats * factor),
    weightGrams: target,
  };
}
