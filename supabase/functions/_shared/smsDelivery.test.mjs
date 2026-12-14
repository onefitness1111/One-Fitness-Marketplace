import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { smsStatusCallbackUrl } from "./smsOutbound.mjs";

function source(name) {
  return readFileSync(new URL(name, import.meta.url), "utf8");
}

const code = (src) => src.split("\n").filter((line) => !line.trim().startsWith("//")).join("\n");

test("the status callback stays off until the flag is turned on", () => {
  const base = "https://example.supabase.co";
  assert.equal(smsStatusCallbackUrl({ enabled: "", supabaseUrl: base, legacyUrl: "" }), "");
  assert.equal(smsStatusCallbackUrl({ enabled: "false", supabaseUrl: base, legacyUrl: "" }), "");
  assert.equal(smsStatusCallbackUrl({ enabled: "off", supabaseUrl: base, legacyUrl: "" }), "");
  assert.equal(
    smsStatusCallbackUrl({ enabled: "no", supabaseUrl: base, legacyUrl: "https://legacy.example/twilio-status" }),
    "https://legacy.example/twilio-status",
  );
  assert.equal(
    smsStatusCallbackUrl({ enabled: "true", supabaseUrl: `${base}/`, legacyUrl: "https://legacy.example/twilio-status" }),
    `${base}/functions/v1/twilio-status`,
  );
  assert.equal(smsStatusCallbackUrl({ enabled: "1", supabaseUrl: base, legacyUrl: "" }), `${base}/functions/v1/twilio-status`);
  assert.equal(smsStatusCallbackUrl({ enabled: "YES", supabaseUrl: base, legacyUrl: "" }), `${base}/functions/v1/twilio-status`);
  assert.equal(smsStatusCallbackUrl({ enabled: "on", supabaseUrl: base, legacyUrl: "" }), `${base}/functions/v1/twilio-status`);
  assert.equal(smsStatusCallbackUrl({ enabled: "true", supabaseUrl: "http://127.0.0.1:54321", legacyUrl: "" }), "");
});

test("chat texts pass the message id and store the carrier id", () => {
  const auto = code(source("../chat-auto-reply-sms/index.ts"));
  assert.match(auto, /sendSmsDetailed\(to, item\.body, \{ kind: "chat", messageId \}\)/);
  assert.match(auto, /sms_sid: smsSid/);
  assert.match(auto, /sms_status: status/);
  assert.match(auto, /smsStatusMovesForward/);
  assert.equal(auto.includes("sendSms(to, INVITE_SMS_BODY, "), false);
});

test("delivery reports keep the signature check and do not move backward", () => {
  const status = code(source("../twilio-status/index.ts"));
  assert.match(status, /twilioSignatureMatches/);
  assert.match(status, /x-twilio-signature/);
  assert.match(status, /smsStatusMovesForward/);
  assert.match(status, /chat_auto_reply_sms/);
  assert.match(status, /status === "read"/);
  assert.equal(status.includes(".upsert("), false);
});

test("the shared sender defaults the callback flag to off and can store a message id", () => {
  const sender = code(source("./sendSms.ts"));
  assert.match(sender, /SMS_STATUS_CALLBACK_ENABLED"\) \?\? ""/);
  assert.match(sender, /message_id: messageId/);
  assert.match(sender, /smsStatusCallbackUrl/);
  assert.equal(sender.includes('SMS_STATUS_CALLBACK_ENABLED") ?? "true"'), false);
  assert.equal(sender.includes('SMS_STATUS_CALLBACK_ENABLED") ?? "1"'), false);
});
