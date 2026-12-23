import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/utils/membership_billing_period.dart";
import "package:onefitness/core/utils/membership_rollover.dart";
import "package:onefitness/core/utils/membership_utils.dart";
import "package:onefitness/data/models/booking.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_plan.dart";
import "package:onefitness/data/models/membership_plan.dart";

void main() {
  const ten = MembershipPlan(
    id: "ten",
    name: "10 sessions",
    kind: PlanKind.membership,
    maxSessions: 10,
    allowedTypes: ["semi-private"],
    rolloverEnabled: true,
    rolloverMaxVisits: 4,
  );

  ClientPlanEnrollment enrol({
    String start = "2026-12-21",
    String end = "2027-01-21",
    int? override,
    String? overrideMonth,
    int rollover = 0,
    String? rolloverMonth,
    String? subscriptionId,
  }) =>
      ClientPlanEnrollment(
        planId: "ten",
        status: "active",
        startDate: "2026-06-21",
        subscriptionId: subscriptionId,
        billingPeriodStart: start,
        billingPeriodEnd: end,
        maxSessionsOverride: override,
        maxSessionsOverrideMonth: overrideMonth,
        rolloverSessions: rollover,
        rolloverMonth: rolloverMonth,
      );

  Booking visit(String date, {String? attendance}) => Booking(
        id: "ten-$date-${attendance ?? "open"}",
        clientId: "c1",
        trainerId: "t1",
        date: date,
        slot: 540,
        sessionType: "semi-private",
        discipline: "strength",
        planId: "ten",
        attendanceStatus: attendance,
      );

  test("Dec 21–Jan 20 is one paid period, and Jan 1 does not leave it", () {
    final period = resolveMembershipPeriod(
      today: "2027-01-01",
      enrollment: enrol(),
      anchorDay: 21,
    );
    expect(period.start, "2026-12-21");
    expect(period.end, "2027-01-21");
    expect(period.contains("2026-12-22"), isTrue);
    expect(period.contains("2027-01-01"), isTrue);
    expect(period.contains("2027-01-20"), isTrue);
    expect(period.contains("2027-01-21"), isFalse);
  });

  test("Pacific day follows America/Los_Angeles across the UTC date line", () {
    // 2026-12-21 00:30 Pacific = 08:30 UTC.
    expect(pacificDayFromUnix(DateTime.utc(2026, 12, 21, 8, 30).millisecondsSinceEpoch ~/ 1000), "2026-12-21");
    // 2026-12-21 00:30 UTC is still Dec 20 in Pacific.
    expect(pacificDayFromUnix(DateTime.utc(2026, 12, 21, 0, 30).millisecondsSinceEpoch ~/ 1000), "2026-12-20");
    expect(pacificDayFromUnix(DateTime.utc(2026, 7, 21, 7, 30).millisecondsSinceEpoch ~/ 1000), "2026-07-21");
    expect(pacificDayFromUnix(DateTime.utc(2026, 7, 21, 6, 30).millisecondsSinceEpoch ~/ 1000), "2026-07-20");
  });

  test("a missing anchor falls back to the start day", () {
    final period = fallbackPeriodForDay("2027-01-05", startDate: "2026-06-21");
    expect(period.start, "2026-12-21");
    expect(period.end, "2027-01-21");
  });

  test("usage from Dec 22 still counts on Jan 1", () {
    final info = ClientInfo(
      id: "c1",
      name: "Avery",
      membershipPlanId: "ten",
      billingAnchorDay: 21,
      plans: [enrol()],
    );
    // sessionsUsedThisPeriod uses Pacific today. Pin the period on the
    // enrollment so the count does not depend on the calendar month.
    final bookings = [
      visit("2026-12-22", attendance: "checked-in"),
      visit("2026-12-28", attendance: "no-show"),
      visit("2026-12-10", attendance: "checked-in"),
    ];
    final period = membershipPeriodFor(info, info.plans.first, today: "2027-01-01");
    expect(period.contains("2026-12-22"), isTrue);
    expect(period.contains("2026-12-10"), isFalse);
    expect(
      bookings.where((b) => period.contains(b.date) && sessionIsConsumed(b.attendanceStatus)).length,
      2,
    );
    expect(effectiveMaxSessions(info, ten), 10);
  });

  test("a December override of 16 replaces the plan count and is not added twice", () {
    final entry = enrol(override: 16, overrideMonth: "2026-12");
    expect(
      sessionAllowance(
        plan: ten,
        enrollment: entry,
        month: "2026-12-21",
        today: "2027-01-01",
        periodStart: "2026-12-21",
      ),
      16,
    );
    expect(
      sessionAllowance(
        plan: ten,
        enrollment: entry,
        month: "2027-01-21",
        today: "2027-01-21",
        periodStart: "2027-01-21",
      ),
      10,
    );
  });

  test("failed, voided, and frozen renewals cannot open a period", () {
    expect(renewalMayOpenPeriod(invoiceStatus: "paid", paid: true, frozen: false, voided: false), isTrue);
    expect(renewalMayOpenPeriod(invoiceStatus: "open", paid: false, frozen: false, voided: false), isFalse);
    expect(renewalMayOpenPeriod(invoiceStatus: "void", paid: false, frozen: false, voided: true), isFalse);
    expect(renewalMayOpenPeriod(invoiceStatus: "paid", paid: true, frozen: true, voided: false), isFalse);
  });

  test("the same paid invoice does not rewrite the period", () {
    final first = applyPaidBillingPeriod(
      enrol(),
      periodStart: "2027-01-21",
      periodEnd: "2027-02-21",
      invoiceId: "in_2",
    );
    expect(first.billingPeriodStart, "2027-01-21");
    expect(first.billingPeriodInvoiceId, "in_2");
    final again = applyPaidBillingPeriod(
      first,
      periodStart: "2027-01-21",
      periodEnd: "2027-02-21",
      invoiceId: "in_2",
    );
    expect(again.billingPeriodInvoiceId, "in_2");
    expect(again.maxSessionsOverride, first.maxSessionsOverride);
  });

  test("rollover uses the closed paid period, not the calendar month", () {
    final rolled = rollMembershipPeriod(
      plan: ten,
      enrollment: enrol(),
      bookings: [
        visit("2026-12-22", attendance: "checked-in"),
        visit("2027-01-03", attendance: "checked-in"),
        visit("2026-12-10", attendance: "checked-in"),
      ],
      period: const MembershipPeriod(start: "2027-01-21", end: "2027-02-21", source: "stripe"),
      previousPeriod: const MembershipPeriod(start: "2026-12-21", end: "2027-01-21", source: "stripe"),
      anchorDay: 21,
    );
    expect(rolled?.rolloverSessions, 4);
    expect(rolled?.rolloverMonth, "2027-01-21");
    final again = rollMembershipPeriod(
      plan: ten,
      enrollment: rolled!,
      bookings: const [],
      period: const MembershipPeriod(start: "2027-01-21", end: "2027-02-21", source: "stripe"),
      previousPeriod: const MembershipPeriod(start: "2026-12-21", end: "2027-01-21", source: "stripe"),
    );
    expect(again, isNull);
  });

  test("an unpaid renewal past the period end keeps counting from the paid start", () {
    final period = resolveMembershipPeriod(
      today: "2027-01-25",
      enrollment: enrol(),
    );
    expect(period.openEnded, isTrue);
    expect(period.contains("2026-12-22"), isTrue);
    expect(period.contains("2027-01-25"), isTrue);
  });

  test("an unpaid fallback does not open the next anchor-day allowance", () {
    final unpaid = resolveMembershipPeriod(
      today: "2027-01-22",
      enrollment: const ClientPlanEnrollment(planId: "ten", status: "active", startDate: "2026-06-21"),
      anchorDay: 21,
      unpaid: true,
    );
    expect(unpaid.start, "2026-12-21");
    expect(unpaid.openEnded, isTrue);
  });

  test("a December override stays bound to the Dec 21 period on Jan 1", () {
    expect(
      overrideStampApplies("2026-12", membership: true, periodKey: "2026-12-21", today: "2027-01-01", periodStart: "2026-12-21"),
      isTrue,
    );
    expect(
      overrideStampApplies("2027-01", membership: true, periodKey: "2026-12-21", today: "2027-01-01", periodStart: "2026-12-21"),
      isFalse,
    );
  });

  test("held freeze sessions stay in force before heldFrom", () {
    const entry = ClientPlanEnrollment(
      planId: "ten",
      status: "active",
      startDate: "2026-06-21",
      heldSessions: 3,
      frozenFrom: "2026-12-10",
      heldFrom: "2026-12-20",
      heldUntil: "2027-01-21",
      billingPeriodStart: "2026-12-21",
      billingPeriodEnd: "2027-01-21",
    );
    expect(entry.holdActiveOn("2026-12-15"), isTrue);
    expect(entry.holdActiveOn("2026-12-20"), isTrue);
    expect(entry.holdActiveOn("2027-01-21"), isFalse);
  });
}
