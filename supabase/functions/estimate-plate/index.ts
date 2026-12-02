// Estimates a plate from a photo, protein/carbs/fat from a food name plus
// a calorie count, or calories and macros from a food name plus ounces.
// Not live until this function is deployed again. The ounces path does
// nothing on a copy that only accepts calories.
//
// The signed-in client (or the owner) can call it. Coaches are refused.
// Gateway verify_jwt is true. The phone only ever sees "Estimate".
// This response does not say how the numbers were produced.
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { scaleMacrosToCalories } from "../_shared/macroScale.mjs";
import {
  CORS_HEADERS,
  askModel,
  clamp,
  json,
  parseModelJson,
  requireClientOrOwner,
  safeError,
  scrub,
} from "../_shared/estimateAuth.ts";

function imageData(body: Record<string, unknown>): string {
  let image = String(body.image ?? "").trim();
  const comma = image.indexOf(",");
  if (image.startsWith("data:") && comma > 0) image = image.slice(comma + 1);
  return image.replace(/\s/g, "");
}

async function estimatePhoto(image: string) {
  const text = await askModel({
    model: "claude-opus-5",
    max_tokens: 400,
    system:
      "You estimate a plate of food. Reply with JSON only: " +
      "{\"name\":\"short food name\",\"calories\":0,\"protein\":0,\"carbs\":0,\"fats\":0}. " +
      "Numbers are for the whole plate in the photo. calories is a whole number. " +
      "protein, carbs, and fats are grams. If you are unsure, give a cautious middle estimate. " +
      "No other words.",
    messages: [{
      role: "user",
      content: [
        { type: "image", source: { type: "base64", media_type: "image/jpeg", data: image } },
        { type: "text", text: "Estimate this plate." },
      ],
    }],
  });
  const parsed = parseModelJson(text);
  const name = scrub(parsed.name, 60) || "Plate";
  return {
    ok: true,
    name,
    calories: Math.round(clamp(parsed.calories, 4000)),
    protein: clamp(parsed.protein, 300),
    carbs: clamp(parsed.carbs, 400),
    fats: clamp(parsed.fats, 250),
    label: "Estimate",
  };
}

async function estimateNamedFood(body: Record<string, unknown>) {
  const name = scrub(body.name, 80);
  const calories = Number(body.calories);
  if (!name || !Number.isFinite(calories) || calories < 0 || calories > 20000) {
    throw new Error("Type a food name and the calories.");
  }
  const cal = Math.round(calories);
  if (cal === 0) {
    return { ok: true, name, calories: 0, protein: 0, carbs: 0, fats: 0, label: "Estimate" };
  }
  const text = await askModel({
    model: "claude-opus-5",
    max_tokens: 200,
    system:
      "You estimate protein, carbs, and fat for one food. Reply with JSON only: " +
      "{\"protein\":0,\"carbs\":0,\"fats\":0}. " +
      "The calorie count is already chosen and must not be changed. " +
      "protein, carbs, and fats are grams for that many calories. " +
      "4*protein + 4*carbs + 9*fats should be close to the calorie count. " +
      "If you are unsure, give a cautious middle estimate. No other words.",
    messages: [{
      role: "user",
      content: `Food: ${name}\nCalories: ${cal}`,
    }],
  });
  const parsed = parseModelJson(text);
  const scaled = scaleMacrosToCalories(
    clamp(parsed.protein, 2000),
    clamp(parsed.carbs, 2000),
    clamp(parsed.fats, 2000),
    cal,
  );
  if (!scaled) throw new Error("Couldn't make an estimate. Try again.");
  return {
    ok: true,
    name,
    calories: cal,
    protein: scaled.protein,
    carbs: scaled.carbs,
    fats: scaled.fats,
    label: "Estimate",
  };
}

const AMOUNT_UNITS = new Set(["oz", "g", "whole", "cup", "tbsp", "tsp", "slice"]);

async function estimateByAmount(body: Record<string, unknown>) {
  const name = scrub(body.name, 80);
  const unit = scrub(body.unit ?? (body.ounces != null ? "oz" : ""), 12).toLowerCase();
  const quantity = Number(body.quantity ?? body.ounces);
  if (!name || !AMOUNT_UNITS.has(unit) || !Number.isFinite(quantity) || quantity <= 0 || quantity > 5000) {
    throw new Error("Type a food name, an amount, and a unit.");
  }
  const text = await askModel({
    model: "claude-opus-5",
    max_tokens: 240,
    system:
      "You estimate calories and macros for one ingredient at a given amount. Reply with JSON only: " +
      "{\"calories\":0,\"protein\":0,\"carbs\":0,\"fats\":0,\"fiber\":0}. " +
      "Numbers are for that amount and unit. calories is a whole number. " +
      "protein, carbs, fats, and fiber are grams. " +
      "4*protein + 4*carbs + 9*fats should be close to calories. " +
      "fiber is dietary fiber and is not added on top of calories. " +
      "If you are unsure, give a cautious middle estimate. No other words.",
    messages: [{
      role: "user",
      content: `Food: ${name}\nAmount: ${quantity} ${unit}`,
    }],
  });
  const parsed = parseModelJson(text);
  const protein = clamp(parsed.protein, 2000);
  const carbs = clamp(parsed.carbs, 2000);
  const fats = clamp(parsed.fats, 2000);
  const fiber = clamp(parsed.fiber, 200);
  let calories = Math.round(clamp(parsed.calories, 20000));
  const fromMacros = 4 * protein + 4 * carbs + 9 * fats;
  if (calories <= 0 && fromMacros > 0) calories = Math.round(fromMacros);
  const scaled = scaleMacrosToCalories(protein, carbs, fats, calories);
  if (!scaled) throw new Error("Couldn't make an estimate. Try again.");
  return {
    ok: true,
    name,
    quantity,
    unit,
    calories,
    protein: scaled.protein,
    carbs: scaled.carbs,
    fats: scaled.fats,
    fiber,
    label: "Estimate",
  };
}

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS_HEADERS });
  try {
    await requireClientOrOwner(req);
    const raw = await req.json();
    const body = raw && typeof raw === "object" && !Array.isArray(raw)
      ? raw as Record<string, unknown>
      : {};
    const image = imageData(body);
    if (image.length > 0) {
      if (image.length < 100 || image.length > 1_800_000) {
        throw new Error("That photo couldn't be read. Try another one.");
      }
      return json(await estimatePhoto(image));
    }
    const hasAmount = (body.quantity != null && body.quantity !== "")
      || (body.unit != null && body.unit !== "")
      || (body.ounces != null && body.ounces !== "" && body.calories == null);
    if (hasAmount) return json(await estimateByAmount(body));
    return json(await estimateNamedFood(body));
  } catch (e) {
    const message = e instanceof Error ? e.message : "Couldn't make an estimate. Try again.";
    return json({ ok: false, error: safeError(message, "Couldn't make an estimate. Try again.") }, 400);
  }
});
