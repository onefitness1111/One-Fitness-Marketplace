import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../core/payments/balance_breakdown.dart";
import "../../core/theme/app_colors.dart";
import "../../core/widgets/widgets.dart";

/// Statement of every item that adds up to the account balance.
class BalanceBreakdownView extends StatelessWidget {
  const BalanceBreakdownView({
    super.key,
    required this.breakdown,
    this.loading = false,
    this.error = false,
  });

  final BalanceBreakdown breakdown;
  final bool loading;
  final bool error;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (error) {
      return HintBox(text: "Couldn't load the breakdown — try again.");
    }
    if (breakdown.lines.isEmpty && breakdown.totalCents == 0) {
      return const HintBox(text: "Nothing on this balance yet.");
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...breakdown.lines.map((line) => _EntryCard(line: line)),
        const SizedBox(height: 4),
        AppCard(
          key: const Key("balance-breakdown-total"),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  "Total",
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.txt),
                ),
              ),
              Text(
                formatBreakdownMoney(breakdown.totalCents),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: breakdown.totalCents == 0
                      ? AppColors.txt
                      : (breakdown.totalCents < 0 ? AppColors.danger : AppColors.grn),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _EntryCard extends StatelessWidget {
  const _EntryCard({required this.line});

  final BalanceBreakdownLine line;

  @override
  Widget build(BuildContext context) {
    final item = line.item;
    final color = item.deltaCents < 0 ? AppColors.danger : AppColors.grn;
    final detail = balanceEntryDetail(item);
    return AppCard(
      margin: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  balanceEntryTitle(item.kind),
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.txt),
                ),
                if (detail.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(detail, style: TextStyle(fontSize: 11.5, color: AppColors.mute)),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                formatBreakdownMoney(item.deltaCents),
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: color),
              ),
              Text(
                "Running ${formatBreakdownMoney(line.runningCents)}",
                style: TextStyle(fontSize: 10, color: AppColors.mute),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Opens the breakdown as a sheet above the keyboard-safe area.
Future<void> showBalanceBreakdownSheet(
  BuildContext context, {
  required String title,
  required Future<BalanceBreakdown> Function() load,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.card,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
    builder: (ctx) {
      final height = keyboardSheetHeight(ctx, preferred: 560);
      return SizedBox(
        height: height,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(LucideIcons.wallet, size: 18, color: AppColors.gold),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.txt),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx),
                    icon: Icon(LucideIcons.x, size: 18, color: AppColors.mute),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: FutureBuilder<BalanceBreakdown>(
                  future: load(),
                  builder: (context, snap) {
                    if (snap.connectionState != ConnectionState.done) {
                      return const BalanceBreakdownView(
                        breakdown: BalanceBreakdown(lines: [], totalCents: 0),
                        loading: true,
                      );
                    }
                    if (snap.hasError || snap.data == null) {
                      return const BalanceBreakdownView(
                        breakdown: BalanceBreakdown(lines: [], totalCents: 0),
                        error: true,
                      );
                    }
                    return SingleChildScrollView(child: BalanceBreakdownView(breakdown: snap.data!));
                  },
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
