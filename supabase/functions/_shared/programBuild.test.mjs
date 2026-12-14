import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { draftIsSaved, saveProgramDraft } from "./programBuild.mjs";

test("a draft counts as saved only when its id is in the list", () => {
  assert.equal(draftIsSaved([{ id: "a" }, { id: "b" }], "b"), true);
  assert.equal(draftIsSaved([{ id: "a" }], "b"), false);
  assert.equal(draftIsSaved([], "a"), false);
  assert.equal(draftIsSaved(null, "a"), false);
  assert.equal(draftIsSaved([{ id: "a" }], ""), false);
  assert.equal(draftIsSaved([{ name: "no id" }, null, "x"], "a"), false);
});

test("save reports success only after a fresh read still has the draft", async () => {
  const calls = [];
  let programs = [];
  const admin = {
    rpc: async (name, args) => {
      calls.push(name);
      if (name !== "save_program_draft") return { data: null, error: { message: "wrong function" } };
      programs = [
        ...programs.filter((p) => !(p.source === "ai" && p.status === "draft")),
        args.p_entry,
      ];
      return { data: true, error: null };
    },
    from: () => ({
      select: () => ({
        eq: () => ({
          maybeSingle: async () => ({ data: { data: { savedPrograms: programs } }, error: null }),
        }),
      }),
    }),
  };

  const saved = await saveProgramDraft(admin, "client-1", "training", { id: "draft-9", source: "ai", status: "draft" });
  assert.equal(saved, true);
  assert.deepEqual(calls, ["save_program_draft"]);
  assert.equal(draftIsSaved(programs, "draft-9"), true);
});

test("save retries when the read-back is missing the draft, then fails closed", async () => {
  let reads = 0;
  const admin = {
    rpc: async () => ({ data: true, error: null }),
    from: () => ({
      select: () => ({
        eq: () => ({
          maybeSingle: async () => {
            reads += 1;
            return { data: { data: { savedPrograms: [{ id: "older" }] } }, error: null };
          },
        }),
      }),
    }),
  };
  const saved = await saveProgramDraft(admin, "client-1", "training", { id: "draft-9" });
  assert.equal(saved, false);
  assert.equal(reads, 3);
});

test("the generators no longer write the record they read at the start", () => {
  const root = new URL("../", import.meta.url);
  for (const rel of ["generate-ai-workout-program/index.ts", "generate-ai-nutrition-program/index.ts"]) {
    const src = readFileSync(new URL(rel, root), "utf8");
    assert.equal(src.includes("{ ...record,"), false, rel);
    assert.match(src, /claimProgramBuild/, rel);
    assert.match(src, /saveProgramDraft/, rel);
    assert.match(src, /releaseProgramBuild/, rel);
    assert.match(src, /already-building/, rel);
    assert.match(src, /The program didn't save/, rel);
  }
});
