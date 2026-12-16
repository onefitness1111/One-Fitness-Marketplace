import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/supabase/supabase_service.dart";
import "package:onefitness/core/utils/booking_utils.dart";
import "package:onefitness/core/utils/membership_entries.dart";
import "package:onefitness/data/models/booking.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_plan.dart";
import "package:onefitness/data/models/membership_plan.dart";

ClientInfo person(List<ClientPlanEnrollment> plans) => ClientInfo(
      id: "natalia",
      name: "Natalia Dias",
      membershipPlanId: "pkg",
      plans: plans,
    );

MembershipPlan package() => const MembershipPlan(
      id: "pkg",
      name: "8 Semi-Private Package",
      kind: PlanKind.package,
      maxSessions: 8,
      priceCents: 36000,
      allowedTypes: ["semi-private"],
    );

ClientPlanEnrollment entry({
  required String start,
  String? id,
  bool primary = false,
  String? payment,
  int? sessions,
  List<String> bookedIds = const [],
}) =>
    ClientPlanEnrollment(
      planId: "pkg",
      status: "active",
      startDate: start,
      entryId: id,
      primary: primary,
      paymentIntentId: payment,
      maxSessionsOverride: sessions,
      bookedIds: bookedIds,
    );

Booking visit(String id, String date, {String? attendance}) => Booking(
      id: id,
      clientId: "natalia",
      trainerId: "coach",
      date: date,
      slot: 600,
      sessionType: "semi-private",
      discipline: "strength",
      attendanceStatus: attendance,
      planId: "pkg",
    );

void main() {
  test("a second purchase is its own membership, and an older row still works", () {
    final legacy = entry(start: "2026-12-10", sessions: 8);
    final info = person([legacy]);
    final alone = membershipBoard(info, [package()], const []);
    expect(alone.primary?.key, membershipEntryKey(legacy, 0));
    expect(alone.primary?.allowance, 8);
    expect(alone.others, isEmpty);
    expect(legacy.entryId, isNull);

    final roundTrip = SupabaseService.enrollmentFromJson({
      "planId": "pkg",
      "status": "active",
      "startDate": "2026-12-10",
      "entryId": "dec15",
      "primary": true,
      "bookedIds": ["b1"],
      "futureField": "kept by the database, ignored here",
    });
    expect(roundTrip.entryId, "dec15");
    expect(roundTrip.primary, isTrue);
    expect(roundTrip.bookedIds, ["b1"]);
    final saved = roundTrip.toJson();
    expect(saved["entryId"], "dec15");
    expect(saved.containsKey("futureField"), isFalse);

    final both = SupabaseService.enrollmentsFromJson([
      {"planId": "pkg", "status": "active", "startDate": "2026-12-10", "maxSessionsOverride": 8},
      {"planId": "pkg", "status": "active", "startDate": "2026-12-15", "entryId": "dec15", "maxSessionsOverride": 8, "paymentIntentId": "pi_card"},
    ]);
    expect(both, hasLength(2));
    expect(both[0].entryId, isNull);
    expect(both[1].entryId, "dec15");
  });

  test("sessions come off the primary, and another membership keeps its own", () {
    final info = person([
      entry(start: "2026-12-10", id: "dec10", primary: true, sessions: 8),
      entry(start: "2026-12-16", id: "dec15", sessions: 8, payment: "pi_card"),
    ]);
    final bookings = [
      visit("a", "2026-12-10", attendance: "checked-in"),
      visit("b", "2026-12-11", attendance: "checked-in"),
      visit("c", "2026-12-15", attendance: "checked-in"),
      visit("d", "2026-12-17"),
    ];
    final board = membershipBoard(info, [package()], bookings);
    expect(board.primary?.key, "dec10");
    expect(board.primary?.left, 5);
    expect(board.primary?.used, 3);
    expect(board.others.single.key, "dec15");
    expect(board.others.single.left, 8);
    expect(sessionsLeftLine(board.primary!), "5 of 8 left");
    expect(membershipWhenLine(board.others.single.entry), "Purchased Dec 16, 2026");

    final day = DateTime.now().add(const Duration(days: 3));
    final iso = "${day.year.toString().padLeft(4, "0")}-${day.month.toString().padLeft(2, "0")}-${day.day.toString().padLeft(2, "0")}";
    final check = canBookOffering(info, "semi-private", bookings, iso, 600, [package()]);
    expect(check.ok, isTrue);
    expect(check.planId, "pkg");
  });

  test("a client can book from another membership when the primary is used up", () {
    final info = person([
      entry(start: "2026-12-01", id: "old", primary: true, sessions: 1),
      entry(start: "2026-12-02", id: "new", sessions: 8, payment: "pi_card"),
    ]);
    final bookings = [visit("a", "2026-12-03", attendance: "checked-in")];
    final board = membershipBoard(info, [package()], bookings);
    expect(board.primary?.left, 0);
    expect(board.others.single.left, 8);
    expect(anyMembershipHasSessions(board), isTrue);
    final day = DateTime.now().add(const Duration(days: 3));
    final iso = "${day.year.toString().padLeft(4, "0")}-${day.month.toString().padLeft(2, "0")}-${day.day.toString().padLeft(2, "0")}";
    final check = canBookOffering(info, "semi-private", bookings, iso, 600, [package()]);
    expect(check.ok, isTrue);
  });

  test("making another membership primary moves it to the top and keeps sessions put", () {
    final info = person([
      entry(start: "2026-12-10", id: "dec10", primary: true, sessions: 8),
      entry(start: "2026-12-16", id: "dec15", sessions: 8, payment: "pi_card"),
    ]);
    final bookings = [
      visit("a", "2026-12-10", attendance: "checked-in"),
      visit("b", "2026-12-11", attendance: "checked-in"),
      visit("c", "2026-12-15", attendance: "checked-in"),
    ];
    final next = withPrimaryMembership(info, [package()], bookings, "dec15");
    final updated = person(next);
    final board = membershipBoard(updated, [package()], bookings);
    expect(board.primary?.key, "dec15");
    expect(board.primary?.left, 8);
    expect(board.others.single.key, "dec10");
    expect(board.others.single.left, 5);
  });

  test("cancelling the primary leaves the other membership", () {
    final info = person([
      entry(start: "2026-12-10", id: "dec10", primary: true, sessions: 8),
      entry(start: "2026-12-16", id: "dec15", sessions: 8, payment: "pi_card"),
    ]);
    final result = cancelMembershipEntry(info, [package()], "dec10");
    final board = membershipBoard(person(result.plans), [package()], const []);
    expect(result.plans.where((entry) => entry.status == "active"), hasLength(1));
    expect(board.primary?.key, "dec15");
    expect(board.primary?.allowance, 8);
    expect(result.clearedSlot, isFalse);

    final only = cancelMembershipEntry(person(result.plans), [package()], "dec15");
    expect(only.clearedSlot, isTrue);
    expect(membershipBoard(person(only.plans), [package()], const []).primary, isNull);
  });

  test("a late cancel does not use a session", () {
    final info = person([entry(start: "2026-12-10", id: "dec10", primary: true, sessions: 8)]);
    final board = membershipBoard(info, [package()], [
      visit("a", "2026-12-10", attendance: "late-cancel"),
      visit("b", "2026-12-11", attendance: "checked-in"),
    ]);
    expect(board.primary?.used, 1);
    expect(board.primary?.left, 7);
  });
}
