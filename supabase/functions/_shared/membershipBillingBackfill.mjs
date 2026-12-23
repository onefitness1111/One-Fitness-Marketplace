// Owner/admin backfill of missing membership billing periods from verified
// paid Stripe subscription invoices. Dry-run is the default. Unpaid,
// past_due, voided, and frozen renewals are skipped.

import { periodFromInvoice, applyPaidBillingPeriod } from "./membershipBillingPeriod.mjs";

export function isOwnerOrAdmin(role) {
  return role === "owner" || role === "admin";
}

export function invoiceMayBackfillPeriod(invoice, { frozen = false } = {}) {
  if (frozen) return { ok: false, reason: "frozen" };
  if (!invoice?.id) return { ok: false, reason: "missing-invoice" };
  const status = String(invoice.status ?? "").toLowerCase();
  if (status === "void" || status === "uncollectible" || status === "draft" || status === "open") {
    return { ok: false, reason: status || "unpaid" };
  }
  if (invoice.paid !== true && status !== "paid") return { ok: false, reason: "unpaid" };
  const reason = String(invoice.billing_reason ?? "");
  if (reason && reason !== "subscription_cycle" && reason !== "subscription_create") {
    return { ok: false, reason: "not-subscription-period" };
  }
  const period = periodFromInvoice(invoice);
  if (!period) return { ok: false, reason: "no-period" };
  return { ok: true, period };
}

export function pickVerifiedPaidInvoice(invoices, { frozen = false } = {}) {
  const list = Array.isArray(invoices) ? invoices : [];
  const eligible = [];
  for (const invoice of list) {
    const check = invoiceMayBackfillPeriod(invoice, { frozen });
    if (check.ok) eligible.push({ invoice, period: check.period });
  }
  eligible.sort((a, b) => String(b.period.start).localeCompare(String(a.period.start)));
  return eligible[0] ?? null;
}

export function enrollmentNeedsBackfill(enrollment) {
  if (!enrollment || enrollment.status !== "active") return false;
  const start = enrollment.billingPeriodStart || "";
  const end = enrollment.billingPeriodEnd || "";
  const invoiceId = enrollment.billingPeriodInvoiceId || "";
  return !start || !end || !invoiceId;
}

export function planBackfillForEnrollment(enrollment, invoices, { frozen = false, subscriptionStatus = null } = {}) {
  if (!enrollmentNeedsBackfill(enrollment)) {
    return { enrollment, changed: false, reason: "already-stored" };
  }
  if (frozen) return { enrollment, changed: false, reason: "frozen" };
  const subStatus = String(subscriptionStatus ?? "").toLowerCase();
  if (subStatus === "past_due" || subStatus === "unpaid" || subStatus === "incomplete" || subStatus === "incomplete_expired") {
    return { enrollment, changed: false, reason: subStatus };
  }
  const picked = pickVerifiedPaidInvoice(invoices, { frozen });
  if (!picked) return { enrollment, changed: false, reason: "no-verified-paid-invoice" };
  const applied = applyPaidBillingPeriod(enrollment, {
    periodStart: picked.period.start,
    periodEnd: picked.period.end,
    invoiceId: picked.invoice.id,
  });
  return {
    enrollment: applied.enrollment,
    changed: applied.changed,
    reason: applied.changed ? "verified-paid-invoice" : "already-applied",
    invoiceId: picked.invoice.id,
    periodStart: picked.period.start,
    periodEnd: picked.period.end,
  };
}
