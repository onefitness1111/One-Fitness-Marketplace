import "../../data/models/booking.dart";
import "../../data/models/open_spot.dart";
import "date_utils.dart";

/// How far ahead open-spot counts are loaded. Recurring Booking can look
/// twelve weeks out; this covers that, plus a few days of slack.
const openSpotLookaheadDays = 90;

({String from, String to}) openSpotWindow(DateTime day) {
  final start = DateTime(day.year, day.month, day.day);
  return (
    from: isoDate(start.subtract(const Duration(days: 1))),
    to: isoDate(start.add(const Duration(days: openSpotLookaheadDays))),
  );
}

/// Seats still taken at this coach, date, and time, across every session type.
int openSeatsAt(List<OpenSpot> spots, String trainerId, String date, int slot) {
  var seats = 0;
  for (final spot in spots) {
    if (spot.trainerId == trainerId && spot.date == date && spot.slot == slot) {
      seats += spot.seats;
    }
  }
  return seats;
}

/// People waiting for this time. The count is stored on every type that
/// shares the time, so it is the largest figure, not a sum.
int openWaitingAt(List<OpenSpot> spots, String trainerId, String date, int slot) {
  var waiting = 0;
  for (final spot in spots) {
    if (spot.trainerId == trainerId && spot.date == date && spot.slot == slot && spot.waiting > waiting) {
      waiting = spot.waiting;
    }
  }
  return waiting;
}

/// One anonymous booking per taken seat, so the existing fullness checks
/// can run without another client's id. The id is not a real booking id.
List<Booking> bookingsFromOpenSpots(List<OpenSpot> spots) {
  final out = <Booking>[];
  for (final spot in spots) {
    final n = spot.seats < 0 ? 0 : spot.seats;
    for (var i = 0; i < n; i++) {
      out.add(Booking(
        id: "spot-${spot.trainerId}-${spot.date}-${spot.slot}-${spot.sessionType}-$i",
        clientId: "",
        trainerId: spot.trainerId,
        date: spot.date,
        slot: spot.slot,
        sessionType: spot.sessionType,
        discipline: spot.discipline,
      ));
    }
  }
  return out;
}

/// Fullness list. A successful open-spot read wins, even when nobody is
/// booked. Until that read lands, [fallback] is the booking list the screen
/// already had.
List<Booking> capacityBookings({
  required OpenSpotSnapshot spots,
  required List<Booking> fallback,
}) {
  if (!spots.ready) return fallback;
  return bookingsFromOpenSpots(spots.spots);
}
