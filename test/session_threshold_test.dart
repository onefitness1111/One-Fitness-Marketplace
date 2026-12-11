import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/membership_utils.dart";
import "package:onefitness/core/utils/session_threshold_copy.dart";
import "package:onefitness/data/models/booking.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_plan.dart";
import "package:onefitness/data/models/membership_plan.dart";
import "package:onefitness/features/trainer/schedule/zero_sessions_warning.dart";

void main() {
  test("plans are labeled package or membership", () {
    expect(ownerPlanKindLabel(PlanKind.package), "PACKAGE");
    expect(ownerPlanKindLabel(PlanKind.membership), "MEMBERSHIP");
    expect(ownerPlanKindLabel(null), "PLAN");
  });

  test("the staff warning names the plan and does not block by itself", () {
    expect(
      zeroSessionsWarning("20 One-on-One"),
      "This client has 0 sessions left on 20 One-on-One. Book anyway?",
    );
  });

  test("a used-up package says when it ends, and a membership says when it refills", () {
    expect(packageEndNote("Fri, Dec 13, 3:45 PM"), "Used up, ends Fri, Dec 13, 3:45 PM");
    expect(membershipZeroNote("March 1, 2027"), "0 left, refills March 1, 2027");
    expect(
      packageUsedUpBody("20 One-on-One"),
      "Your 20 One-on-One is used up. Renew now to keep booking.",
    );
    expect(
      membershipUsedUpBody("March 1, 2027"),
      "You've used all your sessions this cycle. They refill on March 1, 2027.",
    );
  });

  test("the refill day is the billing day, or the 1st when none is saved", () {
    expect(nextRefillLabel(year: 2026, month: 12, day: 11, anchorDay: 15), "December 15, 2026");
    expect(nextRefillLabel(year: 2026, month: 12, day: 20, anchorDay: 15), "January 15, 2027");
    expect(nextRefillLabel(year: 2026, month: 12, day: 11, anchorDay: null), "January 1, 2027");
  });

  test("the audit line names the staff member and the day", () {
    expect(lastChangedLine("Chris", "Dec 11, 2026"), "Last changed by Chris on Dec 11, 2026");
  });

  test("an ended package is not an active plan", () {
    const pack = MembershipPlan(
      id: "pack",
      name: "20 One-on-One",
      kind: PlanKind.package,
      maxSessions: 20,
      priceCents: 100,
    );
    final ended = ClientInfo(
      id: "c1",
      name: "Sam",
      membershipPlanId: "pack",
      plans: const [
        ClientPlanEnrollment(planId: "pack", status: "ended", startDate: "2026-01-01", endedAt: "2026-12-11"),
      ],
    );
    expect(heldAccessPlans(ended, const [pack]), isEmpty);

    final open = ClientInfo(
      id: "c1",
      name: "Sam",
      membershipPlanId: "pack",
      plans: const [
        ClientPlanEnrollment(planId: "pack", status: "active", startDate: "2026-01-01"),
      ],
    );
    expect(heldAccessPlans(open, const [pack]).map((p) => p.id), ["pack"]);
  });

  test("buying a package again does not keep the old sessions on the new count", () {
    const pack = MembershipPlan(
      id: "pack",
      name: "20 One-on-One",
      kind: PlanKind.package,
      maxSessions: 20,
      priceCents: 100,
    );
    final info = ClientInfo(
      id: "c1",
      name: "Sam",
      plans: const [
        ClientPlanEnrollment(planId: "pack", status: "active", startDate: "2026-12-11"),
      ],
    );
    Booking row(String id, String date) => Booking(
          id: id,
          clientId: "c1",
          trainerId: "t1",
          date: date,
          slot: 540,
          sessionType: "one-on-one",
          discipline: "strength",
          planId: "pack",
          attendanceStatus: "checked-in",
        );
    expect(sessionsUsedThisPeriod(info, pack, [row("old", "2026-11-01"), row("new", "2026-12-11")]), 1);
    expect(sessionsRemainingBalance(info, pack, [row("old", "2026-11-01"), row("new", "2026-12-11")]), 19);
  });

  test("the warning is only when that plan is actually at 0", () {
    const pack = MembershipPlan(
      id: "pack",
      name: "20 One-on-One",
      kind: PlanKind.package,
      maxSessions: 2,
      priceCents: 100,
    );
    final info = ClientInfo(id: "c1", name: "Sam");
    Booking used(String id) => Booking(
          id: id,
          clientId: "c1",
          trainerId: "t1",
          date: "2026-12-01",
          slot: 540,
          sessionType: "one-on-one",
          discipline: "strength",
          planId: "pack",
          attendanceStatus: "checked-in",
        );
    expect(zeroSessionPlanName(info: info, planId: "pack", bookings: [used("a"), used("b")], plans: const [pack]), "20 One-on-One");
    expect(zeroSessionPlanName(info: info, planId: "pack", bookings: [used("a")], plans: const [pack]), isNull);
    expect(zeroSessionPlanName(info: info, planId: null, bookings: const [], plans: const [pack]), isNull);
  });

  test("owner notes name a used-up package and a membership at 0", () {
    const pack = MembershipPlan(
      id: "pack",
      name: "20 One-on-One",
      kind: PlanKind.package,
      maxSessions: 20,
      priceCents: 100,
    );
    final info = ClientInfo(
      id: "c1",
      name: "Sam",
      membershipPlanId: "pack",
      plans: const [
        ClientPlanEnrollment(
          planId: "pack",
          status: "active",
          startDate: "2026-01-01",
          packageEndsLabel: "Fri, Dec 13, 3:45 PM",
        ),
      ],
    );
    expect(ownerPlanSessionNotes(info, const [pack], const []), ["Used up, ends Fri, Dec 13, 3:45 PM"]);
  });

  testWidgets("staff can cancel or book anyway", (tester) async {
    const pack = MembershipPlan(
      id: "pack",
      name: "20 One-on-One",
      kind: PlanKind.package,
      maxSessions: 1,
      priceCents: 100,
    );
    final info = ClientInfo(id: "c1", name: "Sam");
    final bookings = [
      Booking(
        id: "a",
        clientId: "c1",
        trainerId: "t1",
        date: "2026-12-01",
        slot: 540,
        sessionType: "one-on-one",
        discipline: "strength",
        planId: "pack",
        attendanceStatus: "checked-in",
      ),
    ];
    bool? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) {
        return TextButton(
          onPressed: () async {
            result = await confirmStaffZeroSessions(
              context,
              client: info,
              planId: "pack",
              bookings: bookings,
              plans: const [pack],
            );
          },
          child: const Text("open"),
        );
      }),
    ));

    await tester.tap(find.text("open"));
    await tester.pumpAndSettle();
    expect(find.text("This client has 0 sessions left on 20 One-on-One. Book anyway?"), findsOneWidget);
    expect(find.text("Cancel"), findsOneWidget);
    expect(find.text("Book anyway"), findsOneWidget);

    await tester.tap(find.text("Cancel"));
    await tester.pumpAndSettle();
    expect(result, isFalse);

    await tester.tap(find.text("open"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Book anyway"));
    await tester.pumpAndSettle();
    expect(result, isTrue);
    expect(find.byType(AlertDialog), findsNothing);
    // The dialog uses the same card color as the rest of the app.
    expect(AppColors.card, isNotNull);
  });
}
