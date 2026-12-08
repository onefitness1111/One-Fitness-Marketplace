import "../../data/models/booking.dart";
import "../utils/date_utils.dart";
import "../utils/domain_labels.dart";

/// Who the events are for. Clients get the sessions they booked. Coaches
/// and the owner get the sessions they run, the same split as the
/// calendar feed.
enum CalendarSyncAudience { client, staff }

/// How far back a phone calendar keeps a session. Matches the feed.
const calendarSyncPastDays = 30;

const oneFitnessCalendarName = "ONE Fitness";
const oneFitnessCalendarColor = "#D9D9D9";

/// First gym day still worth keeping on the phone.
String calendarWindowStart(DateTime nowUtc) {
  final day = DateTime.utc(nowUtc.year, nowUtc.month, nowUtc.day)
      .subtract(const Duration(days: calendarSyncPastDays));
  return isoDate(day);
}

/// A cancel mark, including early-cancel, late-cancel, and coach-cancelled.
/// A no-show is not a cancel: the session stays on the calendar.
bool attendanceCancelsSession(String? status) {
  final value = (status ?? "").trim().toLowerCase();
  return value.contains("cancel");
}

/// The session should not be on the calendar. [Booking.status] is
/// "cancelled" when cancelled_at is set.
bool bookingLeavesCalendar(Booking booking) {
  if (booking.status == "cancelled") return true;
  return attendanceCancelsSession(booking.attendanceStatus);
}

/// Drop a value that is really an email address or a phone number. A
/// client's contact details never go on a calendar.
String sanitizeCalendarText(String? raw) {
  final text = (raw ?? "").trim().replaceAll(RegExp(r"\s+"), " ");
  if (text.isEmpty) return "";
  if (text.contains("@")) return "";
  final digits = text.replaceAll(RegExp(r"\D"), "");
  final onlyNumber = RegExp(r"^[\d\s().+\-]+$").hasMatch(text);
  if (onlyNumber && digits.length >= 10 && digits.length <= 15) return "";
  return text;
}

/// Client events name the coach by display title. Staff events name the
/// client, so a coach can tell the sessions apart. A legal coach name is
/// never an input here.
String calendarEventTitle({
  required String sessionType,
  required String discipline,
  required CalendarSyncAudience audience,
  required String coachTitle,
  required String clientName,
}) {
  final session = typeDisciplineLine(sessionType, discipline);
  final base = session.isEmpty ? "Session" : session;
  if (audience == CalendarSyncAudience.staff) {
    final who = sanitizeCalendarText(clientName);
    if (who.isEmpty) return base;
    return "$base — $who";
  }
  final coach = sanitizeCalendarText(coachTitle);
  return "$base — ${coach.isEmpty ? "your coach" : coach}";
}

String calendarEventNote({
  required CalendarSyncAudience audience,
  required String coachTitle,
  required String clientName,
}) {
  final lines = <String>[];
  if (audience == CalendarSyncAudience.staff) {
    final who = sanitizeCalendarText(clientName);
    if (who.isNotEmpty) lines.add("Client: $who");
  } else {
    final coach = sanitizeCalendarText(coachTitle);
    lines.add("Coach: ${coach.isEmpty ? "your coach" : coach}");
  }
  lines.add("Booked through ONE Fitness.");
  return lines.join("\n");
}

class CalendarEventDraft {
  const CalendarEventDraft({
    required this.bookingId,
    required this.title,
    required this.startUtc,
    required this.endUtc,
    required this.note,
    this.location,
  });

  final String bookingId;
  final String title;
  final DateTime startUtc;
  final DateTime endUtc;
  final String note;
  final String? location;

  String get fingerprint => [
        startUtc.toIso8601String(),
        endUtc.toIso8601String(),
        title,
        location ?? "",
        note,
      ].join("\u001f");
}

/// Sessions that belong on the phone right now.
List<CalendarEventDraft> buildCalendarDrafts({
  required List<Booking> bookings,
  required String userId,
  required CalendarSyncAudience audience,
  required String sinceIso,
  required String timeZone,
  required Map<String, String> coachTitles,
  required Map<String, String> clientNames,
}) {
  if (userId.isEmpty) return const [];
  final drafts = <CalendarEventDraft>[];
  for (final booking in bookings) {
    if (booking.id.isEmpty) continue;
    if (audience == CalendarSyncAudience.client) {
      if (booking.clientId != userId) continue;
    } else if (booking.trainerId != userId) {
      continue;
    }
    if (bookingLeavesCalendar(booking)) continue;
    if (booking.date.compareTo(sinceIso) < 0) continue;
    final minutes = booking.durationMin > 0 ? booking.durationMin : 60;
    final start = gymWallToUtc(booking.date, booking.slot, timeZone);
    final place = sanitizeCalendarText(booking.locationName);
    final coach = coachTitles[booking.trainerId] ?? "";
    final client = clientNames[booking.clientId] ?? "";
    drafts.add(CalendarEventDraft(
      bookingId: booking.id,
      title: calendarEventTitle(
        sessionType: booking.sessionType,
        discipline: booking.discipline,
        audience: audience,
        coachTitle: coach,
        clientName: client,
      ),
      startUtc: start,
      endUtc: start.add(Duration(minutes: minutes)),
      location: place.isEmpty ? null : place,
      note: calendarEventNote(audience: audience, coachTitle: coach, clientName: client),
    ));
  }
  return drafts;
}

/// Gym wall-clock time (the booking's date and slot) as a UTC instant.
/// Unknown zones use Pacific, which is the gym default.
DateTime gymWallToUtc(String dateIso, int minutesFromMidnight, String timeZone) {
  final parts = dateIso.split("-");
  if (parts.length != 3) return DateTime.utc(1970);
  final y = int.tryParse(parts[0]) ?? 1970;
  final m = int.tryParse(parts[1]) ?? 1;
  final d = int.tryParse(parts[2]) ?? 1;
  final minutes = minutesFromMidnight < 0 ? 0 : minutesFromMidnight;
  final naive = DateTime.utc(y, m, d, minutes ~/ 60, minutes % 60);
  final zone = _standardOffsetHours(timeZone) == null ? "America/Los_Angeles" : timeZone;
  final first = naive.subtract(Duration(hours: _offsetHoursAt(naive, zone)));
  return naive.subtract(Duration(hours: _offsetHoursAt(first, zone)));
}

int? _standardOffsetHours(String timeZone) => switch (timeZone) {
      "America/Los_Angeles" => -8,
      "America/Denver" => -7,
      "America/Chicago" => -6,
      "America/New_York" => -5,
      "America/Anchorage" => -9,
      "Pacific/Honolulu" => -10,
      "UTC" => 0,
      _ => null,
    };

bool _observesDst(String timeZone) => timeZone != "UTC" && timeZone != "Pacific/Honolulu";

int _offsetHoursAt(DateTime utc, String timeZone) {
  final standard = _standardOffsetHours(timeZone) ?? -8;
  final zone = _standardOffsetHours(timeZone) == null ? "America/Los_Angeles" : timeZone;
  if (!_observesDst(zone)) return _standardOffsetHours(zone) ?? standard;
  final start = DateTime.utc(utc.year, 3, _nthSunday(utc.year, 3, 2), 2 - standard);
  final end = DateTime.utc(utc.year, 11, _nthSunday(utc.year, 11, 1), 2 - (standard + 1));
  final daylight = !utc.isBefore(start) && utc.isBefore(end);
  return daylight ? standard + 1 : standard;
}

int _nthSunday(int year, int month, int n) {
  final first = DateTime.utc(year, month, 1);
  final offset = (DateTime.sunday - first.weekday) % 7;
  return 1 + offset + (n - 1) * 7;
}
