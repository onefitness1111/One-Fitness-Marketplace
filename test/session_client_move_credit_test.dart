import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/utils/membership_utils.dart";
import "package:onefitness/data/models/booking.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/membership_plan.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/features/trainer/schedule/booking_move_store.dart";
import "package:onefitness/features/trainer/schedule/session_move.dart";

void main() {
  const date = "2099-06-10";
  const five = 17 * 60;
  const six = 18 * 60;

  Booking booking({
    required String id,
    required String clientId,
    required int slot,
    String? planId = "pack",
  }) =>
      Booking(
        id: id,
        clientId: clientId,
        trainerId: "t1",
        date: date,
        slot: slot,
        sessionType: "semi-private",
        discipline: "personal-training",
        planId: planId,
        durationMin: 60,
        locationName: "Main Studio",
      );

  final info = ClientInfo(id: "c1", name: "Tamara");
  final plan = MembershipPlan(
    id: "pack",
    name: "8 pack",
    kind: PlanKind.package,
    maxSessions: 8,
    allowedTypes: const ["semi-private"],
  );

  test("moving one client into an existing session leaves the others and does not double-count the plan", () {
    final tamara = booking(id: "b1", clientId: "c1", slot: five);
    final other = booking(id: "b2", clientId: "c2", slot: five, planId: "pack-2");
    final alreadyThere = booking(id: "b3", clientId: "c3", slot: six, planId: "pack-3");
    final before = [tamara, other, alreadyThere];

    expect(sessionsTowardBookingLimit(info, plan, before), 1);
    expect(occupyingPlanCount(before, "c1", "pack"), 1);

    final target = compatibleSessionAt(
      all: before,
      trainers: const [Trainer(id: "t1", name: "Alex")],
      trainerId: "t1",
      date: date,
      slot: six,
      sessionType: "semi-private",
      discipline: "personal-training",
    );
    expect(target, isNotNull);

    final after = moveClientInMemory(all: before, booking: tamara, target: target!);
    final moved = after.firstWhere((b) => b.id == "b1");

    expect(moved.id, "b1");
    expect(moved.planId, "pack");
    expect(moved.slot, six);
    expect(moved.clientId, "c1");
    expect(after.where((b) => b.id == "b2").single.slot, five);
    expect(after.where((b) => b.id == "b3").single.slot, six);
    expect(after.where((b) => b.slot == five).map((b) => b.clientId), ["c2"]);
    expect(after.where((b) => b.slot == six).map((b) => b.clientId).toSet(), {"c1", "c3"});
    expect(sessionsTowardBookingLimit(info, plan, after), 1);
    expect(occupyingPlanCount(after, "c1", "pack"), 1);
    expect(after.length, before.length);
  });

  test("moving one client to a time with no session opens that session and leaves the original attendees", () {
    final tamara = booking(id: "b1", clientId: "c1", slot: five);
    final other = booking(id: "b2", clientId: "c2", slot: five, planId: "pack-2");
    final before = [tamara, other];

    expect(
      compatibleSessionAt(
        all: before,
        trainers: const [Trainer(id: "t1", name: "Alex")],
        trainerId: "t1",
        date: date,
        slot: five + 30,
        sessionType: "semi-private",
        discipline: "personal-training",
      ),
      isNull,
    );

    final created = StaffSessionSlot(
      trainerId: tamara.trainerId,
      date: tamara.date,
      slot: five + 30,
      sessionType: tamara.sessionType,
      discipline: tamara.discipline,
      durationMin: tamara.durationMin,
      locationName: tamara.locationName,
    );
    final after = moveClientInMemory(all: before, booking: tamara, target: created);
    final moved = after.firstWhere((b) => b.id == "b1");

    expect(moved.slot, five + 30);
    expect(moved.planId, "pack");
    expect(moved.durationMin, 60);
    expect(moved.locationName, "Main Studio");
    expect(moved.sessionType, "semi-private");
    expect(after.where((b) => b.slot == five).single.clientId, "c2");
    expect(after.where((b) => b.slot == five + 30).single.clientId, "c1");
    expect(sessionsTowardBookingLimit(info, plan, after), 1);
    expect(occupyingPlanCount(after, "c1", "pack"), 1);
  });

  test("a single-session credit stays on the same booking id after a move", () {
    final tamara = booking(id: "b1", clientId: "c1", slot: five, planId: "single:credit-1");
    final after = moveClientInMemory(
      all: [tamara],
      booking: tamara,
      target: const StaffSessionSlot(
        trainerId: "t1",
        date: date,
        slot: six,
        sessionType: "semi-private",
        discipline: "personal-training",
        durationMin: 60,
      ),
    );
    expect(after.single.id, "b1");
    expect(after.single.planId, "single:credit-1");
    expect(after.single.slot, six);
  });
}
