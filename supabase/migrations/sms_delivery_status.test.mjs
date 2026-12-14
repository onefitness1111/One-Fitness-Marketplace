import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const sql = readFileSync(new URL("./20261214143000_sms_delivery_status.sql", import.meta.url), "utf8");
const code = sql
  .split("\n")
  .filter((line) => !line.trim().startsWith("--"))
  .join("\n");

test("sms_log links to the chat message, and the chat row stores delivery", () => {
  assert.match(code, /add column if not exists message_id uuid/);
  assert.match(code, /foreign key \(message_id\) references public\.messages \(id\) on delete set null/);
  assert.match(code, /create index if not exists sms_log_message_id_idx/);
  assert.match(code, /add column if not exists sms_sid text/);
  assert.match(code, /add column if not exists sms_status text/);
  assert.match(code, /add column if not exists sms_status_at timestamptz/);
  assert.match(code, /create unique index if not exists chat_auto_reply_sms_sms_sid_uidx/);
  assert.match(code, /on public\.chat_auto_reply_sms \(sms_sid\)/);
});

test("the status check has no read receipt, and contact columns are not touched", () => {
  assert.match(code, /'delivered'/);
  assert.match(code, /'undelivered'/);
  assert.match(code, /'failed'/);
  assert.equal(code.includes("'read'"), false);
  assert.equal(/profiles\.(phone|email)/.test(code), false);
  assert.equal(/grant\s+select\s+on\s+(table\s+)?public\.profiles/.test(code), false);
  assert.equal(/\b(phone|email)\b/.test(code), false);
});

test("the narrow read is security definer, fixed search_path, and not callable by anon", () => {
  assert.match(code, /function public\.chat_delivery_status\(p_message_ids uuid\[\]\)/);
  assert.match(code, /security definer/);
  assert.match(code, /set search_path to 'public'/);
  assert.match(code, /m\.sender_id = \(select auth\.uid\(\)\)/);
  assert.match(code, /public\.is_owner\(\)/);
  assert.match(code, /revoke all on function public\.chat_delivery_status\(uuid\[\]\) from public/);
  assert.match(code, /revoke all on function public\.chat_delivery_status\(uuid\[\]\) from anon/);
  assert.match(code, /revoke all on function public\.chat_delivery_status\(uuid\[\]\) from authenticated/);
  assert.match(code, /grant execute on function public\.chat_delivery_status\(uuid\[\]\) to authenticated/);
  assert.equal(/grant\s+execute\s+on\s+function\s+public\.chat_delivery_status\(uuid\[\]\)\s+to\s+anon/.test(code), false);
  assert.equal(/grant\s+execute\s+on\s+function\s+public\.chat_delivery_status\(uuid\[\]\)\s+to\s+public/.test(code), false);
  assert.equal(/alter default privileges/i.test(code), false);
  assert.match(code, /notify pgrst, 'reload schema'/);
});
