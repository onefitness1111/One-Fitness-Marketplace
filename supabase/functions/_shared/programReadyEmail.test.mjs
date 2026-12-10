import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";
import { mentionsAi } from "./aiWords.mjs";
import { APP_STORE_URL } from "./chatRouting.mjs";
import { intakeFormCopy, intakeOwnerEmail } from "./clientEventAlerts.mjs";
import {
  announceBuiltProgram,
  clientFirstName,
  finishProgramSave,
  mayAnnounceProgram,
  nutritionLiveBuilt,
  programAppLink,
  programReadyMessage,
  programsToEmail,
  safeCoachTitle,
} from "./programReadyEmail.mjs";

const workout = (id, status, source = "coach", extra = {}) => ({ id, status, source, ...extra });
const nutrition = (id, status, source = "coach") => ({ id, status, source });

function message(kind = "workout", extra = {}) {
  return programReadyMessage({
    kind,
    clientName: "Alex Morgan",
    coachTitle: "Coach Chris",
    appLink: "APP_STORE_LINK",
    ...extra,
  });
}

test("a later whole new program emails, and a rebuild of the one they have does not", () => {
  assert.deepEqual(programsToEmail({
    kind: "workout",
    beforePrograms: [workout("w1", "active", "ai")],
    afterPrograms: [workout("w1", "active", "ai"), workout("w2", "active", "coach")],
  }), ["w2"]);
  assert.deepEqual(programsToEmail({
    kind: "nutrition",
    beforePrograms: [nutrition("n1", "active")],
    afterPrograms: [nutrition("n1", "active"), nutrition("n2", "active")],
  }), ["n2"]);
  assert.deepEqual(programsToEmail({
    kind: "workout",
    beforePrograms: [workout("w1", "active", "coach", { days: 3 })],
    afterPrograms: [workout("w1", "active", "coach", { days: 6 })],
  }), []);
  assert.deepEqual(programsToEmail({
    kind: "workout",
    beforePrograms: [workout("a", "active", "ai"), workout("b", "draft", "ai")],
    afterPrograms: [workout("a", "active", "ai"), workout("b", "active", "ai")],
  }), []);
});

test("one email for a new workout program and one for a new nutrition plan", () => {
  assert.deepEqual(programsToEmail({
    kind: "workout",
    beforePrograms: [],
    afterPrograms: [workout("w1", "active")],
  }), ["w1"]);
  assert.deepEqual(programsToEmail({
    kind: "nutrition",
    beforePrograms: [],
    afterPrograms: [nutrition("n1", "active")],
  }), ["n1"]);
});

test("editing the same program does not email again", () => {
  const before = [workout("w1", "active", "coach", { days: 3 })];
  const after = [workout("w1", "active", "coach", { days: 5 })];
  assert.deepEqual(programsToEmail({ kind: "workout", beforePrograms: before, afterPrograms: after }), []);
  assert.equal(mayAnnounceProgram({
    kind: "workout",
    program: workout("w1", "active"),
    siblings: [],
  }).send, true);
});

test("a draft is not emailed, including a regenerated draft", () => {
  assert.deepEqual(programsToEmail({
    kind: "workout",
    beforePrograms: [],
    afterPrograms: [workout("d1", "draft", "ai")],
  }), []);
  assert.deepEqual(programsToEmail({
    kind: "workout",
    beforePrograms: [workout("d1", "draft", "ai")],
    afterPrograms: [workout("d2", "draft", "ai")],
  }), []);
  assert.equal(mayAnnounceProgram({
    kind: "workout",
    program: workout("d2", "draft", "ai"),
    siblings: [],
  }).reason, "draft");
});

test("the first publish emails once, and a later rebuild of that program does not", () => {
  assert.deepEqual(programsToEmail({
    kind: "workout",
    beforePrograms: [workout("d1", "draft", "ai")],
    afterPrograms: [workout("d1", "active", "ai")],
  }), ["d1"]);
  assert.deepEqual(programsToEmail({
    kind: "nutrition",
    beforePrograms: [nutrition("n1", "draft", "ai")],
    afterPrograms: [nutrition("n1", "active", "ai")],
    beforeNutrition: null,
    afterNutrition: { targets: { training: { calories: "1800" } } },
  }), ["n1"]);
  assert.deepEqual(programsToEmail({
    kind: "workout",
    beforePrograms: [workout("d1", "active", "ai"), workout("d2", "draft", "ai")],
    afterPrograms: [workout("d1", "active", "ai"), workout("d2", "active", "ai")],
  }), []);
  assert.equal(mayAnnounceProgram({
    kind: "workout",
    program: workout("d2", "active", "ai"),
    siblings: [workout("d1", "active", "ai")],
  }).reason, "regeneration");
});

test("a hand-built nutrition plan emails once, and a later tweak does not", () => {
  const built = { targets: { training: { calories: "1800" }, rest: { calories: "1600" } } };
  assert.equal(nutritionLiveBuilt(null), false);
  assert.equal(nutritionLiveBuilt(built), true);
  assert.deepEqual(programsToEmail({
    kind: "nutrition",
    beforePrograms: [],
    afterPrograms: [],
    beforeNutrition: null,
    afterNutrition: built,
  }), ["live"]);
  assert.deepEqual(programsToEmail({
    kind: "nutrition",
    beforePrograms: [],
    afterPrograms: [],
    beforeNutrition: built,
    afterNutrition: { targets: { training: { calories: "1900" } } },
  }), []);
});

test("a retry of the same program does not send a second email", async () => {
  const claims = new Set();
  const sent = [];
  const mail = message("workout");
  const run = () => announceBuiltProgram({
    decision: { send: true, reason: "new", ref: "workout:w1" },
    email: "alex@client.test",
    message: mail,
    claim: async () => {
      if (claims.has("workout:w1")) return false;
      claims.add("workout:w1");
      return true;
    },
    send: async (payload) => { sent.push(payload); },
  });
  const first = await run();
  const second = await run();
  assert.equal(first.sent, true);
  assert.equal(second.sent, false);
  assert.equal(second.reason, "already-sent");
  assert.equal(sent.length, 1);
  assert.equal(sent[0].to, "alex@client.test");
});

test("a workout email and a nutrition email are separate", async () => {
  const claims = new Set();
  const subjects = [];
  const run = (ref, kind) => announceBuiltProgram({
    decision: { send: true, reason: "new", ref },
    email: "alex@client.test",
    message: message(kind),
    claim: async () => {
      if (claims.has(ref)) return false;
      claims.add(ref);
      return true;
    },
    send: async (payload) => { subjects.push(payload.subject); },
  });
  assert.equal((await run("workout:w1", "workout")).sent, true);
  assert.equal((await run("nutrition:n1", "nutrition")).sent, true);
  assert.deepEqual(subjects, [
    "Your personalized workout program is ready",
    "Your personalized nutrition plan is ready",
  ]);
});

test("an email failure does not block the save and a retry still does not send twice", async () => {
  const claims = new Set();
  let sends = 0;
  const notify = () => announceBuiltProgram({
    decision: { send: true, reason: "new", ref: "workout:w1" },
    email: "alex@client.test",
    message: message(),
    claim: async () => {
      if (claims.has("workout:w1")) return false;
      claims.add("workout:w1");
      return true;
    },
    send: async () => {
      sends += 1;
      throw new Error("mailbox down");
    },
  });
  let saved = false;
  const result = await finishProgramSave({
    save: async () => { saved = true; },
    notify,
  });
  assert.equal(saved, true);
  assert.equal(result.saved, true);
  assert.equal(result.emailed, false);
  assert.equal(result.reason, "email-failed");
  const retry = await notify();
  assert.equal(retry.sent, false);
  assert.equal(retry.reason, "already-sent");
  assert.equal(sends, 1);

  const thrown = await finishProgramSave({
    save: async () => {},
    notify: async () => { throw new Error("mailbox down"); },
  });
  assert.equal(thrown.saved, true);
  assert.equal(thrown.emailed, false);
});

test("the note uses the client's first name, the coach title, and the app link", () => {
  const mail = message("workout");
  assert.equal(mail.subject, "Your personalized workout program is ready");
  assert.match(mail.text, /^Hi Alex,/);
  assert.equal(mail.text.includes("Morgan"), false);
  assert.match(mail.text, /Come take a look — your personalized workout program has been built for you\./);
  assert.match(mail.text, /Coach Chris put this together for you\./);
  assert.match(mail.text, /Open the app to see it:/);
  assert.match(mail.html, /Open the app/);
  assert.match(mail.html, new RegExp(`href="${APP_STORE_URL.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}"`));
  assert.match(mail.html, /#D4AF37/);
  assert.match(mail.html, /#0B0B0B/);
  assert.equal(programAppLink("https://apps.apple.com/app/id1"), "https://apps.apple.com/app/id1");
  assert.equal(programAppLink("APP_STORE_LINK"), APP_STORE_URL);
  assert.equal(clientFirstName("Alex Morgan"), "Alex");
  assert.equal(safeCoachTitle("Coach Chris"), "Coach Chris");
  assert.equal(safeCoachTitle("jane.legal@gym.com"), "your coach");
  const hidden = message("nutrition", { coachTitle: "jane.legal@gym.com", clientName: "Sam Legal" });
  assert.equal(hidden.subject, "Your personalized nutrition plan is ready");
  assert.match(hidden.text, /Hi Sam,/);
  assert.equal(hidden.text.includes("Legal"), false);
  assert.equal(hidden.text.includes("@"), false);
  assert.match(hidden.text, /your coach put this together for you\./);
  assert.equal(hidden.html.includes("@"), false);
});

const BANNED = /\b(generated|generate|generating|generation|regenerated|regenerate|regenerating|automatic|automatically|auto-built|autobuilt|auto built|algorithm|algorithms)\b/i;

function assertClean(label, text) {
  assert.equal(mentionsAi(text), false, `${label} mentions AI: ${text}`);
  assert.equal(BANNED.test(text), false, `${label} has a banned word: ${text}`);
}

test("program-ready and intake notes never use banned wording", () => {
  const texts = [];
  for (const kind of ["workout", "nutrition"]) {
    const mail = message(kind);
    texts.push(mail.subject, mail.text, mail.html);
  }
  texts.push(
    "New workout plan",
    "New nutrition plan",
    "Your coach just assigned you a new workout plan. Open the app to check it out.",
    "Your coach just assigned you a new nutrition plan. Open the app to check it out.",
  );
  for (const form of ["personalTraining", "nutritional", "physical"]) {
    const copy = intakeFormCopy(form, "Sam Taylor");
    texts.push(copy.title, copy.body);
    const mail = intakeOwnerEmail({
      recipientRole: "owner",
      ownerEmail: "owner@one.test",
      clientName: "Sam Taylor",
      clientEmail: "sam@client.test",
      clientPhone: "8185550100",
      form,
      appLink: APP_STORE_URL,
    });
    texts.push(mail.subject, mail.text);
  }
  for (const text of texts) assertClean("note", text);
});

test("client copy does not say AI", () => {
  for (const kind of ["workout", "nutrition"]) {
    const mail = message(kind, { coachTitle: "AI Coach", clientName: "Ai Morgan" });
    assert.equal(mentionsAi(mail.subject), false, mail.subject);
    assert.equal(mentionsAi(mail.text), false, mail.text);
    assert.equal(mentionsAi(mail.html), false);
    assert.equal(mail.text.includes("AI"), false);
    assert.equal(mail.html.includes("AI"), false);
    assert.match(mail.text, /personalized/);
    assert.match(mail.text, /Hi there,/);
    assert.match(mail.text, /your coach put this together for you\./);
  }
});

test("the email goes only to the address passed in, which the server reads from the client", async () => {
  let to = "";
  await announceBuiltProgram({
    decision: { send: true, reason: "new", ref: "workout:w1" },
    email: "alex@client.test",
    message: message(),
    claim: async () => true,
    send: async (payload) => { to = payload.to; },
  });
  assert.equal(to, "alex@client.test");
  const skipped = await announceBuiltProgram({
    decision: { send: true, reason: "new", ref: "workout:w1" },
    email: "",
    message: message(),
    claim: async () => true,
    send: async () => { throw new Error("should not send"); },
  });
  assert.equal(skipped.reason, "no-email");
});

test("the generators stay drafts and do not send this email", () => {
  const root = new URL("../", import.meta.url);
  for (const rel of ["generate-ai-workout-program/index.ts", "generate-ai-nutrition-program/index.ts"]) {
    const src = readFileSync(new URL(rel, root), "utf8");
    assert.match(src, /status:\s*"draft"/, rel);
    assert.equal(src.includes("notify-program-ready"), false, rel);
    assert.equal(src.includes("programReadyEmail"), false, rel);
    assert.equal(src.includes("sendEmail"), false, rel);
  }
});

test("the new function emails the client on file and does not text anyone", () => {
  const src = readFileSync(new URL("../notify-program-ready/index.ts", import.meta.url), "utf8");
  assert.match(src, /member\.email/);
  assert.match(src, /member\.role !== "client"/);
  assert.match(src, /publicCoachName/);
  assert.equal(src.includes("body.to"), false);
  assert.equal(src.includes("body.email"), false);
  assert.equal(src.includes("createdBy"), false);
  assert.doesNotMatch(src, /sendSms|twilio|notifySms/i);
  assert.match(src, /client_event_alerts/);
  assert.match(src, /ignoreDuplicates:\s*true/);
});

test("saving the program does not depend on the email, and the old plan email is gone", () => {
  const repo = new URL("../../../", import.meta.url);
  const builder = readFileSync(new URL("lib/features/trainer/programs/program_builder_screen.dart", repo), "utf8");
  const fn = builder.slice(builder.indexOf("Future<String> persistBuiltProgram"), builder.indexOf("class ProgramBuilderScreen"));
  const writeAt = fn.indexOf("updateClientWorkoutProgram");
  const mailAt = fn.indexOf("notifyProgramReady");
  assert.ok(writeAt > 0 && mailAt > writeAt);
  const service = readFileSync(new URL("lib/core/supabase/supabase_service.dart", repo), "utf8");
  const helper = service.slice(service.indexOf("notifyProgramReady"), service.indexOf("notifyProgramReady") + 700);
  assert.match(helper, /catch/);
  const triggers = readFileSync(new URL("lib/core/utils/notification_triggers.dart", repo), "utf8");
  assert.equal(triggers.includes("Your new $label plan is ready"), false);
  assert.match(triggers, /sms: true/);
});
