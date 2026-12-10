// One short sentence for one exercise a coach just swapped in, renamed, or
// added. Pure helpers only: no network, no logging, no secrets.
//
// Every coach can open every live client (there is no assigned-coach gate).
// A client, a deleted account, or a staff profile is not a client they can
// write a line for.

import { mentionsAi, stripAiWords } from "./aiWords.mjs";

export function callerMayAsk(role) {
  return role === "coach" || role === "owner";
}

/// True when this exercise's cue was typed by a coach or the owner.
/// A hand-edited line, including one they cleared, is not rewritten.
export function handEditedCue(days, { dayId, exerciseId, exerciseName } = {}) {
  if (!Array.isArray(days)) return false;
  const wantDay = String(dayId ?? "").trim();
  const wantId = String(exerciseId ?? "").trim();
  const wantName = String(exerciseName ?? "").trim().toLowerCase();
  if (!wantId && !wantName) return false;
  for (const day of days) {
    if (!day || typeof day !== "object") continue;
    if (wantDay && String(day.id ?? "") !== wantDay) continue;
    const exercises = Array.isArray(day.exercises) ? day.exercises : [];
    for (const exercise of exercises) {
      if (!exercise || exercise.rationaleByCoach !== true) continue;
      const id = String(exercise.exerciseId ?? "").trim();
      const name = String(exercise.name ?? "").trim().toLowerCase();
      if (wantId && id) {
        if (id === wantId) return true;
        continue;
      }
      if (wantName && name === wantName) return true;
    }
  }
  return false;
}

export function clientAccessible(row) {
  if (!row || row.role !== "client") return false;
  if (row.deleted_at || row.banned_at) return false;
  return true;
}

/// The only name that may appear in a sentence or in coach-facing copy.
export function firstNameOnly(firstName, fullName) {
  const chosen = String(firstName ?? "").trim();
  const source = chosen || String(fullName ?? "").trim();
  if (!source) return "";
  return source.split(/\s+/).filter(Boolean)[0] ?? "";
}

export function buildRationalePrompt({ firstName, dayTitle, exerciseName, muscle, neighbors, otherDays }) {
  const first = firstNameOnly(firstName, "");
  const day = clip(dayTitle, 80) || "this day";
  const name = clip(exerciseName, 80);
  const area = clip(muscle, 40);
  const beside = (neighbors ?? []).map((n) => clip(n, 80)).filter(Boolean).slice(0, 12);
  const week = (otherDays ?? []).map((n) => clip(n, 80)).filter(Boolean).slice(0, 8);
  const lines = [
    `Day: ${day}`,
    `Exercise: ${name}${area ? ` (${area})` : ""}`,
  ];
  if (beside.length) lines.push(`Also on this day: ${beside.join(", ")}`);
  if (week.length) lines.push(`Other days in the program: ${week.join("; ")}`);
  if (first) lines.push(`If you mention the person, use only the first name ${first}.`);
  return lines.join("\n");
}

export const RATIONALE_SYSTEM = [
  "You write one short coaching sentence about why one exercise belongs in this workout day.",
  'Reply with JSON only: {"sentence":"..."}.',
  "At most 18 words. Name the exercise's job in this day.",
  "Do not give sets, reps, weight, or medical advice.",
  "Never use a last name. Never mention AI, a model, or a company.",
].join(" ");

/// The sentence a coach may see. Empty, off-topic, or name-leaking text
/// becomes nothing, which the app shows as no line.
export function coachSentence(raw, fullName) {
  let sentence = normalizeSentence(raw);
  if (!sentence || mentionsAi(sentence)) return null;
  const parts = String(fullName ?? "").trim().split(/\s+/).filter(Boolean);
  if (parts.length > 1) {
    const last = parts.slice(1).join(" ");
    const re = new RegExp(escapeRegExp(last), "ig");
    sentence = sentence.replace(re, "").replace(/\s{2,}/g, " ").replace(/\s+([,.])/g, "$1").trim();
  }
  sentence = stripAiWords(sentence).replace(/\s{2,}/g, " ").trim();
  if (sentence.length < 8) return null;
  if (sentence.length > 180) sentence = sentence.slice(0, 180).trim();
  return sentence;
}

function normalizeSentence(raw) {
  let text = String(raw ?? "").trim();
  if (!text) return "";
  text = text.replace(/^```(?:json)?\s*/i, "").replace(/```$/, "").trim();
  if (text.startsWith("{")) {
    try {
      const parsed = JSON.parse(text);
      if (parsed && typeof parsed.sentence === "string") text = parsed.sentence;
    } catch {
      // The model sometimes returns the sentence itself.
    }
  }
  text = text.replace(/^["']|["']$/g, "").replace(/\s+/g, " ").trim();
  const line = text.split("\n").map((s) => s.trim()).find(Boolean) ?? "";
  return line;
}

function clip(value, max) {
  return String(value ?? "").replace(/\s+/g, " ").trim().slice(0, max);
}

function escapeRegExp(value) {
  return value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}
