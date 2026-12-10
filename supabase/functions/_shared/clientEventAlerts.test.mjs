import assert from "node:assert/strict";
import test from "node:test";
import {
  sameCoachName,
  CLIENT_ALERTS_PER_HOUR,
  buildAlert,
  callerTargetAllowed,
  classifyClientPush,
  billingFromRecords,
  cardSummaryLine,
  deliverOneRecipient,
  formatSignupTime,
  formatWhen,
  intakeFormCopy,
  intakeFormKey,
  intakeOwnerEmail,
  isRecent,
  safeName,
  signupOwnerEmail,
} from "./clientEventAlerts.mjs";

const NOW = Date.parse("2026-11-22T18:00:00Z");
const ago = (min) => new Date(NOW - min * 60_000).toISOString();
const C = "client-1", COACH = "coach-1", OWNER = "owner-1";

test("the titles the 1.1.2 app sends map to events", () => {
  const k = (title, profileId = COACH) => classifyClientPush({ callerId: C, profileId, title }).kind;
  assert.equal(k("New booking"), "booking");
  assert.equal(k("Late cancel"), "cancel");
  assert.equal(k("Early cancel"), "cancel");
  assert.equal(k("New client", OWNER), "signup");
  assert.equal(k("Measurement logged", OWNER), "measurement");
  assert.equal(k("New nutrition program needed", OWNER), "intake");
  assert.equal(k("New training program needed", OWNER), "intake");
  assert.equal(k("Exercise swap"), "swap");
  assert.equal(classifyClientPush({ callerId: C, profileId: OWNER, title: "New nutrition program needed" }).intakeKind, "nutrition");
});

test("a client's notice to themself is a no-op, whatever the title", () => {
  for (const t of ["Welcome", "Measurement saved", "Booking confirmed", "anything"]) {
    assert.equal(classifyClientPush({ callerId: C, profileId: C, title: t }).kind, "self");
  }
});

test("unknown titles and blank ids are refused", () => {
  for (const t of ["Free money", "new booking", "", "New booking!", "exercise swap"]) {
    assert.equal(classifyClientPush({ callerId: C, profileId: COACH, title: t }).kind, null);
  }
  assert.equal(classifyClientPush({ callerId: "", profileId: COACH, title: "New booking" }).kind, null);
  assert.equal(classifyClientPush({ callerId: C, profileId: " ", title: "New booking" }).kind, null);
});

test("formatWhen matches the app wording", () => {
  assert.equal(formatWhen("2026-11-24", 600), "Tue, Nov 24 at 10:00 AM");
  assert.equal(formatWhen("2026-11-24", 750), "Tue, Nov 24 at 12:30 PM");
  assert.equal(formatWhen("2026-11-22", 0), "Sun, Nov 22 at 12:00 AM");
});

test("safeName is one short line and never blank", () => {
  assert.equal(safeName(""), "A client");
  assert.equal(safeName(null), "A client");
  assert.equal(safeName("Sam\nTaylor"), "Sam Taylor");
  assert.ok(safeName("x".repeat(200)).length <= 60);
});

test("isRecent", () => {
  assert.ok(isRecent(ago(1), NOW, 15));
  assert.ok(!isRecent(ago(16), NOW, 15));
  assert.ok(!isRecent(new Date(NOW + 5 * 60_000).toISOString(), NOW, 15));
  assert.ok(!isRecent("garbage", NOW, 15));
});

test("booking alert goes to the session's coach with server words only", () => {
  const a = buildAlert({ kind: "booking" }, {
    nowMs: NOW, clientName: "Sam",
    booking: { id: "b1", trainer_id: COACH, date: "2026-11-24", slot_min: 600, created_at: ago(2) },
  });
  assert.deepEqual(a.recipients, [COACH]);
  assert.equal(a.title, "New booking");
  assert.equal(a.body, "Sam booked Tue, Nov 24 at 10:00 AM.");
  assert.equal(a.ref, "booking:b1");
  assert.ok(callerTargetAllowed(a, COACH));
  assert.ok(!callerTargetAllowed(a, "someone-else"));
});

test("no recent booking, no alert", () => {
  assert.equal(buildAlert({ kind: "booking" }, { nowMs: NOW, booking: null }), null);
  assert.equal(buildAlert({ kind: "booking" }, {
    nowMs: NOW, booking: { id: "b1", trainer_id: COACH, date: "2026-11-24", slot_min: 600, created_at: ago(60) },
  }), null);
});

test("cancel alert takes late/early from the server record, not the app title", () => {
  const facts = (status) => ({
    nowMs: NOW,
    cancel: { booking_id: "b2", trainer_id: COACH, date: "2026-11-24", slot_min: 420, status, cancelled_at: ago(1) },
  });
  assert.equal(buildAlert({ kind: "cancel" }, facts("late-cancel")).title, "Late cancel");
  assert.equal(buildAlert({ kind: "cancel" }, facts("early-cancel")).title, "Early cancel");
  assert.equal(buildAlert({ kind: "cancel" }, facts("early-cancel")).body, "A client cancelled Tue, Nov 24 at 7:00 AM.");
  assert.equal(buildAlert({ kind: "cancel" }, { nowMs: NOW, cancel: { ...facts("x").cancel, cancelled_at: ago(30) } }), null);
});

test("sign-up alert goes to owners only, and only for a new account", () => {
  const a = buildAlert({ kind: "signup" }, { nowMs: NOW, clientName: "Sam", owners: [OWNER, OWNER], profileCreatedAt: ago(3), clientId: C });
  assert.deepEqual(a.recipients, [OWNER]);
  assert.equal(a.body, "Sam signed up.");
  assert.equal(a.ref, `signup:${C}`);
  assert.equal(buildAlert({ kind: "signup" }, { nowMs: NOW, owners: [OWNER], profileCreatedAt: ago(60 * 48), clientId: C }), null);
  assert.equal(buildAlert({ kind: "signup" }, { nowMs: NOW, owners: [], profileCreatedAt: ago(1), clientId: C }), null);
  assert.equal(buildAlert({ kind: "signup" }, { nowMs: NOW, owners: [OWNER], profileCreatedAt: ago(1) }), null);
});

test("the signup push stays a name only, even when contact details are nearby", () => {
  const a = buildAlert({ kind: "signup" }, {
    nowMs: NOW, clientName: "Sam", owners: [OWNER], profileCreatedAt: ago(3), clientId: C,
    clientEmail: "sam@client.test", clientPhone: "555-0100",
  });
  assert.equal(a.title, "New client");
  assert.equal(a.body, "Sam signed up.");
  const packed = JSON.stringify(a);
  assert.equal(packed.includes("sam@client.test"), false);
  assert.equal(packed.includes("555-0100"), false);
});

const SIGNED_UP = "2026-11-22T18:00:00.000Z";
const signupClient = {
  clientId: C,
  clientName: "Sam Taylor",
  clientEmail: "sam@client.test",
  clientPhone: "(310) 555-0100",
  signedUpAt: SIGNED_UP,
  city: "Burbank",
  state: "CA",
};

test("signup time is Pacific, with the zone name and the zone id", () => {
  assert.equal(formatSignupTime(SIGNED_UP), "Sun, Nov 22, 2026 at 10:00 AM PST (America/Los_Angeles)");
  assert.equal(formatSignupTime("2026-07-15T17:00:00.000Z"), "Wed, Jul 15, 2026 at 10:00 AM PDT (America/Los_Angeles)");
  assert.equal(formatSignupTime("not-a-time"), "Unknown time (America/Los_Angeles)");
});

test("each owner gets one signup email with the client's details", async () => {
  const owners = [
    { id: OWNER, role: "owner", email: "owner@one.test" },
    { id: "owner-2", role: "owner", email: "second@one.test" },
  ];
  const seen = new Set();
  const emails = [];
  const pushes = [];
  const send = (list) => deliverSignup(list, signupClient, { seen, emails, pushes });
  await send(owners);
  await send(owners); // the app calls send-push once per owner; the second claim sends nothing
  assert.deepEqual(pushes, [OWNER, "owner-2"]);
  assert.equal(emails.length, 2);
  assert.deepEqual(emails.map((e) => e.to).sort(), ["owner@one.test", "second@one.test"]);
  for (const mail of emails) {
    assert.equal(mail.subject, "New client signup: Sam Taylor");
    assert.match(mail.text, /Name: Sam Taylor/);
    assert.match(mail.text, /Email: sam@client.test/);
    assert.match(mail.text, /Phone: \(310\) 555-0100/);
    assert.match(mail.text, /City: Burbank/);
    assert.match(mail.text, /State: CA/);
    assert.match(mail.text, /❌ No billing info yet/);
    assert.match(mail.text, /Signed up: Sun, Nov 22, 2026 at 10:00 AM PST \(America\/Los_Angeles\)/);
    assert.equal(/\bAI\b/i.test(`${mail.subject}\n${mail.text}`), false);
    assert.equal(/assigned coach|primary_trainer/i.test(mail.text), false);
  }
});

test("a second client is a new signup, and a retry of the first is not", async () => {
  const seen = new Set();
  const emails = [];
  const pushes = [];
  const ada = { ...signupClient, clientId: "client-a", clientName: "Ada", clientEmail: "ada@client.test" };
  const bea = { ...signupClient, clientId: "client-b", clientName: "Bea", clientEmail: "bea@client.test" };
  const owners = [{ id: OWNER, role: "owner", email: "owner@one.test" }];
  await deliverSignup(owners, ada, { seen, emails, pushes });
  await deliverSignup(owners, ada, { seen, emails, pushes });
  await deliverSignup(owners, bea, { seen, emails, pushes });
  assert.deepEqual(emails.map((e) => e.subject), ["New client signup: Ada", "New client signup: Bea"]);
  assert.deepEqual(pushes, [OWNER, OWNER]);
  assert.match(emails[0].text, /Email: ada@client.test/);
  assert.match(emails[1].text, /Email: bea@client.test/);
});

test("a missing phone is left off the signup email, and the email still goes out", async () => {
  for (const clientPhone of ["", "   ", null, undefined]) {
    const mail = signupOwnerEmail({
      recipientRole: "owner",
      ownerEmail: "owner@one.test",
      ...signupClient,
      clientPhone,
    });
    assert.equal(mail.subject, "New client signup: Sam Taylor");
    assert.match(mail.text, /Email: sam@client.test/);
    assert.equal(mail.text.includes("Phone:"), false);
    assert.equal(mail.text.includes("undefined"), false);
    assert.equal(mail.text.includes("null"), false);
  }
  const emails = [];
  await deliverOneRecipient({
    claim: async () => true,
    alertKind: "signup",
    recipientRole: "owner",
    ownerEmail: "owner@one.test",
    client: { ...signupClient, clientPhone: "" },
    push: async () => {},
    sendEmail: async (to, subject, text) => { emails.push({ to, subject, text }); },
  });
  assert.equal(emails.length, 1);
  assert.equal(emails[0].text.includes("Phone:"), false);
});

test("a signup email failure still sends the push", async () => {
  let pushed = 0;
  const result = await deliverOneRecipient({
    claim: async () => true,
    alertKind: "signup",
    recipientRole: "owner",
    ownerEmail: "owner@one.test",
    client: signupClient,
    push: async () => { pushed += 1; },
    sendEmail: async () => { throw new Error("mailbox unavailable"); },
  });
  assert.equal(pushed, 1);
  assert.equal(result.pushed, true);
  assert.equal(result.emailed, false);
});

test("coaches, clients, and other alert kinds never get the signup email", async () => {
  const client = signupClient;
  const emails = [];
  const sendEmail = async (to, subject, text) => { emails.push({ to, subject, text }); };
  for (const role of ["coach", "client", "studio", "owner-assistant", ""]) {
    const result = await deliverOneRecipient({
      claim: async () => true,
      alertKind: "signup",
      recipientRole: role,
      ownerEmail: "not-an-owner@one.test",
      client,
      push: async () => {},
      sendEmail,
    });
    assert.equal(result.emailed, false, role);
    assert.equal(result.pushed, true, role);
  }
  for (const kind of ["booking", "cancel", "measurement", "swap"]) {
    const result = await deliverOneRecipient({
      claim: async () => true,
      alertKind: kind,
      recipientRole: "owner",
      ownerEmail: "owner@one.test",
      client,
      push: async () => {},
      sendEmail,
    });
    assert.equal(result.emailed, false, kind);
  }
  assert.equal(emails.length, 0);
  assert.equal(signupOwnerEmail({
    recipientRole: "coach",
    ownerEmail: "coach@one.test",
    ...client,
    billing: billingFromRecords({
      billingAddress: { line1: "123 Main St", city: "Burbank", state: "CA", postal_code: "91502" },
      card: { brand: "visa", last4: "4242", expMonth: 8, expYear: 2028 },
    }),
  }), null);
  assert.equal(signupOwnerEmail({ recipientRole: "owner", ownerEmail: "  ", ...client }), null);
});

test("city and state are included when present and left off when missing", () => {
  const both = signupOwnerEmail({
    recipientRole: "owner", ownerEmail: "owner@one.test", ...signupClient, city: "Burbank", state: "CA",
  });
  assert.match(both.text, /City: Burbank/);
  assert.match(both.text, /State: CA/);
  const cityOnly = signupOwnerEmail({
    recipientRole: "owner", ownerEmail: "owner@one.test", ...signupClient, city: "Burbank", state: "  ",
  });
  assert.match(cityOnly.text, /City: Burbank/);
  assert.equal(cityOnly.text.includes("State:"), false);
  const neither = signupOwnerEmail({
    recipientRole: "owner", ownerEmail: "owner@one.test", ...signupClient, city: "", state: null,
  });
  assert.equal(neither.text.includes("City:"), false);
  assert.equal(neither.text.includes("State:"), false);
  assert.match(neither.text, /Email: sam@client.test/);
});

test("billing on file shows the address and a card summary, nothing more", () => {
  const billing = billingFromRecords({
    billingAddress: { line1: "123 Main St", line2: "Apt 4", city: "Burbank", state: "CA", postal_code: "91502", country: "US" },
    card: { brand: "visa", last4: "4242", expMonth: 8, expYear: 2028, number: "4242424242424242", cvc: "123" },
  });
  const mail = signupOwnerEmail({
    recipientRole: "owner", ownerEmail: "owner@one.test", ...signupClient, billing,
  });
  assert.match(mail.text, /✅ Billing info on file/);
  assert.match(mail.text, /Billing address: 123 Main St, Apt 4, Burbank, CA 91502/);
  assert.match(mail.text, /Card: Visa •••• 4242, exp 08\/28/);
  assert.equal(mail.text.includes("4242424242424242"), false);
  assert.equal(/\bcvc\b/i.test(mail.text), false);
  assert.equal(mail.text.includes("❌"), false);
  assert.equal(cardSummaryLine({ brand: "mastercard", last4: "4242424242424242", expMonth: 1, expYear: 2030 }), "");
  const fromCard = billingFromRecords({
    cardAddress: { city: "Glendale", state: "CA", postal_code: "91201" },
    card: { brand: "amex", last4: "0005", expMonth: 12, expYear: 27 },
  });
  const cardMail = signupOwnerEmail({
    recipientRole: "owner", ownerEmail: "owner@one.test", ...signupClient, city: "", state: "", billing: fromCard,
  });
  assert.match(cardMail.text, /Card: Amex •••• 0005, exp 12\/27/);
  assert.match(cardMail.text, /Billing address: Glendale, CA 91201/);
  assert.equal(cardMail.text.includes("City:"), false);
});

test("no billing info shows only the not-yet line", () => {
  const billing = billingFromRecords({
    billingAddress: { line1: "", city: "Burbank", state: "CA" },
    card: null,
  });
  assert.equal(billing.status, "none");
  const mail = signupOwnerEmail({
    recipientRole: "owner", ownerEmail: "owner@one.test", ...signupClient, billing,
  });
  assert.match(mail.text, /❌ No billing info yet/);
  assert.equal(mail.text.includes("Billing address:"), false);
  assert.equal(mail.text.includes("Card:"), false);
  assert.equal(mail.text.includes("✅"), false);
  const bankOnly = billingFromRecords({ bankOnFile: true });
  assert.equal(bankOnly.status, "on_file");
  assert.equal(bankOnly.card, null);
  const bankMail = signupOwnerEmail({
    recipientRole: "owner", ownerEmail: "owner@one.test", ...signupClient, billing: bankOnly,
  });
  assert.match(bankMail.text, /✅ Billing info on file/);
  assert.equal(bankMail.text.includes("6789"), false);
  assert.equal(bankMail.text.includes("Card:"), false);
});

test("a billing lookup failure still sends the email and does not claim there is no billing", async () => {
  let pushed = 0;
  const emails = [];
  const result = await deliverOneRecipient({
    claim: async () => true,
    alertKind: "signup",
    recipientRole: "owner",
    ownerEmail: "owner@one.test",
    client: { ...signupClient, billing: { status: "unavailable" } },
    push: async () => { pushed += 1; },
    sendEmail: async (to, subject, text) => { emails.push({ to, subject, text }); },
  });
  assert.equal(result.pushed, true);
  assert.equal(result.emailed, true);
  assert.equal(pushed, 1);
  assert.equal(emails.length, 1);
  assert.match(emails[0].text, /Billing status unavailable/);
  assert.match(emails[0].text, /City: Burbank/);
  assert.equal(emails[0].text.includes("❌"), false);
  assert.equal(emails[0].text.includes("Card:"), false);
  assert.equal(billingFromRecords({ lookupFailed: true, card: { brand: "visa", last4: "4242", expMonth: 8, expYear: 2028 } }).status, "unavailable");
});

async function deliverSignup(recipients, client, { seen, emails, pushes }) {
  for (const person of recipients) {
    await deliverOneRecipient({
      claim: async () => {
        // Same key the database uses: kind + ref + recipient. Ref includes
        // the client, so a later signup is a new claim and a retry is not.
        const key = `signup\0${client.clientId}\0${person.id}`;
        if (seen.has(key)) return false;
        seen.add(key);
        return true;
      },
      alertKind: "signup",
      recipientRole: person.role,
      ownerEmail: person.email,
      client,
      push: async () => { pushes.push(person.id); },
      sendEmail: async (to, subject, text) => { emails.push({ to, subject, text }); },
    });
  }
}

test("measurement and intake alerts need a fresh record", () => {
  const m = buildAlert({ kind: "measurement" }, { nowMs: NOW, clientName: "Sam", owners: [OWNER], measurementAt: ago(1) });
  assert.equal(m.title, "Measurement logged");
  assert.equal(buildAlert({ kind: "measurement" }, { nowMs: NOW, owners: [OWNER], measurementAt: ago(20) }), null);
  const i = buildAlert({ kind: "intake" }, {
    nowMs: NOW, clientName: "Sam", owners: [OWNER],
    intakeFlag: { kind: "nutrition", flagged_at: ago(1) },
    intakeSubmissions: [{ assessment_key: "nutritional" }],
  });
  assert.equal(i.title, "Nutrition intake completed");
  assert.equal(i.body, "Sam just completed their nutrition intake form.");
  assert.equal(i.ref, `intake:nutrition:${ago(1)}`);
  assert.deepEqual(i.recipients, [OWNER]);
  const training = buildAlert({ kind: "intake" }, {
    nowMs: NOW, clientName: "Sam", owners: [OWNER],
    intakeFlag: { kind: "training", flagged_at: ago(2) },
    intakeSubmissions: [{ assessment_key: "personalTraining" }],
  });
  assert.equal(training.body, "Sam just completed their personalized training intake form.");
  assert.equal(training.ref, `intake:training:${ago(2)}`);
  assert.equal(buildAlert({ kind: "intake" }, { nowMs: NOW, owners: [OWNER], intakeFlag: null }), null);
});

test("each intake form uses its own sentence, and a physical assessment is not called the training intake", () => {
  assert.equal(intakeFormKey("nutrition", [{ assessment_key: "nutritional" }]), "nutritional");
  assert.equal(intakeFormKey("training", [
    { assessment_key: "physical" },
    { assessment_key: "personalTraining" },
  ]), "physical");
  assert.equal(intakeFormKey("training", []), "personalTraining");
  assert.equal(
    intakeFormCopy("personalTraining", "Sam").body,
    "Sam just completed their personalized training intake form.",
  );
  assert.equal(
    intakeFormCopy("nutritional", "Sam").body,
    "Sam just completed their nutrition intake form.",
  );
  assert.equal(
    intakeFormCopy("physical", "Sam").body,
    "Sam just completed their physical assessment.",
  );
});

test("each owner gets one intake email, a retry does not send another, and a mailbox failure still pushes", async () => {
  const flagged = ago(1);
  const alert = buildAlert({ kind: "intake" }, {
    nowMs: NOW, clientName: "Sam Taylor", owners: [OWNER, "owner-2"],
    intakeFlag: { kind: "training", flagged_at: flagged },
    intakeSubmissions: [{ assessment_key: "personalTraining" }],
  });
  const seen = new Set();
  const emails = [];
  let pushes = 0;
  const client = {
    clientName: "Sam Taylor",
    clientEmail: "sam@client.test",
    clientPhone: "8185550100",
    form: alert.form,
    appLink: "https://apps.apple.com/app/one-fitness-marketplace/id6811959585",
  };
  const sendOnce = (recipient) => deliverOneRecipient({
    claim: async () => {
      const key = `${alert.ref}:${recipient}`;
      if (seen.has(key)) return false;
      seen.add(key);
      return true;
    },
    alertKind: "intake",
    recipientRole: "owner",
    ownerEmail: `${recipient}@owner.test`,
    client,
    push: async () => { pushes += 1; },
    sendEmail: async (to, subject, text) => { emails.push({ to, subject, text }); },
  });
  await sendOnce(OWNER);
  await sendOnce("owner-2");
  await sendOnce(OWNER);
  assert.equal(pushes, 2);
  assert.equal(emails.length, 2);
  assert.equal(emails[0].to, `${OWNER}@owner.test`);
  assert.equal(emails[0].subject, "Sam Taylor just completed their personalized training intake form.");
  assert.match(emails[0].text, /Open the app to review the intake\./);
  assert.match(emails[0].text, /Email: sam@client\.test/);
  assert.match(emails[0].text, /Phone: 8185550100/);
  assert.equal(alert.body.includes("sam@client.test"), false);
  assert.equal(alert.body.includes("8185550100"), false);

  const coachMail = intakeOwnerEmail({
    recipientRole: "coach",
    ownerEmail: "coach@one.test",
    clientName: "Sam",
    clientEmail: "sam@client.test",
    clientPhone: "8185550100",
    form: "personalTraining",
  });
  assert.equal(coachMail, null);

  let pushed = 0;
  const failed = await deliverOneRecipient({
    claim: async () => true,
    alertKind: "intake",
    recipientRole: "owner",
    ownerEmail: "owner@one.test",
    client,
    push: async () => { pushed += 1; },
    sendEmail: async () => { throw new Error("mailbox unavailable"); },
  });
  assert.equal(pushed, 1);
  assert.equal(failed.pushed, true);
  assert.equal(failed.emailed, false);
});

test("unknown kinds build nothing; hourly cap is small", () => {
  assert.equal(buildAlert({ kind: null }, { nowMs: NOW }), null);
  assert.equal(buildAlert({ kind: "self" }, { nowMs: NOW }), null);
  assert.ok(CLIENT_ALERTS_PER_HOUR > 0 && CLIENT_ALERTS_PER_HOUR <= 20);
});

import { readFileSync } from "node:fs";

test("send-push routes clients to the safe path; that path never texts", () => {
  const sendPush = readFileSync(new URL("../send-push/index.ts", import.meta.url), "utf8");
  const clientPath = readFileSync(new URL("./clientEventPush.ts", import.meta.url), "utf8");
  const clientBranch = sendPush.indexOf('role === "client"');
  assert.ok(clientBranch > 0 && clientBranch < sendPush.indexOf("memberById("), "client branch must come first");
  assert.ok(sendPush.indexOf("return json(result)") > clientBranch);
  assert.equal(clientPath.includes("smsClientIfOptedIn"), false);
  assert.equal(clientPath.includes("body.body"), false, "client words must never be sent");
  assert.equal(clientPath.includes("body.data"), false);
  assert.ok(clientPath.includes('.eq("client_id", callerId)'));
});

test("swap alert goes to the program's coach, with a count and no client words", () => {
  const facts = { nowMs: NOW, clientName: "Sam", owners: [OWNER], programCoachId: COACH,
    swap: { logId: "log-1", swapsAt: ago(2), count: 2 } };
  const a = buildAlert({ kind: "swap" }, facts);
  assert.deepEqual(a.recipients, [COACH]);
  assert.equal(a.title, "Exercise swap");
  assert.equal(a.body, "Sam swapped 2 exercises in today's workout. Their program was updated.");
  assert.equal(a.ref, `swap:log-1:${ago(2)}`);
  assert.equal(buildAlert({ kind: "swap" }, { ...facts, swap: { ...facts.swap, count: 1 } }).body,
    "Sam swapped 1 exercise in today's workout. Their program was updated.");
});

test("swap alert falls back to the owner when no coach matches the program", () => {
  const a = buildAlert({ kind: "swap" }, { nowMs: NOW, clientName: "Sam", owners: [OWNER],
    swap: { logId: "log-1", swapsAt: ago(1), count: 1 } });
  assert.deepEqual(a.recipients, [OWNER]);
});

test("swap alert needs a fresh stamped swap", () => {
  const base = { nowMs: NOW, owners: [OWNER] };
  assert.equal(buildAlert({ kind: "swap" }, { ...base, swap: null }), null);
  assert.equal(buildAlert({ kind: "swap" }, { ...base, swap: { logId: "l", swapsAt: ago(30), count: 1 } }), null);
  assert.equal(buildAlert({ kind: "swap" }, { ...base, swap: { logId: "l", swapsAt: ago(1), count: 0 } }), null);
  assert.equal(buildAlert({ kind: "swap" }, { nowMs: NOW, owners: [], swap: { logId: "l", swapsAt: ago(1), count: 1 } }), null);
});

test("swap calls may target any staff member; other kinds only server recipients", () => {
  const swap = buildAlert({ kind: "swap" }, { nowMs: NOW, owners: [OWNER], swap: { logId: "l", swapsAt: ago(1), count: 1 } });
  assert.ok(callerTargetAllowed(swap, "any-coach", "coach"));
  assert.ok(callerTargetAllowed(swap, OWNER, "owner"));
  assert.ok(!callerTargetAllowed(swap, "a-client", "client"));
  assert.ok(!callerTargetAllowed(swap, "nobody", ""));
  const booking = buildAlert({ kind: "booking" }, { nowMs: NOW,
    booking: { id: "b", trainer_id: COACH, date: "2026-11-24", slot_min: 600, created_at: ago(1) } });
  assert.ok(!callerTargetAllowed(booking, "other-coach", "coach"));
});

test("coach-name match is exact, trimmed, case-insensitive, never blank", () => {
  assert.ok(sameCoachName(" Coach Chris ", "coach chris"));
  assert.ok(!sameCoachName("Coach Chris", "Coach Christine"));
  assert.ok(!sameCoachName("", ""));
  assert.ok(!sameCoachName(null, "Owner"));
});

test("the swap path reads only the caller's record and still never texts", () => {
  const clientPath = readFileSync(new URL("./clientEventPush.ts", import.meta.url), "utf8");
  const swap = clientPath.slice(clientPath.indexOf('case "swap"'), clientPath.indexOf("const alert = buildAlert"));
  assert.ok(swap.includes('.eq("profile_id", callerId)'));
  assert.equal(swap.includes("primary_trainer_id"), false);
  assert.equal(clientPath.includes("primary_trainer_id"), false);
});

test("signup contact details are loaded only for the owner email", () => {
  const src = readFileSync(new URL("./clientEventPush.ts", import.meta.url), "utf8");
  const signup = src.slice(src.indexOf('case "signup"'), src.indexOf('case "measurement"'));
  assert.ok(signup.includes("signupOwners"));
  assert.ok(signup.includes("facts.clientId = callerId"));
  assert.ok(signup.includes('.select("email, phone")'));
  assert.ok(signup.includes('.eq("id", callerId)'));
  assert.ok(src.includes('.select("id, email")'));
  assert.ok(src.includes('.eq("role", "owner")'));
  assert.ok(src.includes("deliverOneRecipient"));
  assert.ok(src.includes('onConflict: "kind,ref,recipient_id"'));
  assert.ok(src.includes("ignoreDuplicates: true"));
  assert.ok(src.includes("sendPush(tokens, alert.title, alert.body, data)"));
  assert.ok(src.includes('.select("city, state, billing_address, stripe_customer_id")'));
  assert.ok(src.includes('method: "GET"'));
  assert.ok(src.includes("STRIPE_SECRET_KEY"));
  assert.ok(src.includes("signup billing lookup failed"));
  assert.equal(src.includes("data.email"), false);
  assert.equal(src.includes("data.phone"), false);
  assert.equal(src.includes("data.city"), false);
  assert.equal(src.includes("data.card"), false);
  assert.equal(src.includes("us_bank_account.last4"), false);
  assert.equal(src.includes("us_bank_account?.last4"), false);
  assert.equal(/method:\s*"POST"/.test(src), false);
  assert.equal(/paymentMethods\.(create|update|detach|attach)/.test(src), false);
  assert.equal(src.includes("smsClientIfOptedIn"), false);
  assert.equal(src.includes("sendSms"), false);
  const measurement = src.slice(src.indexOf('case "measurement"'), src.indexOf('case "intake"'));
  assert.equal(measurement.includes("email, phone"), false);
  assert.equal(measurement.includes("billing_address"), false);
  assert.equal(measurement.includes("stripe_customer_id"), false);
});
