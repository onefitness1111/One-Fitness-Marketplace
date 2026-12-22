import "../../../core/supabase/supabase_service.dart";
import "../../../data/models/booking.dart";
import "session_move.dart";

/// Persistence for a credit-safe booking move or session edit.
///
/// Production writes through Supabase. Tests swap in [MemoryBookingMoveStore]
/// so a move can be asserted without a live database.
abstract class BookingMoveStore {
  Future<Booking> saveMovedBooking(Booking booking);

  Future<void> offerFreedSlot({
    required String trainerId,
    required String date,
    required int slot,
  });
}

class SupabaseBookingMoveStore implements BookingMoveStore {
  const SupabaseBookingMoveStore();

  @override
  Future<Booking> saveMovedBooking(Booking booking) =>
      SupabaseService.updateBookingSchedule(booking);

  @override
  Future<void> offerFreedSlot({
    required String trainerId,
    required String date,
    required int slot,
  }) async {
    try {
      await SupabaseService.offerWaitlistSlot(
        trainerId: trainerId,
        date: date,
        slot: slot,
      );
    } catch (_) {
      // The move already landed. A waitlist problem must not undo it.
    }
  }
}

/// In-memory store used by unit and widget tests.
class MemoryBookingMoveStore implements BookingMoveStore {
  MemoryBookingMoveStore([List<Booking>? seed]) : bookings = [...?seed];

  final List<Booking> bookings;
  final List<({String trainerId, String date, int slot})> offered = [];
  int writes = 0;

  @override
  Future<Booking> saveMovedBooking(Booking booking) async {
    writes += 1;
    final i = bookings.indexWhere((b) => b.id == booking.id);
    if (i >= 0) {
      bookings[i] = booking;
    } else {
      bookings.add(booking);
    }
    return booking;
  }

  @override
  Future<void> offerFreedSlot({
    required String trainerId,
    required String date,
    required int slot,
  }) async {
    offered.add((trainerId: trainerId, date: date, slot: slot));
  }
}

/// Production default. Tests assign [MemoryBookingMoveStore] and restore this.
BookingMoveStore bookingMoveStore = const SupabaseBookingMoveStore();

/// Applies a single-client move to an in-memory list. Used by tests that
/// assert other attendees and plan counts without pumping the schedule.
List<Booking> moveClientInMemory({
  required List<Booking> all,
  required Booking booking,
  required StaffSessionSlot target,
}) {
  final moved = bookingAfterMove(
    booking,
    trainerId: target.trainerId,
    date: target.date,
    slot: target.slot,
    sessionType: target.sessionType,
    discipline: target.discipline,
    durationMin: target.durationMin,
    locationName: target.locationName ?? booking.locationName,
  );
  return applyMovedBooking(all, moved);
}
