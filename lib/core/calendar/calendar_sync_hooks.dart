import "../../data/models/booking.dart";
import "calendar_sessions.dart";

/// Booking writes tell the phone calendar. Installed once the app is
/// running. A calendar problem must never leak into the booking itself.
class CalendarSyncHooks {
  static void Function(Booking booking)? saved;
  static void Function(String bookingId)? removed;
  static void Function()? changed;

  static void bookingSaved(Booking booking) {
    try {
      saved?.call(booking);
    } catch (_) {}
  }

  static void bookingRemoved(String bookingId) {
    try {
      removed?.call(bookingId);
    } catch (_) {}
  }

  static void attendanceSet(String bookingId, String? status) {
    try {
      if (attendanceCancelsSession(status)) {
        removed?.call(bookingId);
      } else {
        changed?.call();
      }
    } catch (_) {}
  }
}
