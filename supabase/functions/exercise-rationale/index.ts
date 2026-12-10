// One short sentence for one exercise a coach just swapped, renamed, or added.
// Not deployed until the owner deploys it. It writes nothing: no program,
// no draft, no notes. Gateway verify_jwt is true.
//
// Coach or owner only. A coach may ask about any live client (clients have
// no assigned coach). The sentence may use a first name and never a last name.
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  RATIONALE_SYSTEM,
  buildRationalePrompt,
  callerMayAsk,
  clientAccessible,
  coachSentence,
  firstNameOnly,
  handEditedCue,
} from "../_shared/exerciseRationale.mjs";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS, "Content-Type": "application/json" },
  });
}

function clipList(value: unknown, max: number): string[] {
  if (!Array.isArray(value)) return [];
  return value
    .map((item) => String(item ?? "").replace(/\s+/g, " ").trim().slice(0, 80))
    .filter(Boolean)
    .slice(0, max);
}

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const authed = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_ANON_KEY") ?? "",
      { global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } } },
    );
    const { data: { user }, error: userErr } = await authed.auth.getUser();
    if (userErr || !user) throw new Error("Not signed in.");

    const admin = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
    );
    const { data: caller } = await admin.from("profiles").select("role").eq("id", user.id).maybeSingle();
    if (!callerMayAsk(caller?.role)) throw new Error("Only a coach can do that.");

    const raw = await req.json();
    const body = raw && typeof raw === "object" && !Array.isArray(raw) ? raw as Record<string, unknown> : {};
    const exerciseName = String(body.exerciseName ?? "").replace(/\s+/g, " ").trim().slice(0, 80);
    if (!exerciseName) throw new Error("Name the exercise first.");
    const dayTitle = String(body.dayTitle ?? "").replace(/\s+/g, " ").trim().slice(0, 80);
    const muscle = String(body.muscle ?? "").replace(/\s+/g, " ").trim().slice(0, 40);
    const neighbors = clipList(body.neighbors, 12);
    const clientId = String(body.clientId ?? "").trim();

    let first = "";
    let fullName = "";
    let otherDays: string[] = [];
    if (clientId) {
      const { data: client } = await admin
        .from("profiles")
        .select("role, deleted_at, banned_at, first_name, name")
        .eq("id", clientId)
        .maybeSingle();
      if (!clientAccessible(client)) throw new Error("That client isn't available.");
      first = firstNameOnly(client.first_name, client.name);
      fullName = String(client.name ?? "");
      const dayId = String(body.dayId ?? "").trim();
      if (dayId) {
        const { data: record } = await admin.from("client_records").select("data").eq("profile_id", clientId).maybeSingle();
        const days = record?.data?.programDays;
        if (Array.isArray(days)) {
          if (handEditedCue(days, {
            dayId,
            exerciseId: String(body.exerciseId ?? ""),
            exerciseName,
          })) {
            return json({ sentence: null });
          }
          otherDays = days
            .filter((day: { id?: string; title?: string }) => day && day.id !== dayId && day.title)
            .map((day: { title?: string }) => String(day.title))
            .slice(0, 8);
        }
      }
    }

    const key = (Deno.env.get("ANTHROPIC_API_KEY") ?? "").trim();
    if (!key) return json({ sentence: null });
    const res = await fetch("https://api.anthropic.com/v1/messages", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-api-key": key,
        "anthropic-version": "2023-06-01",
      },
      body: JSON.stringify({
        model: "claude-opus-5",
        max_tokens: 200,
        system: RATIONALE_SYSTEM,
        messages: [{
          role: "user",
          content: buildRationalePrompt({
            firstName: first,
            dayTitle,
            exerciseName,
            muscle,
            neighbors,
            otherDays,
          }),
        }],
      }),
    });
    if (!res.ok) {
      console.error("exercise-rationale model status", res.status);
      return json({ sentence: null });
    }
    const message = await res.json();
    // deno-lint-ignore no-explicit-any
    const block = (message.content || []).find((item: any) => item.type === "text");
    const sentence = coachSentence(block?.text, fullName);
    return json({ sentence });
  } catch (e) {
    const message = e instanceof Error ? e.message : "Couldn't write that line.";
    console.error("exercise-rationale failed");
    const status = message === "Not signed in." || message === "Only a coach can do that." || message === "That client isn't available."
      ? 403
      : 400;
    return json({ error: message, sentence: null }, status);
  }
});
