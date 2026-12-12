import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "../../../core/payments/cash_purchase.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/widgets/owner_password_dialog.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/report_utils.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/charge.dart";
import "../../../data/models/membership_plan.dart";
import "../../../data/models/report_range.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/trainer_providers.dart";
import "../../../data/providers/coach_permissions_provider.dart";

String _money(num v) => "\$${v.toStringAsFixed(2)}";

List<Widget> _tenderRows(List<Charge> charges) {
  final totals = tenderTotals(charges);
  Widget row(String label, String value) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: AppCard(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              Text(value, style: const TextStyle(fontWeight: FontWeight.w800)),
            ],
          ),
        ),
      );
  return [
    if (totals.card != 0) row("Card", _money(totals.card)),
    if (totals.bank != 0) row("Bank", _money(totals.bank)),
    if (totals.cash != 0) row("Cash", _money(totals.cash)),
    if (totals.freeCount > 0) row("Free", _money(totals.free)),
  ];
}

String _tenderSuffix(Charge c) {
  final name = tenderTitle(chargeTender(c));
  return name.isEmpty ? "" : " · $name";
}

/// Mirrors FinancialReports.jsx's ItemizedSalesReport — every real charge
/// in range, newest first, with a total row.
class ItemizedSalesReport extends ConsumerWidget {
  const ItemizedSalesReport({super.key, required this.range});
  final ReportRange range;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final charges = revenueCharges(ref.watch(reportChargesProvider), range);
    if (charges.isEmpty) return const HintBox(text: "No sales in this range.");
    final total = charges.fold<double>(0, (m, c) => m + (c.amount ?? 0));
    return Column(
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: DownloadCsvButton(
            filename: "itemized-sales.csv",
            rows: [
              ["Date", "Client", "Item", "Category", "Method", "Amount"],
              for (final c in charges) [c.date, c.clientName, c.description ?? c.planName ?? "—", c.category ?? "", tenderTitle(chargeTender(c)), _money(c.amount ?? 0)],
            ],
          ),
        ),
        ...charges.map((c) => AppCard(
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(c.clientName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                        Text("${c.description ?? c.planName ?? '—'}${_tenderSuffix(c)} · ${c.category ?? ''} · ${c.date}", style: TextStyle(fontSize: 11, color: AppColors.mute)),
                      ],
                    ),
                  ),
                  Text(_money(c.amount ?? 0), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: AppColors.gold)),
                ],
              ),
            )),
        AppCard(
          borderColor: AppColors.goldDim,
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text("Total", style: TextStyle(fontWeight: FontWeight.w800)), Text(_money(total), style: const TextStyle(fontWeight: FontWeight.w800))]),
        ),
        ..._tenderRows(charges),
      ],
    );
  }
}

/// Mirrors FinancialReports.jsx's RealTimeChargesReport — reverse-chron
/// charge feed with Refund/Waive actions, both real owner-only Edge
/// Function calls (refund-charge issues an actual Stripe refund in this
/// project's test-mode Stripe key; waive-charge marks a fee waived).
class RealTimeChargesReport extends ConsumerStatefulWidget {
  const RealTimeChargesReport({super.key, required this.range});
  final ReportRange range;

  @override
  ConsumerState<RealTimeChargesReport> createState() => _RealTimeChargesReportState();
}

class _RealTimeChargesReportState extends ConsumerState<RealTimeChargesReport> {
  String? _busyId;

  Future<void> _refresh() async {
    final fresh = await SupabaseService.loadCharges();
    ref.read(chargesProvider.notifier).setAll(fresh, paymentIntentKnown: true);
  }

  void _showError(String msg) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final charges = revenueCharges(ref.watch(reportChargesProvider), widget.range);
    if (charges.isEmpty) return const HintBox(text: "No charges in this range.");
    return Column(
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: DownloadCsvButton(
            filename: "real-time-charges.csv",
            rows: [
              ["Logged", "Client", "Item", "Category", "Method", "Amount"],
              for (final c in charges) [c.at, c.clientName, c.description ?? c.planName ?? "—", c.category ?? "", tenderTitle(chargeTender(c)), _money(c.amount ?? 0)],
            ],
          ),
        ),
        ...charges
          .map((c) => AppCard(
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text("${c.clientName} · ${_money(c.amount ?? 0)}", style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                          Text("${c.description ?? '—'}${_tenderSuffix(c)} · ${c.date}", style: TextStyle(fontSize: 11, color: AppColors.mute)),
                        ],
                      ),
                    ),
                    if (c.type == "purchase")
                      TextButton(
                        onPressed: _busyId != null
                            ? null
                            : () async {
                                final ok = await confirmOwnerPassword(context);
                                if (!ok || !mounted) return;
                                setState(() => _busyId = c.id);
                                try {
                                  await SupabaseService.refundCharge(c.id);
                                  await _refresh();
                                } catch (e) {
                                  _showError(e.toString().replaceFirst("Exception: ", ""));
                                } finally {
                                  if (mounted) setState(() => _busyId = null);
                                }
                              },
                        child: Text(_busyId == c.id ? "Refunding…" : "Refund", style: TextStyle(fontSize: 11, color: AppColors.errorText)),
                      )
                    else if (c.type == "early_termination_fee")
                      c.waivedAt != null
                          ? Text("Waived", style: TextStyle(fontSize: 11, color: AppColors.mute))
                          : TextButton(
                              onPressed: _busyId != null
                                  ? null
                                  : () async {
                                      setState(() => _busyId = c.id);
                                      try {
                                        await SupabaseService.waiveCharge(c.id);
                                        await _refresh();
                                      } catch (e) {
                                        _showError(e.toString().replaceFirst("Exception: ", ""));
                                      } finally {
                                        if (mounted) setState(() => _busyId = null);
                                      }
                                    },
                              child: Text(_busyId == c.id ? "Waiving…" : "Waive", style: TextStyle(fontSize: 11, color: AppColors.gold)),
                            ),
                  ],
                ),
              )),
      ],
    );
  }
}

/// Mirrors FinancialReports.jsx's ProjectedRevenueReport — current active
/// members grouped by plan, monthly revenue for subscription plans.
class ProjectedRevenueReport extends ConsumerWidget {
  const ProjectedRevenueReport({super.key, required this.range});
  final ReportRange range;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final roster = ref.watch(reportRosterProvider);
    final plansNotifier = ref.watch(membershipPlansProvider.notifier);
    final byPlan = <String, int>{};
    for (final c in roster) {
      final plan = plansNotifier.byId(c.membershipPlanId);
      if (plan == null || plan.kind == PlanKind.program) continue;
      byPlan[plan.id] = (byPlan[plan.id] ?? 0) + 1;
    }
    if (byPlan.isEmpty) return const HintBox(text: "No active members on a billed plan.");
    var totalMonthly = 0.0;
    final rows = byPlan.entries.map((e) {
      final plan = plansNotifier.byId(e.key)!;
      final monthly = plan.kind == PlanKind.membership ? (plan.priceCents / 100 * e.value) : 0.0;
      totalMonthly += monthly;
      return (plan, e.value, monthly);
    }).toList();

    return Column(
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: DownloadCsvButton(
            filename: "projected-revenue.csv",
            rows: [
              ["Plan", "Type", "Active clients", "Monthly revenue"],
              for (final r in rows) [r.$1.name, r.$1.kind == PlanKind.membership ? "Membership" : "Package", r.$2, _money(r.$3)],
            ],
          ),
        ),
        ...rows.map((r) => AppCard(
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(r.$1.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                        Text("${r.$1.kind == PlanKind.membership ? 'Membership' : 'Package'} · ${r.$2} active client${r.$2 == 1 ? '' : 's'}", style: TextStyle(fontSize: 11, color: AppColors.mute)),
                      ],
                    ),
                  ),
                  Text(r.$3 > 0 ? "${_money(r.$3)}/mo" : "—", style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: AppColors.gold)),
                ],
              ),
            )),
        AppCard(
          borderColor: AppColors.goldDim,
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text("Monthly total", style: TextStyle(fontWeight: FontWeight.w800)), Text("${_money(totalMonthly)}/mo", style: const TextStyle(fontWeight: FontWeight.w800))]),
        ),
      ],
    );
  }
}
