import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/payments/membership_price.dart";
import "package:onefitness/core/supabase/supabase_service.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_plan.dart";
import "package:onefitness/features/client/drawer_screens/membership_hub_screen.dart";
import "package:onefitness/features/trainer/clients/renewal_terms_section.dart";

/// $432.00 list price, $423.10 agreed for one client. The screens that name
/// what that client pays have to use 423.10. A client with no override still
/// sees the list price.
void main() {
  const list = 43200;
  const agreed = 42310;

  ResolvedMembershipPrice customStored() => resolveMembershipPrice(listPriceCents: list, storedPriceCents: agreed);

  ResolvedMembershipPrice fromStripe() => resolveMembershipPrice(listPriceCents: list, stripePriceCents: agreed);

  ResolvedMembershipPrice listOnly() => resolveMembershipPrice(listPriceCents: list);

  group("which amount is shown", () {
    test("a stored override wins", () {
      final price = customStored();
      expect(price.cents, agreed);
      expect(price.custom, isTrue);
      expect(price.source, MembershipPriceSource.stored);
    });

    test("an older sale with no stored price uses the Stripe subscription price", () {
      final price = fromStripe();
      expect(price.cents, agreed);
      expect(price.custom, isTrue);
      expect(price.source, MembershipPriceSource.stripe);
    });

    test("with no override and no subscription price, the plan price is shown", () {
      final price = listOnly();
      expect(price.cents, list);
      expect(price.custom, isFalse);
      expect(price.dollars, r"$432.00");
    });

    test("a stored price is kept even when Stripe is also known", () {
      final price = resolveMembershipPrice(listPriceCents: list, storedPriceCents: agreed, stripePriceCents: 40000);
      expect(price.cents, agreed);
    });
  });

  group("the price is saved on the client's plan", () {
    test("round trip keeps the agreed amount and the custom flag", () {
      const entry = ClientPlanEnrollment(
        planId: "gold",
        status: "active",
        startDate: "2026-06-01",
        priceCents: agreed,
        isCustomPrice: true,
      );
      final back = SupabaseService.enrollmentFromJson(entry.toJson());
      expect(back.priceCents, agreed);
      expect(back.isCustomPrice, isTrue);
    });

    test("a plan with no override does not invent a custom price", () {
      const info = ClientInfo(
        id: "c1",
        name: "A",
        plans: [ClientPlanEnrollment(planId: "gold", status: "active", startDate: "2026-06-01")],
      );
      final price = priceForClientPlan(info: info, planId: "gold", listPriceCents: list);
      expect(price.cents, list);
      expect(price.custom, isFalse);
    });
  });

  group("owner and client views", () {
    Future<void> pump(WidgetTester tester, Widget child) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
    }

    testWidgets("the owner sees the custom price, not the list price", (tester) async {
      await pump(
        tester,
        MembershipPriceView(planName: "Membership", price: customStored(), perMonth: true, showCustomLabel: true),
      );
      expect(find.textContaining("423.10"), findsOneWidget);
      expect(find.text("custom price"), findsOneWidget);
      expect(find.textContaining("432"), findsNothing);
    });

    testWidgets("the owner sees the plan price when nothing was overridden", (tester) async {
      await pump(
        tester,
        MembershipPriceView(planName: "Membership", price: listOnly(), perMonth: true, showCustomLabel: true),
      );
      expect(find.textContaining("432.00"), findsOneWidget);
      expect(find.text("custom price"), findsNothing);
    });

    testWidgets("an older custom sale still shows the Stripe price to the owner", (tester) async {
      await pump(
        tester,
        MembershipPriceView(planName: "Membership", price: fromStripe(), perMonth: true, showCustomLabel: true),
      );
      expect(find.textContaining("423.10"), findsOneWidget);
      expect(find.text("custom price"), findsOneWidget);
      expect(find.textContaining("432"), findsNothing);
    });

    testWidgets("the client sees the custom price and not the custom-price note", (tester) async {
      await pump(tester, ClientMembershipPriceRows(price: customStored(), perMonth: true, nextChargeOn: "2026-07-21"));
      expect(find.textContaining("423.10"), findsWidgets);
      expect(find.text("custom price"), findsNothing);
      expect(find.textContaining("432"), findsNothing);
      expect(find.text("Next charge"), findsOneWidget);
    });

    testWidgets("the client sees the plan price when nothing was overridden", (tester) async {
      await pump(
        tester,
        const ClientMembershipPriceRows(
          price: ResolvedMembershipPrice(cents: list, custom: false, source: MembershipPriceSource.list),
          perMonth: true,
        ),
      );
      expect(find.textContaining("432.00"), findsOneWidget);
      expect(find.text("custom price"), findsNothing);
    });

    testWidgets("renewal terms show the subscription price", (tester) async {
      await pump(
        tester,
        const RenewalPriceSummary(
          renewalCents: agreed,
          planCents: list,
          interval: "month",
          nextRenewal: "2026-07-21",
          endsOn: null,
        ),
      );
      expect(find.textContaining("423.10"), findsOneWidget);
      expect(find.text("custom price"), findsOneWidget);
      expect(find.textContaining("432"), findsNothing);
    });

    testWidgets("renewal terms show the plan price when it was not changed", (tester) async {
      await pump(
        tester,
        const RenewalPriceSummary(
          renewalCents: list,
          planCents: list,
          interval: "month",
          nextRenewal: "2026-07-21",
          endsOn: null,
        ),
      );
      expect(find.textContaining("432.00"), findsOneWidget);
      expect(find.text("custom price"), findsNothing);
    });
  });
}
