import "package:flutter/material.dart";
import "../../data/models/blocked_time.dart";
import "../../data/models/booking.dart";
import "../../data/models/client_info.dart";
import "../../data/models/client_record.dart";
import "../../data/models/membership_plan.dart";
import "../../data/models/trainer.dart";
import "../../data/models/waiver_doc.dart";
import "../theme/app_colors.dart";
import "date_utils.dart";
import "domain_labels.dart";
import "membership_entries.dart";
import "membership_utils.dart";
import "unavailability.dart";
import "merge_token_utils.dart";
import "offered_catalog.dart";
import "platform_settings.dart";
import "freeze_utils.dart";

/// Booking/scheduling helpers ported from
/// src/features/bookings/schedulingHelpers.js and src/lib/helpers.js —
/// trimmed to what the client-facing booking flow needs.
///
/// These are plain functions (no Riverpod access), so every owner-editable
/// policy they need is an optional parameter defaulting to the matching
/// `core/utils/platform_settings.dart` const — that const is only ever the
/// *fallback* shape now, not the source of truth. Every real UI call site
/// must pass the live value read from `platformSettingsProvider` instead of
/// relying on the default.

const kSessionLen = 60; // minutes

/// JS-style weekday: 0=Sunday .. 6=Saturday (matches Date.getDay()).
int weekdayOf(String iso) => DateTime.parse(iso).weekday % 7;

bool isSunday(String iso) => weekdayOf(iso) == 0;

class Offering {
  const Offering({
    required this.sessionType,
    required this.discipline,
    required this.slot,
    this.durationMin = 60,
    this.oneOff = false,
    this.locationName,
  });
  final String sessionType;
  final String discipline;
  final int slot;
  final int durationMin;

  /// Which of the gym's locations this session runs at, when the owner
  /// picked one on Create Session. Null means the coach's own location, or
  /// the gym's main one.
  final String? locationName;

  /// True for a session the owner created on this specific date rather
  /// than one produced by the coach's weekly pattern.
  final bool oneOff;
}

/// Mirrors schedulingHelpers.js `trainerOfferings` — the coach's weekly
/// pattern only. Use [trainerOfferingsOn] when the actual date is known.
List<Offering> trainerOfferings(Trainer t, int weekday) {
  final out = <Offering>[];
  for (final block in t.availability) {
    // A type or discipline the owner deleted in Customize Platform is no
    // longer offered, even if this coach's saved pattern still lists it.
    if (!LiveCatalog.offers(block.sessionType, block.discipline)) continue;
    final slots = block.byDay[weekday] ?? const [];
    for (final slot in slots) {
      out.add(Offering(sessionType: block.sessionType, discipline: block.discipline, slot: slot, durationMin: block.durationMin, locationName: block.locationName));
    }
  }
  return out;
}

/// Everything this coach offers on one calendar date: the weekly pattern
/// for that weekday plus any one-off sessions created for the date itself.
/// A one-off at the same time as a pattern slot wins, so creating a session
/// where one already recurs doesn't list it twice.
List<Offering> trainerOfferingsOn(Trainer t, String dateIso) {
  final weekly = trainerOfferings(t, weekdayOf(dateIso));
  final oneOffs = <Offering>[];
  for (final block in t.availability) {
    if (!LiveCatalog.offers(block.sessionType, block.discipline)) continue;
    for (final slot in block.dates[dateIso] ?? const <int>[]) {
      oneOffs.add(Offering(sessionType: block.sessionType, discipline: block.discipline, slot: slot, durationMin: block.durationMin, oneOff: true, locationName: block.locationName));
    }
  }
  final taken = {for (final o in oneOffs) "${o.slot}|${o.sessionType}|${o.discipline}"};
  return [
    ...oneOffs,
    ...weekly.where((o) => !taken.contains("${o.slot}|${o.sessionType}|${o.discipline}")),
  ];
}

/// True when this coach is unavailable for [date].
///
/// With no [slot], this is only an all-day block (including a legacy entry
/// that has no times). A partial-day block does not blank the day. Pass
/// [slot] and [sessionLen] to ask about one session: an all-day block still
/// covers it, and a partial block covers it only when the minutes overlap.
bool fallsInUnavailability(Trainer t, String date, {int? slot, int sessionLen = kSessionLen}) {
  if (slot == null) {
    return t.unavailability.any((u) => dateInUnavailability(u, date) && u.blocksWholeDay);
  }
  return t.unavailability.any(
    (u) => unavailabilityOverlapsSlot(u, date, slot, sessionLen: sessionLen),
  );
}

/// Delete/Archive Behavior spec, "Session availability": a coach's ad-hoc
/// Block Time entries (block_time_sheet.dart) must actually stop those
/// slots from being offered/bookable to clients, not just show as "Blocked"
/// on the coach's own Day View. True when [date]+[slot] (a [sessionLen]
/// window starting at [slot]) falls inside any full-day or partial-day
/// block for [trainerId]. Callers should check this the same way as
/// [fallsInUnavailability] — before offering a slot, not just at confirm
/// time.
bool fallsInBlockedTime(List<BlockedTime> blockedTimes, String trainerId, String date, int slot, {int sessionLen = kSessionLen}) {
  final slotEnd = slot + sessionLen;
  for (final b in blockedTimes) {
    if (b.trainerId != trainerId || b.date != date) continue;
    if (b.allDay) return true;
    final start = b.startMin ?? 0;
    final end = b.endMin ?? 24 * 60;
    if (start < slotEnd && end > slot) return true;
  }
  return false;
}

/// Mirrors schedulingHelpers.js `capFor`. [semiPrivateCap] defaults to the
/// hardcoded fallback but should be passed the live
/// `platformSettingsProvider` value from any real UI call site — see this
/// file's own header comment on why the const isn't the source of truth.
int capFor(String sessionType, {int semiPrivateCap = kSemiPrivateCap}) {
  // The owner's class-size limit wins, including for a type they added.
  // The coach schedule already did this; client booking uses this copy.
  final own = LiveCatalog.caps[sessionType];
  if (own != null && own > 0) return own;
  // Intake is one client unless that class-size setting says otherwise.
  // Retired assessment types stay at one so old rows don't look like a group.
  if (sessionType == "one-on-one" || sessionType == "intake" || isRetiredSessionType(sessionType)) return 1;
  if (sessionType == "large-group") return 15;
  return semiPrivateCap;
}

/// Seats still taken. Cancelled bookings, and early or late cancels, do not
/// count — counting them made an open class look full.
int bookedCount(List<Booking> bookings, String trainerId, String date, int slot) =>
    bookings.where((b) => bookingHoldsSeat(b) && b.trainerId == trainerId && b.date == date && b.slot == slot).length;

/// Mirrors schedulingHelpers.js `findTrainerConflict` — another client
/// already occupying this exact trainer+date+slot with an incompatible
/// (1-on-1 capacity) type isn't checked here; we only need the simple
/// same-slot overlap used by the client-booking confirm step.
Booking? findTrainerConflict(List<Booking> bookings, String trainerId, String date, int slot) {
  for (final b in bookings) {
    if (bookingHoldsSeat(b) && b.trainerId == trainerId && b.date == date && b.slot == slot) return b;
  }
  return null;
}

/// Whether a session at [date]/[slot] has already started — judged against
/// the current time, not just the date, so a 4:00 PM session is gone by
/// 5:00 PM the same day. The booking tab hides these everywhere.
///
/// Deliberately separate from the booking lead-time cutoff in
/// [canBookOffering] (minBookingLeadHours, 2h by default): a session inside
/// that window still shows — tapping it explains why it can't be booked —
/// and only drops off the list once it actually starts.
bool sessionHasStarted(String date, int slot) {
  final today = isoToday();
  final cmp = date.compareTo(today);
  if (cmp != 0) return cmp < 0;
  final now = DateTime.now();
  return slot <= now.hour * 60 + now.minute;
}

/// Local wall-clock start. A date-only parse is midnight UTC, which put
/// every Burbank session hours off when the fee window was judged.
DateTime sessionStartLocal(Booking b) {
  final y = int.parse(b.date.substring(0, 4));
  final m = int.parse(b.date.substring(5, 7));
  final d = int.parse(b.date.substring(8, 10));
  return DateTime(y, m, d, b.slot ~/ 60, b.slot % 60);
}

/// Hours from [now] until the session. Negative once it has started.
double hoursUntilSession(Booking b, DateTime now) =>
    sessionStartLocal(b).difference(now).inMinutes / 60.0;

/// True once [now] is at or after this booking's start. Tests pass [now].
bool bookingHasStarted(Booking booking, [DateTime? now]) =>
    hoursUntilSession(booking, now ?? DateTime.now()) <= 0;

/// A coach cannot mark Late Cancel in the last [closeHours] before the
/// session starts. The owner can mark it then. This is only the
/// before-start window. After the start, [coachAfterStartLocked] applies.
bool coachLateCancelLocked({
  required bool isOwner,
  required Booking booking,
  DateTime? now,
  int closeHours = kNoShowCancelHours,
}) {
  if (isOwner) return false;
  if (closeHours <= 0) return false;
  final hoursUntil = hoursUntilSession(booking, now ?? DateTime.now());
  if (hoursUntil <= 0) return false;
  return hoursUntil <= closeHours;
}

/// After the start, a coach may only check in or mark a no-show.
bool coachAfterStartLocked({
  required bool isOwner,
  required Booking booking,
  DateTime? now,
}) {
  if (isOwner) return false;
  return bookingHasStarted(booking, now);
}

/// Attendance buttons a coach cannot tap. Empty for the owner.
Set<String> coachLockedAttendanceKeys({
  required bool isOwner,
  required Booking booking,
  DateTime? now,
  int closeHours = kNoShowCancelHours,
}) {
  if (coachAfterStartLocked(isOwner: isOwner, booking: booking, now: now)) {
    return const {"early-cancel", "late-cancel"};
  }
  if (coachLateCancelLocked(
    isOwner: isOwner,
    booking: booking,
    now: now,
    closeHours: closeHours,
  )) {
    return const {"late-cancel"};
  }
  return const {};
}

/// Shown when [coachAfterStartLocked] is true.
const String coachAfterStartLockedMessage =
    "Only Check-in and No Show are available after the session starts. Ask the owner.";

/// Shown under the attendance buttons when [coachLateCancelLocked] is true.
String coachLateCancelLockedMessage({int closeHours = kNoShowCancelHours}) {
  final hours = closeHours == 1 ? "1 hour" : "$closeHours hours";
  return "Late Cancel isn't available within $hours of the session. Ask the owner.";
}

/// "free" outside 12 hours, "late" inside 12 and outside 4 ($15, session
/// returned), "close" inside 4 hours ($25 fee, session still returned).
/// A coach-marked no-show is not this — that one uses the session.
String cancelWindowAt(
  Booking b,
  DateTime now, {
  int lateCancellationHours = kLateCancellationHours,
  int noShowCancelHours = kNoShowCancelHours,
}) {
  final hoursUntil = hoursUntilSession(b, now);
  if (hoursUntil >= lateCancellationHours) return "free";
  if (hoursUntil >= noShowCancelHours) return "late";
  return "close";
}

/// Mirrors lib/helpers.js `cancelWindow`, with the 4-hour fee added.
String cancelWindow(
  Booking b, {
  int lateCancellationHours = kLateCancellationHours,
  int noShowCancelHours = kNoShowCancelHours,
}) =>
    cancelWindowAt(
      b,
      DateTime.now(),
      lateCancellationHours: lateCancellationHours,
      noShowCancelHours: noShowCancelHours,
    );

int cancelFeeCentsFor(
  String window, {
  int lateCents = kLateCancellationFeeCents,
  int closeCents = kNoShowFeeCents,
}) =>
    switch (window) {
      "late" => lateCents,
      "close" => closeCents,
      _ => 0,
    };

/// What to say before the client confirms a cancel.
String cancelFeeExplanation(
  String window, {
  int lateHours = kLateCancellationHours,
  int closeHours = kNoShowCancelHours,
  int lateCents = kLateCancellationFeeCents,
  int closeCents = kNoShowFeeCents,
}) {
  final late = "\$${(lateCents / 100).toStringAsFixed(2)}";
  final close = "\$${(closeCents / 100).toStringAsFixed(2)}";
  if (window == "late") {
    return "This is within $lateHours hours, so a $late late-cancellation fee will be charged to your card. The session goes back on your plan.";
  }
  if (window == "close") {
    return "This is within $closeHours hours, so a $close fee will be charged to your card. The session still goes back on your plan. Only a no-show your coach marks uses the session up.";
  }
  return "You're outside the $lateHours-hour window. There's no fee, and the session goes back on your plan.";
}

/// Mirrors lib/helpers.js `canReschedule`.
bool canReschedule(
  Booking b, {
  bool blockRescheduleInWindow = kBlockRescheduleInWindow,
  int lateCancellationHours = kLateCancellationHours,
  int noShowCancelHours = kNoShowCancelHours,
}) =>
    !blockRescheduleInWindow ||
    cancelWindow(b, lateCancellationHours: lateCancellationHours, noShowCancelHours: noShowCancelHours) == "free";

enum CalendarDayStatus { done, missed, upcoming }

/// Mirrors schedulingHelpers.js `calendarDayStatus` — single source of truth
/// for what a client's calendar day "is". Both the Workout Calendar's dot
/// color and tapping a date key off this, so the two can never disagree. A
/// booking marked early-cancel/late-cancel is treated exactly like an empty
/// day — no dot — since the session was given back and nothing meaningful
/// actually happened. A no-show, by contrast, correctly shows as "missed"
/// (it does NOT give the session back — see kGiveBackAttendanceStatuses),
/// same as an unmarked past booking would.
CalendarDayStatus? calendarDayStatus(ClientRecord client, ClientInfo info, List<Booking> bookings, String date) {
  final dayBookings = bookings.where((b) => b.clientId == info.id && b.date == date);
  final logged = client.loggedOn(date);
  final checkedIn = dayBookings.any((b) => b.attendanceStatus == "checked-in");
  if (logged || checkedIn) return CalendarDayStatus.done;
  final hasActiveBooking = dayBookings.any((b) => !kGiveBackAttendanceStatuses.contains(b.attendanceStatus));
  if (!hasActiveBooking) return null;
  return date.compareTo(isoToday()) >= 0 ? CalendarDayStatus.upcoming : CalendarDayStatus.missed;
}

/// A booking's `attendanceStatus` value paired with its display label/color —
/// shared between the coach's attendance-marking UI (trainer_home_screen.dart)
/// and the client's own Past Visits history (client_visits_section.dart), so
/// the two can never disagree on what a status is called.
class AttendanceOption {
  const AttendanceOption(this.key, this.label, this.color);
  final String key;
  final String label;
  final Color color;
}

// Rebuilt on each read rather than held in a `final`: a lazily-initialised
// field would capture whichever palette happened to be active the first
// time it was touched and keep those colours after a theme switch.
List<AttendanceOption> get kAttendanceOptions => [
  AttendanceOption("checked-in", "Checked In", AppColors.grn),
  AttendanceOption("early-cancel", "Early Cancel", AppColors.info),
  AttendanceOption("late-cancel", "Late Cancel", AppColors.warning),
  AttendanceOption("no-show", "No Show", AppColors.danger),
];

class BookingCheck {
  const BookingCheck({required this.ok, this.reason, this.msg, this.noMembership = false, this.planId});
  final bool ok;
  final String? reason;
  final String? msg;
  final bool noMembership;

  /// When [ok], the held plan this booking should be charged to — stored on
  /// the booking so usage is attributed to exactly one plan even when
  /// several cover the same session type.
  final String? planId;
}

/// Mirrors lib/helpers.js `canBookOffering`, trimmed to the checks that
/// matter for a client's own self-service booking flow: membership
/// access + plan type coverage, session budget, lead-time/horizon window,
/// and same-slot self-conflict. Trainer-conflict/capacity are checked
/// separately at confirm time (see findTrainerConflict / bookedCount).
///
/// [plans] is everything the client holds (see heldAccessPlans), in the
/// order to draw on them. The first plan that covers this session type and
/// still has budget wins; the result names it so the booking can record it.
BookingCheck canBookOffering(
  ClientInfo info,
  String sessionType,
  List<Booking> bookings,
  String date,
  int slot,
  List<MembershipPlan> plans, {
  int minBookingLeadHours = kMinBookingLeadHours,
  int maxBookingHorizonDays = kMaxBookingHorizonDays,
}) {
  final target = DateTime.parse(date).add(Duration(minutes: slot));
  final hoursAway = target.difference(DateTime.now()).inMinutes / 60.0;
  if (hoursAway < minBookingLeadHours) {
    return BookingCheck(ok: false, reason: "lead-time", msg: "Sessions must be booked at least $minBookingLeadHours hours in advance.");
  }
  if (hoursAway > maxBookingHorizonDays * 24) {
    return BookingCheck(ok: false, reason: "horizon", msg: "You can only book up to $maxBookingHorizonDays days in advance.");
  }

  final conflict = bookings.any((b) => b.clientId == info.id && b.date == date && b.slot == slot);
  if (conflict) {
    return const BookingCheck(
      ok: false,
      reason: "conflict",
      msg: "You already have a session booked at this time. Clients can only attend one session per time slot.",
    );
  }

  // A coach booking themselves via "Book session — Lead by example" needs
  // no membership at all — mirrors canAccessService/withinBookingLimits
  // both short-circuiting to ok:true for clientInfo.isStaff on the web.
  if (info.isStaff) return const BookingCheck(ok: true);

  if (plans.isEmpty) {
    return const BookingCheck(ok: false, reason: "no-membership", msg: "You need a membership to book this. Visit the Access Hub to get started.", noMembership: true);
  }
  // Only the frozen days are blocked: from the start day up to, not
  // including, the end day. A day after the freeze can be booked during it,
  // and a freeze set for later does not block today. The server checks the
  // same window for every booking path (block_frozen_client_booking).
  final frozenUntil = frozenUntilOn(info, date);
  if (frozenUntil != null) {
    return BookingCheck(ok: false, reason: "paused", msg: frozenBookingMessage(frozenUntil));
  }
  if (info.bookingRestricted) {
    return const BookingCheck(ok: false, reason: "restricted", msg: "Booking is paused on this account. Talk to ONE Fitness if you have a question.");
  }
  // A pending cancellation ends the recurring membership, not the packages
  // bought alongside it — those are paid up and keep their balance. So the
  // cut-off only applies to the membership; packages are still drawn on
  // past that date below.
  final membershipEnded = info.membershipCancelsAt != null && date.compareTo(info.membershipCancelsAt!) > 0;

  // Large Group classes (Hike, Outdoor HIIT) are included with any active
  // membership — not gated to whichever specific Semi-Private/One-on-One
  // tier the client's plan covers, unlike every other session type. Still
  // subject to the session-budget check below, same as every other type.
  final covering = plans.where((p) => sessionType == "large-group" || p.allowedTypes.contains(sessionType)).toList();
  if (covering.isEmpty) {
    final names = plans.map((p) => p.name).join(" or ");
    return BookingCheck(ok: false, reason: "wrong-type", msg: "Your $names doesn't cover this session type.");
  }

  // The primary membership is drawn on first. When it has no sessions left,
  // any other active membership that still has sessions covers the booking.
  // Two purchases of the same plan each have their own count.
  final board = membershipBoard(info, plans, bookings);
  final bookable = board.all.where((membership) {
    if (!covering.any((plan) => plan.id == membership.plan.id)) return false;
    if (membership.plan.kind == PlanKind.membership && membershipEnded) return false;
    return membership.leftToBook > 0;
  }).toList();
  if (bookable.isNotEmpty) return BookingCheck(ok: true, planId: bookable.first.plan.id);

  var exhaustedMax = 0;
  MembershipPlan? exhausted;
  for (final plan in covering) {
    if (plan.kind == PlanKind.membership && membershipEnded) continue;
    final max = effectiveMaxSessions(info, plan);
    exhausted ??= plan;
    exhaustedMax = exhausted == plan ? max : exhaustedMax;
  }

  if (exhausted == null) {
    // Only reachable when every covering plan was the ended membership.
    return BookingCheck(ok: false, reason: "membership-ending", msg: "Your membership ends on ${info.membershipCancelsAt} — you can't book sessions after that date.");
  }
  if (covering.length > 1) {
    return const BookingCheck(ok: false, reason: "budget", msg: "You've booked all the sessions on your plans that cover this session type.");
  }
  final period = exhausted.kind == PlanKind.membership ? "this month" : "on your package";
  return BookingCheck(ok: false, reason: "budget", msg: "You've booked all $exhaustedMax sessions $period. A cancel frees the spot right away.");
}

/// Variable & Signature Capture spec §5: "Block session booking until
/// document_version_hash for the current waiver version is signed."
/// Returns null when there's nothing
/// outstanding; otherwise a [BookingCheck] in the same shape every other
/// booking-denial reason already uses, so callers don't need a separate
/// code path.
BookingCheck? waiverGateCheck({
  required ClientInfo info,
  required ClientRecord record,
  required List<WaiverDoc> waiverDocs,
  Iterable<WaiverEquivalent> equivalents = const [],
  bool signaturesKnown = true,
}) {
  if (info.isStaff) return null; // a coach booking themselves needs no waiver, same as the membership bypass above
  if (!signaturesKnown) {
    return const BookingCheck(
      ok: false,
      reason: "waiver-unavailable",
      msg: "We couldn't load your signed documents just now. Nothing has been marked unsigned. Try again in a moment.",
    );
  }
  final outstanding = outstandingWaivers(
    allDocs: waiverDocs,
    signatures: record.signatures,
    clientPlanIds: info.heldPlanIds,
    equivalents: equivalents,
  );
  if (outstanding.isEmpty) return null;
  return BookingCheck(
    ok: false,
    reason: "waiver-required",
    msg: outstanding.length == 1
        ? 'You need to sign "${outstanding.first.title}" before you can book — it only takes a minute.'
        : "You have ${outstanding.length} documents to sign before you can book — it only takes a minute.",
  );
}

String startOfWeek(String iso) => isoDate(DateTime.parse(iso).subtract(Duration(days: weekdayOf(iso))));

String addDaysIso(String iso, int n) => isoDate(DateTime.parse(iso).add(Duration(days: n)));

/// True only for the retired assessment session types. New Intake is a
/// normal session type and is not one of these.
bool isAssessmentType(String sessionType) => isRetiredSessionType(sessionType);

/// Mirrors lib/format.js `cityFromAddress` — best-effort city extraction
/// from a "Street, City, State ZIP" address string.
String? cityFromAddress(String? address) {
  if (address == null || address.isEmpty) return null;
  final parts = address.split(",");
  return parts.length >= 2 ? parts[1].trim() : address;
}

/// Mirrors AdvancedBookingFlow.jsx `occurrenceDate` — the Nth occurrence of
/// [weekday] on/after [startDate], N weeks later.
String occurrenceDate(String startDate, int weekday, int weekIndex) {
  final startWd = weekdayOf(startDate);
  final diff = (weekday - startWd + 7) % 7;
  return addDaysIso(addDaysIso(startDate, diff), weekIndex * 7);
}
