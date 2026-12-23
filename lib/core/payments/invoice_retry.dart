import "../../data/models/invoice_details.dart";

/// Owner or admin can see Retry payment. Coaches and clients cannot.
bool canRetryInvoicePayment(String? role) => role == "owner" || role == "admin";

/// The button is only for a failed Stripe invoice that is still open and unpaid.
bool showRetryPaymentButton({
  required String? role,
  required InvoiceDetails invoice,
}) {
  if (!canRetryInvoicePayment(role)) return false;
  if (!invoice.retryEligible) return false;
  if (invoice.paid) return false;
  if (invoice.status != "open") return false;
  if (invoice.amountDueCents <= 0) return false;
  if (invoice.membershipPaused) return false;
  if (!invoice.paymentMethodOnFile || (invoice.paymentMethodId ?? "").trim().isEmpty) return false;
  return true;
}

String invoiceRetryOutcomeTitle(String outcome) {
  switch (outcome) {
    case "succeeded":
      return "Succeeded";
    case "declined":
      return "Declined";
    case "processing":
      return "Processing";
    case "needs_customer_action":
      return "Needs customer action";
    case "confirmation_stale":
      return "Confirm again";
    default:
      return outcome;
  }
}

String invoiceRetryOutcomeBody(InvoiceRetryResult result) {
  switch (result.outcome) {
    case "succeeded":
      return "Succeeded. The invoice was paid.";
    case "declined":
      final reason = (result.declineReason ?? "").trim();
      return reason.isEmpty ? "Declined. The payment was declined." : "Declined. $reason";
    case "processing":
      return "Processing. A payment for this invoice is already in flight.";
    case "needs_customer_action":
      final url = (result.hostedInvoiceUrl ?? "").trim();
      if (url.isEmpty) {
        return "Needs customer action. The customer must finish authentication (3DS / SCA).";
      }
      return "Needs customer action. The customer must finish authentication (3DS / SCA). Hosted invoice: $url";
    case "confirmation_stale":
      return "The invoice or payment method changed. Confirm the refreshed invoice ID, amount due, and payment method before retrying.";
    default:
      return result.detail ?? result.message;
  }
}
