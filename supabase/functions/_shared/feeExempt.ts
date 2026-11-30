// The one client who is never charged anything on the fee path. Matched by
// id prefix, the same as public.session_fee_exempt in the database. Only the
// id is used, never the name.
export const FEE_EXEMPT_ID_PREFIX = "5ac0e6b7";

export function isFeeExempt(clientId: unknown): boolean {
  return String(clientId ?? "").trim().toLowerCase().startsWith(FEE_EXEMPT_ID_PREFIX);
}
