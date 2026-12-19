// Whether a catalogue plan bills once or as a monthly subscription.
// Kept in step with effectivePaymentType in lib/data/models/membership_plan.dart.
//
// Programs keep kind "program" / "nutritionProgram" so a purchase never
// takes the client's training membership slot. Monthly programs still
// create their own Stripe subscription, stored on that program's enrollment.

export function isProgramKind(kind) {
  return kind === "program" || kind === "nutritionProgram";
}

export function planPaymentType(plan) {
  const explicit = plan?.paymentType;
  if (explicit === "subscription" || explicit === "one-time") return explicit;
  const kind = plan?.kind || "membership";
  if (kind === "package") return "one-time";
  return "subscription";
}

export function isMonthlyPlan(plan) {
  return planPaymentType(plan) === "subscription";
}

export function planRenewalDay(plan) {
  const day = Number(plan?.renewalDay);
  if (Number.isFinite(day) && day >= 1 && day <= 28) return Math.trunc(day);
  return null;
}
