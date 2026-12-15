import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/utils/open_spots.dart";
import "package:onefitness/data/models/booking.dart";
import "package:onefitness/data/models/open_spot.dart";

OpenSpot _spot({
  String trainerId = "coach-1",
  String date = "2026-12-14",
  int slot = 540,
  String sessionType = "semi-private",
  String discipline = "boxing",
  int seats = 1,
  int waiting = 0,
}) =>
    OpenSpot(
      trainerId: trainerId,
      date: date,
      slot: slot,
      sessionType: sessionType,
      discipline: discipline,
      seats: seats,
      waiting: waiting,
    );

void main() {
  test("seat counts add across session types and waiting does not", () {
    final spots = [
      _spot(seats: 2, waiting: 3),
      _spot(sessionType: "one-on-one", discipline: "", seats: 1, waiting: 3),
      _spot(slot: 600, seats: 4, waiting: 1),
    ];
    expect(openSeatsAt(spots, "coach-1", "2026-12-14", 540), 3);
    expect(openWaitingAt(spots, "coach-1", "2026-12-14", 540), 3);
    expect(openSeatsAt(spots, "coach-1", "2026-12-14", 600), 4);
    expect(openWaitingAt(spots, "someone-else", "2026-12-14", 540), 0);
  });

  test("placeholder bookings carry no client id", () {
    final rows = bookingsFromOpenSpots([_spot(seats: 2)]);
    expect(rows, hasLength(2));
    expect(rows.every((b) => b.clientId.isEmpty), isTrue);
    expect(rows.every((b) => b.trainerId == "coach-1"), isTrue);
    expect(rows.map((b) => b.id).toSet(), hasLength(2));
  });

  test("a failed open-spot read keeps the booking list already on screen", () {
    const spots = OpenSpotSnapshot();
    final own = [
      Booking(
        id: "mine",
        clientId: "client-1",
        trainerId: "coach-1",
        date: "2026-12-14",
        slot: 540,
        sessionType: "semi-private",
        discipline: "boxing",
      ),
    ];
    expect(capacityBookings(spots: spots, fallback: own), same(own));
  });

  test("a successful empty read means nobody is booked", () {
    final rows = capacityBookings(
      spots: const OpenSpotSnapshot(ready: true),
      fallback: [
        Booking(
          id: "other",
          clientId: "client-2",
          trainerId: "coach-1",
          date: "2026-12-14",
          slot: 540,
          sessionType: "semi-private",
          discipline: "boxing",
        ),
      ],
    );
    expect(rows, isEmpty);
  });
}
