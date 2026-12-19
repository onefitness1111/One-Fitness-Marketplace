import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/core/utils/membership_entries.dart";
import "package:onefitness/core/utils/membership_utils.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_plan.dart";
import "package:onefitness/data/models/membership_plan.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/features/client/drawer_screens/membership_hub_screen.dart";

const nutrition = MembershipPlan(
  id: "plan-1792211634051203",
  name: "Nutrition Program",
  kind: PlanKind.program,
  priceCents: 3000,
  termMonths: 1,
);

const personalized = MembershipPlan(
  id: "plan-1792211556938739",
  name: "Personalized Program",
  kind: PlanKind.program,
  priceCents: 7000,
  termMonths: 1,
);

const training = MembershipPlan(
  id: "semiprivate-membership",
  name: "Semi-Private Membership",
  kind: PlanKind.membership,
  maxSessions: 12,
  allowedTypes: ["semi-private"],
  priceCents: 22900,
  paymentType: "subscription",
  renewalDay: 21,
);

ClientInfo personWithProgram({List<ClientPlanEnrollment>? plans}) => ClientInfo(
      id: "demo-alex",
      name: "Alex Morgan",
      phone: "18185559876",
      membershipPlanId: training.id,
      stripeSubscriptionId: "sub_training",
      plans: plans ??
          const [
            ClientPlanEnrollment(
              planId: "semiprivate-membership",
              status: "active",
              startDate: "2026-06-01",
              entryId: "train-1",
              primary: true,
              subscriptionId: "sub_training",
            ),
            ClientPlanEnrollment(
              planId: "plan-1792211634051203",
              status: "active",
              startDate: "2026-12-10",
              entryId: "nutri-1",
              subscriptionId: "sub_nutrition",
              paymentIntentId: "pi_nutrition",
            ),
          ],
    );

void main() {
  test("monthly programs are subscriptions and show /mo", () {
    expect(effectivePaymentType(nutrition), "subscription");
    expect(effectivePaymentType(personalized), "subscription");
    expect(isMonthlyPlan(nutrition), isTrue);
    expect(planPriceLabel(nutrition, nutrition.priceCents), "\$30.00/mo");
    expect(planPriceLabel(personalized, personalized.priceCents), "\$70.00/mo");
    expect(planPriceLabel(training, training.priceCents), "\$229.00/mo");
    expect(
      planPriceLabel(
        const MembershipPlan(id: "pkg", name: "Package", kind: PlanKind.package, priceCents: 36000),
        36000,
      ),
      "\$360.00",
    );
  });

  test("an explicit one-time program stays one-time", () {
    const once = MembershipPlan(
      id: "once",
      name: "Once",
      kind: PlanKind.program,
      priceCents: 3000,
      paymentType: "one-time",
    );
    expect(effectivePaymentType(once), "one-time");
    expect(planPriceLabel(once, once.priceCents), "\$30.00");
  });

  test("cancelling a monthly program leaves the training membership", () {
    final info = personWithProgram();
    final held = heldPrograms(info, [training, nutrition, personalized]);
    expect(held, hasLength(1));
    expect(held.single.plan.id, nutrition.id);

    final cancelled = cancelMembershipEntry(
      info,
      [training, nutrition, personalized],
      held.single.key,
      cancelsAt: "2026-12-21",
    );
    expect(cancelled.nextPlanId, training.id);
    expect(cancelled.clearedSlot, isFalse);
    expect(cancelled.plans.where((entry) => entry.planId == training.id && entry.status == "active"), hasLength(1));
    final program = cancelled.plans.singleWhere((entry) => entry.planId == nutrition.id);
    expect(program.status, "active");
    expect(program.cancelsAt, "2026-12-21");

    final after = personWithProgram(plans: cancelled.plans);
    expect(heldAccessPlans(after, [training, nutrition]).map((plan) => plan.id), [training.id]);
    final stillHeld = heldPrograms(after, [training, nutrition]);
    expect(stillHeld, hasLength(1));
    expect(heldProgramStatusLine(stillHeld.single), "Cancels on Dec 21, 2026");
  });

  testWidgets("All Access Options shows monthly program prices and held programs can be cancelled", (tester) async {
    final original = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.exceptionAsString().contains("overflowed by")) return;
      original?.call(details);
    };
    addTearDown(() => FlutterError.onError = original);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(1200, 3600);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    container.read(membershipPlansProvider.notifier).setAll([training, nutrition, personalized]);
    container.read(clientInfoProvider.notifier).update((_) => personWithProgram());

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: MembershipHubScreen())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text("YOUR PROGRAMS"), findsOneWidget);
    expect(find.text("Nutrition Program"), findsWidgets);
    expect(find.text("\$30.00/mo"), findsWidgets);
    expect(find.widgetWithText(OutlinedButton, "Cancel"), findsWidgets);

    await tester.tap(find.text("Browse all plans"));
    await tester.pumpAndSettle();

    expect(find.text("ALL ACCESS OPTIONS"), findsOneWidget);
    expect(find.text("Nutrition Program"), findsWidgets);
    expect(find.text("Personalized Program"), findsWidgets);
    expect(find.text("\$30.00/mo"), findsWidgets);
    expect(find.text("\$70.00/mo"), findsWidgets);
    expect(find.textContaining("Renews 21st monthly"), findsWidgets);
    expect(find.textContaining("1 months"), findsNothing);
  });

  testWidgets("a cancelled monthly program stays visible through the paid period", (tester) async {
    final original = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.exceptionAsString().contains("overflowed by")) return;
      original?.call(details);
    };
    addTearDown(() => FlutterError.onError = original);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(1200, 3600);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    container.read(membershipPlansProvider.notifier).setAll([training, nutrition, personalized]);
    container.read(clientInfoProvider.notifier).update((_) => personWithProgram(plans: const [
          ClientPlanEnrollment(
            planId: "semiprivate-membership",
            status: "active",
            startDate: "2026-06-01",
            entryId: "train-1",
            primary: true,
            subscriptionId: "sub_training",
          ),
          ClientPlanEnrollment(
            planId: "plan-1792211634051203",
            status: "active",
            startDate: "2026-12-10",
            entryId: "nutri-1",
            subscriptionId: "sub_nutrition",
            paymentIntentId: "pi_nutrition",
            cancelsAt: "2026-12-21",
          ),
        ]));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: MembershipHubScreen())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text("YOUR PROGRAMS"), findsOneWidget);
    expect(find.textContaining("Cancels on Dec 21, 2026"), findsOneWidget);
    expect(find.textContaining("You keep this program through Dec 21, 2026"), findsOneWidget);
    expect(find.text("Semi-Private Membership"), findsWidgets);
    expect(find.widgetWithText(OutlinedButton, "Cancel"), findsWidgets);
  });
}
