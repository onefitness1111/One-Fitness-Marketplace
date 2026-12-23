/// A failed Stripe invoice the owner can open from a client's profile.
class InvoiceDetails {
  const InvoiceDetails({
    required this.clientId,
    required this.clientName,
    required this.invoiceId,
    required this.status,
    required this.amountDueCents,
    this.paid = false,
    this.attempted = false,
    this.hostedInvoiceUrl,
    this.paymentMethodLabel,
    this.paymentMethodOnFile = false,
    this.paymentMethodId,
    this.paymentMethodBrand,
    this.paymentMethodLast4,
    this.paymentIntentStatus,
    this.retryEligible = false,
    this.blockCode,
    this.blockMessage,
    this.membershipPaused = false,
  });

  final String clientId;
  final String clientName;
  final String invoiceId;
  final String status;
  final int amountDueCents;
  final bool paid;
  final bool attempted;
  final String? hostedInvoiceUrl;
  final String? paymentMethodLabel;
  final bool paymentMethodOnFile;
  final String? paymentMethodId;
  final String? paymentMethodBrand;
  final String? paymentMethodLast4;
  final String? paymentIntentStatus;
  final bool retryEligible;
  final String? blockCode;
  final String? blockMessage;
  final bool membershipPaused;

  String get amountDueLabel => "\$${(amountDueCents / 100).toStringAsFixed(2)}";

  String get savedPaymentMethodLabel =>
      paymentMethodOnFile && (paymentMethodLabel ?? "").trim().isNotEmpty
          ? paymentMethodLabel!.trim()
          : "No payment method on file.";

  factory InvoiceDetails.fromJson(Map<String, dynamic> json) {
    final method = json["paymentMethod"];
    final methodMap = method is Map ? Map<String, dynamic>.from(method) : const <String, dynamic>{};
    return InvoiceDetails(
      clientId: json["clientId"] as String? ?? "",
      clientName: json["clientName"] as String? ?? "",
      invoiceId: json["invoiceId"] as String? ?? "",
      status: json["status"] as String? ?? "",
      amountDueCents: (json["amountDueCents"] as num?)?.toInt() ?? 0,
      paid: json["paid"] == true,
      attempted: json["attempted"] == true,
      hostedInvoiceUrl: json["hostedInvoiceUrl"] as String?,
      paymentMethodLabel: methodMap["label"] as String?,
      paymentMethodOnFile: methodMap["onFile"] == true,
      paymentMethodId: methodMap["id"] as String?,
      paymentMethodBrand: methodMap["brand"] as String?,
      paymentMethodLast4: methodMap["last4"] as String?,
      paymentIntentStatus: json["paymentIntentStatus"] as String?,
      retryEligible: json["retryEligible"] == true,
      blockCode: json["blockCode"] as String?,
      blockMessage: json["blockMessage"] as String?,
      membershipPaused: json["membershipPaused"] == true,
    );
  }
}

/// Server result of paying the existing invoice.
class InvoiceRetryResult {
  const InvoiceRetryResult({
    required this.outcome,
    required this.message,
    this.declineReason,
    this.hostedInvoiceUrl,
    this.detail,
    this.code,
    this.refreshed,
  });

  /// succeeded, declined, processing, needs_customer_action, or confirmation_stale.
  final String outcome;
  final String message;
  final String? declineReason;
  final String? hostedInvoiceUrl;
  final String? detail;
  final String? code;
  final InvoiceDetails? refreshed;

  bool get confirmationStale => code == "confirmation_stale" || outcome == "confirmation_stale";

  factory InvoiceRetryResult.fromJson(Map<String, dynamic> json) => InvoiceRetryResult(
        outcome: json["outcome"] as String? ?? (json["code"] == "confirmation_stale" ? "confirmation_stale" : ""),
        message: json["message"] as String? ?? json["error"] as String? ?? "",
        declineReason: json["declineReason"] as String?,
        hostedInvoiceUrl: json["hostedInvoiceUrl"] as String?,
        detail: json["detail"] as String? ?? json["error"] as String?,
        code: json["code"] as String?,
        refreshed: json["invoiceId"] != null ? InvoiceDetails.fromJson(json) : null,
      );
}
