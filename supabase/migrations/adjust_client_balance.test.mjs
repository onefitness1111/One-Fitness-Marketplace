import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const sql = readFileSync(new URL("./20261211233000_adjust_client_balance.sql", import.meta.url), "utf8");
const code = sql.split("\n").filter((l) => !l.trim().startsWith("--")).join("\n");

function fnBody() {
  const start = code.indexOf("create or replace function public.adjust_client_balance(");
  assert.ok(start >= 0);
  return code.slice(start, code.indexOf("\n$$;", start));
}

test("the balance is locked, then the history row, then one addition", () => {
  const fn = fnBody();
  const lock = fn.indexOf("for update");
  const insert = fn.indexOf("insert into public.client_balance_ledger");
  const add = fn.indexOf("balance_cents = coalesce(balance_cents, 0) + p_delta_cents");
  assert.ok(lock > 0 && lock < insert && insert < add);
  assert.equal(/balance_cents\s*=\s*p_cents/.test(fn), false);
  assert.equal(/balance_cents\s*=\s*p_delta_cents\s*;/.test(fn), false);
  assert.match(fn, /delta_cents/);
  assert.match(fn, /auth\.uid\(\)/);
  assert.match(fn, /created_by/);
  assert.match(fn, /description/);
});

test("only the owner can adjust, and a zero amount is refused", () => {
  const fn = fnBody();
  assert.match(fn, /public\.current_user_role\(\) is distinct from 'owner'/);
  assert.match(fn, /Only the owner can change a balance\./);
  assert.match(fn, /p_delta_cents is null or p_delta_cents = 0/);
  assert.match(fn, /Enter an amount greater than zero\./);
  assert.match(fn, /security definer/);
  assert.match(fn, /set search_path to 'public'/);
});

test("default execute is revoked from public, anon, and authenticated before any grant", () => {
  const signature = "public.adjust_client_balance(uuid, integer, text)";
  const revokeAt = code.indexOf(`revoke all on function ${signature} from public, anon, authenticated;`);
  const grantAuth = code.indexOf(`grant execute on function ${signature} to authenticated;`);
  const grantService = code.indexOf(`grant execute on function ${signature} to service_role;`);
  assert.ok(revokeAt > 0);
  assert.ok(grantAuth > revokeAt);
  assert.ok(grantService > revokeAt);
  assert.equal(new RegExp(`grant execute on function ${signature.replace(/[()]/g, "\\$&")} to anon`).test(code), false);
});

test("fees, payments, waives, and the old exact-set function are left alone", () => {
  for (const name of [
    "record_unpaid_fee",
    "apply_balance_payment",
    "settle_ledger_paid",
    "waive_client_balance",
    "set_client_balance",
  ]) {
    assert.equal(code.includes(`function public.${name}`), false, name);
  }
  assert.equal(/\bdrop\s+table\b/i.test(code), false);
  assert.equal(/\bAI\b|generated/i.test(sql), false);
});
