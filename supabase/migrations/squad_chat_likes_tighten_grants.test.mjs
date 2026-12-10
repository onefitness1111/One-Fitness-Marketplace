import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const sql = readFileSync(
  new URL("./20261210000000_squad_chat_likes_tighten_grants.sql", import.meta.url),
  "utf8",
);
const code = sql
  .split("\n")
  .filter((line) => !line.trim().startsWith("--"))
  .join("\n");

test("signed-in users lose the extra privileges default grants left behind", () => {
  assert.ok(code.includes(
    "revoke update, truncate, references, trigger on table public.squad_chat_likes from authenticated;",
  ));
  assert.ok(code.includes(
    "revoke maintain on table public.squad_chat_likes from authenticated;",
  ));
  assert.ok(code.includes(
    "revoke delete, truncate, references, trigger on table public.squad_chat_like_seen from authenticated;",
  ));
  assert.ok(code.includes(
    "revoke maintain on table public.squad_chat_like_seen from authenticated;",
  ));
});

test("the hearts migration grants are stated again, and anon and public get nothing", () => {
  assert.ok(code.includes(
    "grant select, insert, delete on table public.squad_chat_likes to authenticated;",
  ));
  assert.ok(code.includes(
    "grant select, insert, update on table public.squad_chat_like_seen to authenticated;",
  ));
  assert.ok(code.includes("grant all on table public.squad_chat_likes to service_role;"));
  assert.ok(code.includes("grant all on table public.squad_chat_like_seen to service_role;"));
  assert.ok(code.includes("revoke all on table public.squad_chat_likes from public, anon;"));
  assert.ok(code.includes("revoke all on table public.squad_chat_like_seen from public, anon;"));
  assert.equal(/grant [^;]*\bto\s+anon\b/.test(code), false);
  assert.equal(/alter default privileges/i.test(code), false);
  assert.equal(/\b(create|drop|alter)\b/i.test(code), false);
  assert.equal(/\bpolicy\b/i.test(code), false);
});

test("PostgREST is told to reload, and only these two tables are named", () => {
  assert.ok(code.trimEnd().endsWith("notify pgrst, 'reload schema';"));
  const tables = code.match(/public\.[a-z_]+/g) ?? [];
  assert.deepEqual([...new Set(tables)].sort(), [
    "public.squad_chat_like_seen",
    "public.squad_chat_likes",
  ]);
});
