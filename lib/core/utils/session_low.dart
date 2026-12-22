import "../../data/models/booking.dart";
import "../../data/models/client_info.dart";
import "../../data/models/membership_plan.dart";
import "date_utils.dart";
import "membership_billing_period.dart";
import "membership_rollover.dart";
import "membership_utils.dart";

/// Owner profile label. A package is not a membership.
String ownerPlanEyebrow(PlanKind kind) => switch (kind) {
      PlanKind.package => "PACKAGE",
      PlanKind.membership => "MEMBERSHIP",
      PlanKind.program => "PROGRAM",
      PlanKind.nutritionProgram => "NUTRITION",
    };

/// Shown before staff book a client who is already at 0. Does not block them.
String zeroSessionsStaffWarning(String planName) {
  final plan = planName.trim().isEmpty ? "this plan" : planName.trim();
  return "This client has 0 sessions left on $plan. Book anyway?";
}

String usedUpEndsLine(String whenLabel) {
  final when = whenLabel.trim();
  if (when.isEmpty) return "Used up.";
  return "Used up, ends $when.";
}

String membershipZeroLine(String whenLabel) {
  final when = whenLabel.trim().isEmpty ? "the next renewal" : whenLabel.trim();
  return "0 left, refills $when.";
}

const _fullMonths = [
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December",
];

int? _clampAnchor(int? day) {
  if (day == null || day < 1) return null;
  return day > 28 ? 28 : day;
}

/// Second Sunday in March through the day before the first Sunday in November.
bool _pacificDst(int year, int month, int day) {
  if (month < 3 || month > 11) return false;
  if (month > 3 && month < 11) return true;
  if (month == 3) {
    final first = DateTime.utc(year, 3, 1);
    final secondSunday = 1 + ((7 - first.weekday) % 7) + 7;
    return day >= secondSunday;
  }
  final firstNov = DateTime.utc(year, 11, 1);
  final firstSunday = 1 + ((7 - firstNov.weekday) % 7);
  return day < firstSunday;
}

/// Calendar day in America/Los_Angeles for [instant].
DateTime pacificDate(DateTime instant) {
  final utc = instant.toUtc();
  final guess = utc.subtract(const Duration(hours: 8));
  final dst = _pacificDst(guess.year, guess.month, guess.day);
  final shifted = dst ? utc.subtract(const Duration(hours: 7)) : guess;
  return DateTime.utc(shifted.year, shifted.month, shifted.day);
}

/// Next day sessions come back, as "December 15, 2026".
///
/// The billing day when the client has one. Otherwise the day they started.
/// Otherwise the first of next month.
String nextRefillLabel(DateTime now, {int? anchorDay, String? startDate}) {
  final today = pacificDate(now);
  var day = _clampAnchor(anchorDay);
  if (day == null && startDate != null && startDate.length >= 10) {
    day = _clampAnchor(int.tryParse(startDate.substring(8, 10)));
  }
  late final DateTime target;
  if (day == null) {
    target = DateTime.utc(today.year, today.month + 1, 1);
  } else if (today.day >= day) {
    target = DateTime.utc(today.year, today.month + 1, day);
  } else {
    target = DateTime.utc(today.year, today.month, day);
  }
  return "${_fullMonths[target.month - 1]} ${target.day}, ${target.year}";
}

String? activeEnrollmentStart(ClientInfo info, String planId) {
  for (final e in info.plans) {
    if (e.planId == planId && e.status == "active") return e.startDate;
  }
  return null;
}

/// True when this plan has a session cap. An open-ended plan is not "at 0".
bool sessionCountIsCapped(ClientInfo info, MembershipPlan plan) {
  final today = isoTodayPacific();
  final period = membershipPeriodFor(info, activeEnrollment(info, plan.id), today: today);
  if (sessionOverrideIsSet(info, plan, period.key, today: today, periodStart: period.start)) return true;
  final max = plan.maxSessions;
  return max != null && max > 0;
}

/// The same stop that blocks a client from booking themselves.
bool clientHasZeroSessionsLeft(ClientInfo info, MembershipPlan plan, List<Booking> bookings) {
  if (!sessionCountIsCapped(info, plan)) return false;
  return sessionsLeftToBook(info, plan, bookings) <= 0;
}
