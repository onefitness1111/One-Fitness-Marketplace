// Restaurant suggestion rules shared by the edge function.
// No network, no secrets. The phone only ever sees "Estimate".
//
// fits() matches restaurantItemFits in lib/features/client/plans/restaurant_sheet.dart.
// Over the calorie cap, or over a macro cap by more than half a gram, is dropped.
// A cap of 0 means none of that macro is left. Low protein is not a reason to drop a dish.
// fullMenu: true keeps over-budget dishes. Omitted or false keeps the old filter.

export const MEAL_SLOTS = ["breakfast", "lunch", "dinner", "snacks", "smoothies"];

export function slotAllowed(slot) {
  return MEAL_SLOTS.includes(String(slot ?? ""));
}

export function isSnackSlot(slot) {
  return slot === "snacks" || slot === "smoothies";
}

function finite(value) {
  const n = Number(value);
  return Number.isFinite(n) ? n : null;
}

/// Limits sentence for one suggestion. Positive caps keep the wording the
/// phone's function has always used. Zero means that macro is used up.
export function budgetLine(body) {
  const parts = [];
  const cal = finite(body?.calories);
  const protein = finite(body?.protein);
  const carbs = finite(body?.carbs);
  const fats = finite(body?.fats);
  if (cal != null && cal > 0) parts.push(`at or under ${Math.round(cal)} calories`);
  else if (cal === 0) parts.push("at or under 0 calories");
  if (protein != null && protein > 0) parts.push(`at or under ${protein} g protein`);
  else if (protein === 0) parts.push("at or under 0 g protein");
  if (carbs != null && carbs > 0) parts.push(`at or under ${carbs} g carbs`);
  else if (carbs === 0) parts.push("at or under 0 g carbs");
  if (fats != null && fats > 0) parts.push(`at or under ${fats} g fat`);
  else if (fats === 0) parts.push("at or under 0 g fat");
  return parts.length ? parts.join(", ") : "a normal single serving";
}

export function fits(item, body) {
  const cal = finite(body?.calories);
  const protein = finite(body?.protein);
  const carbs = finite(body?.carbs);
  const fats = finite(body?.fats);
  const calories = Number(item?.calories);
  if (!Number.isFinite(calories) || calories <= 0) return false;
  if (cal != null && cal >= 0 && calories > cal) return false;
  if (protein != null && protein >= 0 && Number(item.protein) > protein + 0.5) return false;
  if (carbs != null && carbs >= 0 && Number(item.carbs) > carbs + 0.5) return false;
  if (fats != null && fats >= 0 && Number(item.fats) > fats + 0.5) return false;
  return true;
}

/// Closest to the meal's protein target first. Same distance prefers the
/// higher protein, then the original order. A missing target leaves the
/// order alone. Nothing is removed here.
export function sortByProteinFit(items, proteinTarget) {
  const target = Number(proteinTarget);
  const list = Array.isArray(items) ? items : [];
  if (!Number.isFinite(target) || target <= 0) return list.slice();
  return list
    .map((item, index) => ({ item, index }))
    .sort((a, b) => {
      const da = Math.abs(Number(a.item.protein) - target);
      const db = Math.abs(Number(b.item.protein) - target);
      if (da !== db) return da - db;
      const protein = Number(b.item.protein) - Number(a.item.protein);
      if (protein !== 0) return protein;
      return a.index - b.index;
    })
    .map((row) => row.item);
}

/// True only when the phone asked for the broader menu. Omitted, false,
/// or any other value keeps the budget filter older builds already use.
export function wantsFullMenu(body) {
  return body?.fullMenu === true;
}

/// Drop dishes over the caps, keep the first six that fit, then order those
/// by protein fit. The six-item cap is the same one as before and does not
/// prefer high protein. [body.proteinTarget] is the meal's protein grams.
/// The protein cap in [body.protein] is only a filter. Lower-protein dishes
/// that fit stay in the list and sort to the bottom.
///
/// When [body.fullMenu] is true, over-budget dishes stay. Empty names and
/// servings with no calories are still dropped.
export function keepSuggestions(items, body) {
  const fullMenu = wantsFullMenu(body);
  const kept = (Array.isArray(items) ? items : [])
    .filter((item) => {
      if (!item || !item.name) return false;
      if (fullMenu) {
        const calories = Number(item.calories);
        return Number.isFinite(calories) && calories > 0;
      }
      return fits(item, body);
    })
    .slice(0, 6);
  const target = finite(body?.proteinTarget);
  const cap = finite(body?.protein);
  const sortTarget = target != null && target > 0 ? target : cap;
  return sortByProteinFit(kept, sortTarget);
}

export function suggestionSystem(body) {
  if (wantsFullMenu(body)) {
    return "You suggest representative popular dishes from a restaurant's menu for one meal. Reply with JSON only: " +
      "{\"items\":[{\"name\":\"\",\"calories\":0,\"protein\":0,\"carbs\":0,\"fats\":0}]}. " +
      "calories is a whole number for one typical serving. protein, carbs, and fats are grams. " +
      "Include well-known items this restaurant serves for that meal, including some that may go over the calorie or macro numbers you are given. Give 4 to 6 items. " +
      "It is fine if some are lower in protein than others. No other words.";
  }
  return "You suggest dishes from a restaurant's menu for one meal. Reply with JSON only: " +
    "{\"items\":[{\"name\":\"\",\"calories\":0,\"protein\":0,\"carbs\":0,\"fats\":0}]}. " +
    "calories is a whole number for one typical serving. protein, carbs, and fats are grams. " +
    "Stay at or under the limits you are given. Give 4 to 6 items. " +
    "It is fine if some are lower in protein than others. No other words.";
}

export function suggestionUser(place, slot, body) {
  const name = String(place?.name ?? "");
  const address = String(place?.address ?? "");
  const where = address ? `, ${address}` : "";
  const limits = budgetLine(body);
  if (wantsFullMenu(body)) {
    const budgetNote = limits === "a normal single serving"
      ? ""
      : ` The meal budget is ${limits}. Include popular items even if some go over that budget.`;
    if (isSnackSlot(slot)) {
      return `Restaurant: ${name}${where}\nMeal: ${slot}\n` +
        "Each item must be a snack-sized item, a side, or a smoothie this restaurant serves, " +
        `not a full meal.${budgetNote}`;
    }
    return `Restaurant: ${name}${where}\nMeal: ${slot}\n` +
      "Suggest representative popular menu items this restaurant serves for that meal." +
      budgetNote;
  }
  if (isSnackSlot(slot)) {
    const serving = limits === "a normal single serving" ? "a normal snack-sized serving" : limits;
    return `Restaurant: ${name}${where}\nMeal: ${slot}\n` +
      "Each item must be a snack-sized item, a side, or a smoothie this restaurant serves, " +
      `not a full meal, and ${serving}.`;
  }
  return `Restaurant: ${name}${where}\nMeal: ${slot}\nEach item must be ${limits}.`;
}
