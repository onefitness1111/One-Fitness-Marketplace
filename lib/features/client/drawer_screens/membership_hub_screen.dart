import "dart:async";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "../../../core/analytics/meta_events.dart";
import "../../../core/navigation/local_back_stack.dart";
import "../../../core/payments/bank_payment_copy.dart";
import "../../../core/payments/cash_purchase.dart";
import "../../../core/payments/membership_price.dart";
import "../../../core/payments/membership_proration.dart";
import "../../../core/payments/payment_method_picker.dart";
import "../../../data/models/coupon.dart";
import "../../../core/payments/payment_sheet_service.dart";
import "../../../core/session/prompt_data.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/domain_labels.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/utils/freeze_utils.dart";
import "../../../core/utils/membership_utils.dart";
import "../../../core/widgets/billing_address_form.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/client_info.dart";
import "../../../data/models/client_plan.dart";
import "../../../data/models/membership_plan.dart";
import "../../../data/providers/client_providers.dart";
import "../../../core/utils/merge_token_utils.dart";
import "../../../data/models/waiver_doc.dart";
import "../../../data/providers/platform_settings_provider.dart";
import "../../../data/providers/trainer_providers.dart";
import "add_phone_screen.dart";
import "waiver_signing_screen.dart";
import "../../shared/membership_access_view.dart";
import "../../../core/utils/membership_entries.dart";

/// Mirrors MembershipsHub.jsx — current plan status (reusing the same badge
/// shown on the Dashboard), plan details, browse-and-buy for a client with
/// no plan yet, and two self-service actions for a client who already has
/// one: Change Access (real Stripe proration, a billing-cycle reset, or a
/// scheduled switch at next renewal) and Cancel (schedules the real Stripe
/// subscription to end at the close of the current billing period — access
/// and billing both run through what's already paid for; no fee, no
/// refund). Pausing/freezing is deliberately NOT self-service here — that
/// stays coach/owner-only (see freeze-membership/unfreeze-membership's own
/// server-side role check, and the coach-side client-profile screen) — a
/// paused client only ever sees a read-only status banner and a pointer to
/// ask their coach.
/// Trimmed vs. the web app: no referral-email capture and no card/ACH
/// choice (this app is card-only) — both scoped out in Part 8.
class MembershipHubScreen extends ConsumerStatefulWidget {
  const MembershipHubScreen({super.key, this.onPurchased});

  /// Called once a plan purchase has activated, so the shell can carry the
  /// client back to a session they were part-way through booking.
  final VoidCallback? onPurchased;

  @override
  ConsumerState<MembershipHubScreen> createState() => _MembershipHubScreenState();
}

class _MembershipHubScreenState extends ConsumerState<MembershipHubScreen> {
  String? _busyPlanId;
  String? _error;
  bool _browsing = false;
  /// The one selected chip in the Available Plans filter row.
  ///
  /// Kind and category used to be two separate controls — pills for
  /// Memberships/Packages, and a second row of tiles per category that
  /// scrolled to a heading rather than filtering. One row of chips that all
  /// behave the same way is less to explain, and on a phone filtering to a
  /// category beats being dropped at its heading with the rest still below.
  ///
  /// `all`, `kind:<PlanKind.name>`, or `cat:<category name>`.
  String _filter = "all";
  String? _timingChoicePlanId;
  String? _prorateChoicePlanId;
  bool _cancelBusy = false;
  bool _catalog = false;
  bool _othersOpen = false;
  String? _openEntryKey;
  MorphOrigin? _membershipOrigin;

  /// The held plan (other than the primary one) being cancelled / kept.
  String? _heldBusyPlanId;

  /// Live subscription price, for a membership sold before the agreed price
  /// was stored on the plan entry. Null until that read comes back.
  int? _stripeRenewalCents;
  String? _nextRenewalDate;
  String? _priceAskedFor;

  void _ensureSubscriptionPrice(ClientInfo info, MembershipPlan? plan) {
    if (plan == null || plan.kind != PlanKind.membership) return;
    if (info.stripeSubscriptionId == null) return;
    if (_priceAskedFor == info.id) return;
    _priceAskedFor = info.id;
    final clientId = info.id;
    Future.microtask(() async {
      try {
        final terms = await SupabaseService.ownerSubscriptionTerms(clientId: clientId);
        if (!mounted || _priceAskedFor != clientId) return;
        setState(() {
          _stripeRenewalCents = (terms["renewalPriceCents"] as num?)?.round();
          _nextRenewalDate = terms["nextRenewalDate"] as String?;
        });
      } catch (_) {
        // The list price still shows if the subscription can't be read.
      }
    });
  }

  ResolvedMembershipPrice _agreed(ClientInfo info, MembershipPlan plan) => priceForClientPlan(
        info: info,
        planId: plan.id,
        listPriceCents: plan.priceCents,
        stripePriceCents: plan.id == info.membershipPlanId && plan.kind == PlanKind.membership ? _stripeRenewalCents : null,
        useStripe: plan.id == info.membershipPlanId && plan.kind == PlanKind.membership,
      );

  /// The plan's own contract, open for signing, and the plan to carry on
  /// buying once it's signed.
  WaiverDoc? _signingContract;
  MembershipPlan? _afterContractPlan;

  /// Set when a client without a phone number tries to buy — the plan to
  /// carry on buying once they've added one.
  MembershipPlan? _afterPhonePlan;

  /// A phone number is only asked for at the point it's needed: buying a
  /// plan commits the client to in-person sessions their coach has to
  /// coordinate. Signup itself doesn't require one.
  bool _needsPhone(ClientInfo info) => (info.phone ?? "").trim().isEmpty;

  /// This plan's contract when the client hasn't signed the current version
  /// of it — null when the plan has no contract, or it's already signed.
  WaiverDoc? _unsignedContractFor(MembershipPlan plan) {
    final signatures = ref.read(clientRecordProvider).signatures;
    for (final doc in ref.read(waiversProvider)) {
      if (doc.archived || !doc.required) continue;
      if (doc.scope != "plan" || doc.planId != plan.id) continue;
      if (!PromptData.signaturesKnown) return null;
      final signed = signatures.where((s) => s.docId == doc.id);
      final equivalents = ref.read(waiverEquivalentsProvider);
      if (signed.isEmpty || !signed.any((s) => isCurrentSignature(s, doc, equivalents: equivalents))) return doc;
    }
    return null;
  }
  final _couponController = TextEditingController();
  Coupon? _couponMatch;
  String _couponChecked = "";
  bool _couponChecking = false;
  int _couponGen = 0;

  /// The code on screen, if check_coupon has already answered for it.
  Coupon? get _shownCoupon {
    final code = _couponController.text.trim().toUpperCase();
    if (code.isEmpty || code != _couponChecked) return null;
    return _couponMatch;
  }

  Future<Coupon?> _lookupCoupon(String raw) async {
    final code = raw.trim();
    if (code.isEmpty) {
      if (mounted) {
        setState(() {
          _couponMatch = null;
          _couponChecked = "";
          _couponChecking = false;
        });
      }
      return null;
    }
    final gen = ++_couponGen;
    if (mounted) setState(() => _couponChecking = true);
    try {
      final found = await SupabaseService.checkCoupon(code);
      if (!mounted || gen != _couponGen) return found;
      setState(() {
        _couponMatch = found;
        _couponChecked = code.toUpperCase();
        _couponChecking = false;
      });
      return found;
    } catch (_) {
      if (!mounted || gen != _couponGen) return null;
      setState(() {
        _couponMatch = null;
        _couponChecked = code.toUpperCase();
        _couponChecking = false;
      });
      return null;
    }
  }

  /// Anchors for the category tiles to scroll to, keyed `view::category`
  /// because the browse list and the full catalogue are separate views that
  /// can both show a section of the same name. Only one is ever mounted at a
  /// time, but keeping them distinct means a GlobalKey is never claimed twice
  /// if that stops being true.
  final Map<String, GlobalKey> _sectionKeys = {};

  GlobalKey _sectionKey(String view, String category) =>
      _sectionKeys.putIfAbsent("$view::$category", () => GlobalKey());

  void _jumpToSection(String view, String category) {
    final ctx = _sectionKey(view, category).currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
      // Leaves the heading just below the top edge rather than flush against
      // it, so it doesn't read as cut off.
      alignment: 0.02,
    );
  }

  @override
  void dispose() {
    _couponController.dispose();
    super.dispose();
  }

  Future<void> _buy(String clientId, MembershipPlan plan) async {
    final couponCode = _couponController.text.trim();
    if (couponCode.isNotEmpty && await _lookupCoupon(couponCode) == null) {
      if (!mounted) return;
      setState(() => _error = "That coupon code isn't valid or is no longer active.");
      return;
    }
    setState(() {
      _busyPlanId = plan.id;
      _error = null;
    });
    // Asked for before anything else, so the client isn't sent back to a
    // form after signing a contract.
    if (_needsPhone(ref.read(clientInfoProvider))) {
      setState(() {
        _busyPlanId = null;
        _afterPhonePlan = plan;
      });
      return;
    }
    // A plan can carry its own contract — it has to be read and signed
    // before the plan can be bought at all.
    final contract = _unsignedContractFor(plan);
    if (contract != null) {
      setState(() {
        _busyPlanId = null;
        _signingContract = contract;
        _afterContractPlan = plan;
      });
      return;
    }

    try {
      if (plan.priceCents <= 0) {
        // Free plan — no Stripe involved. Goes through the server rather
        // than writing the row directly: `plans` is a grant (it unlocks
        // intake forms), so client-side writes to it are reverted by
        // prevent_membership_self_grant.
        await SupabaseService.enrollFreePlan(plan.id, clientId: clientId);
        final enrollment = ClientPlanEnrollment(
          planId: plan.id,
          status: "active",
          startDate: isoToday(),
          termMonths: plan.termMonths,
        );
        ref.read(clientInfoProvider.notifier).update(
              (i) => i.copyWith(
                // Mirrors the server's rule: a program never touches the
                // slot; a package only takes it when nothing holds it; a
                // membership always does.
                membershipPlanId: isProgramKind(plan.kind)
                    ? i.membershipPlanId
                    : (plan.kind == PlanKind.membership || i.membershipPlanId == null ? plan.id : i.membershipPlanId),
                plans: [...i.plans.where((e) => e.planId != plan.id), enrollment],
              ),
            );
      } else {
        // Which tenders are offered depends on the product type, not a
        // global setting: a membership takes card/debit/ACH, a package also
        // takes Apple Pay.
        if (!mounted) return;
        final tender = await showPaymentMethodPicker(context, plan);
        if (tender == null) {
          if (mounted) setState(() => _busyPlanId = null);
          return;
        }

        // Native Payment Sheet — card entry and confirmation happen in-app,
        // with no browser and nothing to redirect back from. The plan is
        // granted by stripe-webhook. A card waits for success. A bank
        // payment that is still processing is granted then, so it can be
        // used while the bank finishes.
        // Billing address first — the same step as Add payment method.
        if (!mounted) return;
        final billing = await collectBillingAddress(context, clientId: clientId);
        if (!billing.proceed) {
          if (mounted) setState(() => _busyPlanId = null);
          return;
        }
        if (!mounted) return;
        final result = await PaymentSheetService.purchase(
          billing: billing.address,
          useStoredBilling: billing.storedOnFile,
          planId: plan.id,
          couponCode: couponCode.isEmpty ? null : couponCode,
          paymentMethod: tender == PayTender.ach ? "ach" : "card",
          businessName: ref.read(platformSettingsProvider).businessName,
          // A program is not one of the four content types, so it is
          // reported with packages.
          checkoutContentType: plan.kind == PlanKind.membership
              ? MetaEvents.contentMembership
              : MetaEvents.contentPackage,
        );
        if (result.cancelled) {
          if (mounted) setState(() => _busyPlanId = null);
          return;
        }
        if (!result.ok && !result.noPaymentNeeded) {
          if (mounted) setState(() => _error = result.error);
          return;
        }
        MetaEvents.logCardPurchase(
          cardSettled: !result.noPaymentNeeded && !result.bankProcessing && tender != PayTender.ach,
          amountCents: result.amountCents,
          chargeId: result.chargeId,
        );
        final membership = plan.kind == PlanKind.membership;
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(clientPurchaseSnack(
            bankProcessing: result.bankProcessing,
            membership: membership,
            receipt: result.receipt,
          ))),
        );
        }
        final activated = await _waitForActivation(clientId, plan.id);
        if (activated) widget.onPurchased?.call();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(clientPurchaseFollowUp(
                bankProcessing: result.bankProcessing,
                membership: membership,
                activated: activated,
                planName: plan.name,
              )),
            ),
          );
        }
      }
      if (mounted) setState(() => _browsing = false);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst("Exception: ", ""));
    } finally {
      if (mounted) setState(() => _busyPlanId = null);
    }
  }

  /// The plan is granted by stripe-webhook once Stripe confirms the payment,
  /// a few seconds after the sheet closes — so re-read the client row until
  /// it shows up (up to ~30s) and put it on screen straight away, instead of
  /// only after the app is reopened.
  Future<bool> _waitForActivation(String clientId, String planId) async {
    for (var attempt = 0; attempt < 15; attempt++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted) return false;
      try {
        final fresh = await SupabaseService.loadClientById(clientId);
        if (fresh == null) continue;
        final active = fresh.membershipPlanId == planId || fresh.plans.any((e) => e.planId == planId && e.status == "active");
        if (active) {
          ref.read(clientInfoProvider.notifier).update((_) => fresh);
          return true;
        }
      } catch (_) {
        // A dropped request just means try again on the next tick.
      }
    }
    return false;
  }

  /// Cancel one of several plans the client holds, leaving the rest alone.
  /// A paid one runs to its paid-through date; a free one ends now.
  Future<void> _cancelHeld(MembershipPlan p, {String? entryKey}) async {
    setState(() {
      _heldBusyPlanId = p.id;
      _error = null;
    });
    Map<String, dynamic> preview;
    try {
      preview = await SupabaseService.cancelMembership(preview: true, planId: p.id, entryId: entryKey);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst("Exception: ", "");
          _heldBusyPlanId = null;
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() => _heldBusyPlanId = null);
    final endsAt = preview["periodEndsAt"] as String?;
    final fee = (preview["feeCents"] as num?)?.toInt() ?? 0;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: Text("Cancel ${p.name}?", style: TextStyle(color: AppColors.txt, fontSize: 16, fontWeight: FontWeight.w800)),
        content: Text(
          [
            endsAt != null
                ? "It won't renew and you won't be charged for it again. You can keep using it until ${niceDate(endsAt)}."
                : "This ends it now.",
            "Your other plans aren't affected.",
            if (fee > 0) "An early termination fee of \$${(fee / 100).toStringAsFixed(2)} applies.",
          ].join(" "),
          style: TextStyle(color: AppColors.mute, fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text("Never mind")),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppColors.errorText),
            child: const Text("Cancel plan", style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _heldBusyPlanId = p.id);
    try {
      final result = await SupabaseService.cancelMembership(planId: p.id, entryId: entryKey);
      final cancelsAt = result["cancelsAt"] as String?;
      ref.read(clientInfoProvider.notifier).update((i) {
        if (entryKey == null) {
          return i.copyWith(plans: [
            for (final e in i.plans)
              e.planId == p.id && e.status == "active"
                  ? (cancelsAt != null ? e.copyWith(cancelsAt: cancelsAt) : e.copyWith(status: "cancelled"))
                  : e,
          ]);
        }
        final local = cancelMembershipEntry(i, ref.read(membershipPlansProvider), entryKey, cancelsAt: cancelsAt);
        return i.copyWith(
          plans: local.plans,
          membershipPlanId: local.nextPlanId,
          clearMembershipPlanId: local.clearedSlot,
        );
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst("Exception: ", ""));
    } finally {
      if (mounted) setState(() => _heldBusyPlanId = null);
    }
  }

  /// Undo a scheduled cancellation of one held plan.
  Future<void> _keepHeld(MembershipPlan p, {String? entryKey}) async {
    setState(() {
      _heldBusyPlanId = p.id;
      _error = null;
    });
    try {
      await SupabaseService.cancelMembership(resume: true, planId: p.id, entryId: entryKey);
      ref.read(clientInfoProvider.notifier).update((i) => i.copyWith(plans: [
            for (var n = 0; n < i.plans.length; n++)
              (entryKey == null ? i.plans[n].planId == p.id : membershipEntryKey(i.plans[n], n) == entryKey) && i.plans[n].status == "active"
                  ? i.plans[n].copyWith(clearCancelsAt: true)
                  : i.plans[n],
          ]));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst("Exception: ", ""));
    } finally {
      if (mounted) setState(() => _heldBusyPlanId = null);
    }
  }

  /// "Keep my membership" — undoes a cancellation scheduled for the end of
  /// the paid period, so it renews as normal again.
  Future<void> _keepMembership() async {
    setState(() {
      _cancelBusy = true;
      _error = null;
    });
    try {
      await SupabaseService.cancelMembership(resume: true);
      ref.read(clientInfoProvider.notifier).update((i) => i.copyWith(clearMembershipCancelsAt: true));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Your membership will keep renewing as normal.")),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst("Exception: ", ""));
    } finally {
      if (mounted) setState(() => _cancelBusy = false);
    }
  }

  /// Whether buying [p] replaces something or sits alongside what's held.
  ///
  /// A client holds one recurring membership plus any number of one-time
  /// packages. So a package is always an addition; a membership is a switch
  /// only when the client already has a membership (the single Stripe
  /// subscription slot) — bought on top of packages alone, it's an addition
  /// too, and the packages keep their balance.
  bool _isSwitch(ClientInfo info, MembershipPlan current, MembershipPlan p) =>
      p.kind == PlanKind.membership && current.kind == PlanKind.membership;

  /// Routes a tap on a plan card: switch the membership, or simply buy.
  void _choosePlan(ClientInfo info, MembershipPlan? current, MembershipPlan p) {
    if (current != null && _isSwitch(info, current, p)) {
      _selectPlanForSwitch(info, p);
    } else {
      _buy(info.id, p);
    }
  }

  /// A real prorated/scheduled CHANGE only makes sense paid-subscription ->
  /// paid-subscription while a real Stripe subscription already exists —
  /// anything else (switching to/from a one-time package, a free plan, or
  /// having nothing yet) has no billing cycle to prorate or schedule
  /// against, so it falls back to plain cancel-then-checkout instead.
  bool _isRealChange(ClientInfo info, MembershipPlan p) =>
      info.stripeSubscriptionId != null && p.priceCents > 0 && effectivePaymentType(p) == "subscription";

  Future<void> _selectPlanForSwitch(ClientInfo info, MembershipPlan p) async {
    if (_isRealChange(info, p)) {
      setState(() => _timingChoicePlanId = p.id);
      return;
    }
    // Switching off a plan with a real active Stripe subscription must
    // cancel that subscription first — otherwise the old subscription
    // keeps billing every month behind the client's back.
    if (info.stripeSubscriptionId != null) {
      setState(() {
        _busyPlanId = p.id;
        _error = null;
      });
      try {
        await SupabaseService.cancelMembership();
        ref.read(clientInfoProvider.notifier).update(_withMembershipEnded);
      } catch (e) {
        if (mounted) {
          setState(() {
            _error = e.toString().replaceFirst("Exception: ", "");
            _busyPlanId = null;
          });
        }
        return;
      }
    }
    await _buy(info.id, p);
  }

  Future<void> _confirmTiming(ClientInfo info, MembershipPlan p, String timing) async {
    setState(() {
      _busyPlanId = p.id;
      _error = null;
    });
    try {
      final result = await SupabaseService.changeMembershipPlan(newPlanId: p.id, timing: timing);
      if (timing == "end_of_cycle") {
        ref.read(clientInfoProvider.notifier).update(
              (i) => i.copyWith(pendingPlanId: p.id, pendingPlanEffectiveAt: result["effectiveAt"] as String?),
            );
      } else {
        ref.read(clientInfoProvider.notifier).update((i) => i.copyWith(membershipPlanId: p.id, clearPendingPlan: true));
      }
      if (mounted) {
        setState(() {
          _timingChoicePlanId = null;
          _prorateChoicePlanId = null;
          _browsing = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst("Exception: ", ""));
    } finally {
      if (mounted) setState(() => _busyPlanId = null);
    }
  }

  /// Mirrors what cancel-membership just did on the server: the membership
  /// slot is cleared AND that plan's enrollment is marked cancelled, so it
  /// stops counting as held ("Current plan") straight away.
  static ClientInfo _withMembershipEnded(ClientInfo i) => i.copyWith(
        clearMembershipPlanId: true,
        clearStripeSubscriptionId: true,
        clearPendingPlan: true,
        plans: [
          for (final e in i.plans)
            e.planId == i.membershipPlanId && e.status == "active"
                ? e.copyWith(status: "cancelled")
                : e,
        ],
      );

  Future<void> _startCancel() async {
    setState(() {
      _cancelBusy = true;
      _error = null;
    });
    Map<String, dynamic> preview;
    try {
      preview = await SupabaseService.cancelMembership(preview: true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst("Exception: ", "");
          _cancelBusy = false;
        });
      }
      return;
    }
    if (mounted) setState(() => _cancelBusy = false);
    if (!mounted) return;
    final periodEndsAt = (preview["periodEndsAt"] ?? preview["renewsAt"]) as String?;
    // A free plan, a one-time package, or a coach-assigned plan has no
    // billing period to run out, so there's nothing to schedule — it ends
    // the moment they confirm. Saying "access continues through <date>" for
    // one of those would be a straight-up lie, so both the wording and the
    // confirm button change to match what will actually happen.
    final immediate = preview["immediate"] == true || periodEndsAt == null;
    final currentPlan = ref.read(membershipPlansProvider.notifier).byId(ref.read(clientInfoProvider).membershipPlanId);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: Text(
          immediate ? "Cancel your ${currentPlan?.name ?? "plan"}?" : "Cancel your membership?",
          style: TextStyle(color: AppColors.txt, fontSize: 16, fontWeight: FontWeight.w800),
        ),
        content: Text(
          [
            immediate
                ? "This ends now — you'll lose access straight away, any bookings you already have are cancelled, and unused sessions aren't carried "
                    "over. There's no refund, and this can't be undone."
                : "Access continues through $periodEndsAt. After that date: any bookings scheduled beyond it are cancelled, you won't be able to "
                    "book new sessions past it, and unused sessions aren't carried over. There's no refund, and this can't be undone.",
            // The plan's cancellation fee is taken from the card on file the
            // moment this is confirmed, so it's said before, not after.
            if (((preview["feeCents"] as num?) ?? 0) > 0)
              "A cancellation fee of \$${(((preview["feeCents"] as num).toInt()) / 100).toStringAsFixed(2)} will be charged to your card on file.",
          ].join("\n\n"),
          style: TextStyle(color: AppColors.mute, fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            style: TextButton.styleFrom(foregroundColor: AppColors.mute),
            child: const Text("Never mind"),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppColors.errorText),
            child: Text(
              immediate ? "Cancel it now" : "Cancel at end of billing period",
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() {
      _cancelBusy = true;
      _error = null;
    });
    try {
      final infoNow = ref.read(clientInfoProvider);
      final catalog = ref.read(membershipPlansProvider);
      final primaryKey = membershipBoard(infoNow, catalog, ref.read(clientBookingsProvider)).primary?.key;
      final result = await SupabaseService.cancelMembership(entryId: primaryKey);
      final cancelsAt = result["cancelsAt"] as String?;
      final feeCents = ((result["feeCents"] as num?) ?? 0).toInt();
      if (mounted && feeCents > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(result["feeCharged"] == true
                ? "Cancellation fee of \$${(feeCents / 100).toStringAsFixed(2)} charged to your card."
                : "Cancellation fee of \$${(feeCents / 100).toStringAsFixed(2)} couldn't be charged — ONE Fitness will be in touch."),
          ),
        );
      }
      ref.read(clientInfoProvider.notifier).update((i) {
        if (primaryKey == null) {
          return cancelsAt != null ? i.copyWith(membershipCancelsAt: cancelsAt) : _withMembershipEnded(i);
        }
        final local = cancelMembershipEntry(i, catalog, primaryKey, cancelsAt: cancelsAt);
        return i.copyWith(
          plans: local.plans,
          membershipPlanId: local.nextPlanId,
          clearMembershipPlanId: local.clearedSlot,
          membershipCancelsAt: cancelsAt,
          clearMembershipCancelsAt: cancelsAt == null && local.clearedSlot,
        );
      });
      // An immediate cancel can hand the primary spot to another plan the
      // client holds (server-side) — pick that up from the real row.
      if (cancelsAt == null) {
        final fresh = await SupabaseService.loadClientById(ref.read(clientInfoProvider).id);
        if (fresh != null) ref.read(clientInfoProvider.notifier).update((_) => fresh);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst("Exception: ", ""));
    } finally {
      if (mounted) setState(() => _cancelBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = ref.watch(clientInfoProvider);
    final bookings = ref.watch(clientBookingsProvider);
    final plans = ref.watch(membershipPlansProvider);
    final plansNotifier = ref.watch(membershipPlansProvider.notifier);
    final board = membershipBoard(info, plans, bookings);
    final plan = board.primary?.plan ?? plansNotifier.byId(info.membershipPlanId);
    _ensureSubscriptionPrice(info, plan);
    final pendingPlan = info.pendingPlanId != null ? plansNotifier.byId(info.pendingPlanId) : null;
    // Everything held that grants sessions — the membership slot plus every
    // package bought alongside it. `plan` above is just the slot.
    final held = heldAccessPlans(info, plans);
    final heldIds = held.map((p) => p.id).toSet();
    final programs = heldPrograms(info, plans);
    final platformBillingDay = ref.watch(platformSettingsProvider).defaultBillingAnchorDay;
    // "Change Access" is about swapping the plan that grants gym access, so
    // it lists memberships and packages only. Programs are bought alongside
    // access rather than instead of it — they live in the Membership Hub
    // catalogue (see the _catalog branch), which is also where a client with
    // no membership at all is sent to get started.
    // Off-sale plans drop out of the hub entirely. A client already on
    // one still sees it above under "Your Membership", which reads from
    // their own plan id rather than this list.
    final today = isoToday();
    final buyable = plans.where((p) => planInClientCatalog(p) && !isProgramKind(p.kind) && planOnSale(p, today)).toList();
    final filteredBuyable = applyPlanFilter(buyable, _filter);
    // Regrouped from the *filtered* list, so the tiles only ever offer
    // categories that survive the current Memberships/Packages filter.
    final browseGroups = _groupByCategory(filteredBuyable, ref.watch(packageCategoriesProvider));
    final cancelPending = info.membershipCancelsAt != null;

    // Adding a phone number, mid-purchase: once saved, the purchase carries
    // straight on with the same plan.
    final phonePlan = _afterPhonePlan;
    if (phonePlan != null) {
      void close() => setState(() => _afterPhonePlan = null);
      return LocalBackScope(
        isOpen: true,
        onBack: close,
        child: AddPhoneScreen(
          onBack: close,
          reason:
              "Your coach needs your phone number to coordinate your sessions. "
              "We'll only use it for your bookings.",
          onSaved: () {
            setState(() => _afterPhonePlan = null);
            _buy(ref.read(clientInfoProvider).id, phonePlan);
          },
        ),
      );
    }

    // Signing the plan's contract, mid-purchase: once it's signed the
    // purchase carries straight on with the same plan.
    final signing = _signingContract;
    if (signing != null) {
      void close() => setState(() {
            _signingContract = null;
            _afterContractPlan = null;
          });
      return LocalBackScope(
        isOpen: true,
        onBack: close,
        child: WaiverSigningScreen(
          key: ValueKey(signing.id),
          doc: signing,
          onBack: close,
          onDone: () {
            final plan = _afterContractPlan;
            setState(() {
              _signingContract = null;
              _afterContractPlan = null;
            });
            if (plan != null) _buy(ref.read(clientInfoProvider).id, plan);
          },
          doneLabel: "Continue to payment",
        ),
      );
    }

    if (_prorateChoicePlanId != null) {
      final p = plansNotifier.byId(_prorateChoicePlanId);
      if (p == null) return const SizedBox.shrink();
      return LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _prorateChoicePlanId = null),
        child: SingleChildScrollView(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionLabel("Switch to ${p.name} now"),
            const HintBox(text: "Choose how you'd like to handle the cost of switching today."),
            const SizedBox(height: 16),
            AppCard(
              onTap: _busyPlanId != null ? null : () => _confirmTiming(info, p, "immediate"),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text("Prorate the difference", style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                  Padding(
                    padding: EdgeInsets.only(top: 3),
                    child: Text(
                      "Switches now. A prorated charge or credit for the difference appears on your next invoice — your renewal date doesn't change.",
                      style: TextStyle(fontSize: 12, color: AppColors.mute),
                    ),
                  ),
                ],
              ),
            ),
            AppCard(
              onTap: _busyPlanId != null ? null : () => _confirmTiming(info, p, "immediate_reset"),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text("Reset my billing cycle to start today", style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                  Padding(
                    padding: EdgeInsets.only(top: 3),
                    child: Text(
                      "You're charged the new plan's full price today, and your next renewal resets to one cycle from today.",
                      style: TextStyle(fontSize: 12, color: AppColors.mute),
                    ),
                  ),
                ],
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text("⚠ $_error", style: TextStyle(color: AppColors.errorText, fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            const SizedBox(height: 14),
            TextButton(
              onPressed: _busyPlanId != null ? null : () => setState(() => _prorateChoicePlanId = null),
              style: TextButton.styleFrom(foregroundColor: AppColors.mute, alignment: Alignment.centerLeft),
              child: Text(_busyPlanId != null ? "Working…" : "Back"),
            ),
          ],
        ),
        ),
      );
    }

    if (_catalog) {
      final current = plansNotifier.byId(info.membershipPlanId);
      // Everything the gym offers, not just what's switchable — including
      // programs, which aren't self-serve purchases today. Showing them
      // (clearly marked) is the point of this screen: a client asking
      // "what else could I do here?" gets a real answer instead of a list
      // silently filtered down to what the checkout happens to support.
      final visible = plans.where((p) => planInClientCatalog(p) && p.public && planOnSale(p, isoToday())).toList()
        ..sort((a, b) => a.kind.index.compareTo(b.kind.index));
      final catalogGroups = _groupByCategory(visible, ref.watch(packageCategoriesProvider));
      return LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _catalog = false),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BackBar(onBack: () => setState(() => _catalog = false), title: "Your Membership"),
              const SizedBox(height: 10),
              const SectionLabel("All Access Options"),
              const SizedBox(height: 8),
              const HintBox(text: "Everything ONE Fitness offers. You can hold more than one plan at a time — anything you add sits alongside what you already have."),
              const SizedBox(height: 12),
              if (visible.isEmpty)
                const HintBox(text: "No plans are published yet — ask your coach what's available.")
              else ...[
                _CategoryTiles(
                  groups: catalogGroups,
                  onTap: (c) => _jumpToSection("catalog", c),
                ),
                if (catalogGroups.length > 1) const SizedBox(height: 14),
                for (final g in catalogGroups) ...[
                  Padding(
                    key: _sectionKey("catalog", g.key),
                    padding: const EdgeInsets.only(bottom: 2),
                    child: SectionLabel(g.key),
                  ),
                  for (final p in g.value) ...[
                    _CatalogCard(
                      plan: p,
                      displayCents: _agreed(info, p).cents,
                      billingDay: monthlyRenewalDay(p, platformDay: platformBillingDay),
                      isCurrent: current != null && p.id == current.id,
                      held: heldIds.contains(p.id) || programs.any((heldProgram) => heldProgram.plan.id == p.id) || info.plans.any((e) => e.planId == p.id && e.status == "active"),
                      bankNotice: planBankPaymentProcessing(info.plans, p.id) ? clientProcessingPurchaseNotice(p.name) : null,
                      busy: _busyPlanId != null,
                      // A client can hold several plans at once, so anything
                      // picked here is added alongside what they already
                      // have — nothing is cancelled or replaced. Swapping one
                      // membership for another is the separate, explicit
                      // "Change Access" action.
                      addsToExisting: held.isNotEmpty,
                      onSelect: () {
                        setState(() => _catalog = false);
                        _buy(info.id, p);
                      },
                    ),
                    const SizedBox(height: 10),
                  ],
                ],
              ],
              if (_error != null)
                Text("⚠ $_error", style: TextStyle(color: AppColors.errorText, fontSize: 12, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      );
    }

    if (_timingChoicePlanId != null) {
      final p = plansNotifier.byId(_timingChoicePlanId);
      if (p == null) return const SizedBox.shrink();
      return LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _timingChoicePlanId = null),
        child: SingleChildScrollView(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionLabel("Switch to ${p.name}"),
            const HintBox(text: "Your card isn't charged an extra full price — switching now prorates the difference onto your next invoice, unless you choose to reset your cycle instead."),
            const SizedBox(height: 16),
            AppCard(
              onTap: _busyPlanId != null
                  ? null
                  : () {
                      if (p.priceCents > 0 && p.kind == PlanKind.membership) {
                        setState(() => _prorateChoicePlanId = p.id);
                      } else {
                        _confirmTiming(info, p, "immediate");
                      }
                    },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text("Switch now", style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                  Padding(
                    padding: EdgeInsets.only(top: 3),
                    child: Text("Takes effect immediately.", style: TextStyle(fontSize: 12, color: AppColors.mute)),
                  ),
                ],
              ),
            ),
            AppCard(
              onTap: _busyPlanId != null ? null : () => _confirmTiming(info, p, "end_of_cycle"),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text("Switch at my next renewal", style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                  Padding(
                    padding: EdgeInsets.only(top: 3),
                    child: Text("Keep your current plan until then — no change, no proration, until it switches automatically.", style: TextStyle(fontSize: 12, color: AppColors.mute)),
                  ),
                ],
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text("⚠ $_error", style: TextStyle(color: AppColors.errorText, fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            const SizedBox(height: 14),
            TextButton(
              onPressed: _busyPlanId != null ? null : () => setState(() => _timingChoicePlanId = null),
              style: TextButton.styleFrom(foregroundColor: AppColors.mute, alignment: Alignment.centerLeft),
              child: Text(_busyPlanId != null ? "Working…" : "Cancel"),
            ),
          ],
        ),
        ),
      );
    }

    Widget? membershipDetail;
    final openKey = _openEntryKey;
    if (openKey != null) {
      final opened = board.all.where((membership) => membership.key == openKey).toList();
      if (opened.isNotEmpty) {
        final membership = opened.first;
        membershipDetail = LocalBackScope(
          isOpen: true,
          onBack: () => setState(() {
            _openEntryKey = null;
            _membershipOrigin = null;
          }),
          child: MembershipDetailsView(
            membership: membership,
            onBack: () => setState(() {
              _openEntryKey = null;
              _membershipOrigin = null;
            }),
            onKeep: membership.entry.cancelsAt != null ? () => _keepHeld(membership.plan, entryKey: membership.key) : null,
            onCancel: membership.entry.cancelsAt == null ? () => _cancelHeld(membership.plan, entryKey: membership.key) : null,
            busy: _heldBusyPlanId != null || _cancelBusy,
          ),
        );
      }
    }

    final hub = LocalBackScope(
      isOpen: _browsing,
      onBack: () => setState(() => _browsing = false),
      child: SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionLabel("Your Membership"),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text("⚠ $_error", style: TextStyle(color: AppColors.errorText, fontSize: 12, fontWeight: FontWeight.w700)),
            ),
          if (plan != null && !_browsing) ...[
            if (cancelPending)
              Container(
                margin: const EdgeInsets.only(top: 10),
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                decoration: BoxDecoration(color: const Color(0x1AC97F7F), border: Border.all(color: const Color(0xFFA8632F)), borderRadius: BorderRadius.circular(8)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Cancelled — it won't renew",
                      style: TextStyle(fontSize: 13, color: AppColors.errorText, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      // A paid membership is cancelled at the end of the
                      // period already paid for (cancel-membership), so the
                      // client keeps what they paid for rather than losing it.
                      "You won't be charged again. You've already paid through ${niceDate(info.membershipCancelsAt!)}, "
                      "so you can keep booking until then — after that the membership ends.",
                      style: TextStyle(fontSize: 12, color: AppColors.errorText, height: 1.4),
                    ),
                    TextButton(
                      onPressed: _cancelBusy ? null : _keepMembership,
                      style: TextButton.styleFrom(foregroundColor: AppColors.gold, padding: EdgeInsets.zero),
                      child: Text(_cancelBusy ? "Working…" : "Changed your mind? Keep my membership",
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, decoration: TextDecoration.underline)),
                    ),
                  ],
                ),
              )
            else if (info.membershipPaused)
              Container(
                margin: const EdgeInsets.only(top: 10),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(color: AppColors.gold.withValues(alpha: 0.08), border: Border.all(color: AppColors.goldDim), borderRadius: BorderRadius.circular(8)),
                child: Text(
                  frozenBookingMessage(info.membershipFreezeEndsAt ?? ""),
                  style: TextStyle(fontSize: 12, color: AppColors.gold, fontWeight: FontWeight.w600),
                ),
              )
            else if (freezeScheduled(info))
              Container(
                margin: const EdgeInsets.only(top: 10),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(color: AppColors.gold.withValues(alpha: 0.08), border: Border.all(color: AppColors.goldDim), borderRadius: BorderRadius.circular(8)),
                child: Text(
                  "Your freeze starts ${freezeShortDay(info.membershipPausedAt!)}"
                  "${(info.membershipFreezeEndsAt ?? "").isNotEmpty ? ". You can book sessions again starting ${freezeShortDay(info.membershipFreezeEndsAt!)}" : ""}.",
                  style: TextStyle(fontSize: 12, color: AppColors.gold, fontWeight: FontWeight.w600),
                ),
              )
            else if (pendingPlan != null)
              Container(
                margin: const EdgeInsets.only(top: 10),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(color: AppColors.gold.withValues(alpha: 0.08), border: Border.all(color: AppColors.goldDim), borderRadius: BorderRadius.circular(8)),
                child: Text(
                  "Switching to ${pendingPlan.name}${info.pendingPlanEffectiveAt != null ? " on ${info.pendingPlanEffectiveAt}" : ""}.",
                  style: TextStyle(fontSize: 12, color: AppColors.gold, fontWeight: FontWeight.w600),
                ),
              ),
            const SizedBox(height: 4),
            SectionLabel("Plan Details"),
            Builder(builder: (context) {
              ClientPlanEnrollment? cashEntry;
              for (final entry in info.plans) {
                if (entry.planId == plan.id && entry.status == "active" && entry.paymentMethod == "cash") {
                  cashEntry = entry;
                }
              }
              final cashDue = cashEntry?.renewalDueOn;
              final cashUnpaid = cashDue != null && cashDue.isNotEmpty && isoToday().compareTo(cashDue) >= 0;
              final purchasesReady = ref.watch(chargesProvider.notifier).paymentIntentKnown;
              final purchases = ref.watch(chargesProvider).where((c) => c.clientId == info.id && c.type == "purchase").toList()
                ..sort((a, b) => b.date.compareTo(a.date));
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (board.primary != null) ...[
                    Row(
                      children: [
                        Text(
                          plan.kind == PlanKind.package ? "PACKAGE" : "MEMBERSHIP",
                          style: TextStyle(fontSize: 10, color: AppColors.mute, fontWeight: FontWeight.w700, letterSpacing: 0.8),
                        ),
                        const SizedBox(width: 8),
                        const PrimaryTag(),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(board.primary!.plan.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(membershipWhenLine(board.primary!.entry), style: TextStyle(fontSize: 12, color: AppColors.mute)),
                    SessionsLeftBlock(membership: board.primary!, showNote: false),
                    const SizedBox(height: 12),
                    Text(
                      "PLAN DETAILS",
                      style: TextStyle(fontSize: 10, color: AppColors.mute, fontWeight: FontWeight.w700, letterSpacing: 0.8),
                    ),
                    const SizedBox(height: 4),
                  ],
                  PlanDetailRow(label: "Plan", value: plan.name),
                  ClientMembershipPriceRows(
                    price: _agreed(info, plan),
                    perMonth: isMonthlyPlan(plan),
                    nextChargeOn: cancelPending
                        ? null
                        : (cashDue != null && cashDue.isNotEmpty
                            ? cashDue
                            : (plan.kind == PlanKind.membership ? _nextRenewalDate : null)),
                    nextChargeLabel: cashDue != null && cashDue.isNotEmpty ? "Due" : "Next charge",
                    unpaid: cashUnpaid,
                  ),
                  if ((plan.category ?? "").isNotEmpty)
                    PlanDetailRow(label: "Category", value: plan.category!),
                  if ((plan.startDate ?? "").isNotEmpty)
                    PlanDetailRow(label: "Starts", value: plan.startDate!),
                  if (isMonthlyPlan(plan))
                    PlanDetailRow(label: "Renews", value: "${_ordinalDay(monthlyRenewalDay(plan, platformDay: platformBillingDay))} of every month"),
                  PlanDetailRow(label: "Type", value: plan.kind == PlanKind.membership ? "Membership" : (plan.kind == PlanKind.package ? "Package" : planKindLabel(plan.kind))),
                  if (plan.maxSessions != null && plan.maxSessions! > 0)
                    PlanDetailRow(
                      label: "Sessions",
                      value: "${plan.maxSessions} ${plan.kind == PlanKind.membership ? "per month" : "total"}",
                    ),
                  if (plan.allowedTypes.isNotEmpty)
                    PlanDetailRow(label: "Covers", value: coversLabel(plan)),
                  if (plan.termMonths != null && cashEntry == null && !isMonthlyPlan(plan)) PlanDetailRow(label: "Term", value: "${plan.termMonths} months, auto-renews"),
                  if (isMonthlyPlan(plan) && plan.priceCents > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        "Renews on the ${_ordinalDay(monthlyRenewalDay(plan, platformDay: platformBillingDay))} of each month. The first charge is prorated to that day, then the full monthly price.",
                        style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.45),
                      ),
                    ),
                  if ((plan.description ?? "").isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        plan.description!,
                        style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.45),
                      ),
                    ),
                ],
              ),
            ),
            if (cashUnpaid) ...[
              const SizedBox(height: 10),
              SwipeToConfirmSlider(
                label: "Choose this plan",
                successLabel: "Confirmed",
                enabled: _busyPlanId == null,
                busy: _busyPlanId != null,
                onConfirmed: _busyPlanId != null ? null : () => _buy(info.id, plan),
              ),
            ],
            if (purchasesReady && purchases.isNotEmpty) ...[
              const SizedBox(height: 16),
              const SectionLabel("Purchases"),
              const SizedBox(height: 8),
              for (final purchase in purchases.take(12))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: AppCard(
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(purchase.planName ?? purchase.description ?? "Purchase", style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                              const SizedBox(height: 2),
                              Text(
                                "${clientPurchaseStatus(purchase)} · ${purchase.date}",
                                style: TextStyle(fontSize: 11, color: AppColors.mute),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          purchase.amount == null ? "" : "\$${purchase.amount!.toStringAsFixed(2)}",
                          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: AppColors.gold),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
                ],
              );
            }),
            const SizedBox(height: 10),
            OtherMembershipsFolder(
              memberships: board.others,
              open: _othersOpen,
              onToggle: () => setState(() => _othersOpen = !_othersOpen),
              onOpen: (row, membership) => setState(() {
                _membershipOrigin = MorphOrigin.capture(row, radius: AppCard.radius);
                _openEntryKey = membership.key;
              }),
            ),
            _HeldProgramsSection(
              programs: programs,
              busyPlanId: _heldBusyPlanId,
              billingDay: platformBillingDay,
              onCancel: (held) => _cancelHeld(held.plan, entryKey: held.key),
              onKeep: (held) => _keepHeld(held.plan, entryKey: held.key),
            ),
            if (!cancelPending) ...[
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: _cancelBusy ? null : () => setState(() => _browsing = true),
                  style: OutlinedButton.styleFrom(backgroundColor: AppColors.gold.withValues(alpha: 0.12), side: BorderSide(color: AppColors.goldDim), foregroundColor: AppColors.gold, padding: const EdgeInsets.symmetric(vertical: 10)),
                  child: const Text("Change Access", style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                ),
              ),
              const SizedBox(height: 8),
              // Sits between Change Access and Cancel on purpose: browsing
              // everything on offer is a lighter, more common thing to want
              // than either committing to a switch or giving the plan up.
              // "Change Access" only lists what this client can switch to;
              // this shows the whole catalogue, programs included.
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: _cancelBusy ? null : () => setState(() => _catalog = true),
                  style: OutlinedButton.styleFrom(side: BorderSide(color: AppColors.goldDim), foregroundColor: AppColors.gold, padding: const EdgeInsets.symmetric(vertical: 10)),
                  child: const Text("Browse all plans", style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                ),
              ),
              const SizedBox(height: 8),
              // Pausing/freezing a membership is coach/owner-only — see
              // freeze-membership/unfreeze-membership's own server-side
              // role check. No self-service action here; just a pointer to
              // who can actually do it, so a paused client isn't left
              // wondering how to resume.
              if (info.membershipPaused)
                Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text(
                    "To end your freeze early, message ONE Fitness.",
                    style: TextStyle(fontSize: 11, color: AppColors.mute),
                  ),
                ),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: _cancelBusy ? null : _startCancel,
                  style: OutlinedButton.styleFrom(side: BorderSide(color: AppColors.line), foregroundColor: AppColors.errorText, padding: const EdgeInsets.symmetric(vertical: 5)),
                  child: Text(_cancelBusy ? "Working…" : "Cancel", style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                ),
              ),
            ],
          ] else ...[
            if (plan == null && held.isNotEmpty) ...[
              OtherMembershipsFolder(
                memberships: board.all,
                open: _othersOpen,
                onToggle: () => setState(() => _othersOpen = !_othersOpen),
                onOpen: (row, membership) => setState(() {
                _membershipOrigin = MorphOrigin.capture(row, radius: AppCard.radius);
                _openEntryKey = membership.key;
              }),
              ),
              const HintBox(text: "No recurring membership right now — your packages above still work. Add a membership below whenever you like."),
            ] else if (plan == null)
              HintBox(text: programs.isEmpty
                  ? "You don't have a membership yet. Choose a plan below to get started."
                  : "You don't have a training membership yet. Your programs are listed below.")
            else
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const SectionLabel("Change Access"),
                  TextButton(
                    onPressed: () => setState(() => _browsing = false),
                    style: TextButton.styleFrom(foregroundColor: AppColors.mute),
                    child: const Text("Back", style: TextStyle(fontSize: 12, decoration: TextDecoration.underline)),
                  ),
                ],
              ),
            if (plan == null)
              _HeldProgramsSection(
                programs: programs,
                busyPlanId: _heldBusyPlanId,
                billingDay: platformBillingDay,
                onCancel: (held) => _cancelHeld(held.plan, entryKey: held.key),
                onKeep: (held) => _keepHeld(held.plan, entryKey: held.key),
              ),
            if (buyable.isNotEmpty) ...[
              if (plan == null) ...[
                const SizedBox(height: 14),
                const SectionLabel("Available Plans"),
              ],
              const SizedBox(height: 8),
              // Every filter on one scrolling line: All, then one chip per
              // category. Built from `buyable` rather than `filteredBuyable`
              // on purpose — chips derived from the filtered list would
              // vanish the moment you picked one, and there'd be no way back
              // but "All".
              //
              // The Memberships and Packages chips used to lead this row.
              // They went once every category was showing: the gym's own
              // categories say more about what a plan is for than the two
              // billing kinds behind them, and the kinds mostly restated
              // what the categories already split. `kind:` is still a filter
              // applyPlanFilter understands — nothing in the UI sets one.
              Builder(builder: (context) {
                final groups = _groupByCategory(buyable, ref.watch(packageCategoriesProvider));
                final chips = <(String, String)>[
                  ("all", "All"),
                  for (final g in groups) ("cat:${g.key}", "${g.key} (${g.value.length})"),
                ];
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final (id, label) in chips) ...[
                        _TypeFilterChip(
                          label: label,
                          selected: _filter == id,
                          onTap: () => setState(() => _filter = id),
                        ),
                        if (id != chips.last.$1) const SizedBox(width: 8),
                      ],
                    ],
                  ),
                );
              }),
              const SizedBox(height: 12),
              FieldLabeled(
                label: "Coupon code (optional)",
                child: AppField(kind: FieldKind.code,
                  controller: _couponController,
                  placeholder: "Enter a code",
                  textInputAction: TextInputAction.go,
                  onChanged: (value) {
                    setState(() => _error = null);
                    unawaited(_lookupCoupon(value));
                  },
                  onSubmitted: (value) {
                    setState(() => _error = null);
                    unawaited(_lookupCoupon(value));
                  },
                ),
              ),
              Builder(builder: (context) {
                final entered = _couponController.text.trim();
                if (entered.isEmpty) return const SizedBox(height: 12);
                final match = _shownCoupon;
                final pending = _couponChecking || entered.toUpperCase() != _couponChecked;
                return Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 12),
                  child: Text(
                    pending
                        ? "Checking that code…"
                        : match != null
                            ? "✓ ${match.checkoutLabel(subscription: true)}${match.duration == "once" ? "" : " A package takes ${match.valueLabel} once."}"
                            : "No active coupon matches that code.",
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: match != null ? AppColors.success : AppColors.mute),
                  ),
                );
              }),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text("⚠ $_error", style: TextStyle(color: AppColors.errorText, fontSize: 12, fontWeight: FontWeight.w700)),
                ),
              if (filteredBuyable.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: HintBox(text: "No plans match this filter."),
                ),
              for (final g in browseGroups) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: SectionLabel(g.key),
                ),
                ...g.value.map((p) {
                final isCurrent = heldIds.contains(p.id);
                final bankProcessing = planBankPaymentProcessing(info.plans, p.id);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: AppCard(
                    borderColor: isCurrent ? AppColors.gold : null,
                    child: Opacity(
                      opacity: isCurrent && !bankProcessing ? 0.75 : 1,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(child: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
                              RollingNumber.formatted(
                                planPriceLabel(p, _agreed(info, p).cents),
                                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: AppColors.gold),
                              ),
                            ],
                          ),
                          // The category itself is the section heading above,
                          // so the card spends its line on what the plan
                          // grants instead of repeating where it sits.
                          if (p.allowedTypes.isNotEmpty ||
                              (p.maxSessions ?? 0) > 0 ||
                              (p.startDate ?? "").isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                [
                                  if (p.allowedTypes.isNotEmpty) "Covers ${coversLabel(p)}",
                                  if (p.maxSessions != null && p.maxSessions! > 0)
                                    "${p.maxSessions} sessions ${p.kind == PlanKind.membership ? "per month" : "total"}",
                                  if ((p.startDate ?? "").isNotEmpty) "Starts ${p.startDate}",
                                  if (p.renewalDay != null) "Renews ${_ordinalDay(p.renewalDay!)} monthly",
                                ].join(" · "),
                                style: TextStyle(fontSize: 12, color: AppColors.mute),
                              ),
                            ),
                          if ((p.description ?? "").isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                p.description!,
                                style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.4),
                              ),
                            ),
                          if (!isCurrent && p.priceCents > 0 && effectivePaymentType(p) == "subscription")
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Builder(builder: (context) {
                                final settings = ref.watch(platformSettingsProvider);
                                final anchor = resolveAnchorDay(
                                  clientDay: info.billingAnchorDay,
                                  planDay: p.renewalDay,
                                  platformDay: settings.defaultBillingAnchorDay,
                                );
                                final quote = membershipFirstCharge(now: DateTime.now(), priceCents: p.priceCents, anchorDay: anchor);
                                final feeBase = quote?.proratedCents ?? p.priceCents;
                                final fee = processingFeeCents(
                                  enabled: settings.cardFee.enabled,
                                  structure: settings.cardFee.structure,
                                  percent: settings.cardFee.percent,
                                  flatCents: settings.cardFee.flatCents,
                                  baseCents: feeBase,
                                );
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _membershipCheckoutLine(
                                        priceCents: p.priceCents,
                                        anchorDay: anchor,
                                        coupon: _shownCoupon,
                                      ),
                                      style: TextStyle(fontSize: 11.5, color: AppColors.txt, height: 1.4),
                                    ),
                                    if (fee > 0)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 2),
                                        child: Text.rich(
                                          TextSpan(
                                            style: TextStyle(fontSize: 11.5, color: AppColors.mute, height: 1.4),
                                            children: [
                                              const TextSpan(text: "Card fee "),
                                              WidgetSpan(
                                                alignment: PlaceholderAlignment.middle,
                                                child: RollingNumber.formatted(
                                                  money(fee),
                                                  style: TextStyle(fontSize: 11.5, color: AppColors.mute, height: 1.4),
                                                ),
                                              ),
                                              TextSpan(
                                                text: quote == null
                                                    ? "."
                                                    : " on today's prorated amount. Later bills fee the full price.",
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                  ],
                                );
                              }),
                            ),
                          const SizedBox(height: 10),
                          if (bankProcessing)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(
                                clientProcessingPurchaseNotice(p.name),
                                style: TextStyle(color: AppColors.gold, fontSize: 12, height: 1.35, fontWeight: FontWeight.w600),
                              ),
                            ),
                          if (isCurrent && !bankProcessing)
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(vertical: 9),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(border: Border.all(color: AppColors.line), borderRadius: BorderRadius.circular(8)),
                              child: Text(
                                p.kind == PlanKind.membership ? "Current plan" : "You have this package",
                                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.mute),
                              ),
                            )
                          else
                            Builder(
                              builder: (context) {
                                final switching = plan != null && _isSwitch(info, plan, p);
                                final paid = p.priceCents > 0 && !(switching && p.priceCents == 0);
                                final label = _busyPlanId == p.id
                                    ? "Working…"
                                    : switching
                                        ? (p.priceCents > 0 ? "Switch to this plan" : "Switch — no charge")
                                        : p.kind == PlanKind.package
                                            ? (p.priceCents > 0 ? "Buy package" : "Add free package")
                                            : (p.priceCents > 0 ? "Subscribe" : "Start free plan");
                                if (paid) {
                                  return SwipeToConfirmSlider(
                                    label: switching
                                        ? "Switch to this plan"
                                        : p.kind == PlanKind.package
                                            ? "Buy package"
                                            : "Subscribe",
                                    successLabel: "Confirmed",
                                    enabled: _busyPlanId == null,
                                    busy: _busyPlanId == p.id,
                                    onConfirmed: _busyPlanId != null
                                        ? null
                                        : () => _choosePlan(info, plan, p),
                                  );
                                }
                                return FluidActionButton(
                                  full: true,
                                  busy: _busyPlanId == p.id,
                                  onPressed: _busyPlanId != null
                                      ? null
                                      : () => _choosePlan(info, plan, p),
                                  child: Text(label),
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
              ],
            ],
          ],
        ],
      ),
      ),
    );
    return FluidDetailSwitch(
      origin: _membershipOrigin,
      token: _openEntryKey,
      detail: membershipDetail == null ? null : CrispEntrance(child: membershipDetail),
      child: hub,
    );
  }
}

String _membershipCheckoutLine({
  required int priceCents,
  required int? anchorDay,
  required Coupon? coupon,
}) {
  final quote = membershipFirstCharge(now: DateTime.now(), priceCents: priceCents, anchorDay: anchorDay);
  if (quote == null) {
    final amount = money(priceCents);
    return "You pay $amount today, then $amount each month from this date.";
  }
  return firstChargeSentence(
    quote: quote,
    couponType: coupon == null ? null : coupon.type,
    percentOff: coupon?.percentOff ?? 0,
    flatOffCents: coupon?.flatOffCents ?? 0,
    duration: coupon?.duration ?? "once",
    durationInMonths: coupon?.durationInMonths ?? 1,
  );
}

/// 1 → "1st", 21 → "21st".
String _ordinalDay(int d) {
  if (d >= 11 && d <= 13) return "${d}th";
  return switch (d % 10) { 1 => "${d}st", 2 => "${d}nd", 3 => "${d}rd", _ => "${d}th" };
}

/// Plans with no category set. Named rather than hidden so nothing silently
/// disappears from a list the client is meant to be choosing from.
const _uncategorised = "Other";

/// The category bucket a plan falls into, matching [_groupByCategory]
/// exactly — a chip labelled "One-on-One" that filtered on something subtly
/// different would leave an empty list under a heading promising plans.
String planFilterCategory(MembershipPlan p) {
  final c = (p.category ?? "").trim();
  return c.isEmpty ? _uncategorised : c;
}

/// Narrows [plans] to the Available Plans chip the client has selected.
///
/// [filter] is `all`, `kind:<PlanKind.name>`, or `cat:<category name>` — one
/// selection spanning both dimensions, because they share a single row of
/// chips and picking one has to mean dropping the other. An unrecognised
/// filter returns everything rather than nothing: a stale value showing the
/// whole catalogue is recoverable, one showing an empty hub looks broken.
List<MembershipPlan> applyPlanFilter(List<MembershipPlan> plans, String filter) {
  if (filter.startsWith("kind:")) {
    final kind = filter.substring(5);
    return plans.where((p) => p.kind.name == kind).toList();
  }
  if (filter.startsWith("cat:")) {
    final category = filter.substring(4);
    return plans.where((p) => planFilterCategory(p) == category).toList();
  }
  return plans;
}

/// The session types a plan actually lets you book — the "access granted"
/// half of a plan card, and the thing `canBookOffering` checks at the moment
/// a client taps a slot (see its "wrong-type" refusal). Empty when a plan
/// grants no session access at all, which is normal for a program.
/// The session types a plan covers, named properly and listed once each.
///
/// This used to read `t == "semi-private" ? "Semi-Private" : "One-on-One"`,
/// which gave every other type the same name: a plan covering semi-private,
/// one-on-one, large group and an intake call displayed as "Semi-Private,
/// One-on-One, One-on-One, One-on-One". Three types were misnamed and the
/// repetition made it look like a data fault rather than a labelling one.
///
/// [sessionTypeLabel] is the gym-wide mapping, and it falls back to
/// prettifying the key — so a service the owner adds themselves gets its own
/// name here instead of being absorbed into "One-on-One". The de-duplication
/// is belt and braces: two keys can legitimately prettify to the same label,
/// and the same type appearing twice in a plan shouldn't show twice.
String coversLabel(MembershipPlan p) {
  final labels = <String>[];
  for (final t in p.allowedTypes) {
    final label = sessionTypeLabel(t);
    if (!labels.contains(label)) labels.add(label);
  }
  return labels.join(", ");
}

/// Buckets [plans] by category for the section headings and the tiles above
/// them.
///
/// Section order follows [order] — the gym's own category list, as the admin
/// arranged it — so the app never presents a different running order than the
/// one they set up. Anything a plan points at that isn't in that list still
/// gets a section (a category can be deleted while plans reference it), and
/// uncategorised plans always come last.
///
/// Only categories that actually have a plan in them appear, so a tile can
/// never scroll to an empty section.
List<MapEntry<String, List<MembershipPlan>>> _groupByCategory(
  List<MembershipPlan> plans,
  List<String> order,
) {
  final buckets = <String, List<MembershipPlan>>{};
  for (final p in plans) {
    final c = (p.category ?? "").trim();
    buckets.putIfAbsent(c.isEmpty ? _uncategorised : c, () => []).add(p);
  }
  // Anything not in the gym's list — a category deleted while plans still
  // point at it, or the list not having loaded yet — is sorted by name.
  // It used to fall through in whatever order the plans happened to arrive
  // in, which is how the hub showed categories reversed: the plan list is
  // newest-first, so the sections were too.
  final leftovers = <String>[
    for (final c in buckets.keys)
      if (c != _uncategorised && !order.contains(c)) c,
  ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

  final names = <String>[
    for (final c in order)
      if (buckets.containsKey(c)) c,
    ...leftovers,
    if (buckets.containsKey(_uncategorised)) _uncategorised,
  ];
  return [for (final n in names) MapEntry(n, buckets[n]!)];
}

/// The quick-navigation strip above a grouped plan list: one small tile per
/// category, tapping one scrolls its section into view.
///
/// Hidden when there's only one group, where it would be a control that
/// scrolls to what's already on screen.
class _CategoryTiles extends StatelessWidget {
  const _CategoryTiles({required this.groups, required this.onTap});

  final List<MapEntry<String, List<MembershipPlan>>> groups;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    if (groups.length < 2) return const SizedBox.shrink();
    return SizedBox(
      height: 58,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.zero,
        itemCount: groups.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final g = groups[i];
          final count = g.value.length;
          return TapHighlight(
            onTap: () => onTap(g.key),
            borderRadius: BorderRadius.circular(10),
            child: Container(
              width: 132,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.card,
                border: Border.all(color: AppColors.line),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    g.key,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, height: 1.25),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    "$count plan${count == 1 ? "" : "s"}",
                    style: TextStyle(fontSize: 10.5, color: AppColors.mute),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Programs the client currently holds, each with its own Cancel action.
class _HeldProgramsSection extends StatelessWidget {
  const _HeldProgramsSection({
    required this.programs,
    required this.onCancel,
    required this.onKeep,
    this.busyPlanId,
    this.billingDay,
  });

  final List<HeldProgram> programs;
  final String? busyPlanId;
  final int? billingDay;
  final ValueChanged<HeldProgram> onCancel;
  final ValueChanged<HeldProgram> onKeep;

  @override
  Widget build(BuildContext context) {
    if (programs.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionLabel("Your programs"),
          const SizedBox(height: 8),
          for (final held in programs) ...[
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(held.plan.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14))),
                      RollingNumber.formatted(
                        planPriceLabel(held.plan, held.entry.priceCents ?? held.plan.priceCents),
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: AppColors.gold),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      planKindLabel(held.plan.kind),
                      heldProgramStatusLine(held),
                      if (isMonthlyPlan(held.plan))
                        "Renews ${_ordinalDay(monthlyRenewalDay(held.plan, platformDay: billingDay))} monthly",
                    ].join(" · "),
                    style: TextStyle(
                      fontSize: 12,
                      color: held.entry.cancelsAt != null ? AppColors.gold : AppColors.mute,
                      fontWeight: held.entry.cancelsAt != null ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  if (held.entry.cancelsAt != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      "You keep this program through ${membershipDateLabel(held.entry.cancelsAt!)}. It won't renew after that.",
                      style: TextStyle(fontSize: 12, color: AppColors.gold, height: 1.4),
                    ),
                    TextButton(
                      onPressed: busyPlanId != null ? null : () => onKeep(held),
                      style: TextButton.styleFrom(foregroundColor: AppColors.gold, padding: EdgeInsets.zero),
                      child: Text(
                        busyPlanId == held.plan.id ? "Working…" : "Changed your mind? Keep this program",
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, decoration: TextDecoration.underline),
                      ),
                    ),
                  ] else ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: busyPlanId != null ? null : () => onCancel(held),
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(color: AppColors.goldDim),
                          foregroundColor: AppColors.gold,
                          padding: const EdgeInsets.symmetric(vertical: 8),
                        ),
                        child: Text(
                          busyPlanId == held.plan.id ? "Working…" : "Cancel",
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }
}

/// One row of the "All Access Options" catalogue. Programs stay in this
/// list and can be bought alongside a training membership.
class _CatalogCard extends StatelessWidget {
  const _CatalogCard({
    required this.plan,
    required this.isCurrent,
    required this.held,
    required this.busy,
    required this.onSelect,
    this.displayCents,
    this.billingDay,
    this.addsToExisting = false,
    this.bankNotice,
  });

  final MembershipPlan plan;

  /// What this client pays, when they already hold the plan.
  final int? displayCents;

  /// Billing day shown on a monthly program or membership.
  final int? billingDay;

  /// The client already holds a plan — this one would be added alongside.
  final bool addsToExisting;

  /// This is the client's current access plan (their membership/package).
  final bool isCurrent;

  /// Already enrolled — true for programs they've bought, which they keep
  /// while also holding a membership.
  final bool held;

  /// Set when a bank payment for this plan is still processing. The plan can
  /// still be bought; the note is the accent color and does not block that.
  final String? bankNotice;
  final bool busy;
  final VoidCallback? onSelect;

  @override
  Widget build(BuildContext context) {
    final isProgram = isProgramKind(plan.kind);
    final kindLabel = planKindLabel(plan.kind);
    return AppCard(
      borderColor: isCurrent ? AppColors.gold : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(plan.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
              const SizedBox(width: 8),
              RollingNumber.formatted(
                planPriceLabel(plan, displayCents ?? plan.priceCents),
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: AppColors.gold),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            [
              kindLabel,
              if ((plan.maxSessions ?? 0) > 0)
                "${plan.maxSessions} sessions ${plan.kind == PlanKind.membership ? "per month" : "total"}",
              if (plan.allowedTypes.isNotEmpty) "Covers ${coversLabel(plan)}",
              if ((plan.startDate ?? "").isNotEmpty) "Starts ${plan.startDate}",
              if (isMonthlyPlan(plan)) "Renews ${_ordinalDay(billingDay ?? monthlyRenewalDay(plan))} monthly",
            ].join(" · "),
            style: TextStyle(fontSize: 11, color: AppColors.mute),
          ),
          if ((plan.description ?? "").isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                plan.description!,
                style: TextStyle(fontSize: 11.5, color: AppColors.mute, height: 1.4),
              ),
            ),
          if (isMonthlyPlan(plan) && plan.priceCents > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                "Billed monthly. The first charge is prorated to the ${_ordinalDay(billingDay ?? monthlyRenewalDay(plan))}, then the full price renews that day.",
                style: TextStyle(fontSize: 11.5, color: AppColors.mute, height: 1.4),
              ),
            ),
          const SizedBox(height: 10),
          if (bankNotice != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                bankNotice!,
                style: TextStyle(color: AppColors.gold, fontSize: 12, height: 1.35, fontWeight: FontWeight.w600),
              ),
            ),
          if ((isCurrent || held) && bankNotice == null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 8),
              alignment: Alignment.center,
              decoration: BoxDecoration(border: Border.all(color: AppColors.goldDim), borderRadius: BorderRadius.circular(8)),
              child: Text(
                isCurrent ? "Your current plan" : "Active",
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.gold),
              ),
            )
          else
            Builder(
              builder: (context) {
                final label = isProgram
                    ? "Add this program"
                    : addsToExisting
                        ? (plan.priceCents > 0 ? "Add this plan" : "Add free plan")
                        : (plan.priceCents > 0 ? "Choose this plan" : "Start free plan");
                if (plan.priceCents > 0) {
                  return SwipeToConfirmSlider(
                    label: label,
                    successLabel: "Confirmed",
                    enabled: !busy,
                    busy: busy,
                    onConfirmed: busy ? null : onSelect,
                  );
                }
                return FluidActionButton(
                  full: true,
                  busy: busy,
                  onPressed: busy ? null : onSelect,
                  child: Text(label),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// Price and next charge on the client's own membership screen.
/// No "custom price" note here — that is only for the owner.
class ClientMembershipPriceRows extends StatelessWidget {
  const ClientMembershipPriceRows({
    super.key,
    required this.price,
    required this.perMonth,
    this.nextChargeOn,
    this.nextChargeLabel = "Next charge",
    this.unpaid = false,
  });

  final ResolvedMembershipPrice price;
  final bool perMonth;
  final String? nextChargeOn;
  final String nextChargeLabel;
  final bool unpaid;

  @override
  Widget build(BuildContext context) {
    final suffix = perMonth ? "/mo" : "";
    final amount = price.cents <= 0 ? "Free" : "${price.dollars}$suffix";
    String? next;
    if (unpaid) {
      next = "Unpaid";
    } else if (nextChargeOn != null && nextChargeOn!.isNotEmpty && price.cents > 0) {
      try {
        next = "${price.dollars} on ${niceDate(nextChargeOn!)}";
      } catch (_) {
        next = null;
      }
    }
    return Column(
      children: [
        PlanDetailRow(label: "Price", value: amount),
        if (next != null) PlanDetailRow(label: nextChargeLabel, value: next),
      ],
    );
  }
}

class PlanDetailRow extends StatelessWidget {
  const PlanDetailRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    // The value is Expanded and wraps; it used to be a bare Text in a
    // spaceBetween Row, which has no width to overflow into and no gap to
    // give up. A long value ("Semi-Private, One-on-One, Large Group…") ran
    // straight off the screen edge AND pushed itself flush against the
    // label, so the row read as "CoversSemi-Private, One-on-One…".
    //
    // The gap is a real SizedBox rather than spaceBetween's leftover room,
    // which is zero once the children fill the line — exactly when a gap
    // matters most. Top-aligned so a wrapped value's first line still sits
    // level with its label.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 13, color: AppColors.mute)),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(fontSize: 13, color: AppColors.txt, fontWeight: FontWeight.w600, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}

class _TypeFilterChip extends StatelessWidget {
  const _TypeFilterChip({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TapHighlight(
      onTap: onTap,
      borderRadius: BorderRadius.circular(50),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? AppColors.gold : Colors.transparent,
          border: Border.all(color: selected ? AppColors.gold : AppColors.line),
          borderRadius: BorderRadius.circular(50),
        ),
        child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: selected ? AppColors.onGold : AppColors.mute)),
      ),
    );
  }
}
