// Estimates a plate from a photo, protein/carbs/fat from a food name plus
// a calorie count, or calories and macros from a food name plus ounces.
// Not live until this function is deployed again. The ounces path does
// nothing on a copy that only accepts calories.
//
// A photo may also send totalGrams (or weight + weightUnit). Until this
// copy is deployed, that field is ignored and the phone scales the
// single-plate result to the sticker weight itself. With this copy, the
// weight is split across the foods in the photo by how much of the plate
// each one covers and how dense that food usually is.
//
// The signed-in client (or the owner) can call it. Coaches are refused.
// Gateway verify_jwt is true. The phone only ever sees "Estimate".
// This response does not say how the numbers were produced.
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { scaleMacrosToCalories } from "../_shared/macroScale.mjs";
import { apportionFoods, plateGramsFromBody, scaleNamedPlate } from "../_shared/plateWeight.mjs";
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

async function estimatePhotoPlain(image: string) {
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

async function estimateWeighedPhoto(image: string, totalGrams: number) {
  const text = await askModel({
    model: "claude-opus-5",
    max_tokens: 700,
    system:
      "You look at a plate of food and list the distinct foods you can see. Reply with JSON only: " +
      "{\"foods\":[{\"name\":\"short food name\",\"share\":0.5,\"density\":1.0,\"kcalPerGram\":1.5,\"proteinPerGram\":0.2,\"carbsPerGram\":0.1,\"fatPerGram\":0.05}]}. " +
      "share is that food's fraction of the plate's volume. The shares must add up to 1. " +
      "density is typical grams per milliliter for that cooked food. Leafy vegetables and salad are light. Meat, rice, and potatoes are closer to 1. " +
      "kcalPerGram, proteinPerGram, carbsPerGram, and fatPerGram are typical for the cooked food as served. " +
      "A larger pile gets a larger share. Keep foods that sit apart as separate items. " +
      "If you are unsure, give a cautious middle estimate. No other words.",
    messages: [{
      role: "user",
      content: [
        { type: "image", source: { type: "base64", media_type: "image/jpeg", data: image } },
        { type: "text", text: `The whole plate weighs ${totalGrams} grams. List each food you can see.` },
      ],
    }],
  });
  let rows: unknown[] = [];
  try {
    const parsed = parseModelJson(text);
    if (Array.isArray(parsed.foods)) rows = parsed.foods;
  } catch {
    rows = [];
  }
  const cleaned = [];
  for (const item of rows) {
    if (!item || typeof item !== "object") continue;
    const row = item as Record<string, unknown>;
    const name = scrub(row.name, 40);
    if (!name) continue;
    cleaned.push({ ...row, name });
  }
  const settled = apportionFoods(cleaned, totalGrams);
  if (settled && settled.calories > 0) {
    return {
      ok: true,
      name: scrub(settled.name, 80) || "Plate",
      calories: Math.round(clamp(settled.calories, 4000)),
      protein: clamp(settled.protein, 300),
      carbs: clamp(settled.carbs, 400),
      fats: clamp(settled.fats, 250),
      foods: settled.foods,
      weightGrams: totalGrams,
      weightApplied: true,
      label: "Estimate",
    };
  }
  const plain = await estimatePhotoPlain(image);
  const scaled = scaleNamedPlate(plain, totalGrams);
  return {
    ok: true,
    name: plain.name,
    calories: Math.round(clamp(scaled.calories, 4000)),
    protein: clamp(scaled.protein, 300),
    carbs: clamp(scaled.carbs, 400),
    fats: clamp(scaled.fats, 250),
    weightGrams: totalGrams,
    weightApplied: true,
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
      const grams = plateGramsFromBody(body);
      if (grams == null) return json(await estimatePhotoPlain(image));
      return json(await estimateWeighedPhoto(image, grams));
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
