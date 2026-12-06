// Staff texts go through the same sender as every other text.
// A profile stores 10 digits. Twilio needs +1XXXXXXXXXX (E.164) or it
// rejects the text with error 21211. Nothing here calls Twilio.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { smsOutboundFields, staffSmsError } from "../_shared/smsOutbound.mjs";

const sendSmsFn = readFileSync(new URL("./index.ts", import.meta.url), "utf8");
const sender = readFileSync(new URL("../_shared/sendSms.ts", import.meta.url), "utf8");
const code = (src) => src.split("\n").filter((l) => !l.trim().startsWith("//")).join("\n");

test("send-sms turns a stored 10-digit number into +1 E.164", () => {
  const stored = "8182237001";
  const fields = smsOutboundFields({
    to: stored,
    from: "+18185550100",
    body: "Pat: see you at 6",
    statusCallback: "https://example.supabase.co/functions/v1/twilio-status",
  });
  assert.ok(fields);
  const params = new URLSearchParams(fields);
  assert.equal(params.get("To"), "+18182237001");
  assert.equal(params.get("From"), "+18185550100");
  assert.equal(params.get("Body"), "Pat: see you at 6");
  assert.equal(params.get("StatusCallback"), "https://example.supabase.co/functions/v1/twilio-status");

  // 11 digits with a leading 1, and a formatted 10-digit number, are the same text.
  assert.equal(smsOutboundFields({ to: "18182237001", from: "+18185550100", body: "hi" }).To, "+18182237001");
  assert.equal(smsOutboundFields({ to: "(818) 223-7001", from: "+18185550100", body: "hi" }).To, "+18182237001");
});

test("send-sms omits StatusCallback unless the secret is an https URL", () => {
  const bare = smsOutboundFields({ to: "8182237001", from: "+18185550100", body: "hi", statusCallback: "" });
  assert.equal(bare.StatusCallback, undefined);
  const http = smsOutboundFields({
    to: "8182237001",
    from: "+18185550100",
    body: "hi",
    statusCallback: "http://example.test/twilio-status",
  });
  assert.equal(http.StatusCallback, undefined);
});

test("send-sms rejects an invalid stored number with a clear error", () => {
  for (const stored of ["1234567890", "0000000000", "5555555555", "8185550123", "818223700", "", "not-a-number"]) {
    assert.equal(smsOutboundFields({ to: stored, from: "+18185550100", body: "hi" }), null, stored);
  }
  const reason = staffSmsError("invalid number");
  assert.match(reason, /can't receive texts/);
  assert.match(reason, /real mobile number/);
  assert.equal(staffSmsError("twilio error", 21211), reason);
  assert.match(staffSmsError("twilio error"), /couldn't be sent/);
  assert.match(staffSmsError("opted out"), /opted out/);
  assert.match(staffSmsError("not configured"), /Twilio details/);
});

test("send-sms uses the shared sender, and keeps the consent checks", () => {
  const src = code(sendSmsFn);
  assert.match(src, /sendSmsDetailed\(member\.phone, text, \{ kind: "staff" \}\)/);
  assert.match(src, /staffSmsError\(result\.skipped, result\.errorCode\)/);
  assert.match(src, /hasSmsConsent\(/);
  assert.match(src, /requireCoachPermission\(admin, userId, role, "send_texts"\)/);
  assert.match(src, /sms_opted_out/);
  assert.match(src, /sms_declined_at/);
  assert.match(src, /hasn't agreed to text messages yet/);
  assert.equal(src.includes("INVITE_SMS_BODY"), false);
  assert.equal(src.includes("primary_trainer_id"), false);
  assert.equal(src.includes("api.twilio.com"), false);
  assert.equal(src.includes("To: member.phone"), false);

  const shared = code(sender);
  assert.match(shared, /smsOutboundFields\(\{/);
  assert.match(shared, /TWILIO_STATUS_CALLBACK_URL/);
  assert.match(shared, /new URLSearchParams\(fields\)/);
  assert.match(shared, /from\("sms_log"\)/);
  assert.match(shared, /sms_phone_status/);
  assert.equal(shared.includes("primary_trainer_id"), false);
});
