import "package:flutter/material.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/utils/membership_utils.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/payments/bank_payment_copy.dart";
import "../../../core/payments/cash_purchase.dart";
import "../../../core/payments/membership_proration.dart";
import "../../../core/payments/payment_method_picker.dart";
import "../../../core/payments/payment_sheet_service.dart";
import "../../../core/utils/notification_triggers.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/privacy/client_contact_privacy.dart";
import "../../../core/widgets/billing_address_form.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/client_info.dart";
import "../../../data/models/coupon.dart";
import "../../../data/models/membership_plan.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/platform_settings_provider.dart";
import "../../../data/providers/trainer_providers.dart";

/// Coach/owner "individual purchase for a client" flow. The coach picks a
/// plan (and optional coupon), then takes payment in person on this device
/// through Stripe's native Payment Sheet — the client taps their own card in,
/// and nothing leaves the app. Card details never reach us: the sheet talks
/// to Stripe directly, which is what keeps this out of PCI scope.
///
/// Tender options follow the product type: memberships take card/debit/ACH,
/// packages additionally take Apple Pay. Cash is recorded at the desk and
/// does not open the Payment Sheet.
class PurchaseForClientSection extends ConsumerStatefulWidget {
  const PurchaseForClientSection({
    super.key,
    required this.info,
    required this.onBack,
    required this.onPlanAssigned,
    this.onClientUpdated,
  });

  final ClientInfo info;
  final VoidCallback onBack;
  final ValueChanged<String> onPlanAssigned;

  /// The client's plans after cash is recorded, so the profile matches the server.
  final ValueChanged<ClientInfo>? onClientUpdated;

  @override
  ConsumerState<PurchaseForClientSection> createState() => _PurchaseForClientSectionState();
}

class _PurchaseForClientSectionState extends ConsumerState<PurchaseForClientSection> {
  String? _planId;
  String? _couponId;
  final _couponTyped = TextEditingController();
  bool _busy = false;
  String? _error;

  /// What the client will actually be charged, in dollars. Starts at the
  /// plan's own price and is editable — a coach agreeing a different rate
  /// with a client shouldn't have to create a whole plan for it. For a
  /// membership this becomes the recurring amount too, so the client pays
  /// the agreed rate every month rather than only the first.
  final _price = TextEditingController();

  /// When this access stops. Memberships default to a month out; anything
  /// else starts with no expiry unless the plan sets one, and staff can
  /// change any of it.
  DateTime? _expiresAt;

  /// So re-picking the same plan doesn't wipe an edit the coach just made.
  String? _defaultsFor;

  /// Owner only. Charges the full price today instead of the partial first
  /// month. The next charge is still the next billing day. Off by default,
  /// and reset whenever a different plan is picked.
  bool _fullFirstCharge = false;

  /// Card opens the Payment Sheet. Cash records the amount at the desk.
  bool _cash = false;
  final _cashAmount = TextEditingController();
  String _cashBasis = "";
  String? _cashKey;
  String? _cashKeyFor;

  @override
  void dispose() {
    _price.dispose();
    _couponTyped.dispose();
    _cashAmount.dispose();
    super.dispose();
  }

  void _keepCashDefault(int cents, String basis) {
    if (_cashBasis == basis) return;
    _cashBasis = basis;
    syncControllerText(_cashAmount, (cents / 100).toStringAsFixed(2));
  }

  String _cashKeyForAmount(String planId, int cents) {
    final stamp = "$planId|$cents";
    if (_cashKeyFor != stamp || _cashKey == null) {
      _cashKeyFor = stamp;
      _cashKey = newCashIdempotencyKey();
    }
    return _cashKey!;
  }

  /// Fills the price and expiry from a newly-picked plan.
  void _applyPlanDefaults(MembershipPlan plan) {
    if (_defaultsFor == plan.id) return;
    _defaultsFor = plan.id;
    _fullFirstCharge = false;
    syncControllerText(_price, (plan.priceCents / 100).toStringAsFixed(2));
    _expiresAt = _defaultExpiryFor(plan);
  }

  /// A monthly membership runs a month; a plan with its own expiry window
  /// uses that; everything else has none until someone sets one.
  DateTime? _defaultExpiryFor(MembershipPlan plan) {
    final now = DateTime.now();
    if (plan.kind == PlanKind.membership) {
      return DateTime(now.year, now.month + 1, now.day);
    }
    if (plan.expirationEnabled && (plan.expirationDays ?? 0) > 0) {
      return now.add(Duration(days: plan.expirationDays!));
    }
    return null;
  }

  String? get _expiryIso =>
      _expiresAt == null ? null : _expiresAt!.toIso8601String().substring(0, 10);

  int? get _priceOverrideCents {
    final typed = double.tryParse(_price.text.trim());
    if (typed == null) return null;
    return (typed * 100).round();
  }

  Future<void> _pickExpiry() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _expiresAt ?? DateTime(now.year, now.month + 1, now.day),
      // Access can't expire before it starts; five years is further ahead
      // than any membership this gym sells.
      firstDate: now,
      lastDate: DateTime(now.year + 5),
    );
    if (picked != null) setState(() => _expiresAt = picked);
  }

  @override
  Widget build(BuildContext context) {
    // Programs included: a coach selling a client a personalized or nutrition
    // program is exactly the case this screen exists for, and unlike a
    // membership swap it adds to what they already hold rather than replacing
    // it (see enroll-free-plan / stripe-webhook, which keep the two apart).
    // Staff can't assign a plan that is no longer on sale either — the
    // server refuses it, so offering it here would only produce an error.
    final plans = ref.watch(membershipPlansProvider).where((p) => planAssignableByStaff(p) && planOnSale(p, isoToday())).toList()
      ..sort((a, b) => a.kind.index.compareTo(b.kind.index));
    // Grouped the same way, and in the same order, as the client's own
    // Access Hub — a coach picking a plan for someone should be looking at
    // the same catalogue the client would.
    final grouped = _groupPlans(plans, ref.watch(packageCategoriesProvider));
    final isOwner = ref.watch(trainerAuthProvider) == "owner";
    final coupons = isOwner ? ref.watch(couponsProvider).where((c) => !c.archived).toList() : const <Coupon>[];
    final plan = plans.where((p) => p.id == _planId).firstOrNull;
    final coupon = coupons.where((c) => c.id == _couponId).firstOrNull;
    final appliedCoupon = isOwner ? coupon : ref.watch(couponsProvider.notifier).byCode(_couponTyped.text.trim());
    final saleCents = plan == null
        ? 0
        : cashDefaultCents(
            isOwner ? (_priceOverrideCents ?? plan.priceCents) : plan.priceCents,
            couponType: appliedCoupon?.type,
            percentOff: appliedCoupon?.percentOff ?? 0,
            flatOffCents: appliedCoupon?.flatOffCents ?? 0,
          );
    if (plan != null && saleCents > 0) {
      _keepCashDefault(
        saleCents,
        "${plan.id}|${appliedCoupon?.code ?? ""}|${isOwner ? _price.text : ""}",
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BackBar(onBack: widget.onBack, title: "Profile"),
          const SizedBox(height: 10),
          SectionLabel("Purchase for ${widget.info.name}"),
          Padding(
            padding: EdgeInsets.only(top: 4, bottom: 14),
            child: Text(
              isOwner
                  ? "Pick a plan and, if you'd like, a coupon code. Take a card here, or choose Cash and record what you were handed. Set the price to 0 only when you are giving it away."
                  : "Pick a plan and, if you'd like, a coupon code. The price is the one set on the plan. Take a card here, or choose Cash to record that price.",
              style: TextStyle(fontSize: 12, color: AppColors.mute),
            ),
          ),
          Text("PLAN", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1)),
          const SizedBox(height: 8),
          if (plans.isEmpty) const HintBox(text: "No plans set up yet — create one under Access/Memberships first."),
          for (final group in grouped) ...[
            // No heading when everything is in one bucket — a single
            // heading over the whole list says nothing.
            if (grouped.length > 1)
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 6),
                child: Text(
                  group.key.toUpperCase(),
                  style: TextStyle(
                    fontSize: 10,
                    color: AppColors.gold,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
            ...group.value.map((p) {
            final selected = p.id == _planId;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: AppCard(
                borderColor: selected ? AppColors.gold : null,
                onTap: () => setState(() {
                  _planId = p.id;
                  _applyPlanDefaults(p);
                  _error = null;
                }),
                child: Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(child: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13), overflow: TextOverflow.ellipsis)),
                          if (p.status == PlanStatus.ghost) ...[
                            const SizedBox(width: 6),
                            const Tag(text: "Ghost"),
                          ],
                        ],
                      ),
                    ),
                    Text(
                      planPriceLabel(p, p.priceCents),
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: AppColors.gold),
                    ),
                    const SizedBox(width: 8),
                    Icon(selected ? LucideIcons.checkCircle2 : LucideIcons.circle, size: 18, color: selected ? AppColors.gold : AppColors.line),
                  ],
                ),
              ),
            );
            }),
          ],
          if (plan != null) ...[
            const SizedBox(height: 14),
            if (ref.watch(trainerAuthProvider) != "owner")
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: plan.priceCents > 0
                    ? Row(
                        children: [
                          const Text("Price: ", style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                          RollingNumber(
                            value: plan.priceCents / 100,
                            fractionDigits: 2,
                            prefix: "\$",
                            suffix: plan.kind == PlanKind.membership ? " / month" : "",
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                          ),
                        ],
                      )
                    : const Text("This plan is free.", style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
              ),
            Row(
              children: [
                if (ref.watch(trainerAuthProvider) == "owner")
                Expanded(
                  child: FieldLabeled(
                    label: plan.kind == PlanKind.membership ? "Price (\$ / month)" : "Price (\$)",
                    child: AppField(
                      kind: FieldKind.decimal,
                      controller: _price,
                      onChanged: (_) => setState(() => _error = null),
                    ),
                  ),
                ),
                if (ref.watch(trainerAuthProvider) == "owner")
                const SizedBox(width: 10),
                Expanded(
                  child: FieldLabeled(
                    label: "Access expires",
                    child: TapHighlight(
                      onTap: _pickExpiry,
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        height: 40,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        alignment: Alignment.centerLeft,
                        decoration: BoxDecoration(
                          color: AppColors.bg,
                          border: Border.all(color: AppColors.line),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                _expiresAt == null ? "No expiry" : _expiryIso!,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: _expiresAt == null ? AppColors.mute : AppColors.txt,
                                ),
                              ),
                            ),
                            Icon(LucideIcons.calendar, size: 14, color: AppColors.mute),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _expiresAt == null
                        ? "Access doesn't run out. Set a date to give it a limit."
                        : "Sessions can't be booked against this plan after this date.",
                    style: TextStyle(fontSize: 11, color: AppColors.mute, height: 1.3),
                  ),
                ),
                if (_expiresAt != null)
                  TextButton(
                    onPressed: () => setState(() => _expiresAt = null),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.mute,
                      minimumSize: const Size(44, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: const Text("Clear", style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  ),
              ],
            ),
          ],
          if (plan != null && (isOwner ? (_priceOverrideCents ?? plan.priceCents) : plan.priceCents) > 0) ...[
            const SizedBox(height: 10),
            Text("COUPON (OPTIONAL)", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1)),
            const SizedBox(height: 8),
            if (isOwner)
              AppCard(
                child: DropdownButton<String?>(
                  value: _couponId,
                  isExpanded: true,
                  underline: const SizedBox(),
                  dropdownColor: AppColors.card,
                  hint: Text("No coupon", style: TextStyle(color: AppColors.mute, fontSize: 13)),
                  style: TextStyle(color: AppColors.txt, fontSize: 13),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text("No coupon")),
                    ...coupons.map((c) => DropdownMenuItem<String?>(value: c.id, child: Text("${c.code} — ${c.durationLabel}"))),
                  ],
                  onChanged: (v) => setState(() {
                    _couponId = v;
                  }),
                ),
              )
            else
              AppField(
                controller: _couponTyped,
                placeholder: "Type a code if the client has one",
                textCapitalization: TextCapitalization.characters,
                textInputAction: TextInputAction.go,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => setState(() {}),
              ),
          ],
          if (plan != null && saleCents > 0) ...[
            const SizedBox(height: 14),
            Text("PAYMENT", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1)),
            const SizedBox(height: 8),
            CashTenderPicker(
              cash: _cash,
              onChanged: (cash) => setState(() {
                _cash = cash;
                _error = null;
              }),
            ),
            if (_cash) ...[
              const SizedBox(height: 10),
              if (isOwner)
                FieldLabeled(
                  label: "Cash received (\$)",
                  child: AppField(
                    kind: FieldKind.decimal,
                    controller: _cashAmount,
                    onChanged: (_) => setState(() => _error = null),
                  ),
                )
              else
                Text(
                  "Cash: ${money(saleCents)}",
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                ),
              const SizedBox(height: 6),
              Text(
                plan.kind == PlanKind.membership
                    ? "This records the cash and turns the membership on. It is not charged to a card later. It comes due on the next billing date."
                    : "This records the cash and adds the plan. Nothing is charged to a card.",
                style: TextStyle(fontSize: 11, color: AppColors.mute, height: 1.35),
              ),
            ],
          ],
          if (plan != null && !_cash && effectivePaymentType(plan) == "subscription" && (isOwner ? (_priceOverrideCents ?? plan.priceCents) : plan.priceCents) > 0) ...[
            const SizedBox(height: 10),
            Builder(builder: (context) {
              final price = isOwner ? (_priceOverrideCents ?? plan.priceCents) : plan.priceCents;
              final settings = ref.watch(platformSettingsProvider);
              final anchor = resolveAnchorDay(
                clientDay: widget.info.billingAnchorDay,
                planDay: plan.renewalDay,
                platformDay: settings.defaultBillingAnchorDay,
              );
              final typed = ref.watch(couponsProvider.notifier).byCode(isOwner ? (coupon?.code ?? "") : _couponTyped.text.trim());
              final quote = membershipFirstCharge(now: DateTime.now(), priceCents: price, anchorDay: anchor);
              // Only the owner sees this, and only when today's charge would
              // otherwise be a partial month.
              final canChargeFull = isOwner && quote != null && !quote.fullMonth;
              final fullNow = canChargeFull && _fullFirstCharge;
              final fee = processingFeeCents(
                enabled: settings.cardFee.enabled,
                structure: settings.cardFee.structure,
                percent: settings.cardFee.percent,
                flatCents: settings.cardFee.flatCents,
                baseCents: quote == null ? price : firstChargePlanCents(quote, fullFirstCharge: fullNow),
              );
              final feeBase = quote == null || quote.fullMonth
                  ? "amount"
                  : (fullNow ? "full amount" : "prorated amount");
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (canChargeFull) ...[
                    _FullPriceToggle(
                      value: _fullFirstCharge,
                      nextChargeDate: prettyDate(quote.nextChargeDate),
                      onChange: (v) => setState(() => _fullFirstCharge = v),
                    ),
                    const SizedBox(height: 10),
                  ],
                  Text(
                    "${_takePaymentLine(price, anchor, typed ?? coupon, fullFirstCharge: fullNow)}${fee > 0 ? " Card fee ${money(fee)} on today's $feeBase." : ""}",
                    style: TextStyle(fontSize: 12, color: AppColors.txt, height: 1.4),
                  ),
                ],
              );
            }),
          ],
          const SizedBox(height: 16),
          if (plan != null && planBankPaymentProcessing(widget.info.plans, plan.id))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                staffProcessingPurchaseNotice(plan.name),
                style: TextStyle(color: AppColors.gold, fontSize: 12, height: 1.35, fontWeight: FontWeight.w600),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(_error!, style: TextStyle(color: AppColors.errorText, fontSize: 12)),
            ),
          Builder(
            builder: (context) {
              final label = _cash && plan != null && saleCents > 0
                  ? "Record cash"
                  : (plan != null && (_priceOverrideCents ?? plan.priceCents) > 0
                      ? "Take payment"
                      : "Assign plan");
              final canSubmit = plan != null && !_busy;
              if (label == "Assign plan") {
                return FluidActionButton(
                  full: true,
                  busy: _busy,
                  failed: _error != null,
                  onPressed: canSubmit
                      ? () => _submit(plan, isOwner ? coupon?.code : _couponTyped.text.trim())
                      : null,
                  child: Text(label),
                );
              }
              return SwipeToConfirmSlider(
                label: label,
                successLabel: "Confirmed",
                enabled: canSubmit,
                busy: _busy,
                onConfirmed: canSubmit
                    ? () => _submit(plan, isOwner ? coupon?.code : _couponTyped.text.trim())
                    : null,
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _submit(MembershipPlan plan, String? couponCode) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // The typed price decides this, not the plan's own: a coach can sell a
      // normally-paid plan for nothing (a comp, a make-good) and a free plan
      // for a price, and either should do the right thing.
      final isOwner = ref.read(trainerAuthProvider) == "owner";
      final chargeCents = isOwner ? (_priceOverrideCents ?? plan.priceCents) : plan.priceCents;

      // Giving away a plan that normally costs money is worth a second
      // look — it's one keystroke away from taking payment for it, and
      // there's no "undo" once the client holds it.
      if (chargeCents <= 0 && plan.priceCents > 0) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: AppColors.card,
            title: const Text("Give this plan for free?", style: TextStyle(fontSize: 15)),
            content: Text(
              "${plan.name} normally costs "
              "\$${(plan.priceCents / 100).toStringAsFixed(2)}. "
              "${widget.info.name} will get it at no charge and nothing will be billed.",
              style: const TextStyle(fontSize: 13, height: 1.4),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("Cancel")),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text("Give it free", style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
        );
        if (confirmed != true) {
          if (mounted) setState(() => _busy = false);
          return;
        }
      }

      if (chargeCents <= 0) {
        // Server-side: `plans` is a grant (it unlocks intake forms), and this
        // also keeps a program from overwriting the client's membership.
        await SupabaseService.enrollFreePlan(
          plan.id,
          clientId: widget.info.id,
          accessExpiresAt: _expiryIso,
        );
        if (!isProgramKind(plan.kind)) widget.onPlanAssigned(plan.id);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(plan.priceCents > 0
                ? "${plan.name} given to ${widget.info.name} free of charge."
                : "${plan.name} assigned to ${widget.info.name}."),
          ));
          widget.onBack();
        }
        return;
      }
      if (_cash) {
        final applied = isOwner
            ? ref.read(couponsProvider).where((c) => c.id == _couponId).firstOrNull
            : ref.read(couponsProvider.notifier).byCode((couponCode ?? "").trim());
        final expected = cashDefaultCents(
          chargeCents,
          couponType: applied?.type,
          percentOff: applied?.percentOff ?? 0,
          flatOffCents: applied?.flatOffCents ?? 0,
        );
        final ownerCash = isOwner ? ((double.tryParse(_cashAmount.text.trim()) ?? -1) * 100).round() : expected;
        final amount = isOwner ? ownerCash : expected;
        if (amount <= 0) {
          if (mounted) {
            setState(() => _error = "Enter the cash you received. Use the price 0 path only when nothing was paid.");
          }
          return;
        }
        if (!mounted) return;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: AppColors.card,
            title: const Text("Paid in cash", style: TextStyle(fontSize: 15)),
            content: Text(
              cashConfirmSentence(cents: amount, firstName: firstNameFrom(widget.info.name)),
              style: const TextStyle(fontSize: 13, height: 1.4),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("Cancel")),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text("Record cash", style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
        );
        if (confirmed != true) {
          if (mounted) setState(() => _busy = false);
          return;
        }
        final result = await SupabaseService.recordCashPurchase(
          planId: plan.id,
          clientId: widget.info.id,
          amountCents: amount,
          idempotencyKey: _cashKeyForAmount(plan.id, amount),
          couponCode: couponCode,
          priceOverrideCents: isOwner && chargeCents != plan.priceCents ? chargeCents : null,
          accessExpiresAt: _expiryIso,
        );
        final plansRaw = result["plans"];
        if (plansRaw is List) {
          widget.onClientUpdated?.call(widget.info.copyWith(
            plans: SupabaseService.enrollmentsFromJson(plansRaw),
            membershipPlanId: result["membershipPlanId"] as String? ?? widget.info.membershipPlanId,
          ));
        }
        if (result["membershipPlanId"] == plan.id && !isProgramKind(plan.kind)) {
          widget.onPlanAssigned(plan.id);
        }
        final chargeRaw = result["charge"];
        if (chargeRaw is Map) {
          final saved = SupabaseService.chargesFromRows([Map<String, dynamic>.from(chargeRaw)]);
          if (saved.isNotEmpty) ref.read(chargesProvider.notifier).add(saved.first);
        }
        final receipt = result["receiptText"] as String?;
        final membership = plan.kind == PlanKind.membership;
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(staffPurchaseSnack(
              bankProcessing: false,
              planName: plan.name,
              clientName: widget.info.name,
              receipt: receipt,
            )),
          ));
          widget.onBack();
        }
        final noticeBody = staffClientNoticeBody(
          bankProcessing: false,
          membership: membership,
          planName: plan.name,
          receipt: receipt,
        );
        SupabaseService.sendPushNotification(
          profileId: widget.info.id,
          title: staffClientNoticeTitle(bankProcessing: false),
          body: noticeBody,
          sms: true,
          data: notificationFields("payment-received", {"client_id": widget.info.id, "plan_id": plan.id}),
        ).catchError((_) {});
        SupabaseService.sendEmail(
          profileId: widget.info.id,
          subject: staffClientEmailSubject(bankProcessing: false, planName: plan.name),
          text: "Hi ${widget.info.name},\n\n$noticeBody\n\n— ONE Fitness",
        ).catchError((_) {});
        return;
      }
      // Taken in person on this device rather than by sending the client a
      // link: the client taps their own card into Stripe's sheet while
      // they're standing there, and nothing leaves the app.
      if (!mounted) return;
      final tender = await showPaymentMethodPicker(context, plan);
      if (tender == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }

      // Address first, the same step as Add payment method. A coach who
      // already has an address on file confirms city and state only.
      if (!mounted) return;
      final billing = await collectBillingAddress(
        context,
        clientId: widget.info.id,
        clientName: widget.info.name,
        viewer: isOwner ? BillingViewer.owner : BillingViewer.coach,
      );
      if (!billing.proceed) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      if (!mounted) return;
      final result = await PaymentSheetService.purchase(
        billing: billing.address,
        useStoredBilling: billing.storedOnFile,
        planId: plan.id,
        couponCode: couponCode,
        targetClientId: widget.info.id,
        paymentMethod: tender == PayTender.ach ? "ach" : "card",
        businessName: ref.read(platformSettingsProvider).businessName,
        // Only sent when it differs from the plan, so an ordinary sale is
        // still priced entirely server-side. Either way the server re-checks
        // that whoever asked for it is staff.
        priceOverrideCents: isOwner && chargeCents != plan.priceCents ? chargeCents : null,
        accessExpiresAt: _expiryIso,
        // Owner only. The server checks the signed-in caller is the owner
        // and ignores it when today is already the billing day.
        fullFirstCharge: isOwner && _fullFirstCharge,
      );
      if (result.cancelled) return;
      if (!result.ok && !result.noPaymentNeeded) {
        if (mounted) setState(() => _error = result.error);
        return;
      }
      final bank = result.bankProcessing;
      final membership = plan.kind == PlanKind.membership;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(staffPurchaseSnack(
            bankProcessing: bank,
            planName: plan.name,
            clientName: widget.info.name,
            receipt: result.receipt,
          ))),
        );
        widget.onBack();
      }
      // The client is told every time they are charged. A bank debit that
      // is still processing is not described as received. Best-effort: a
      // missed notice must not look like the payment failed.
      final noticeBody = staffClientNoticeBody(
        bankProcessing: bank,
        membership: membership,
        planName: plan.name,
        receipt: result.receipt,
      );
      SupabaseService.sendPushNotification(
        profileId: widget.info.id,
        title: staffClientNoticeTitle(bankProcessing: bank),
        body: noticeBody,
        sms: true,
        data: notificationFields(bank ? "bank-payment-processing" : "payment-received", {"client_id": widget.info.id, "plan_id": plan.id}),
      ).catchError((_) {});
      SupabaseService.sendEmail(
        profileId: widget.info.id,
        subject: staffClientEmailSubject(bankProcessing: bank, planName: plan.name),
        text: "Hi ${widget.info.name},\n\n$noticeBody\n\n— ONE Fitness",
      ).catchError((_) {});
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst("Exception: ", ""));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

String _takePaymentLine(int priceCents, int? anchorDay, Coupon? coupon, {bool fullFirstCharge = false}) {
  final quote = membershipFirstCharge(now: DateTime.now(), priceCents: priceCents, anchorDay: anchorDay);
  if (quote == null) return "Today ${money(priceCents)}. Then ${money(priceCents)} each month from this date.";
  return firstChargeSentence(
    quote: quote,
    couponType: coupon?.type,
    percentOff: coupon?.percentOff ?? 0,
    flatOffCents: coupon?.flatOffCents ?? 0,
    duration: coupon?.duration ?? "once",
    durationInMonths: coupon?.durationInMonths ?? 1,
    fullFirstCharge: fullFirstCharge,
  );
}

/// Same look as the toggles in Customize Platform: gold when on, gray when
/// off, with a short hint underneath.
class _FullPriceToggle extends StatelessWidget {
  const _FullPriceToggle({required this.value, required this.nextChargeDate, required this.onChange});

  final bool value;
  final String nextChargeDate;
  final ValueChanged<bool> onChange;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TapHighlight(
            onTap: () => onChange(!value),
            child: Row(
              children: [
                const Expanded(
                  child: Text("Charge full price now", style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                ),
                ElasticToggleSwitch(value: value, onChanged: onChange),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            "Skip the partial first month. They pay the full price today and again on $nextChargeDate.",
            style: TextStyle(fontSize: 11, color: AppColors.mute, height: 1.4),
          ),
        ],
      ),
    );
  }
}

/// Plans bucketed by category, in the gym's own category order.
///
/// Same rule as the client's Access Hub: the gym's order first, then any
/// category the list doesn't mention (one deleted while plans still point
/// at it) by name, then anything uncategorised last. Ordering the leftovers
/// by name rather than by plan order matters — the plan list is sorted by
/// kind, so letting it decide would group them in an order nobody chose.
List<MapEntry<String, List<MembershipPlan>>> _groupPlans(
  List<MembershipPlan> plans,
  List<String> categoryOrder,
) {
  const uncategorised = "Other";
  final buckets = <String, List<MembershipPlan>>{};
  for (final p in plans) {
    final c = (p.category ?? "").trim();
    buckets.putIfAbsent(c.isEmpty ? uncategorised : c, () => []).add(p);
  }

  final leftovers = <String>[
    for (final c in buckets.keys)
      if (c != uncategorised && !categoryOrder.contains(c)) c,
  ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

  final names = <String>[
    for (final c in categoryOrder)
      if (buckets.containsKey(c)) c,
    ...leftovers,
    if (buckets.containsKey(uncategorised)) uncategorised,
  ];
  return [for (final n in names) MapEntry(n, buckets[n]!)];
}
