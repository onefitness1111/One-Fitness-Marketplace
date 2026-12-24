import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/payments/invoice_retry.dart";
import "package:onefitness/data/models/invoice_details.dart";

InvoiceDetails invoice({
  String status = "open",
  bool paid = false,
  bool retryEligible = true,
  int amountDueCents = 9900,
  bool paymentMethodOnFile = true,
}) =>
    InvoiceDetails(
      clientId: "client-1",
      clientName: "Sample Client A",
      invoiceId: "in_failed",
      status: status,
      amountDueCents: amountDueCents,
      paid: paid,
      attempted: true,
      retryEligible: retryEligible,
      paymentMethodOnFile: paymentMethodOnFile,
      paymentMethodLabel: paymentMethodOnFile ? "Visa •••• 4242" : "No payment method on file.",
      paymentMethodId: paymentMethodOnFile ? "pm_visa" : null,
      paymentMethodBrand: paymentMethodOnFile ? "Visa" : null,
      paymentMethodLast4: paymentMethodOnFile ? "4242" : null,
    );

void main() {
  test("retry is owner/admin only", () {
    expect(canRetryInvoicePayment("owner"), isTrue);
    expect(canRetryInvoicePayment("admin"), isTrue);
    expect(canRetryInvoicePayment("coach"), isFalse);
    expect(canRetryInvoicePayment("client"), isFalse);
  });

  test("the button shows only for a failed open unpaid invoice", () {
    expect(showRetryPaymentButton(role: "owner", invoice: invoice()), isTrue);
    expect(showRetryPaymentButton(role: "admin", invoice: invoice()), isTrue);
    expect(showRetryPaymentButton(role: "coach", invoice: invoice()), isFalse);
    expect(showRetryPaymentButton(role: "owner", invoice: invoice(status: "paid", paid: true, retryEligible: false)), isFalse);
    expect(showRetryPaymentButton(role: "owner", invoice: invoice(status: "void", retryEligible: false)), isFalse);
    expect(showRetryPaymentButton(role: "owner", invoice: invoice(status: "draft", retryEligible: false)), isFalse);
    expect(showRetryPaymentButton(role: "owner", invoice: invoice(retryEligible: false)), isFalse);
    expect(showRetryPaymentButton(role: "owner", invoice: invoice(amountDueCents: 0, retryEligible: false)), isFalse);
    expect(showRetryPaymentButton(role: "owner", invoice: invoice(paymentMethodOnFile: false)), isFalse);
  });

  test("fromJson reads a resolved subscription card", () {
    final details = InvoiceDetails.fromJson({
      "clientId": "client-1",
      "clientName": "Sample Client A",
      "invoiceId": "in_280",
      "status": "open",
      "amountDueCents": 28000,
      "paid": false,
      "attempted": true,
      "retryEligible": true,
      "paymentMethod": {
        "onFile": true,
        "id": "pm_visa_debit",
        "brand": "Visa",
        "last4": "4242",
        "label": "Visa •••• 4242",
      },
    });
    expect(details.paymentMethodOnFile, isTrue);
    expect(details.paymentMethodId, "pm_visa_debit");
    expect(details.savedPaymentMethodLabel, "Visa •••• 4242");
    expect(showRetryPaymentButton(role: "owner", invoice: details), isTrue);
  });

  test("outcome copy names the four server states", () {
    expect(
      invoiceRetryOutcomeBody(const InvoiceRetryResult(outcome: "succeeded", message: "Succeeded")),
      contains("Succeeded"),
    );
    expect(
      invoiceRetryOutcomeBody(const InvoiceRetryResult(outcome: "declined", message: "Declined", declineReason: "Your card was declined.")),
      "Declined. Your card was declined.",
    );
    expect(
      invoiceRetryOutcomeBody(const InvoiceRetryResult(outcome: "processing", message: "Processing")),
      contains("Processing"),
    );
    expect(
      invoiceRetryOutcomeBody(const InvoiceRetryResult(
        outcome: "needs_customer_action",
        message: "Needs customer action",
        hostedInvoiceUrl: "https://invoice.stripe.com/i/test",
      )),
      contains("https://invoice.stripe.com/i/test"),
    );
  });
}
