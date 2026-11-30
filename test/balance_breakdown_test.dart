import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/core/payments/balance_breakdown.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/coach_names.dart";
import "package:onefitness/features/shared/balance_breakdown_sheet.dart";
import "package:onefitness/features/shared/balance_card.dart";

void main() {
  final noshow = BalanceBreakdownItem(
    id: "fee-1",
    kind: BalanceEntryKind.noshow,
    deltaCents: -2500,
    at: DateTime(2026, 11, 20),
    sessionLabel: "Personal training",
  );
  final late = BalanceBreakdownItem(
    id: "fee-2",
    kind: BalanceEntryKind.late,
    deltaCents: -1500,
    at: DateTime(2026, 11, 22),
    planName: "Semi-Private",
  );
  final credit = BalanceBreakdownItem(
    id: "credit-1",
    kind: BalanceEntryKind.credit,
    deltaCents: 2000,
    at: DateTime(2026, 11, 24),
    createdByCoachName: "Coach Chris",
    description: "Manual credit",
  );

  test("open fees and a credit add up, oldest first, and the total matches", () {
    final breakdown = composeBalanceBreakdown(
      items: [credit, late, noshow],
      balanceCents: -2000,
    );
    expect(breakdown.hasEarlierBalance, isFalse);
    expect(breakdown.lines.map((l) => l.item.kind), [
      BalanceEntryKind.noshow,
      BalanceEntryKind.late,
      BalanceEntryKind.credit,
    ]);
    expect(breakdown.lines.map((l) => l.runningCents), [-2500, -4000, -2000]);
    expect(breakdown.totalCents, -2000);
    expect(formatBreakdownMoney(breakdown.totalCents), "-\$20.00");
  });

  test("an unexplained remainder becomes a clearly labeled Earlier balance line", () {
    final breakdown = composeBalanceBreakdown(
      items: [noshow],
      balanceCents: -4000,
    );
    expect(breakdown.hasEarlierBalance, isTrue);
    expect(breakdown.lines.first.item.kind, BalanceEntryKind.earlierBalance);
    expect(breakdown.lines.first.item.deltaCents, -1500);
    expect(balanceEntryTitle(breakdown.lines.first.item.kind), "Earlier balance");
    expect(breakdown.lines.last.runningCents, -4000);
    expect(breakdown.totalCents, -4000);
  });

  test("a positive credit balance still lists every item and matches the total", () {
    final breakdown = composeBalanceBreakdown(
      items: [credit],
      balanceCents: 2000,
    );
    expect(breakdown.lines, hasLength(1));
    expect(breakdown.lines.single.runningCents, 2000);
    expect(breakdown.totalCents, 2000);
    expect(formatBreakdownMoney(2000), "\$20.00");
  });

  test("failed membership and package charges are left out of the total", () {
    final membership = BalanceBreakdownItem(
      id: "mem-1",
      kind: BalanceEntryKind.membershipFailed,
      deltaCents: -22900,
      at: DateTime(2026, 11, 1),
      planName: "Membership Semi-Private",
    );
    final package = BalanceBreakdownItem(
      id: "pkg-1",
      kind: BalanceEntryKind.packageFailed,
      deltaCents: -300000,
      at: DateTime(2026, 11, 3),
      planName: "Package Semi-Private",
    );
    final noshow = BalanceBreakdownItem(
      id: "fee-keep",
      kind: BalanceEntryKind.noshow,
      deltaCents: -2500,
      at: DateTime(2026, 11, 20),
    );
    final breakdown = composeBalanceBreakdown(
      items: [membership, package, noshow],
      balanceCents: -2500,
    );
    expect(balanceEntryTitle(membership.kind), "Failed membership charge");
    expect(balanceEntryTitle(package.kind), "Failed package charge");
    expect(
      breakdown.lines.map((l) => l.item.kind),
      isNot(contains(BalanceEntryKind.membershipFailed)),
    );
    expect(
      breakdown.lines.map((l) => l.item.kind),
      isNot(contains(BalanceEntryKind.packageFailed)),
    );
    expect(breakdown.lines.single.item.kind, BalanceEntryKind.noshow);
    expect(breakdown.totalCents, -2500);
    expect(breakdown.lines.single.runningCents, -2500);
  });

  test("credits show the staff coach name only, never a legal name", () {
    expect(creditGivenBy("Coach Chris"), "From Coach Chris");
    expect(creditGivenBy(null), "From staff");
    expect(creditGivenBy("  "), "From staff");
    expect(balanceEntryDetail(credit), "Nov 24, 2026 · Manual credit · From Coach Chris");
    const legalName = "Christopher McCarthy";
    expect(
      exposesLegalCoachName(
        shown: creditGivenBy("Coach Chris"),
        legalName: legalName,
        coachName: "Coach Chris",
      ),
      isFalse,
    );
    // The row has no field for a legal name, so a missing coach name
    // falls back to "staff", not the legal name.
    final unnamed = BalanceBreakdownItem(
      id: "credit-2",
      kind: BalanceEntryKind.credit,
      deltaCents: 1000,
      createdByCoachName: null,
    );
    expect(balanceEntryDetail(unnamed), "From staff");
    expect(balanceEntryDetail(unnamed).contains(legalName), isFalse);
    expect(creditGivenBy("Coach Chris").contains(legalName), isFalse);
  });

  test("rows from the RPC keep the signed amount and the coach name", () {
    final item = balanceItemFromRow({
      "id": "row-1",
      "fee_type": "credit",
      "delta_cents": 1500,
      "related_at": "2026-11-24T16:00:00Z",
      "created_by_coach_name": "Coach Chris",
      "description": "Manual credit",
    });
    expect(item, isNotNull);
    expect(item!.kind, BalanceEntryKind.credit);
    expect(item.deltaCents, 1500);
    expect(item.createdByCoachName, "Coach Chris");
    expect(balanceItemFromRow({"id": "zero", "delta_cents": 0}), isNull);
  });

  testWidgets("the breakdown lists each item and ends with a matching total", (tester) async {
    AppColors.apply(AppPalette.dark);
    final breakdown = composeBalanceBreakdown(
      items: [noshow, late, credit],
      balanceCents: -2000,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.current,
        home: Scaffold(
          body: SingleChildScrollView(child: BalanceBreakdownView(breakdown: breakdown)),
        ),
      ),
    );
    expect(find.text("No-show fee"), findsOneWidget);
    expect(find.text("Late cancellation fee"), findsOneWidget);
    expect(find.text("Credit"), findsOneWidget);
    expect(find.text("Nov 20, 2026 · Personal training"), findsOneWidget);
    expect(find.textContaining("From Coach Chris"), findsOneWidget);
    expect(find.textContaining("Christopher"), findsNothing);
    expect(find.byKey(const Key("balance-breakdown-total")), findsOneWidget);
    expect(find.text("Total"), findsOneWidget);
    expect(find.text("-\$20.00"), findsWidgets);
  });

  testWidgets("an earlier balance line is labeled when the amount cannot be traced", (tester) async {
    AppColors.apply(AppPalette.dark);
    final breakdown = composeBalanceBreakdown(items: [noshow], balanceCents: -4000);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.current,
        home: Scaffold(
          body: SingleChildScrollView(child: BalanceBreakdownView(breakdown: breakdown)),
        ),
      ),
    );
    expect(find.text("Earlier balance"), findsOneWidget);
    expect(find.text("Total"), findsOneWidget);
    expect(find.text("-\$40.00"), findsWidgets);
  });

  testWidgets("tapping the account balance opens the breakdown", (tester) async {
    AppColors.apply(AppPalette.dark);
    final preview = composeBalanceBreakdown(items: [noshow, credit], balanceCents: -500);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.current,
        home: Scaffold(
          body: BalanceCard(
            clientId: "client-1",
            initialCents: -500,
            canPay: false,
            previewBreakdown: preview,
          ),
        ),
      ),
    );
    expect(find.text("-\$5.00"), findsOneWidget);
    expect(find.text("ACCOUNT BALANCE"), findsOneWidget);
    await tester.tap(find.byKey(const Key("account-balance")));
    await tester.pumpAndSettle();
    expect(find.text("Balance breakdown"), findsOneWidget);
    expect(find.text("No-show fee"), findsOneWidget);
    expect(find.textContaining("From Coach Chris"), findsOneWidget);
    expect(find.byKey(const Key("balance-breakdown-total")), findsOneWidget);
    expect(find.text("-\$5.00"), findsWidgets);
  });
}
