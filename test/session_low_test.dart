import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/utils/session_low.dart";
import "package:onefitness/data/models/booking.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_plan.dart";
import "package:onefitness/data/models/membership_plan.dart";

void main() {
  const plan = MembershipPlan(
    id: "pkg",
    name: "20 One-on-One",
    kind: PlanKind.package,
    maxSessions: 2,
    allowedTypes: ["one-on-one"],
  );
  const open = MembershipPlan(
    id: "open",
    name: "Open gym",
    kind: PlanKind.membership,
    maxSessions: 0,
  );

  ClientInfo client({int? override}) => ClientInfo(
        id: "c1",
        name: "Tina",
        membershipPlanId: "pkg",
        plans: [
          ClientPlanEnrollment(
            planId: "pkg",
            status: "active",
            startDate: "2026-01-01",
            maxSessionsOverride: override,
          ),
        ],
      );

  Booking book(String id, {String? attendance}) => Booking(
        id: id,
        clientId: "c1",
        trainerId: "t1",
        date: "2026-12-01",
        slot: 540,
        sessionType: "one-on-one",
        discipline: "strength",
        planId: "pkg",
        attendanceStatus: attendance,
      );

  test("the staff warning names the plan and does not block an open plan", () {
    expect(
      zeroSessionsStaffWarning("20 One-on-One"),
      "This client has 0 sessions left on 20 One-on-One. Book anyway?",
    );
    expect(ownerPlanEyebrow(PlanKind.package), "PACKAGE");
    expect(ownerPlanEyebrow(PlanKind.membership), "MEMBERSHIP");
    expect(usedUpEndsLine("December 13, 2026 at 3:45 PM"), "Used up, ends December 13, 2026 at 3:45 PM.");
    expect(membershipZeroLine("December 15, 2026"), "0 left, refills December 15, 2026.");
  });

  test("staff are warned when nothing is left to book", () {
    final info = client();
    final booked = [book("a"), book("b")];
    expect(clientHasZeroSessionsLeft(info, plan, booked), isTrue);
    expect(clientHasZeroSessionsLeft(info, plan, [book("a")]), isFalse);
    final unlimited = ClientInfo(id: "c1", name: "Tina", membershipPlanId: "open");
    expect(clientHasZeroSessionsLeft(unlimited, open, const []), isFalse);
  });

  test("the refill day follows the billing day in Pacific", () {
    final morning = DateTime.utc(2026, 12, 11, 18);
    expect(nextRefillLabel(morning, anchorDay: 15), "December 15, 2026");
    expect(nextRefillLabel(morning, anchorDay: 11), "January 11, 2027");
    expect(nextRefillLabel(morning, startDate: "2026-03-20"), "December 20, 2026");
    expect(nextRefillLabel(morning), "January 1, 2027");
  });
}
