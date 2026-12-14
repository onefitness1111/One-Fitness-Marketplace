// Proposed replacement. Not deployed until you deploy this function.
// Only the owner can start generation. A second build for the same client
// is refused, and success is returned only after the draft is read back.
// The draft itself is unchanged.
// Drafts a client's first workout program with Claude once both intake
// forms (Personal Training + Physical Assessment) are complete. Called
// fire-and-forget from IntakeArea.jsx's saveAssessment the moment the
// second of the two completes. The result is NEVER visible to the client
// directly — it's written into client_records.data.savedPrograms as
// { source: "ai", status: "draft" }, which trg_prevent_client_ai_draft_self_approve
// (schema_phase19_ai_draft_lock.sql) stops a client from ever flipping to
// "active" themselves, and which every existing client-facing program view
// already filters out (they all read `.filter(p => p.status === "active")").
// A coach/owner must review it in ProgramsPanel and hit "Approve & Assign"
// before a client ever sees it.
// Calls the Messages API via raw HTTP rather than @anthropic-ai/sdk — the
// SDK (and its zod dependency) pull in a Node stream shim through esm.sh
// that Supabase's edge bundler can't resolve at deploy time ("failed to
// load 'https://deno.land/std@0.177.1/node/stream/promises.ts'"). Raw HTTP
// has zero external deps beyond supabase-js (already proven to deploy
// cleanly via every other function in this project) and is itself an
// officially documented way to call structured outputs — see "Raw Schema"
// in the Claude API docs: output_config.format guarantees the first
// content block is type:"text" containing valid JSON matching the schema.
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  activeDaysLine,
  committedDayCount,
  exercisesForRepCheck,
  focusNamed,
  formatSlotBrief,
  membershipNote,
  planPromotion,
  planSuggestedSlots,
  resolveCommittedDays,
  slotsInOrder,
} from "./suggested_days.mjs";
import { deriveClientGoal, formatClientGoal, repMismatchWarning, repsFromModel } from "./goal_reps.mjs";
import { workoutProgramSystemPrompt } from "./system_prompt.mjs";
import { buildAttachmentBlocks } from "../_shared/intakeAttachments.ts";
import { intakeForAi } from "../_shared/currentIntake.mjs";
import { claimProgramBuild, releaseProgramBuild, saveProgramDraft } from "../_shared/programBuild.mjs";

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

function uid() {
  return Math.random().toString(36).slice(2, 10);
}
function stamp() {
  return new Date().toLocaleString("en-US", { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" });
}

function activeProgram(programs: any[]) {
  return (programs || []).find((p) => p && p.status === "active" && Array.isArray(p.programDays) && p.programDays.length) || null;
}

function promoteStoredDay(day: any) {
  const next = { ...day, kind: "committed" };
  delete next.rationale;
  delete next.suggestionType;
  delete next.minutes;
  delete next.effort;
  delete next.priority;
  delete next.startHere;
  delete next.countsTowardFive;
  return next;
}

function stampSlots(days: any[], slots: any[]) {
  return days.slice(0, slots.length).map((day, index) => {
    const slot = slots[index];
    return {
      ...day,
      kind: "suggested",
      suggestionType: slot.type,
      minutes: slot.minutes,
      effort: slot.effort,
      priority: slot.priority,
      startHere: !!slot.startHere,
      countsTowardFive: slot.countsTowardFive !== false,
      title: day.title && day.title !== "Day" ? day.title : slot.titleHint,
    };
  });
}

// Mirrors ProgramBuilder.jsx's exercise-row shape (addExercise, line ~45) —
// exerciseId is the only field Claude must get right; everything else is a
// free-text prescription value the coach can edit after the fact.
const PROGRAM_SCHEMA = {
  type: "object",
  properties: {
    programNote: {
      type: "string",
      description: "Optional. ONLY include this when the intake named no focus muscles and the stated training days/week genuinely couldn't support training every major muscle group at least 2x/week, so you prioritized the muscle groups most relevant to the client's primary goal — briefly explain that tradeoff in 1-2 sentences. Omit this field entirely when a focus was given (other muscles are once a week on purpose) and whenever no such tradeoff was needed.",
    },
    days: {
      type: "array",
      description: "The committed training days (matching the client's stated weekly availability) followed by the suggested active days, in that order.",
      items: {
        type: "object",
        properties: {
          title: { type: "string" },
          kind: {
            type: "string",
            enum: ["committed", "suggested"],
            description: "'committed' for a gym day the client signed up for. 'suggested' for an extra day from the slot list. Produce exactly the counts in the user message.",
          },
          rationale: {
            type: "string",
            description: "Required on a suggested day, omitted on a committed one. One short sentence to the client about why this day helps their goal. Never mention AI, a program builder, or software. A useful shape is 'An extra gym day moves you toward your goal faster.'",
          },
          suggestionType: {
            type: "string",
            enum: ["lift", "practice_lift", "zone2", "intervals", "walk", "mobility", "recovery_walk"],
            description: "On a suggested day, copy the slot type exactly. Omit on a committed day.",
          },
          minutes: {
            type: "integer",
            description: "On a suggested day, copy the slot length in minutes. Omit on a committed day.",
          },
          effort: {
            type: "string",
            enum: ["easy", "steady", "hard"],
            description: "On a suggested day, copy the slot effort. Easy means full sentences, steady means a few words at a time, hard means only a few words. Omit on a committed day.",
          },
          exercises: {
            type: "array",
            description: "On a COMMITTED day: a full 60-minute session, typically 5-8 different exercises. On a SUGGESTED lift or practice_lift: a gym session that fits the slot's minutes, using the CLIENT GOAL rep range. On a zone2, intervals, walk, or mobility slot: usually one exercise timed to the slot's minutes. Never invent an exerciseId. If the catalog has no mobility or steps item, use an existing cardio exercise.",
            items: {
              type: "object",
              properties: {
                exerciseId: { type: "string", description: "Must be an id from the supplied exercise catalog — never invent one. Must be a DIFFERENT id from every other exercise in this same day — never repeat one." },
                sets: { type: "string", description: "A single plain integer only, e.g. '3'. Never a range ('3-4'), never units or words." },
                reps: { type: "string", description: "A single plain integer only, e.g. '10'. Never a range ('8-10'), never units or words like 'reps' or 'to failure'." },
                time: { type: "string", description: "A single plain number immediately followed by exactly one unit letter: 's' for seconds or 'm' for minutes — e.g. '30s' for a 30-second plank hold, '45s' for a sprint interval, '5m' for a 5-minute steady-state cardio piece. Never a range, never a space, never any other unit." },
                distance: { type: "string", description: "A single plain integer only, e.g. '400'. Never a range or units." },
                rest: { type: "string", description: "A single plain number immediately followed by exactly one unit letter: 's' for seconds or 'm' for minutes — e.g. '60s' for a 60-second rest between accessory sets, '90s' or '2m' for a heavier compound set. NEVER more than 2 minutes ('2m') — 2 minutes is the hard maximum for any rest interval, no exceptions. Never a range, never a space, never any other unit." },
                notes: { type: "string" },
                laterality: { type: "string", enum: ["bilateral", "unilateral", "alternating"] },
                supersetGroup: { type: "string", description: "Optional. Give two or more CONSECUTIVE exercises in this same day the exact same supersetGroup label (e.g. 'A') to pair them as a superset/triset. Omit for a standalone exercise." },
              },
              required: ["exerciseId"],
              additionalProperties: false,
            },
          },
        },
        required: ["title", "exercises", "kind"],
        additionalProperties: false,
      },
    },
  },
  required: ["days"],
  additionalProperties: false,
};

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS_HEADERS });

  let clientId = "";
  let buildToken: string | null = null;
  let admin: ReturnType<typeof createClient> | null = null;

  try {
    const body = await req.json();
    clientId = body.clientId;
    const forceRegenerate = body.forceRegenerate;
    const mode = body.mode === "resize" || body.mode === "suggestions" ? body.mode : "full";
    if (!clientId) throw new Error("clientId is required");

    const authedClient = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_ANON_KEY") ?? "",
      { global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } } },
    );
    const { data: { user }, error: userErr } = await authedClient.auth.getUser();
    if (userErr || !user) throw new Error("Not signed in.");

    admin = createClient(Deno.env.get("SUPABASE_URL") ?? "", Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "");
    const db = admin;
    const { data: callerProfile } = await admin.from("profiles").select("role").eq("id", user.id).maybeSingle();
    // Only the owner may start a draft. Coaches can still review and approve
    // one that already exists; a client cannot generate one.
    if (callerProfile?.role !== "owner") {
      throw new Error("Only the owner can generate a program.");
    }

    const { data: clientProfile } = await admin.from("profiles").select("name").eq("id", clientId).maybeSingle();
    const clientName = clientProfile?.name || "Client";

    const { data: recordRow } = await admin.from("client_records").select("data").eq("profile_id", clientId).maybeSingle();
    const record = recordRow?.data || {};
    const intake = await intakeForAi(admin, clientId, record);
    const hasTraining = !!intake.personalTraining?.completed;
    const hasPhysical = !!intake.physical?.completed;
    // Personalized Training Intake alone gates generation — Physical
    // Assessment is never required, it's only folded into the prompt below
    // as extra context when it happens to already be done.
    if (!hasTraining) {
      return new Response(JSON.stringify({ ok: false, reason: "intakes-incomplete" }), { headers: { ...CORS_HEADERS, "Content-Type": "application/json" } });
    }

    const savedPrograms = record.savedPrograms || [];
    const hasWorkoutProgram = savedPrograms.some((p: any) => p.type === "workout");
    // A resize or a suggestions refresh edits a program that already exists.
    // A first draft still refuses to overwrite one unless the owner asks.
    if (mode === "full" && hasWorkoutProgram && !forceRegenerate) {
      return new Response(JSON.stringify({ ok: false, reason: "program-exists" }), { headers: { ...CORS_HEADERS, "Content-Type": "application/json" } });
    }

    const { data: exerciseRows } = await admin.from("exercises").select("id, data");
    const exerciseMap = new Map<string, any>();
    (exerciseRows || []).forEach((row: any) => exerciseMap.set(row.id, row.data || {}));
    const catalog = Array.from(exerciseMap.entries()).map(([id, ex]) => ({
      id, name: ex.name, primaryMuscle: ex.primaryMuscle, movementPattern: ex.movementPattern,
      equipmentIds: ex.equipmentIds, unilateral: !!ex.unilateral,
    }));
    const trainingAnswers = (hasTraining ? intake.personalTraining.answers : null) || {};
    const clientGoal = deriveClientGoal(trainingAnswers);
    const clientGoalText = formatClientGoal(clientGoal);
    const { data: clientRow } = await admin.from("clients").select("membership_plan_id").eq("profile_id", clientId).maybeSingle();
    let planKind: string | null = null;
    let maxSessions: number | null = null;
    if (clientRow?.membership_plan_id) {
      const { data: planRow } = await admin.from("membership_plans").select("data").eq("id", clientRow.membership_plan_id).maybeSingle();
      const planData = planRow?.data || {};
      planKind = planData.kind ?? null;
      maxSessions = planData.maxSessions ?? null;
    }
    const resolved = resolveCommittedDays(trainingAnswers.daysPerWeek, planKind, maxSessions);
    const active = activeProgram(savedPrograms);
    const currentCommitted = active ? (active.programDays || []).filter((d: any) => d?.kind !== "suggested").length : 0;
    // Suggestions-only keeps the program's committed days. A new draft and an
    // upgrade use the higher of the intake and the membership.
    const committedDays = mode === "suggestions" && currentCommitted > 0
      ? Math.min(6, currentCommitted)
      : resolved.committed;
    const requestedDays = Number(String(trainingAnswers.daysPerWeek ?? "").match(/\d+/)?.[0] ?? NaN);
    const restDayNote = Number.isFinite(requestedDays) && committedDayCount(trainingAnswers.daysPerWeek) < requestedDays
      ? `The intake asked for ${requestedDays} training days a week. Committed days stay at ${committedDayCount(trainingAnswers.daysPerWeek)} or the membership, because every week keeps at least one full rest day.`
      : null;
    const slotPlan = planSuggestedSlots(trainingAnswers, committedDays);
    const orderedSlots = slotsInOrder(slotPlan);
    const namedFocus = focusNamed(trainingAnswers);
    const promotion = mode === "resize" && active
      ? planPromotion(active.programDays, resolved.committed, namedFocus)
      : null;

    if (mode === "resize") {
      if (!active) {
        return new Response(JSON.stringify({ ok: false, reason: "program-missing" }), { headers: { ...CORS_HEADERS, "Content-Type": "application/json" } });
      }
      if (resolved.committed <= currentCommitted) {
        return new Response(JSON.stringify({ ok: false, reason: "not-an-upgrade" }), { headers: { ...CORS_HEADERS, "Content-Type": "application/json" } });
      }
    }
    if (mode === "suggestions" && !active) {
      return new Response(JSON.stringify({ ok: false, reason: "program-missing" }), { headers: { ...CORS_HEADERS, "Content-Type": "application/json" } });
    }

    const token = await claimProgramBuild(db, clientId, "training");
    if (!token) {
      return new Response(JSON.stringify({ ok: false, reason: "already-building" }), { headers: { ...CORS_HEADERS, "Content-Type": "application/json" } });
    }
    buildToken = token;

    // A first program always needs the model, even when a safety stop means
    // there are no suggested slots. The other modes call it only for days
    // that cannot be copied from the program the client already has.
    const needsModel = mode === "full"
      || (mode === "suggestions" && orderedSlots.length > 0)
      || (mode === "resize" && (promotion?.generateCount ?? 0) > 0);
    if (needsModel) {
      if (!catalog.length) throw new Error("No exercises in the catalog yet — add some before drafting a program.");
      // A full committed day needs at least 5 distinct exercises to draw from.
      if (catalog.length < 5 && mode !== "suggestions") {
        throw new Error(`Only ${catalog.length} exercise(s) in the catalog — add at least 5 (ideally 15-20+ across different muscle groups) in the Exercises tab before drafting a program, so a full non-repeating session is actually possible.`);
      }
    }

    async function writeDraft(entry: any) {
      const saved = await saveProgramDraft(db, clientId, "training", entry);
      if (!saved) throw new Error("The program didn't save. Please try again.");
      return new Response(JSON.stringify({ ok: true, programId: entry.id, repGoalWarning: entry.repGoalWarning ?? null }), { headers: { ...CORS_HEADERS, "Content-Type": "application/json" } });
    }

    function draftEntry(programDays: any[], programNote: string | null, repGoalWarning: string | null) {
      const committedCount = programDays.filter((d) => d.kind !== "suggested").length;
      const suggestedCount = programDays.filter((d) => d.kind === "suggested" && d.countsTowardFive !== false).length;
      return {
        id: uid(),
        name: `${clientName} - (${committedCount}) per week`,
        type: "workout", status: "draft", source: "ai",
        createdAt: stamp(), createdBy: "AI", modifiedAt: stamp(),
        assignedClientId: clientId, assignedClientName: clientName,
        programDays, programNote, repGoalWarning,
        stepsNote: slotPlan.steps?.text ?? null,
        goalPhrase: slotPlan.goalPhrase ?? null,
        suggestionsHidden: slotPlan.hardStop === true,
        suggestedNote: [
          activeDaysLine(committedCount, suggestedCount),
          restDayNote,
          membershipNote(resolved),
          ...slotPlan.reasons,
        ].filter(Boolean).join(" ") || null,
      };
    }

    // No model call when every new committed day is a suggestion we can
    // promote, or when a safety stop means there are no suggestion slots.
    if (!needsModel) {
      if (mode === "resize" && promotion) {
        const drop = new Set(promotion.dropIds);
        const promote = new Set(promotion.promoteIds);
        const programDays = [];
        for (const day of active.programDays) {
          if (drop.has(day.id)) continue;
          programDays.push(promote.has(day.id) ? promoteStoredDay(day) : day);
        }
        return await writeDraft(draftEntry(programDays, active.programNote ?? null, active.repGoalWarning ?? null));
      }
      const kept = (active?.programDays || []).filter((d: any) => d?.kind !== "suggested");
      return await writeDraft(draftEntry(kept, active?.programNote ?? null, null));
    }

    const existingTitles = (active?.programDays || [])
      .filter((d: any) => d?.kind !== "suggested")
      .map((d: any) => d.title)
      .filter(Boolean);
    const dayInstruction = mode === "suggestions"
      ? `SUGGESTED DAYS ONLY. Do not return committed days.\nProduce exactly ${orderedSlots.length} suggested days.\n${formatSlotBrief(slotPlan)}\n`
      : mode === "resize"
      ? `ADD COMMITTED DAYS ONLY. Write exactly ${promotion?.generateCount ?? 0} new committed gym days. Do not return days that already exist, and do not return suggested days.\n` +
        (namedFocus
          ? `Focus muscles were named: ${String(trainingAnswers.improve)}. Only those muscles are trained twice across the whole week, including the days below. Every other muscle stays at one session.\n`
          : `No focus muscles were named. Every major muscle group stays at least twice across the whole week.\n`) +
        `Existing committed day titles:\n${existingTitles.map((title: string) => `  - ${title}`).join("\n")}\n`
      : `DAY COUNTS FOR THIS CLIENT (already decided — produce exactly these):\n` +
        `  Committed days: ${committedDays}\n` +
        `  Suggested days: ${orderedSlots.length}\n` +
        (orderedSlots.length === 0
          ? "  Produce NO suggested days at all for this client. Return only the committed days.\n"
          : `${formatSlotBrief(slotPlan)}\n`) +
        (slotPlan.reasons.length
          ? `  Why (context only — do not restate it, and never mention software):\n${slotPlan.reasons.map((r: string) => `    - ${r}`).join("\n")}\n`
          : "");

    // Whatever the client attached to either questionnaire, read as native
    // content blocks — so Claude sees the actual bloodwork or physio letter
    // rather than a note that one exists. Never throws: a file that has gone
    // missing costs that attachment, not the whole draft.
    const attachments = await buildAttachmentBlocks(admin, record, ["personalTraining", "nutritional"]);
    if (attachments.skipped.length) {
      console.warn(`attachments skipped: ${attachments.skipped.join("; ")}`);
    }

    const anthropicRes = await fetch("https://api.anthropic.com/v1/messages", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        // Trimmed: a key pasted into `supabase secrets set` with a trailing
        // space or newline is stored verbatim and rejected as invalid, which
        // looks identical to a revoked key.
        "x-api-key": (Deno.env.get("ANTHROPIC_API_KEY") ?? "").trim(),
        "anthropic-version": "2023-06-01",
      },
      body: JSON.stringify({
        model: "claude-opus-5",
        max_tokens: 12000,
        thinking: { type: "adaptive" },
        system: workoutProgramSystemPrompt({ hasTraining, hasPhysical }),
        messages: [{
          role: "user",
          // Documents and images lead the message and the framing text comes
          // last, which is the order the API docs call for.
          content: [
            ...attachments.blocks,
            { type: "text", text:
            (attachments.included.length
              ? `The client attached these files to their intake: ${attachments.included.join(", ")}. They are included above — read them and let them shape the program. Where a document contradicts a questionnaire answer, trust the document and note why in the relevant day's notes.\n\n`
              : "") +
            `${dayInstruction}\n` +
            `${clientGoalText}\n\n` +
            (hasTraining
              ? `Personal Training Intake answers:\n${JSON.stringify(intake.personalTraining.answers || {}, null, 2)}\n\n`
              : "Personal Training Intake: not completed yet — not available.\n\n") +
            (hasPhysical
              ? `Physical Assessment (coach-conducted):\n${JSON.stringify({
                  scores: intake.physical.scores, observations: intake.physical.observations, notes: intake.physical.notes,
                  painScreen: intake.physical.painScreen, overall: intake.physical.overall,
                  programmingFlags: intake.physical.programmingFlags, coachSummary: intake.physical.coachSummary,
                }, null, 2)}\n\n`
              : "Physical Assessment: not completed yet — not available.\n\n") +
            `Exercise catalog (only use these ids):\n${JSON.stringify(catalog)}` },
          ],
        }],
        output_config: { format: { type: "json_schema", schema: PROGRAM_SCHEMA } },
      }),
    });
    if (!anthropicRes.ok) {
      const errBody = await anthropicRes.text();
      // Same reasoning as generate-ai-nutrition-program: a raw JSON error
      // object in a dialog tells a coach nothing they can act on.
      console.error(`anthropic ${anthropicRes.status}: ${errBody}`);
      if (anthropicRes.status === 401 || anthropicRes.status === 403) {
        throw new Error(
          "AI drafting isn't set up right now — the Anthropic API key is missing or no longer valid. " +
          "Ask your administrator to update ANTHROPIC_API_KEY.",
        );
      }
      if (anthropicRes.status === 429) {
        throw new Error("The AI service is busy right now. Wait a minute and try again.");
      }
      if (errBody.includes("credit_balance_too_low")) {
        throw new Error("The Anthropic account is out of credit. Ask your administrator to top it up.");
      }
      throw new Error(`Couldn't draft this program (${anthropicRes.status}). Please try again.`);
    }
    const message = await anthropicRes.json();
    if (message.stop_reason === "refusal") throw new Error("Claude declined to draft this program.");
    const textBlock = (message.content || []).find((b: any) => b.type === "text");
    if (!textBlock) throw new Error("Claude returned no draft content.");
    const parsed = JSON.parse(textBlock.text);

    // Only CONSECUTIVE exercises sharing the same non-empty supersetGroup label
    // become a real superset — mirrors ProgramBuilder.jsx's own coupleWithNext,
    // which only ever pairs an exercise with the next one in the list. A run of
    // 3+ matching labels in a row correctly becomes one shared supersetId
    // (a triset), same as chaining "Couple with next" twice by hand would.
    function assignSupersets(exercises: any[]) {
      return exercises.map((ex, i) => {
        const group = ex._supersetGroup;
        if (!group) return ex;
        const prevMatches = i > 0 && exercises[i - 1]._supersetGroup === group;
        const nextMatches = i < exercises.length - 1 && exercises[i + 1]._supersetGroup === group;
        if (!prevMatches && !nextMatches) return ex; // a lone exercise claiming a group of one isn't a real superset
        const supersetId = prevMatches ? exercises[i - 1]._supersetId : uid();
        exercises[i]._supersetId = supersetId; // so the NEXT iteration's prevMatches check can inherit it too (3+ in a row)
        return { ...ex, supersetId };
      }).map(({ _supersetGroup, _supersetId, ...rest }: any) => rest);
    }

    // Belt-and-suspenders for the "single plain number, no ranges/units"
    // rule — the prompt asks for this, but output_config.format can't
    // structurally enforce a string pattern here any more than it could
    // enforce array length (see the minItems failure above), so guarantee
    // it in code: keep only the first run of digits found ("8-10" -> "8",
    // "60s" -> "60", "to failure" -> ""), never a range or trailing units.
    function sanitizeNumericField(value: any): string {
      if (value == null) return "";
      const match = String(value).match(/\d+/);
      return match ? match[0] : "";
    }
    // A range such as "15-30" must not quietly become 15. Keep one whole
    // number — the midpoint — and log it. A number that was already a single
    // count is unchanged. The goal check below does not rewrite reps either.
    function sanitizeRepsField(value: any, exerciseId: string): string {
      const parsed = repsFromModel(value);
      if (parsed.ranged) {
        console.warn(`rep range ${JSON.stringify(String(value ?? ""))} for ${exerciseId || "an exercise"} collapsed to midpoint ${parsed.reps}`);
      }
      return parsed.reps;
    }
    // 'time' and 'rest' keep their unit letter (unlike every other numeric
    // field) so '30s' and '5m' stay distinguishable — grabs the digits plus
    // whatever s/m letter immediately follows them ("45 sec" -> "45s",
    // "5min" -> "5m"); defaults to seconds if Claude left the letter off
    // entirely.
    function sanitizeDurationField(value: any): string {
      if (value == null) return "";
      const match = String(value).match(/(\d+)\s*([smSM])/);
      if (match) return `${match[1]}${match[2].toLowerCase()}`;
      const numOnly = String(value).match(/\d+/);
      return numOnly ? `${numOnly[0]}s` : "";
    }
    // Belt-and-suspenders for the 2-minute rest cap (AI Workout Programming
    // spec, requirement 3) — the prompt asks for this, but nothing about
    // output_config.format can structurally enforce a numeric ceiling on a
    // string field, so clamp it here too: anything over 120s gets capped
    // down to exactly '2m' rather than trusting Claude followed the rule.
    function clampRestField(value: any): string {
      const sanitized = sanitizeDurationField(value);
      if (!sanitized) return sanitized;
      const match = sanitized.match(/^(\d+)([sm])$/);
      if (!match) return sanitized;
      const seconds = match[2] === "m" ? Number(match[1]) * 60 : Number(match[1]);
      return seconds > 120 ? "2m" : sanitized;
    }

    const programDays = (parsed.days || []).map((day: any) => {
      const seenExerciseIds = new Set<string>();
      const kind = day.kind === "suggested" ? "suggested" : "committed";
      return {
        id: uid(),
        title: day.title || "Day",
        kind,
        // Only a suggested day carries one, and only if Claude wrote it —
        // an empty string here would render as a blank line on the card.
        rationale: kind === "suggested" && typeof day.rationale === "string" && day.rationale.trim()
          ? day.rationale.trim()
          : null,
        exercises: assignSupersets(
          (day.exercises || [])
            .filter((ex: any) => {
              // Valid catalog id, and never the same exercise twice in one
              // day — drop the repeat rather than error, so a mostly-good
              // response still saves; if that leaves too few exercises,
              // the minimum-exercises check below catches it instead.
              if (!exerciseMap.has(ex.exerciseId) || seenExerciseIds.has(ex.exerciseId)) return false;
              seenExerciseIds.add(ex.exerciseId);
              return true;
            })
            .map((ex: any) => {
              const real = exerciseMap.get(ex.exerciseId);
              return {
                id: uid(), exerciseId: ex.exerciseId, name: real.name, group: real.primaryMuscle || null,
                sets: sanitizeNumericField(ex.sets), reps: sanitizeRepsField(ex.reps, ex.exerciseId),
                // No weight suggestions, ever — AI Workout Programming spec,
                // requirement 2. Every client starts at 0 lbs; the coach
                // sets loading live during the session.
                weight: "", time: sanitizeDurationField(ex.time),
                distance: sanitizeNumericField(ex.distance), rest: clampRestField(ex.rest),
                notes: ex.notes || "", supersetId: null, laterality: ex.laterality || "bilateral",
                _supersetGroup: ex.supersetGroup || null,
              };
            })
        ),
      };
    });
    if (!programDays.some((d: any) => d.exercises.length)) throw new Error("The draft didn't reference any exercises in the catalog.");

    // Slot type, minutes and effort are the code's decision. Stamp them on
    // in order so a drifted answer cannot change the ladder.
    const programNote = typeof parsed.programNote === "string" && parsed.programNote.trim() ? parsed.programNote.trim() : null;
    let orderedDays: any[];
    if (mode === "suggestions") {
      const fresh = stampSlots(programDays, orderedSlots).filter((d: any) => d.exercises.length > 0);
      const kept = (active?.programDays || []).filter((d: any) => d?.kind !== "suggested");
      orderedDays = [...kept, ...fresh.slice(0, orderedSlots.length)];
    } else if (mode === "resize" && promotion && active) {
      const generated = programDays.filter((d: any) => d.kind !== "suggested");
      if (generated.length < promotion.generateCount) {
        throw new Error(`The draft added ${generated.length} committed day(s). This upgrade needs ${promotion.generateCount}. Try again.`);
      }
      const thinGenerated = generated.find((d: any) => d.exercises.length < 3);
      if (thinGenerated) {
        throw new Error(`A new committed day ("${thinGenerated.title}") had only ${thinGenerated.exercises.length} exercise(s). Try again.`);
      }
      const drop = new Set(promotion.dropIds);
      const promote = new Set(promotion.promoteIds);
      const keptCommitted = [];
      const keptSuggested = [];
      for (const day of active.programDays) {
        if (drop.has(day.id)) continue;
        const next = promote.has(day.id) ? promoteStoredDay(day) : day;
        if (next.kind === "suggested") keptSuggested.push(next);
        else keptCommitted.push(next);
      }
      orderedDays = [...keptCommitted, ...generated.slice(0, promotion.generateCount), ...keptSuggested];
    } else {
      const committed = programDays.filter((d: any) => d.kind === "committed");
      const suggested = programDays.filter((d: any) => d.kind === "suggested");
      if (suggested.length > orderedSlots.length) {
        console.warn(`dropped ${suggested.length - orderedSlots.length} suggested day(s) over the slot list`);
      }
      const stamped = stampSlots(suggested, orderedSlots).filter((d: any) => d.exercises.length > 0);
      if (committed.length !== committedDays) {
        throw new Error(`The draft had ${committed.length} committed day(s). This client needs ${committedDays}. Try again.`);
      }
      const thinDay = committed.find((d: any) => d.exercises.length < 3);
      if (thinDay) throw new Error(`A committed day ("${thinDay.title}") had only ${thinDay.exercises.length} exercise(s). Try again.`);
      orderedDays = [...committed, ...stamped];
    }

    // Lift slots only. A walk or a mobility drill with its own reps is not a mismatch.
    const repGoalWarning = repMismatchWarning(clientGoal, exercisesForRepCheck(orderedDays));
    if (repGoalWarning) console.warn(repGoalWarning);

    return await writeDraft(draftEntry(orderedDays, programNote, repGoalWarning));
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    console.error("generate-ai-workout-program failed:", message);
    return new Response(JSON.stringify({ error: message }), { status: 400, headers: { ...CORS_HEADERS, "Content-Type": "application/json" } });
  } finally {
    if (admin && buildToken) await releaseProgramBuild(admin, clientId, buildToken);
  }
});
