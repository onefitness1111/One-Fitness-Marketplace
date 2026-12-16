import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../core/analytics/meta_events.dart";
import "../../../core/payments/bank_payment_copy.dart";
import "../../../core/payments/payment_sheet_service.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/package_renewal.dart";
import "../../../core/widgets/app_buttons.dart";
import "../../../core/widgets/app_card.dart";
import "../../../core/widgets/billing_address_form.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/platform_settings_provider.dart";

class _Notice {
  const _Notice({
    required this.kind,
    required this.planId,
    required this.enrollmentStart,
    required this.title,
    required this.body,
  });

  final String kind;
  final String planId;
  final String enrollmentStart;
  final String title;
  final String body;

  bool get canBuy => kind == "package_used_up";
}

/// Home card when a plan is down to 2 sessions or used up.
/// The phone notification is sent by the same server check. This card is
/// what a client still sees when their phone has no push token.
class SessionLowCard extends ConsumerStatefulWidget {
  const SessionLowCard({super.key});

  @override
  ConsumerState<SessionLowCard> createState() => _SessionLowCardState();
}

class _SessionLowCardState extends ConsumerState<SessionLowCard> {
  List<_Notice> _notices = const [];
  String? _busyId;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rows = await SupabaseService.loadSessionLowNotices();
    if (!mounted) return;
    setState(() {
      _notices = [
        for (final row in rows)
          _Notice(
            kind: row["kind"]?.toString() ?? "",
            planId: row["plan_id"]?.toString() ?? "",
            enrollmentStart: row["enrollment_start"]?.toString() ?? "",
            title: row["title"]?.toString() ?? "",
            body: row["body"]?.toString() ?? "",
          ),
      ].where((n) => n.body.isNotEmpty).toList();
    });
  }

  Future<void> _dismiss(_Notice notice) async {
    setState(() => _busyId = notice.planId);
    try {
      await SupabaseService.dismissSessionNotice(
        planId: notice.planId,
        enrollmentStart: notice.enrollmentStart,
        kind: notice.kind,
      );
      if (!mounted) return;
      setState(() => _notices = _notices.where((n) => n.planId != notice.planId || n.kind != notice.kind).toList());
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't close that reminder.");
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _buy(_Notice notice) async {
    final info = ref.read(clientInfoProvider);
    final plans = ref.read(membershipPlansProvider);
    String name = notice.planId;
    var priceCents = 0;
    for (final plan in plans) {
      if (plan.id == notice.planId) {
        name = plan.name;
        priceCents = plan.priceCents;
      }
    }
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text("Buy again"),
        content: Text(
          "Renew $name for ${renewalMoney(priceCents)}? You'll confirm the charge on the card you have on file before anything is taken.",
          style: const TextStyle(fontSize: 14),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("Not now")),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text("Continue")),
        ],
      ),
    );
    if (go != true || !mounted) return;
    final billing = await collectBillingAddress(context, clientId: info.id, clientName: info.name);
    if (!billing.proceed || !mounted) return;
    setState(() {
      _busyId = notice.planId;
      _error = null;
    });
    final (result, paymentId) = await PaymentSheetService.purchasePackageRenewal(
      planId: notice.planId,
      enrollmentStart: notice.enrollmentStart.length >= 10 ? notice.enrollmentStart.substring(0, 10) : notice.enrollmentStart,
      businessName: ref.read(platformSettingsProvider).businessName,
      billing: billing.address,
      useStoredBilling: billing.storedOnFile,
    );
    if (!mounted) return;
    if (result.cancelled) {
      setState(() => _busyId = null);
      return;
    }
    if (!result.ok) {
      setState(() {
        _busyId = null;
        _error = result.error;
      });
      return;
    }
    MetaEvents.logCardPurchase(
      cardSettled: !result.noPaymentNeeded && !result.bankProcessing,
      amountCents: result.amountCents,
      chargeId: result.chargeId ?? paymentId,
    );
    if (paymentId != null && paymentId.isNotEmpty) {
      try {
        await SupabaseService.confirmPackageRenewal(paymentId);
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _busyId = null;
      _notices = _notices.where((n) => n.planId != notice.planId || n.kind != notice.kind).toList();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(renewalConfirmedSentence(bankProcessing: result.bankProcessing, amount: renewalMoney(priceCents)))),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_notices.isEmpty) return const SizedBox.shrink();
    return Column(
      children: [
        for (final notice in _notices)
          AppCard(
            borderColor: AppColors.goldDim,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  notice.canBuy ? "USED UP" : notice.title.toUpperCase(),
                  style: TextStyle(fontSize: 12, color: AppColors.gold, fontWeight: FontWeight.w700, letterSpacing: 0.6),
                ),
                const SizedBox(height: 6),
                Text(notice.body, style: const TextStyle(fontSize: 14, height: 1.35)),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(_error!, style: TextStyle(color: AppColors.errorText, fontSize: 12)),
                ],
                const SizedBox(height: 12),
                if (notice.canBuy)
                  BtnGold(
                    onPressed: _busyId == null ? () => _buy(notice) : null,
                    full: true,
                    child: Text(_busyId == notice.planId ? "Working…" : "Buy again"),
                  ),
                Align(
                  alignment: Alignment.center,
                  child: TextButton(
                    onPressed: _busyId == null ? () => _dismiss(notice) : null,
                    child: Text("Not now", style: TextStyle(color: AppColors.mute, fontSize: 13)),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
