// One email when a workout program or a nutrition plan is first published
// for a client. Drafts, edits, and a regeneration of a program they already
// have do not qualify. The send is claimed the same way staff alerts are
// (one row, ignore a duplicate), so a retry does not send a second copy.
//
// The wording is for the client. It never says AI, and it never carries
// anyone else's contact details. A coach is named only by their coach title.

import { mentionsAi } from "./aiWords.mjs";
import { EMAIL_SIGNOFF, OWNER_DISPLAY_NAME } from "./businessName.mjs";
import { APP_STORE_URL } from "./chatRouting.mjs";
import { coachDisplayName } from "./coachName.mjs";

export const LIVE_NUTRITION_ID = "live";

const GOLD = "#D4AF37";
const INK = "#0B0B0B";

const esc = (s) =>
  String(s ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");

function published(status) {
  const s = String(status ?? "").trim().toLowerCase();
  return s === "active" || s === "live";
}

function caloriesSet(value) {
  const text = String(value ?? "").trim();
  return text !== "" && text !== "0";
}

/** True when the client's live nutrition plan has targets or meals. */
export function nutritionLiveBuilt(nutrition) {
  if (!nutrition || typeof nutrition !== "object") return false;
  const targets = nutrition.targets && typeof nutrition.targets === "object" ? nutrition.targets : null;
  if (targets) {
    if (caloriesSet(targets.calories)) return true;
    const training = targets.training && typeof targets.training === "object" ? targets.training : null;
    const rest = targets.rest && typeof targets.rest === "object" ? targets.rest : null;
    if ((training && caloriesSet(training.calories)) || (rest && caloriesSet(rest.calories))) return true;
  }
  for (const key of ["breakfast", "lunch", "dinner", "snacks", "smoothies"]) {
    if (Array.isArray(nutrition[key]) && nutrition[key].length > 0) return true;
  }
  return false;
}

export function programEmailRef(kind, programId) {
  const k = kind === "nutrition" ? "nutrition" : "workout";
  return `${k}:${String(programId ?? "").trim()}`;
}

/**
 * Whether this program should email. [siblings] are the client's other
 * programs of the same kind, as stored after the save.
 * A draft is not published. An automatic rebuild is skipped when the client
 * already has a published program from that same builder.
 */
export function mayAnnounceProgram({ kind, program, siblings }) {
  const k = kind === "nutrition" ? "nutrition" : kind === "workout" ? "workout" : "";
  if (!k) return { send: false, reason: "kind" };
  const id = String(program?.id ?? "").trim();
  if (!id) return { send: false, reason: "missing" };
  const status = String(program?.status ?? "").trim().toLowerCase();
  if (status === "draft") return { send: false, reason: "draft" };
  if (!published(status)) return { send: false, reason: "not-published" };

  if (id === LIVE_NUTRITION_ID) {
    if (k !== "nutrition") return { send: false, reason: "not-published" };
    const hadSaved = (siblings ?? []).some((s) => published(s?.status) && String(s?.id ?? "") !== id);
    if (hadSaved) return { send: false, reason: "already-published" };
    return { send: true, reason: "new", ref: programEmailRef(k, id) };
  }

  const source = String(program?.source ?? "").trim().toLowerCase();
  if (source === "ai") {
    const prior = (siblings ?? []).some((s) => {
      if (!s || String(s.id ?? "") === id) return false;
      return published(s.status) && String(s.source ?? "").trim().toLowerCase() === "ai";
    });
    if (prior) return { send: false, reason: "regeneration" };
  }
  return { send: true, reason: "new", ref: programEmailRef(k, id) };
}

/** Program ids that became published in this save, and are not an edit or a rebuild. */
export function newlyBuiltProgramIds({ kind, before, after }) {
  const prior = new Map();
  for (const program of before ?? []) {
    if (program && program.id != null) prior.set(String(program.id), program);
  }
  const ids = [];
  for (const program of after ?? []) {
    if (!program || program.id == null || !published(program.status)) continue;
    const id = String(program.id);
    const prev = prior.get(id);
    if (prev && published(prev.status)) continue;
    const siblings = (after ?? []).filter((s) => s && String(s.id) !== id);
    const decision = mayAnnounceProgram({ kind, program, siblings });
    if (decision.send) ids.push(id);
  }
  return ids;
}

/**
 * Which ids to email for one save. A nutrition plan that is published as a
 * saved program does not also email for the live copy of the same plan.
 */
export function programsToEmail({ kind, beforePrograms, afterPrograms, beforeNutrition, afterNutrition }) {
  const ids = newlyBuiltProgramIds({ kind, before: beforePrograms, after: afterPrograms });
  if (ids.length > 0) return ids;
  if (kind !== "nutrition") return ids;
  if (nutritionLiveBuilt(beforeNutrition) || !nutritionLiveBuilt(afterNutrition)) return ids;
  const hadSaved = (afterPrograms ?? []).some((p) => published(p?.status));
  return hadSaved ? ids : [LIVE_NUTRITION_ID];
}

/** The store link client emails already use. A placeholder falls back to the App Store page. */
export function programAppLink(url) {
  const text = String(url ?? "").trim();
  return /^https:\/\/\S+$/.test(text) ? text : APP_STORE_URL;
}

/** First name only. A blank, an address, or a name that says AI becomes "there". */
export function clientFirstName(name) {
  const clean = String(name ?? "").replace(/[\u0000-\u001f\u007f]/g, " ").trim().split(/\s+/)[0] || "";
  if (!clean || clean.includes("@") || clean.length > 40 || mentionsAi(clean)) return "there";
  return clean;
}

/** Coach title only. A blank, an address, or a title that says AI becomes "your coach". */
export function safeCoachTitle(coachTitle) {
  const raw = String(coachTitle ?? "").replace(/[\u0000-\u001f\u007f]/g, " ").replace(/\s+/g, " ").trim();
  if (!raw || raw.includes("@") || mentionsAi(raw)) return "your coach";
  const titled = coachDisplayName(raw);
  if (!titled || titled.includes("@") || mentionsAi(titled)) return "your coach";
  return titled.length > 40 ? `${titled.slice(0, 39).trimEnd()}…` : titled;
}

function messageBody({ kind, first, coach, link, business }) {
  const nutrition = kind === "nutrition";
  const subject = nutrition
    ? "Your personalized nutrition plan is ready"
    : "Your personalized workout program is ready";
  const what = nutrition ? "nutrition plan" : "workout program";
  const lead = `Come take a look — your personalized ${what} has been built for you.`;
  const coachLine = `${coach} put this together for you.`;
  const text = [
    `Hi ${first},`,
    "",
    lead,
    "",
    coachLine,
    "",
    "Open the app to see it:",
    link,
    "",
    EMAIL_SIGNOFF,
  ].join("\n");

  const safeBusiness = mentionsAi(business) ? OWNER_DISPLAY_NAME : (String(business || "").trim() || OWNER_DISPLAY_NAME);
  const html = `<!doctype html><html><body style="margin:0;background:#000;font-family:Helvetica,Arial,sans-serif;">
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="background:#000;padding:24px 12px;"><tr><td align="center">
  <table role="presentation" width="560" cellspacing="0" cellpadding="0" style="max-width:560px;width:100%;background:${INK};border:1px solid #2a2a2a;border-radius:14px;overflow:hidden;">
    <tr><td style="padding:22px 28px;background:#000;border-bottom:3px solid ${GOLD};">
      <div style="font-size:22px;font-weight:800;letter-spacing:3px;color:${GOLD};">ONE FITNESS</div>
      <div style="font-size:11px;letter-spacing:2px;color:#9a9a9a;margin-top:2px;">${esc(safeBusiness.toUpperCase())}</div>
    </td></tr>
    <tr><td style="padding:28px;">
      <div style="font-size:15px;color:#e0e0e0;line-height:1.55;margin:0 0 14px 0;">Hi ${esc(first)},</div>
      <div style="font-size:15px;color:#e0e0e0;line-height:1.55;margin:0 0 14px 0;">${esc(lead)}</div>
      <div style="font-size:15px;color:#e0e0e0;line-height:1.55;margin:0 0 18px 0;">${esc(coachLine)}</div>
      <a href="${esc(link)}" style="display:inline-block;background:${GOLD};color:${INK};font-weight:800;text-decoration:none;padding:14px 22px;border-radius:8px;">Open the app</a>
      <div style="font-size:13px;color:#9a9a9a;line-height:1.5;margin:16px 0 0 0;">${esc(link)}</div>
    </td></tr>
  </table>
</td></tr></table></body></html>`;
  return { subject, text, html };
}

/** Client-facing subject, text, and HTML. The first name is the only personal name from the client. */
export function programReadyMessage({ kind, clientName, appLink, coachTitle, business }) {
  const first = clientFirstName(clientName);
  const coach = safeCoachTitle(coachTitle);
  const link = programAppLink(appLink);
  const built = messageBody({ kind, first, coach, link, business });
  if (mentionsAi(built.subject) || mentionsAi(built.text) || mentionsAi(built.html)) {
    return messageBody({ kind, first: "there", coach: "your coach", link, business: OWNER_DISPLAY_NAME });
  }
  return built;
}

/**
 * Claim, then send. A claim that does not insert (a retry) sends nothing.
 * A send error is reported and does not throw, so saving the program is
 * unaffected. The claim is kept, matching the other alerts, so the retry
 * does not send a second copy.
 *
 * claim() resolves true only when this call inserted the dedupe row.
 * send({ to, subject, text, html }) may reject.
 */
export async function announceBuiltProgram({ decision, email, message, claim, send }) {
  if (!decision?.send) return { sent: false, reason: decision?.reason ?? "skip" };
  const to = String(email ?? "").trim();
  if (!to || !to.includes("@")) return { sent: false, reason: "no-email" };
  let fresh = false;
  try {
    fresh = !!(await claim());
  } catch (_e) {
    return { sent: false, reason: "claim-failed" };
  }
  if (!fresh) return { sent: false, reason: "already-sent" };
  try {
    await send({ to, subject: message.subject, text: message.text, html: message.html });
    return { sent: true, reason: "sent" };
  } catch (_e) {
    return { sent: false, reason: "email-failed" };
  }
}

/**
 * Save the program first. The note is best-effort: its failure, or a throw,
 * never undoes the save and never rejects this function.
 */
export async function finishProgramSave({ save, notify }) {
  await save();
  try {
    const result = await notify();
    return { saved: true, emailed: result?.sent === true, reason: result?.reason ?? null };
  } catch (_e) {
    return { saved: true, emailed: false, reason: "email-failed" };
  }
}
