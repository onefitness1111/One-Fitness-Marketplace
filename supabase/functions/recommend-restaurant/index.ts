// Looks up a restaurant by the name it has on Google Maps, then suggests
// items for that meal (breakfast, lunch, dinner, snacks, or smoothies)
// that fit the calorie and macro budget the phone sends.
// Snack slots ask for snack-sized items, sides, and smoothies.
// Dishes over the caps are dropped. The rest are ordered by how close
// they land to the meal's protein target. Lower protein stays in the list.
// Not deployed until this function is deployed. Snacks stay unavailable
// on the phone until that happens.
//
// Needs the secret GOOGLE_MAPS_API_KEY (Places API, Text Search). Menu
// numbers also use the existing ANTHROPIC_API_KEY. Neither key is written
// in this file.
//
// The signed-in client (or the owner) can call it. Coaches are refused.
// The phone only ever sees "Estimate".
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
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
import {
  keepSuggestions,
  slotAllowed,
  suggestionSystem,
  suggestionUser,
} from "./menu.mjs";

type Place = { id: string; name: string; address: string };

async function searchPlaces(query: string): Promise<Place[]> {
  const key = (Deno.env.get("GOOGLE_MAPS_API_KEY") ?? "").trim();
  if (!key) {
    throw new Error("Restaurant search isn't set up yet.");
  }
  const res = await fetch("https://places.googleapis.com/v1/places:searchText", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "X-Goog-Api-Key": key,
      "X-Goog-FieldMask": "places.id,places.displayName,places.formattedAddress",
    },
    body: JSON.stringify({
      textQuery: query,
      includedType: "restaurant",
      pageSize: 5,
    }),
  });
  if (!res.ok) {
    console.error("places status", res.status);
    throw new Error("Couldn't search restaurants. Try again.");
  }
  const data = await res.json();
  const places = Array.isArray(data.places) ? data.places : [];
  return places.map((p: { id?: string; displayName?: { text?: string }; formattedAddress?: string }) => ({
    id: String(p.id ?? ""),
    name: scrub(p.displayName?.text, 80),
    address: scrub(p.formattedAddress, 120),
  })).filter((p: Place) => p.name);
}

async function suggestItems(place: Place, slot: string, body: Record<string, unknown>) {
  const text = await askModel({
    model: "claude-opus-5",
    max_tokens: 900,
    system: suggestionSystem(),
    messages: [{ role: "user", content: suggestionUser(place, slot, body) }],
  });
  const parsed = parseModelJson(text);
  const raw = Array.isArray(parsed.items) ? parsed.items : [];
  const cleaned = raw.map((item) => {
    const row = item as Record<string, unknown>;
    return {
      name: scrub(row.name, 70),
      calories: Math.round(clamp(row.calories, 2500)),
      protein: clamp(row.protein, 250),
      carbs: clamp(row.carbs, 300),
      fats: clamp(row.fats, 200),
      label: "Estimate",
    };
  });
  return keepSuggestions(cleaned, body);
}

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS_HEADERS });
  try {
    await requireClientOrOwner(req);
    const body = await req.json() as Record<string, unknown>;
    const slot = String(body.slot ?? "");
    if (!slotAllowed(slot)) throw new Error("Choose breakfast, lunch, dinner, or snacks.");

    const named = scrub(body.placeName, 80);
    if (named) {
      const place: Place = {
        // An id is passed back as is. Stripping letters could change it.
        id: String(body.placeId ?? "").trim().slice(0, 120),
        name: named,
        address: scrub(body.address, 120),
      };
      const items = await suggestItems(place, slot, body);
      return json({ ok: true, places: [place], picked: place, items });
    }

    const query = scrub(body.query, 80);
    if (query.length < 2) throw new Error("Type the restaurant's name.");
    const places = await searchPlaces(query);
    if (places.length === 0) {
      return json({ ok: true, places: [], items: [] });
    }
    if (places.length > 1) {
      return json({ ok: true, places, items: [] });
    }
    const items = await suggestItems(places[0], slot, body);
    return json({ ok: true, places, picked: places[0], items });
  } catch (e) {
    const message = e instanceof Error ? e.message : "Couldn't search right now.";
    return json({ ok: false, error: safeError(message, "Couldn't search right now.") }, 400);
  }
});
