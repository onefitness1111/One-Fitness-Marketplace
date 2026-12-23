/// One extra purchase stacked onto a plan entry that another payment already
/// holds. [key] is that payment. [sessions] is what it added. [processing]
/// is true while that payment is a bank debit the bank has not finished.
class PlanPurchaseCredit {
  const PlanPurchaseCredit({required this.key, required this.sessions, this.processing = false});

  final String key;
  final int sessions;
  final bool processing;

  Map<String, dynamic> toJson() => {
        "key": key,
        "sessions": sessions,
        if (processing) "processing": true,
      };
}

/// Mirrors the web `ClientPlanEnrollment` shape — one entry in `clients.plans`.
class ClientPlanEnrollment {
  const ClientPlanEnrollment({
    required this.planId,
    required this.status,
    required this.startDate,
    this.entryId,
    this.primary = false,
    this.bookedIds = const [],
    this.termMonths,
    this.subscriptionId,
    this.cancelsAt,
    this.rolloverSessions = 0,
    this.rolloverMonth,
    this.endsAt,
    this.priceCents,
    this.isCustomPrice = false,
    this.maxSessionsOverride,
    this.maxSessionsOverrideMonth,
    this.rolloverMaxOverride,
    this.heldSessions,
    this.frozenFrom,
    this.heldFrom,
    this.heldUntil,
    this.paymentIntentId,
    this.bankPaymentStatus,
    this.bankOwnerProcessing,
    this.purchaseCredits = const [],
    this.paymentMethod,
    this.renewalDueOn,
    this.cashReceiptKey,
    this.billingPeriodStart,
    this.billingPeriodEnd,
    this.billingPeriodInvoiceId,
  });

  final String planId;
  final String status; // active | cancelled | ...
  final String startDate; // ISO yyyy-MM-dd

  /// Stable id for this purchase. Absent on rows written before two
  /// purchases of the same plan could be held at once. Those rows still
  /// work: one entry for a plan is that plan's only membership.
  final String? entryId;

  /// The membership sessions are drawn from, and the one shown on top.
  /// Absent or false on the others. When no active entry is marked, the
  /// single held membership (or the oldest, if several were saved by an
  /// older app) is the primary.
  final bool primary;

  /// Booking ids already counted against this membership. A later change
  /// of which membership is primary does not move these. Empty on older
  /// rows; those bookings are counted from the booking list instead.
  final List<String> bookedIds;
  final int? termMonths;

  /// The Stripe subscription this plan renews on — set for a paid
  /// membership, so each one a client holds renews and cancels on its own.
  final String? subscriptionId;

  /// Set once the client cancels a paid plan: it stays usable until this
  /// date (what's already paid for), then ends.
  final String? cancelsAt;

  /// Sessions carried over from the previous month, under the plan's
  /// roll-over rule (Plans → Advanced → roll over). They're added to this
  /// month's allowance and expire with it.
  final int rolloverSessions;

  /// The "YYYY-MM" [rolloverSessions] belongs to — a carry-over is good for
  /// that one month only, never stacked month after month.
  final String? rolloverMonth;

  /// Set when the client switched to a different plan: the old plan's
  /// remaining sessions stay usable until this date, but it doesn't renew.
  final String? endsAt;

  /// What this client is actually charged (cents). Null means the plan's
  /// list price. Set when a membership is sold at a different price, or when
  /// the owner sets one for this client only.
  final int? priceCents;

  /// True when [priceCents] was agreed for this client and is not the plan's
  /// list price. Absent on older rows; the amount itself is what is shown.
  final bool isCustomPrice;

  /// This client's session allowance for this plan only. Null uses the
  /// membership's own count. A membership stamps [maxSessionsOverrideMonth]
  /// so the number lasts that month; a package leaves the month empty and
  /// the number stays until someone clears it.
  final int? maxSessionsOverride;
  final String? maxSessionsOverrideMonth;

  /// How many unused sessions this client may roll into next month on this
  /// plan. Null uses the membership's limit. 0 means none, for this client
  /// only.
  final int? rolloverMaxOverride;

  /// Unused sessions kept through the last freeze on this membership,
  /// written when the freeze started. They can be used from [heldFrom] (the
  /// freeze's end day) up to, not including, [heldUntil] (the next billing
  /// day). During that window they replace the monthly count; rolled-over
  /// sessions for the month still count on top and still expire with it.
  final int? heldSessions;

  /// First frozen day of the last freeze. With [heldUntil] it marks the
  /// months no sessions roll over from.
  final String? frozenFrom;
  final String? heldFrom;
  final String? heldUntil;

  /// Stripe PaymentIntent that paid for this entry. Set so a bank payment
  /// that later fails can be told apart from a later purchase.
  final String? paymentIntentId;

  /// "processing" while a bank payment for this entry has not cleared.
  final String? bankPaymentStatus;

  /// True when the payment that created this entry is still with the bank.
  /// False when the flag above is only for an extra purchase stacked on top.
  /// Null on rows written before that split existed.
  final bool? bankOwnerProcessing;

  /// Purchases added onto this entry instead of replacing it.
  final List<PlanPurchaseCredit> purchaseCredits;

  /// "cash" when this period was paid at the desk. Absent for card and bank.
  final String? paymentMethod;

  /// The date a cash membership next needs paying. Access lasts until the
  /// day before. There is no card charge on this date.
  final String? renewalDueOn;

  /// The cash payment that last wrote this entry, so a retry does not reset it.
  final String? cashReceiptKey;

  /// First Pacific day of the last successful paid billing period.
  final String? billingPeriodStart;

  /// First Pacific day after that paid period. Exclusive, matching Stripe.
  final String? billingPeriodEnd;

  /// Invoice that last opened [billingPeriodStart]. A retry of the same
  /// invoice leaves the period and the session counts unchanged.
  final String? billingPeriodInvoiceId;

  /// True when [today] ("YYYY-MM-DD") is in the freeze or the held-sessions
  /// resume window. Held sessions stay in force from [frozenFrom] (or
  /// [heldFrom] when the freeze start was not stored) until [heldUntil].
  bool holdActiveOn(String today) {
    if (heldSessions == null || heldUntil == null) return false;
    final start = (frozenFrom != null && frozenFrom!.isNotEmpty) ? frozenFrom : heldFrom;
    if (start == null || start.isEmpty) return false;
    return today.compareTo(start) >= 0 && today.compareTo(heldUntil!) < 0;
  }

  /// True when [date] falls in the held-sessions window, active or not.
  bool inHoldWindow(String date) =>
      heldFrom != null &&
      heldUntil != null &&
      date.compareTo(heldFrom!) >= 0 &&
      date.compareTo(heldUntil!) < 0;

  ClientPlanEnrollment copyWith({
    String? status,
    bool? primary,
    List<String>? bookedIds,
    String? cancelsAt,
    bool clearCancelsAt = false,
    int? rolloverSessions,
    String? rolloverMonth,
    String? endsAt,
    bool clearEndsAt = false,
    int? priceCents,
    bool clearPrice = false,
    bool? isCustomPrice,
    int? maxSessionsOverride,
    String? maxSessionsOverrideMonth,
    bool clearMaxSessionsOverride = false,
    int? rolloverMaxOverride,
    bool clearRolloverMaxOverride = false,
    String? billingPeriodStart,
    String? billingPeriodEnd,
    String? billingPeriodInvoiceId,
    bool clearBillingPeriod = false,
  }) =>
      ClientPlanEnrollment(
        planId: planId,
        entryId: entryId,
        primary: primary ?? this.primary,
        bookedIds: bookedIds ?? this.bookedIds,
        status: status ?? this.status,
        startDate: startDate,
        termMonths: termMonths,
        subscriptionId: subscriptionId,
        cancelsAt: clearCancelsAt ? null : (cancelsAt ?? this.cancelsAt),
        rolloverSessions: rolloverSessions ?? this.rolloverSessions,
        rolloverMonth: rolloverMonth ?? this.rolloverMonth,
        endsAt: clearEndsAt ? null : (endsAt ?? this.endsAt),
        priceCents: clearPrice ? null : (priceCents ?? this.priceCents),
        isCustomPrice: clearPrice ? false : (isCustomPrice ?? this.isCustomPrice),
        maxSessionsOverride: clearMaxSessionsOverride ? null : (maxSessionsOverride ?? this.maxSessionsOverride),
        maxSessionsOverrideMonth: clearMaxSessionsOverride ? null : (maxSessionsOverrideMonth ?? this.maxSessionsOverrideMonth),
        rolloverMaxOverride: clearRolloverMaxOverride ? null : (rolloverMaxOverride ?? this.rolloverMaxOverride),
        heldSessions: heldSessions,
        frozenFrom: frozenFrom,
        heldFrom: heldFrom,
        heldUntil: heldUntil,
        paymentIntentId: paymentIntentId,
        bankPaymentStatus: bankPaymentStatus,
        bankOwnerProcessing: bankOwnerProcessing,
        purchaseCredits: purchaseCredits,
        paymentMethod: paymentMethod,
        renewalDueOn: renewalDueOn,
        cashReceiptKey: cashReceiptKey,
        billingPeriodStart: clearBillingPeriod ? billingPeriodStart : (billingPeriodStart ?? this.billingPeriodStart),
        billingPeriodEnd: clearBillingPeriod ? billingPeriodEnd : (billingPeriodEnd ?? this.billingPeriodEnd),
        billingPeriodInvoiceId: clearBillingPeriod ? billingPeriodInvoiceId : (billingPeriodInvoiceId ?? this.billingPeriodInvoiceId),
      );

  Map<String, dynamic> toJson() => {
        "planId": planId,
        "status": status,
        "startDate": startDate,
        if (entryId != null && entryId!.isNotEmpty) "entryId": entryId,
        if (primary) "primary": true,
        if (bookedIds.isNotEmpty) "bookedIds": bookedIds,
        if (termMonths != null) "termMonths": termMonths,
        if (subscriptionId != null) "subscriptionId": subscriptionId,
        if (cancelsAt != null) "cancelsAt": cancelsAt,
        if (rolloverSessions != 0) "rolloverSessions": rolloverSessions,
        if (rolloverMonth != null) "rolloverMonth": rolloverMonth,
        if (endsAt != null) "endsAt": endsAt,
        if (priceCents != null) "priceCents": priceCents,
        if (isCustomPrice) "isCustomPrice": true,
        if (maxSessionsOverride != null) "maxSessionsOverride": maxSessionsOverride,
        if (maxSessionsOverrideMonth != null) "maxSessionsOverrideMonth": maxSessionsOverrideMonth,
        if (rolloverMaxOverride != null) "rolloverMaxOverride": rolloverMaxOverride,
        if (heldSessions != null) "heldSessions": heldSessions,
        if (frozenFrom != null) "frozenFrom": frozenFrom,
        if (heldFrom != null) "heldFrom": heldFrom,
        if (heldUntil != null) "heldUntil": heldUntil,
        if (paymentIntentId != null) "paymentIntentId": paymentIntentId,
        if (bankPaymentStatus != null) "bankPaymentStatus": bankPaymentStatus,
        if (bankOwnerProcessing != null) "bankOwnerProcessing": bankOwnerProcessing,
        if (purchaseCredits.isNotEmpty)
          "purchaseCredits": [for (final credit in purchaseCredits) credit.toJson()],
        if (paymentMethod != null) "paymentMethod": paymentMethod,
        if (renewalDueOn != null) "renewalDueOn": renewalDueOn,
        if (cashReceiptKey != null) "cashReceiptKey": cashReceiptKey,
        if (billingPeriodStart != null) "billingPeriodStart": billingPeriodStart,
        if (billingPeriodEnd != null) "billingPeriodEnd": billingPeriodEnd,
        if (billingPeriodInvoiceId != null) "billingPeriodInvoiceId": billingPeriodInvoiceId,
      };
}
