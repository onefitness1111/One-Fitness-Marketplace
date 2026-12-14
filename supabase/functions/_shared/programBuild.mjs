// Lock and confirmed save for a program build.
// The draft's contents are decided by the caller. This only decides
// whether a second build may start, and whether the draft is on the row.

export function draftIsSaved(programs, id) {
  if (!id || !Array.isArray(programs)) return false;
  return programs.some((p) => p && typeof p === "object" && p.id === id);
}

export async function claimProgramBuild(admin, clientId, kind) {
  const { data, error } = await admin.rpc("claim_program_build", {
    p_client: clientId,
    p_kind: kind,
  });
  if (error) throw new Error(error.message);
  return typeof data === "string" && data.length > 0 ? data : null;
}

export async function releaseProgramBuild(admin, clientId, token) {
  try {
    const { error } = await admin.rpc("release_program_build", {
      p_client: clientId,
      p_token: token,
    });
    if (error) console.error("release_program_build:", error.message);
  } catch (e) {
    console.error("release_program_build:", e instanceof Error ? e.message : String(e));
  }
}

const SAVE_ATTEMPTS = 3;

export async function saveProgramDraft(admin, clientId, kind, entry) {
  const id = entry && typeof entry.id === "string" ? entry.id : "";
  if (!id) return false;
  const key = kind === "nutrition" ? "savedNutritionPrograms" : "savedPrograms";
  for (let attempt = 0; attempt < SAVE_ATTEMPTS; attempt++) {
    const { data, error } = await admin.rpc("save_program_draft", {
      p_client: clientId,
      p_kind: kind,
      p_entry: entry,
    });
    if (error) throw new Error(error.message);
    if (data !== true) continue;
    const { data: row, error: readErr } = await admin
      .from("client_records")
      .select("data")
      .eq("profile_id", clientId)
      .maybeSingle();
    if (readErr) throw new Error(readErr.message);
    const programs = row && row.data ? row.data[key] : null;
    if (draftIsSaved(programs, id)) return true;
  }
  return false;
}
