import "../../data/models/client_info.dart";
import "../../data/models/client_plan.dart";
import "date_utils.dart";

/// Paid membership billing periods, evaluated in America/Los_Angeles.
///
/// A successful Stripe renewal covering Dec 21–Jan 20 is one period. Jan 1
/// does not start a new one. The same window is used for balances, booking
/// limits, overrides, and rollover. The server copy lives in
/// supabase/functions/_shared/membershipBillingPeriod.mjs.

final _isoDay = RegExp(r"^\d{4}-\d{2}-\d{2}$");
final _isoMonth = RegExp(r"^\d{4}-\d{2}$");

class MembershipPeriod {
  const MembershipPeriod({
    required this.start,
    required this.end,
    this.openEnded = false,
    this.source = "fallback",
  });

  /// First Pacific day of the paid period, inclusive.
  final String start;

  /// First Pacific day after the paid period. Exclusive, matching Stripe.
  final String end;

  /// True when the paid end has passed and the next renewal has not been
  /// recorded as paid. Usage keeps counting from [start] so a failed,
  /// voided, or frozen renewal cannot look like a refill.
  final bool openEnded;

  /// "stripe" when the enrollment stored a paid period, otherwise "fallback".
  final String source;

  /// Stamp written onto overrides and rollover for this period.
  String get key => start;

  bool contains(String date) {
    if (date.compareTo(start) < 0) return false;
    if (openEnded) return true;
    return date.compareTo(end) < 0;
  }
}

int? clampBillingAnchor(int? day) {
  if (day == null || day < 1) return null;
  return day > 28 ? 28 : day;
}

String pacificDayFromUnix(int seconds) {
  return isoDate(pacificWallNow(DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true)));
}

String addCalendarMonths(String isoDay, int months, int dayOfMonth) {
  final parts = isoDay.split("-");
  final year = int.parse(parts[0]);
  final month = int.parse(parts[1]);
  final index = year * 12 + (month - 1) + months;
  final nextYear = index ~/ 12;
  final nextMonth = (index % 12) + 1;
  final last = DateTime.utc(nextYear, nextMonth + 1, 0).day;
  final day = dayOfMonth < last ? dayOfMonth : last;
  return "${nextYear.toString().padLeft(4, "0")}-${nextMonth.toString().padLeft(2, "0")}-${day.toString().padLeft(2, "0")}";
}

/// The anchor-day window that contains [today], in Pacific calendar dates.
MembershipPeriod fallbackPeriodForDay(String today, {int? anchorDay, String? startDate}) {
  var day = clampBillingAnchor(anchorDay);
  if (day == null && startDate != null && startDate.length >= 10) {
    day = clampBillingAnchor(int.tryParse(startDate.substring(8, 10)));
  }
  if (day == null) {
    final start = "${today.substring(0, 7)}-01";
    final end = addCalendarMonths(start, 1, 1);
    return MembershipPeriod(start: start, end: end, source: "fallback");
  }
  final todayDay = int.parse(today.substring(8, 10));
  late final String start;
  late final String end;
  if (todayDay >= day) {
    start = addCalendarMonths(today, 0, day);
    end = addCalendarMonths(today, 1, day);
  } else {
    start = addCalendarMonths(today, -1, day);
    end = addCalendarMonths(today, 0, day);
  }
  return MembershipPeriod(start: start, end: end, source: "fallback");
}

bool _storedPeriod(ClientPlanEnrollment? enrollment) {
  final start = enrollment?.billingPeriodStart ?? "";
  final end = enrollment?.billingPeriodEnd ?? "";
  return _isoDay.hasMatch(start) && _isoDay.hasMatch(end);
}

/// Current counting window for one membership.
///
/// A stored paid period wins. If today is on or after its end, the window
/// stays open from the paid start until a successful renewal writes the
/// next period. With nothing stored, the window is estimated from the
/// billing anchor, then the enrollment start day, then the calendar month.
MembershipPeriod resolveMembershipPeriod({
  required String today,
  ClientPlanEnrollment? enrollment,
  int? anchorDay,
  bool unpaid = false,
}) {
  if (_storedPeriod(enrollment)) {
    final start = enrollment!.billingPeriodStart!;
    final end = enrollment.billingPeriodEnd!;
    final open = today.compareTo(end) >= 0;
    return MembershipPeriod(start: start, end: end, openEnded: open, source: "stripe");
  }
  final current = fallbackPeriodForDay(
    today,
    anchorDay: anchorDay,
    startDate: enrollment?.startDate,
  );
  if (!unpaid) return current;
  final previous = fallbackPeriodForDay(
    _dayBefore(current.start),
    anchorDay: anchorDay,
    startDate: enrollment?.startDate ?? current.start,
  );
  return MembershipPeriod(
    start: previous.start,
    end: previous.end,
    openEnded: true,
    source: "fallback",
  );
}

MembershipPeriod membershipPeriodFor(
  ClientInfo info,
  ClientPlanEnrollment? enrollment, {
  String? today,
}) {
  return resolveMembershipPeriod(
    today: today ?? isoTodayPacific(),
    enrollment: enrollment,
    anchorDay: info.billingAnchorDay,
    unpaid: info.hasOutstandingBalance,
  );
}

/// True when a YYYY-MM or YYYY-MM-DD stamp belongs to this period.
///
/// A new stamp is the period start. An older YYYY-MM stamp still matches
/// when the period started in that month, so a December override is not
/// dropped on Jan 1 of a period that began in December. Today's calendar
/// month is not enough on its own.
bool periodStampApplies(
  String? stamp, {
  required String periodKey,
  required String today,
  String? periodStart,
}) {
  if (stamp == null || stamp.isEmpty) return false;
  if (stamp == periodKey) return true;
  if (!_isoMonth.hasMatch(stamp)) return false;
  if (periodKey == stamp || periodKey.startsWith("$stamp-")) return true;
  final start = periodStart ?? periodKey;
  return start.startsWith(stamp);
}

/// Override stamps: an empty stamp stays in force (packages, and older
/// rows). A membership stamp uses [periodStampApplies] and the active
/// billing period key, never the calendar month.
bool overrideStampApplies(
  String? stamp, {
  required bool membership,
  required String periodKey,
  required String today,
  String? periodStart,
}) {
  if (stamp == null || stamp.isEmpty) return true;
  if (!membership) return stamp == periodKey || stamp == today.substring(0, 7) || periodStampApplies(stamp, periodKey: periodKey, today: today, periodStart: periodStart);
  if (stamp == periodKey) return true;
  return periodStampApplies(stamp, periodKey: periodKey, today: today, periodStart: periodStart);
}

/// The period that closed when [current] opened. Used for rollover.
MembershipPeriod previousMembershipPeriod(MembershipPeriod current, {int? anchorDay, String? startDate}) {
  final dayBefore = _dayBefore(current.start);
  return fallbackPeriodForDay(dayBefore, anchorDay: anchorDay ?? int.tryParse(current.start.substring(8, 10)), startDate: startDate ?? current.start);
}

String _dayBefore(String isoDay) {
  final parsed = DateTime.utc(
    int.parse(isoDay.substring(0, 4)),
    int.parse(isoDay.substring(5, 7)),
    int.parse(isoDay.substring(8, 10)),
  ).subtract(const Duration(days: 1));
  return isoDate(parsed);
}

/// Apply a successful paid renewal onto one enrollment. Idempotent for the
/// same invoice or the same period start. Does not change overrides, held
/// sessions, or package fields.
ClientPlanEnrollment applyPaidBillingPeriod(
  ClientPlanEnrollment enrollment, {
  required String periodStart,
  required String periodEnd,
  String? invoiceId,
}) {
  if (!_isoDay.hasMatch(periodStart) || !_isoDay.hasMatch(periodEnd)) return enrollment;
  if (invoiceId != null && invoiceId.isNotEmpty && enrollment.billingPeriodInvoiceId == invoiceId) {
    return enrollment;
  }
  if (enrollment.billingPeriodStart == periodStart && enrollment.billingPeriodEnd == periodEnd) {
    return enrollment;
  }
  return enrollment.copyWith(
    billingPeriodStart: periodStart,
    billingPeriodEnd: periodEnd,
    billingPeriodInvoiceId: invoiceId,
  );
}

/// Failed, voided, and frozen renewals must not open a new paid period.
bool renewalMayOpenPeriod({
  required String? invoiceStatus,
  required bool paid,
  required bool frozen,
  required bool voided,
}) {
  if (frozen || voided || !paid) return false;
  final status = (invoiceStatus ?? "").toLowerCase();
  if (status == "void" || status == "uncollectible" || status == "open" || status == "draft") return false;
  return status.isEmpty || status == "paid";
}
