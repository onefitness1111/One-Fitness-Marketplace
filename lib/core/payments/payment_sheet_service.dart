import "package:flutter/foundation.dart" show kIsWeb;
import "package:flutter_stripe/flutter_stripe.dart";
import "../../data/models/billing_address.dart";
import "../analytics/meta_events.dart";
import "../platform/host_platform.dart";
import "../platform/web_fallback.dart";
import "../supabase/supabase_service.dart";

/// Result of an in-app purchase attempt. [cancelled] is separated from
/// [error] on purpose: backing out of the sheet is a normal thing to do and
/// must not be reported as a failure.
class PaymentResult {
  const PaymentResult.success({
    this.receipt,
    this.bankProcessing = false,
    this.amountCents,
    this.chargeId,
  })  : cancelled = false,
        error = null,
        noPaymentNeeded = false;
  const PaymentResult.cancelled()
      : cancelled = true,
        error = null,
        noPaymentNeeded = false,
        receipt = null,
        bankProcessing = false,
        amountCents = null,
        chargeId = null;
  const PaymentResult.failed(String message)
      : cancelled = false,
        error = message,
        noPaymentNeeded = false,
        receipt = null,
        bankProcessing = false,
        amountCents = null,
        chargeId = null;

  /// The purchase went through with nothing to collect right now — a
  /// future-dated billing anchor can make the first invoice $0.
  const PaymentResult.nothingDue({this.receipt, this.amountCents, this.chargeId})
      : cancelled = false,
        error = null,
        noPaymentNeeded = true,
        bankProcessing = false;

  final bool cancelled;
  final String? error;
  final bool noPaymentNeeded;

  /// Prorated first charge and the next full bill, when this was a membership.
  final String? receipt;

  /// The sheet closed while a bank debit is still processing. The plan is
  /// turned on, but the money has not cleared, so this is not "Payment received".
  final bool bankProcessing;

  /// What create-payment-intent (or the product / single-session intent)
  /// said to charge, in cents. Null when this attempt never got that far.
  final int? amountCents;

  /// PaymentIntent id, or the subscription id when that is all the server
  /// returned. Lets one card charge be recorded once. Not shown to anyone
  /// and not sent with the event.
  final String? chargeId;

  bool get ok => error == null && !cancelled;
}

int? _intentAmountCents(Map<String, dynamic> intent) {
  final raw = intent["amountCents"];
  if (raw is int) return raw;
  if (raw is num) return raw.round();
  return null;
}

String? _intentChargeId(Map<String, dynamic> intent) {
  for (final key in ["paymentIntentId", "subscriptionId"]) {
    final value = intent[key];
    if (value is String && value.isNotEmpty) return value;
  }
  return null;
}

/// Runs a purchase entirely inside the app using Stripe's native Payment
/// Sheet — no browser, no hosted page, no redirect back.
///
/// Card data is collected by Stripe's own UI and sent directly to Stripe
/// against the PaymentIntent's client secret; it never reaches this app or
/// our backend, and saved cards are Stripe Customer/PaymentMethod objects.
/// That's what keeps the whole thing out of PCI scope.
///
/// Which tender types appear is decided per product type by the server (see
/// create-payment-intent): memberships get card + ACH, packages additionally
/// get Apple Pay. Cash is not a Stripe method. Purchase for client records
/// it on its own, with no Payment Sheet and no charge.
/// The Apple Pay merchant identifier this build is entitled to use, or ""
/// when Apple Pay isn't set up.
///
/// Unlike the publishable key this CANNOT come from the server: it has to
/// match the `com.apple.developer.in-app-payments` entitlement compiled
/// into the binary, so a value the app wasn't signed for is worse than no
/// value at all. Supply it at build time:
///
///   flutter build ipa --dart-define=APPLE_PAY_MERCHANT_ID=merchant.com.onefitness.onefitness
///
/// Turning Apple Pay on takes three things, all of them outside this file:
///   1. A Merchant ID registered at developer.apple.com, and Apple Pay
///      enabled for it on the Stripe dashboard.
///   2. The Apple Pay capability added to the Runner target in Xcode, which
///      writes that same id into ios/Runner/Runner.entitlements.
///   3. This define, set to the same id, at build time.
///
/// Until all three are done this stays empty and the sheet offers cards and
/// ACH only — which is what it did anyway, since an unentitled Apple Pay
/// request can't succeed.
const kApplePayMerchantId = String.fromEnvironment("APPLE_PAY_MERCHANT_ID");

/// Whether this build can offer Apple Pay at all.
///
/// Asking the sheet for Apple Pay without a merchant identifier doesn't
/// just drop the Apple Pay button — iOS throws out of `initPaymentSheet`
/// before the sheet opens, so the whole payment dies, cards included:
///
///   `merchantIdentifier` is required, but none was found. Ensure you are
///   passing this to initStripe your StripeProvider.
///
/// which is what a coach saw instead of a "Take payment" sheet. Anything
/// that offers Apple Pay has to check this first.
bool get applePayConfigured => kApplePayMerchantId.isNotEmpty;

/// iOS silently refuses to present the native Payment Sheet while another
/// modal (the "how would you like to pay" sheet) is still animating closed —
/// no error, the tap just does nothing. Give the dismissal time to finish.
Future<void> _letIosSettle() async {
  if (!kIsWeb && hostIsIOS) {
    await Future<void>.delayed(const Duration(milliseconds: 600));
  }
}

/// Hands the saved billing address to the sheet so it is attached to the
/// card instead of being asked for a second time inside Stripe's form.
BillingDetails? _billingDetails(BillingAddress? a) => a == null
    ? null
    : BillingDetails(
        address: Address(
          line1: a.line1,
          line2: a.line2.isEmpty ? null : a.line2,
          city: a.city,
          state: a.state,
          postalCode: a.postalCode,
          country: a.country,
        ),
      );

const _billingConfig = BillingDetailsCollectionConfiguration(
  address: AddressCollectionMode.never,
  attachDefaultsToPaymentMethod: true,
);

/// The address is already on the Stripe customer. Attach it to the new
/// payment method without putting the street on this device.
const _storedBillingConfig = BillingDetailsCollectionConfiguration(
  address: AddressCollectionMode.never,
  attachDefaultsToPaymentMethod: true,
);

BillingDetailsCollectionConfiguration? _collectionFor(
  BillingAddress? billing, {
  bool useStoredBilling = false,
  bool collectFullBilling = false,
}) {
  if (collectFullBilling) return _fullBillingConfig;
  if (billing != null) return _billingConfig;
  if (useStoredBilling) return _storedBillingConfig;
  return null;
}

const _fullBillingConfig = BillingDetailsCollectionConfiguration(
  name: CollectionMode.always,
  address: AddressCollectionMode.full,
  attachDefaultsToPaymentMethod: true,
);

class PaymentSheetService {
  /// Set once per process, the first time a sheet is opened. The key comes
  /// from the backend rather than being compiled in, so rotating it or
  /// moving between test and live keys needs no app release.
  static String? _configuredKey;

  /// Points the SDK at the right account, once per key.
  ///
  /// The merchant identifier has to be set BEFORE applySettings(), and both
  /// sheet entry points go through here so neither can configure the SDK
  /// differently from the other.
  static Future<void> _configureStripe(String publishableKey) async {
    if (_configuredKey == publishableKey) return;
    Stripe.publishableKey = publishableKey;
    if (applePayConfigured) Stripe.merchantIdentifier = kApplePayMerchantId;
    await Stripe.instance.applySettings();
    _configuredKey = publishableKey;
  }

  /// Merchandise checkout. Same sheet and the same PCI posture as [purchase];
  /// it just resolves against the product catalogue instead of plans, and the
  /// server checks stock before taking anything.
  static Future<PaymentResult> purchaseProduct({
    required String productId,
    required String size,
    int quantity = 1,
    required String businessName,
    BillingAddress? billing,
    bool useStoredBilling = false,
  }) async {
    if (kIsWeb) {
      return const PaymentResult.failed(kAvailableInMobileApp);
    }
    final Map<String, dynamic> intent;
    try {
      intent = await SupabaseService.createProductPayment(
        productId: productId,
        size: size,
        quantity: quantity,
      );
    } catch (e) {
      return PaymentResult.failed(e.toString().replaceFirst("Exception: ", ""));
    }
    final result = await _present(
      intent,
      businessName,
      billing,
      useStoredBilling: useStoredBilling,
      checkoutContentType: MetaEvents.contentProduct,
    );
    if (!result.ok || result.noPaymentNeeded) return result;
    // A product can be paid by bank debit. The shop screen does not read
    // this flag, so its confirmation text stays "Payment received". The
    // flag is what keeps that debit out of a card Purchase event.
    final bankProcessing = await _leftProcessing(intent);
    if (!bankProcessing) return result;
    return PaymentResult.success(
      receipt: result.receipt,
      bankProcessing: true,
      amountCents: result.amountCents,
      chargeId: result.chargeId,
    );
  }

  /// Pay for ONE session. Returns the result and the PaymentIntent id, which
  /// the caller hands to confirmSingleSession so the server can credit + book.
  static Future<(PaymentResult, String?)> purchaseSingleSession({
    required String sessionType,
    required String trainerId,
    required String date,
    required int slot,
    required String discipline,
    String? locationName,
    required String businessName,
    BillingAddress? billing,
  }) async {
    if (kIsWeb) {
      return (const PaymentResult.failed(kAvailableInMobileApp), null);
    }
    final Map<String, dynamic> intent;
    try {
      intent = await SupabaseService.createSingleSessionPayment(
        sessionType: sessionType,
        trainerId: trainerId,
        date: date,
        slot: slot,
        discipline: discipline,
        locationName: locationName,
      );
    } catch (e) {
      return (PaymentResult.failed(e.toString().replaceFirst("Exception: ", "")), null);
    }
    final result = await _present(
      intent,
      businessName,
      billing,
      checkoutContentType: MetaEvents.contentSingleSession,
    );
    return (result, intent["paymentIntentId"] as String?);
  }

  /// The signed-in client paying off what they owe (uncollected late-cancel /
  /// no-show fees). The server picks the amount from their balance.
  static Future<PaymentResult> payBalance({required String businessName, BillingAddress? billing}) async {
    if (kIsWeb) {
      return const PaymentResult.failed(kAvailableInMobileApp);
    }
    final Map<String, dynamic> intent;
    try {
      intent = await SupabaseService.createBalancePayment();
    } catch (e) {
      return PaymentResult.failed(e.toString().replaceFirst("Exception: ", ""));
    }
    if (intent["error"] != null) return PaymentResult.failed(intent["error"].toString());
    if (intent["requiresPayment"] == false) return const PaymentResult.success();
    final result = await _present(intent, businessName, billing, collectFullBilling: true);
    if (!result.ok) return result;
    final paymentIntentId = intent["paymentIntentId"] as String?;
    if (paymentIntentId == null || paymentIntentId.isEmpty) {
      return const PaymentResult.failed("The payment did not finish.");
    }
    try {
      final confirmed = await SupabaseService.confirmBalancePayment(paymentIntentId);
      if (confirmed["pending"] == true || confirmed["processing"] == true) {
        final message = confirmed["message"]?.toString().trim();
        return PaymentResult.success(
          bankProcessing: true,
          receipt: (message == null || message.isEmpty)
              ? "Bank payment processing, usually 3 to 5 business days"
              : message,
        );
      }
      if (confirmed["error"] != null) return PaymentResult.failed(confirmed["error"].toString());
    } catch (e) {
      return PaymentResult.failed(e.toString().replaceFirst("Exception: ", ""));
    }
    return const PaymentResult.success();
  }

  /// Saving a card without buying anything — Profile Settings → Payment
  /// Details → "Add card". Same sheet, in setup mode: the card is attached
  /// to the client's Stripe Customer for later charges (renewals, a
  /// cancellation fee) and nothing is charged now.
  /// A new card for an off-session charge. Stripe collects the full billing
  /// address and attaches it to the payment method. Pass [billing] only when
  /// the viewer is allowed to see the address already on file.
  static Future<PaymentResult> saveCardForCharge({
    required String clientId,
    required String businessName,
    BillingAddress? billing,
  }) async {
    if (kIsWeb) return const PaymentResult.failed(kAvailableInMobileApp);
    final setup = await SupabaseService.chargeClient(clientId: clientId, action: "setup");
    final clientSecret = setup["setupIntentClientSecret"] as String?;
    final publishableKey = setup["publishableKey"] as String?;
    if (clientSecret == null || clientSecret.isEmpty || publishableKey == null || publishableKey.isEmpty) {
      return const PaymentResult.failed("Couldn't start the card form.");
    }
    await _configureStripe(publishableKey);
    try {
      await Stripe.instance.initPaymentSheet(
        paymentSheetParameters: SetupPaymentSheetParameters(
          setupIntentClientSecret: clientSecret,
          customerId: setup["customerId"] as String?,
          customerEphemeralKeySecret: setup["ephemeralKey"] as String?,
          merchantDisplayName: businessName,
          billingDetails: _billingDetails(billing),
          billingDetailsCollectionConfiguration: _fullBillingConfig,
          allowsDelayedPaymentMethods: false,
        ),
      );
      await _letIosSettle();
      await Stripe.instance.presentPaymentSheet();
      return const PaymentResult.success();
    } on StripeException catch (e) {
      if (e.error.code == FailureCode.Canceled) return const PaymentResult.cancelled();
      return PaymentResult.failed(e.error.localizedMessage ?? e.error.message ?? "Couldn't save that card.");
    } catch (e) {
      return PaymentResult.failed(e.toString().replaceFirst("Exception: ", ""));
    }
  }

  static Future<PaymentResult> addPaymentMethod({
    required String businessName,
    String? clientId,
    BillingAddress? billing,
    bool useStoredBilling = false,
  }) async {
    if (billing == null && !useStoredBilling) {
      return const PaymentResult.failed("Add a billing address before saving a payment method.");
    }
    if (kIsWeb) {
      return const PaymentResult.failed(kAvailableInMobileApp);
    }
    final Map<String, dynamic> setup;
    try {
      setup = await SupabaseService.createSetupIntent(clientId: clientId);
    } catch (e) {
      return PaymentResult.failed(e.toString().replaceFirst("Exception: ", ""));
    }

    final clientSecret = setup["setupIntentClientSecret"] as String?;
    final publishableKey = setup["publishableKey"] as String?;
    if (clientSecret == null || clientSecret.isEmpty) {
      return const PaymentResult.failed("Couldn't start — please try again.");
    }
    if (publishableKey == null || publishableKey.isEmpty) {
      return const PaymentResult.failed(
        "Payments aren't configured yet — the Stripe publishable key is missing on the server.",
      );
    }
    await _configureStripe(publishableKey);

    try {
      await Stripe.instance.initPaymentSheet(
        paymentSheetParameters: SetupPaymentSheetParameters(
          setupIntentClientSecret: clientSecret,
          customerId: setup["customerId"] as String?,
          customerEphemeralKeySecret: setup["ephemeralKey"] as String?,
          merchantDisplayName: businessName,
          billingDetails: _billingDetails(billing),
          billingDetailsCollectionConfiguration: _collectionFor(billing, useStoredBilling: useStoredBilling),
          allowsDelayedPaymentMethods: true,
        ),
      );
      await _letIosSettle();
      await Stripe.instance.presentPaymentSheet();
      return const PaymentResult.success();
    } on StripeException catch (e) {
      if (e.error.code == FailureCode.Canceled) return const PaymentResult.cancelled();
      return PaymentResult.failed(e.error.localizedMessage ?? e.error.message ?? "Couldn't save that card.");
    } catch (e) {
      return PaymentResult.failed(e.toString().replaceFirst("Exception: ", ""));
    }
  }

  static Future<PaymentResult> purchase({
    required String planId,
    String? couponCode,
    String? targetClientId,
    String paymentMethod = "card",
    required String businessName,
    int? priceOverrideCents,
    String? accessExpiresAt,
    BillingAddress? billing,
    bool useStoredBilling = false,
    bool fullFirstCharge = false,
    /// Set by a client's own checkout. Staff purchase-for-client leaves
    /// this null so that sale is not reported.
    String? checkoutContentType,
  }) async {
    // The native sheet is iOS/Android only. Web would need Stripe Elements,
    // which this app doesn't ship — failing loudly beats silently doing
    // nothing on a platform where the sheet can't appear.
    if (kIsWeb) {
      return const PaymentResult.failed(kAvailableInMobileApp);
    }

    final Map<String, dynamic> intent;
    try {
      intent = await SupabaseService.createPaymentIntent(
        planId: planId,
        couponCode: couponCode,
        targetClientId: targetClientId,
        paymentMethod: paymentMethod,
        priceOverrideCents: priceOverrideCents,
        accessExpiresAt: accessExpiresAt,
        fullFirstCharge: fullFirstCharge,
      );
    } catch (e) {
      return PaymentResult.failed(e.toString().replaceFirst("Exception: ", ""));
    }

    final result = await _present(
      intent,
      businessName,
      billing,
      useStoredBilling: useStoredBilling,
      checkoutContentType: checkoutContentType,
    );
    if (!result.ok) return result;
    final bankProcessing = await _leftProcessing(intent, selectedAch: paymentMethod == "ach");
    final receipt = intent["receiptText"] as String?;
    if (result.noPaymentNeeded) {
      return receipt == null || receipt.isEmpty
          ? result
          : PaymentResult.nothingDue(
              receipt: receipt,
              amountCents: result.amountCents,
              chargeId: result.chargeId,
            );
    }
    if ((receipt == null || receipt.isEmpty) && !bankProcessing) return result;
    return PaymentResult.success(
      receipt: receipt,
      bankProcessing: bankProcessing,
      amountCents: result.amountCents,
      chargeId: result.chargeId,
    );
  }

  /// Package renewal. The caller has already asked the client to confirm.
  /// The sheet then charges the card on file (or lets them add one).
  /// Returns the payment id so the confirmation can be sent once.
  static Future<(PaymentResult, String?)> purchasePackageRenewal({
    required String planId,
    required String enrollmentStart,
    required String businessName,
    BillingAddress? billing,
    bool useStoredBilling = false,
  }) async {
    if (kIsWeb) {
      return (const PaymentResult.failed(kAvailableInMobileApp), null);
    }
    final Map<String, dynamic> intent;
    try {
      intent = await SupabaseService.createPaymentIntent(
        planId: planId,
        renewalEnrollmentStart: enrollmentStart,
      );
    } catch (e) {
      return (PaymentResult.failed(e.toString().replaceFirst("Exception: ", "")), null);
    }
    if (intent["alreadyRenewed"] == true) {
      return (const PaymentResult.success(), intent["paymentIntentId"] as String?);
    }
    final result = await _present(
      intent,
      businessName,
      billing,
      useStoredBilling: useStoredBilling,
      checkoutContentType: MetaEvents.contentPackage,
    );
    if (!result.ok || result.noPaymentNeeded) return (result, intent["paymentIntentId"] as String?);
    final bankProcessing = await _leftProcessing(intent);
    if (!bankProcessing) return (result, intent["paymentIntentId"] as String?);
    return (
      PaymentResult.success(
        receipt: result.receipt,
        bankProcessing: true,
        amountCents: result.amountCents,
        chargeId: result.chargeId,
      ),
      intent["paymentIntentId"] as String?,
    );
  }

  /// True when the PaymentIntent is still with the bank. A failed lookup
  /// trusts the tender the person picked, so a bank payment is not described
  /// as received.
  static Future<bool> _leftProcessing(Map<String, dynamic> intent, {bool selectedAch = false}) async {
    final secret = intent["clientSecret"] as String?;
    if (secret == null || secret.isEmpty) return selectedAch;
    try {
      final retrieved = await Stripe.instance.retrievePaymentIntent(secret);
      return retrieved.status == PaymentIntentsStatus.Processing;
    } catch (_) {
      return selectedAch;
    }
  }

  /// Everything from "we have an intent" to "the sheet closed" — shared by
  /// the plan and product flows so the two can't drift apart on Apple Pay
  /// handling, key configuration or cancellation semantics.
  static Future<PaymentResult> _present(
    Map<String, dynamic> intent,
    String businessName,
    BillingAddress? billing, {
    bool collectFullBilling = false,
    bool useStoredBilling = false,
    String? checkoutContentType,
  }) async {
    final amountCents = _intentAmountCents(intent);
    final chargeId = _intentChargeId(intent);
    if (intent["requiresPayment"] == false) {
      return PaymentResult.nothingDue(amountCents: amountCents, chargeId: chargeId);
    }

    final clientSecret = intent["clientSecret"] as String?;
    final publishableKey = intent["publishableKey"] as String?;
    if (clientSecret == null || clientSecret.isEmpty) {
      return const PaymentResult.failed("Couldn't start the payment — please try again.");
    }
    if (publishableKey == null || publishableKey.isEmpty) {
      return const PaymentResult.failed(
        "Payments aren't configured yet — the Stripe publishable key is missing on the server.",
      );
    }

    await _configureStripe(publishableKey);

    final allowed = (intent["allowedMethods"] as Map?)?.cast<String, dynamic>() ?? const {};
    // The server's flag says whether this PRODUCT may offer Apple Pay;
    // [applePayConfigured] says whether this BUILD can. Both must hold.
    final applePayAllowed = allowed["applePay"] == true && applePayConfigured;

    try {
      await Stripe.instance.initPaymentSheet(
        paymentSheetParameters: SetupPaymentSheetParameters(
          paymentIntentClientSecret: clientSecret,
          customerId: intent["customerId"] as String?,
          customerEphemeralKeySecret: intent["ephemeralKey"] as String?,
          merchantDisplayName: businessName,
          billingDetails: _billingDetails(billing),
          billingDetailsCollectionConfiguration: _collectionFor(
            billing,
            useStoredBilling: useStoredBilling,
            collectFullBilling: collectFullBilling,
          ),
          // Apple Pay is a card wallet layered on top of the sheet, so it's
          // switched on here rather than in the server's method list — and
          // only for packages, per the product-type rules, and only when
          // this build carries a merchant identifier.
          applePay: applePayAllowed
              ? const PaymentSheetApplePay(merchantCountryCode: "US")
              : null,
          // Saved cards come from the Customer above, so returning clients
          // can pay without re-entering anything.
          allowsDelayedPaymentMethods: true,
        ),
      );
      await _letIosSettle();
      if (checkoutContentType != null) {
        MetaEvents.logInitiateCheckout(amountCents: amountCents, contentType: checkoutContentType);
      }
      await Stripe.instance.presentPaymentSheet();
      return PaymentResult.success(amountCents: amountCents, chargeId: chargeId);
    } on StripeException catch (e) {
      if (e.error.code == FailureCode.Canceled) return const PaymentResult.cancelled();
      return PaymentResult.failed(e.error.localizedMessage ?? e.error.message ?? "Payment failed.");
    } catch (e) {
      return PaymentResult.failed(e.toString().replaceFirst("Exception: ", ""));
    }
  }
}
