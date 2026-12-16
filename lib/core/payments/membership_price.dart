import "package:flutter/material.dart";

import "../../data/models/client_info.dart";
import "../../data/models/client_plan.dart";
import "../theme/app_colors.dart";

/// Where a shown membership price came from.
enum MembershipPriceSource { stored, stripe, list }

/// The amount to show for one client's plan, and whether it differs from
/// the plan's list price.
class ResolvedMembershipPrice {
  const ResolvedMembershipPrice({required this.cents, required this.custom, required this.source});

  final int cents;
  final bool custom;
  final MembershipPriceSource source;

  String get dollars => "\$${(cents / 100).toStringAsFixed(2)}";
}

/// Stored price, then the live Stripe subscription price, then the list price.
ResolvedMembershipPrice resolveMembershipPrice({
  required int listPriceCents,
  int? storedPriceCents,
  int? stripePriceCents,
}) {
  final list = listPriceCents < 0 ? 0 : listPriceCents;
  if (storedPriceCents != null) {
    final cents = storedPriceCents < 0 ? 0 : storedPriceCents;
    return ResolvedMembershipPrice(cents: cents, custom: cents != list, source: MembershipPriceSource.stored);
  }
  if (stripePriceCents != null) {
    final cents = stripePriceCents < 0 ? 0 : stripePriceCents;
    return ResolvedMembershipPrice(cents: cents, custom: cents != list, source: MembershipPriceSource.stripe);
  }
  return ResolvedMembershipPrice(cents: list, custom: false, source: MembershipPriceSource.list);
}

/// The active entry for [planId]. When [subscriptionId] matches an entry,
/// that one wins — a client can hold more than one plan.
ClientPlanEnrollment? enrollmentForPlan(List<ClientPlanEnrollment> plans, String planId, {String? subscriptionId}) {
  ClientPlanEnrollment? fallback;
  ClientPlanEnrollment? marked;
  for (final e in plans) {
    if (e.status != "active" || e.planId != planId) continue;
    if (e.primary) marked ??= e;
    if (subscriptionId != null && e.subscriptionId == subscriptionId) return e;
    fallback ??= e;
  }
  return marked ?? fallback;
}

ResolvedMembershipPrice priceForClientPlan({
  required ClientInfo info,
  required String planId,
  required int listPriceCents,
  int? stripePriceCents,
  bool useStripe = true,
}) {
  final entry = enrollmentForPlan(info.plans, planId, subscriptionId: useStripe ? info.stripeSubscriptionId : null);
  return resolveMembershipPrice(
    listPriceCents: listPriceCents,
    storedPriceCents: entry?.priceCents,
    stripePriceCents: useStripe ? stripePriceCents : null,
  );
}

String membershipPriceLabel({required String planName, required ResolvedMembershipPrice price, bool perMonth = false}) {
  if (price.cents <= 0) return "$planName — Free";
  final suffix = perMonth ? "/mo" : "";
  return "$planName — ${price.dollars}$suffix";
}

/// Owner or client line for a membership price. [showCustomLabel] is the
/// owner-only note; clients never see it.
class MembershipPriceView extends StatelessWidget {
  const MembershipPriceView({
    super.key,
    required this.planName,
    required this.price,
    this.perMonth = false,
    this.showCustomLabel = false,
    this.style,
  });

  final String planName;
  final ResolvedMembershipPrice price;
  final bool perMonth;
  final bool showCustomLabel;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          membershipPriceLabel(planName: planName, price: price, perMonth: perMonth),
          style: style ?? const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        if (showCustomLabel && price.custom)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text("custom price", style: TextStyle(fontSize: 11, color: AppColors.mute)),
          ),
      ],
    );
  }
}
