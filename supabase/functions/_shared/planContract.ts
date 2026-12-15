// A signed hash covers the current wording when they match, or when the
// owner kept existing signatures and a chain of old->new pairs connects them.
function hashCovers(
  signedHash: string,
  currentHash: string,
  docId: string,
  pairs: { doc_id: string; old_hash: string; new_hash: string }[],
): boolean {
  if (!signedHash) return false;
  if (signedHash === currentHash) return true;
  const accepted = new Set<string>();
  const pending = [currentHash];
  let steps = 0;
  while (pending.length > 0 && steps < 64) {
    steps++;
    const hash = pending.pop() as string;
    for (const pair of pairs) {
      if (pair.doc_id !== docId || pair.new_hash !== hash) continue;
      if (accepted.has(pair.old_hash)) continue;
      accepted.add(pair.old_hash);
      pending.push(pair.old_hash);
    }
  }
  return accepted.has(signedHash);
}

async function sha256Hex(text: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return Array.from(new Uint8Array(digest)).map((b) => b.toString(16).padStart(2, "0")).join("");
}

// deno-lint-ignore no-explicit-any
export async function assertPlanContractSigned(
  admin: any,
  profileId: string,
  planId: string,
  opts: { staffPurchasingForClient?: boolean } = {},
): Promise<void> {
  if (opts.staffPurchasingForClient) return;
  const { data: docRows } = await admin.from("waiver_docs").select("id, data");
  const contracts = (docRows ?? [])
    // deno-lint-ignore no-explicit-any
    .map((r: any) => ({ id: r.id, ...(r.data ?? {}) }))
    // deno-lint-ignore no-explicit-any
    .filter((d: any) => d.scope === "plan" && d.planId === planId && d.archived !== true && d.required !== false);
  if (contracts.length === 0) return;

  const { data: sigs } = await admin.from("waiver_signatures")
    .select("doc_id, document_version_hash").eq("client_id", profileId);

  const docIds = contracts.map((c: { id: string }) => c.id);
  let pairs: { doc_id: string; old_hash: string; new_hash: string }[] = [];
  const { data: equivRows, error: equivErr } = await admin
    .from("waiver_equivalent_versions")
    .select("doc_id, old_hash, new_hash")
    .in("doc_id", docIds);
  if (!equivErr && Array.isArray(equivRows)) {
    pairs = equivRows as { doc_id: string; old_hash: string; new_hash: string }[];
  }

  for (const c of contracts) {
    const currentHash = await sha256Hex(String(c.body ?? ""));
    // deno-lint-ignore no-explicit-any
    const signed = (sigs ?? []).some((s: any) =>
      s.doc_id === c.id && hashCovers(String(s.document_version_hash ?? ""), currentHash, c.id, pairs)
    );
    if (!signed) {
      throw new Error(`contract-required: Please read and sign "${c.title ?? "the plan agreement"}" before buying this plan.`);
    }
  }
}
