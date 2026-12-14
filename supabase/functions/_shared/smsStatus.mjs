// How a text's delivery status is allowed to change.
//
// queued < sent < delivered. accepted sits with queued, and sending sits
// between queued and sent. failed, undelivered, and canceled are final.
// delivered is final too: a late "sent" must not replace it, and neither
// does a failure that arrives after the carrier already said delivered.
// "read" is ignored. This app records delivery only.

const RANK = {
  accepted: 10,
  queued: 10,
  sending: 20,
  sent: 30,
  delivered: 40,
};

const FINAL_FAILURE = new Set(["failed", "undelivered", "canceled"]);

/**
 * True when [next] is a later delivery state than [current].
 * An empty current accepts the first real delivery state.
 * @param {unknown} current
 * @param {unknown} next
 */
export function smsStatusMovesForward(current, next) {
  const incoming = String(next ?? "").trim().toLowerCase();
  const now = String(current ?? "").trim().toLowerCase();
  if (!incoming || incoming === "read") return false;
  if (now === "delivered" || FINAL_FAILURE.has(now)) return false;
  if (FINAL_FAILURE.has(incoming)) return true;
  const nextRank = RANK[incoming];
  if (nextRank == null) return false;
  if (!now) return true;
  const nowRank = RANK[now] ?? 0;
  return nextRank > nowRank;
}
