import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/payments/cash_purchase.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/membership_utils.dart";
import "package:onefitness/data/models/charge.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_plan.dart";
import "package:onefitness/data/models/membership_plan.dart";

void main() {
  test("cash defaults to the price after a coupon, and the owner can confirm a name", () {
    expect(cashDefaultCents(10000), 10000);
    expect(cashDefaultCents(10000, couponType: "percent", percentOff: 10), 9000);
    expect(cashDefaultCents(10000, couponType: "flat", flatOffCents: 2500), 7500);
    expect(cashConfirmSentence(cents: 7200, firstName: "Tina"), "Record \$72.00 cash from Tina?");
    expect(cashConfirmSentence(cents: 7200, firstName: ""), "Record \$72.00 cash?");
    for (final text in [
      cashConfirmSentence(cents: 7200, firstName: "Tina"),
      clientPurchaseStatus(const Charge(
        id: "1",
        clientId: "c",
        clientName: "Tina",
        type: "purchase",
        date: "2026-12-12",
        amount: 72,
        paymentMethod: "cash",
      )),
    ]) {
      expect(text.contains("AI"), isFalse);
      expect(text.toLowerCase().contains("generated"), isFalse);
    }
  });

  test("cash is revenue, and a free comp stays separate", () {
    Charge row(String method, double amount) => Charge(
          id: method,
          clientId: "c",
          clientName: "Tina",
          type: "purchase",
          date: "2026-12-12",
          amount: amount,
          paymentMethod: method,
        );
    final totals = tenderTotals([
      row("card", 40),
      row("bank", 10),
      row("cash", 25),
      row("comp", 0),
    ]);
    expect(totals.cash, 25);
    expect(totals.paid, 75);
    expect(totals.free, 0);
    expect(totals.freeCount, 1);
    expect(clientPurchaseStatus(row("cash", 25)), "Paid · Cash");
    expect(clientPurchaseStatus(row("comp", 0)), "Free");
    expect(clientPurchaseStatus(row("card", 40)), "Paid · Card");
    expect(clientPurchaseStatus(row("bank", 10)), "Paid · Bank");
  });

  test("a cash membership stops on the day it comes due", () {
    const plan = MembershipPlan(id: "p-mem", name: "8 Sessions", kind: PlanKind.membership, priceCents: 48000, maxSessions: 8);
    ClientInfo client(String due, {String? endsAt}) => ClientInfo(
          id: "c1",
          name: "Tina",
          membershipPlanId: "p-mem",
          plans: [
            ClientPlanEnrollment(
              planId: "p-mem",
              status: "active",
              startDate: "2026-12-01",
              paymentMethod: "cash",
              renewalDueOn: due,
              endsAt: endsAt,
            ),
          ],
        );
    expect(cashEnrollmentCovers(client("2026-12-21").plans.first, "2026-12-20"), isTrue);
    expect(cashEnrollmentCovers(client("2026-12-21").plans.first, "2026-12-21"), isFalse);
    expect(heldAccessPlans(client("2099-01-21"), [plan]).map((p) => p.id), ["p-mem"]);
    expect(heldAccessPlans(client("2020-01-21", endsAt: "2099-01-01"), [plan]), isEmpty);
  });

  testWidgets("Card and Cash are both on the purchase screen", (tester) async {
    AppColors.apply(AppPalette.dark);
    var cash = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => CashTenderPicker(
            cash: cash,
            onChanged: (next) => setState(() => cash = next),
          ),
        ),
      ),
    ));
    expect(find.text("Card"), findsOneWidget);
    expect(find.text("Cash"), findsOneWidget);
    await tester.tap(find.text("Cash"));
    await tester.pump();
    expect(cash, isTrue);
    await tester.tap(find.text("Card"));
    await tester.pump();
    expect(cash, isFalse);
  });
}
