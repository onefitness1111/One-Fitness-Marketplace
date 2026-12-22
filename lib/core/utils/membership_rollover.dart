import "../../data/models/booking.dart";
import "../../data/models/client_info.dart";
import "../../data/models/client_plan.dart";
import "../../data/models/membership_plan.dart";
import "date_utils.dart";
import "membership_billing_period.dart";

/// Session rollover and per-plan overrides.
///
/// The same rules live in supabase/functions/_shared/membershipRollover.mjs,
/// which is what the month-end job and the enroll path actually run. These
/// two copies have to agree: the app shows the number the job wrote.

const _consumed = {"checked-in", "no-show"};

/// "YYYY-MM" before [yyyyMm]. January wraps to December of the previous year.
String previousMonth(String yyyyMm) {
  final parts = yyyyMm.split("-");
  final y = int.parse(parts[0]);
  final m = int.parse(parts[1]);
  final prev = DateTime.utc(y, m - 1, 1);
  final mm = prev.month.toString().padLeft(2, "0");
  return "${prev.year}-$mm";
}

ClientPlanEnrollment? activeEnrollment(ClientInfo info, String planId) {
  ClientPlanEnrollment? first;
  for (final e in info.plans) {
    if (e.planId != planId || e.status != "active") continue;
    if (e.primary) return e;
    first ??= e;
  }
  return first;
}

/// Memberships this client is on right now, slot first, then the rest.
List<MembershipPlan> activeMembershipPlans(ClientInfo info, List<MembershipPlan> all) {
  final byId = {for (final p in all) p.id: p};
  final ids = <String>[];
  void add(String? id) {
    if (id == null || ids.contains(id)) return;
    final plan = byId[id];
    if (plan == null || plan.kind != PlanKind.membership) return;
    final enrolled = info.plans.any((e) => e.planId == id && e.status == "active");
    if (info.membershipPlanId == id || enrolled) ids.add(id);
  }

  add(info.membershipPlanId);
  for (final e in info.plans) {
    if (e.status == "active") add(e.planId);
  }
  return [for (final id in ids) byId[id]!];
}

/// How many unused sessions this client may carry on [plan].
///
/// A number on the plan entry wins, including 0. Otherwise the membership's
/// own limit is used, and a membership that does not roll sessions over
/// allows none.
int rolloverCap(MembershipPlan plan, ClientPlanEnrollment? enrollment) {
  if (plan.kind != PlanKind.membership) return 0;
  final custom = enrollment?.rolloverMaxOverride;
  if (custom != null) return custom < 0 ? 0 : custom;
  if (!plan.rolloverEnabled) return 0;
  return plan.rolloverMaxVisits < 0 ? 0 : plan.rolloverMaxVisits;
}

/// Base allowance for [month]: the plan count, or this client's override
/// for this plan. [month] is the period key — a paid-period start
/// ("YYYY-MM-DD") or, on older rows and tests, a calendar month ("YYYY-MM").
/// Sessions already rolled into that period are not included — those expire
/// with the period and must not be counted again when deciding what rolls
/// into the next one.
///
/// [legacyOverride] is the old client-wide column. It counts only when
/// [legacyApplies] is true, which callers set for the plan currently in the
/// client's membership slot, and only when the plan entry has no override
/// of its own.
int baseSessionAllowance({
  required MembershipPlan plan,
  ClientPlanEnrollment? enrollment,
  required String month,
  int? legacyOverride,
  String? legacyMonth,
  bool legacyApplies = false,
  String? today,
  String? periodStart,
}) {
  var base = plan.maxSessions ?? 0;
  if (base < 0) base = 0;
  var override = enrollment?.maxSessionsOverride;
  var overrideMonth = enrollment?.maxSessionsOverrideMonth;
  if (override == null && legacyApplies) {
    override = legacyOverride;
    overrideMonth = legacyMonth;
  }
  if (override != null) {
    final day = today ?? (month.length >= 10 ? month : "$month-01");
    final stale = plan.kind == PlanKind.membership &&
        overrideMonth != null &&
        overrideMonth.isNotEmpty &&
        !overrideStampApplies(
          overrideMonth,
          membership: true,
          periodKey: month,
          today: day,
          periodStart: periodStart ?? (month.length >= 10 ? month : null),
        );
    if (!stale) base = override < 0 ? 0 : override;
  }
  return base;
}

/// Allowance for [month]: [baseSessionAllowance] plus sessions already
/// rolled into that month. Use this to show what the client can use now.
/// Month-end rollover uses [baseSessionAllowance] so a carry-over cannot
/// be rolled a second time.
int sessionAllowance({
  required MembershipPlan plan,
  ClientPlanEnrollment? enrollment,
  required String month,
  int? legacyOverride,
  String? legacyMonth,
  bool legacyApplies = false,
  String? today,
  String? periodStart,
}) {
  var base = baseSessionAllowance(
    plan: plan,
    enrollment: enrollment,
    month: month,
    legacyOverride: legacyOverride,
    legacyMonth: legacyMonth,
    legacyApplies: legacyApplies,
    today: today,
    periodStart: periodStart,
  );
  if (plan.kind == PlanKind.membership &&
      periodStampApplies(
        enrollment?.rolloverMonth,
        periodKey: month,
        today: today ?? (month.length >= 7 ? (month.length >= 10 ? month : "$month-01") : month),
        periodStart: periodStart ?? (month.length >= 10 ? month : null),
      )) {
    final extra = enrollment!.rolloverSessions;
    base += extra < 0 ? 0 : extra;
  }
  return base;
}

bool sessionOverrideIsSet(ClientInfo info, MembershipPlan plan, String month, {String? today, String? periodStart}) {
  final day = today ?? isoTodayPacific();
  final enrollment = activeEnrollment(info, plan.id);
  final onPlan = enrollment?.maxSessionsOverride;
  if (onPlan != null) {
    final stale = plan.kind == PlanKind.membership &&
        enrollment!.maxSessionsOverrideMonth != null &&
        enrollment.maxSessionsOverrideMonth!.isNotEmpty &&
        !overrideStampApplies(
          enrollment.maxSessionsOverrideMonth,
          membership: true,
          periodKey: month,
          today: day,
          periodStart: periodStart,
        );
    if (!stale) return true;
  }
  if (info.membershipPlanId == plan.id && info.sessionCountOverride != null) {
    final monthStamp = info.sessionCountOverrideMonth;
    final stale = plan.kind == PlanKind.membership &&
        monthStamp != null &&
        monthStamp.isNotEmpty &&
        !overrideStampApplies(
          monthStamp,
          membership: true,
          periodKey: month,
          today: day,
          periodStart: periodStart,
        );
    if (!stale) return true;
  }
  return false;
}

/// Checked-in and no-show sessions on [planId] in [month] or [period].
/// A booking that was never attended does not use a session. Cancels do
/// not either. [month] may be "YYYY-MM" (legacy) or a period start.
int consumedSessions(
  List<Booking> bookings,
  String planId,
  String month, {
  MembershipPeriod? period,
}) {
  var n = 0;
  for (final b in bookings) {
    final id = b.planId;
    if (id == null || id != planId || id.startsWith("single:")) continue;
    if (b.status == "cancelled" || b.isPhysicalAssessment) continue;
    if (!_consumed.contains(b.attendanceStatus)) continue;
    if (period != null) {
      if (!period.contains(b.date)) continue;
    } else if (month.length >= 10) {
      if (b.date.compareTo(month) < 0) continue;
    } else if (!b.date.startsWith(month)) {
      continue;
    }
    n++;
  }
  return n;
}

/// The base stored for a "remaining sessions" edit.
///
/// The field shows what is left, which already includes sessions rolled
/// into this month. The override itself is the base, and rollover is added
/// on top, so the rolled sessions are taken back out before saving.
int overrideBaseForRemaining({
  required int desiredRemaining,
  required int used,
  required int rollover,
}) {
  final base = desiredRemaining + used - rollover;
  return base < 0 ? 0 : base;
}

/// True when any day of [month] ("YYYY-MM") was frozen, or covered by
/// sessions held from a freeze. Mirrors monthTouchedByFreeze in
/// supabase/functions/_shared/membershipFreeze.mjs.
bool monthTouchedByFreeze(String month, ClientPlanEnrollment? enrollment, ClientInfo info) {
  final parts = month.split("-");
  final y = int.parse(parts[0]);
  final m = int.parse(parts[1]);
  final first = "$month-01";
  final next = DateTime.utc(y, m + 1, 1);
  final after = "${next.year}-${next.month.toString().padLeft(2, "0")}-01";
  bool overlaps(String? from, String? until) {
    if (from == null || from.isEmpty) return false;
    final end = (until == null || until.isEmpty) ? "9999-12-31" : until;
    return from.compareTo(after) < 0 && end.compareTo(first) > 0;
  }

  if (enrollment != null && overlaps(enrollment.frozenFrom, enrollment.heldUntil ?? enrollment.heldFrom)) return true;
  final from = info.membershipPausedAt;
  if (info.membershipPaused && (from == null || from.isEmpty)) return true;
  return overlaps(from, info.membershipFreezeEndsAt);
}

/// One membership's rollover into [newMonth]. Null when this entry should
/// be left alone (not a membership, not active yet, already rolled, or the
/// plan had ended).
///
/// [newMonth] may be a calendar month ("YYYY-MM") for older callers and
/// tests, or a paid-period start ("YYYY-MM-DD"). Period rollover counts
/// unused sessions from [previousPeriod], not from the calendar month.
ClientPlanEnrollment? rollMembershipMonth({
  required MembershipPlan plan,
  required ClientPlanEnrollment enrollment,
  required List<Booking> bookings,
  required String newMonth,
  int? legacyOverride,
  String? legacyMonth,
  bool legacyApplies = false,
  bool frozen = false,
  MembershipPeriod? previousPeriod,
  String? today,
}) {
  if (plan.kind != PlanKind.membership) return null;
  if (enrollment.status != "active") return null;
  if (enrollment.rolloverMonth == newMonth) return null;
  final periodMode = newMonth.length >= 10;
  final prev = periodMode ? (previousPeriod?.key ?? "") : previousMonth(newMonth);
  final start = periodMode
      ? enrollment.startDate
      : (enrollment.startDate.length >= 7 ? enrollment.startDate.substring(0, 7) : "");
  if (start.isNotEmpty && prev.isNotEmpty && start.compareTo(periodMode ? (previousPeriod?.end ?? prev) : prev) > 0) {
    return null;
  }
  final ends = enrollment.endsAt;
  final boundary = periodMode ? newMonth : "$newMonth-01";
  if (ends != null && ends.isNotEmpty && ends.compareTo(boundary) < 0) return null;
  // A period frozen for any part, or covered by sessions held from a
  // freeze, rolls nothing (see [monthTouchedByFreeze]).
  if (frozen) return enrollment.copyWith(rolloverSessions: 0, rolloverMonth: newMonth);
  // Unused of this period's own allowance only. Sessions already rolled
  // into the previous period expire with it and are not carried again.
  final allowance = baseSessionAllowance(
    plan: plan,
    enrollment: enrollment,
    month: prev.isEmpty ? newMonth : prev,
    legacyOverride: legacyOverride,
    legacyMonth: legacyMonth,
    legacyApplies: legacyApplies,
    today: today ?? (previousPeriod?.start),
    periodStart: previousPeriod?.start,
  );
  final used = consumedSessions(
    bookings,
    enrollment.planId,
    prev.isEmpty ? newMonth : prev,
    period: previousPeriod,
  );
  final unused = allowance - used;
  final cap = rolloverCap(plan, enrollment);
  final rolled = unused < 0 ? 0 : (unused < cap ? unused : cap);
  return enrollment.copyWith(rolloverSessions: rolled, rolloverMonth: newMonth);
}

/// Roll unused sessions from the paid period that just closed into [period].
ClientPlanEnrollment? rollMembershipPeriod({
  required MembershipPlan plan,
  required ClientPlanEnrollment enrollment,
  required List<Booking> bookings,
  required MembershipPeriod period,
  MembershipPeriod? previousPeriod,
  int? legacyOverride,
  String? legacyMonth,
  bool legacyApplies = false,
  bool frozen = false,
  int? anchorDay,
}) {
  final previous = previousPeriod ??
      previousMembershipPeriod(period, anchorDay: anchorDay, startDate: enrollment.startDate);
  return rollMembershipMonth(
    plan: plan,
    enrollment: enrollment,
    bookings: bookings,
    newMonth: period.key,
    legacyOverride: legacyOverride,
    legacyMonth: legacyMonth,
    legacyApplies: legacyApplies,
    frozen: frozen,
    previousPeriod: previous,
    today: previous.start,
  );
}

/// Drop this plan's personal session count and rollover limit. Rolled
/// sessions already granted for the current month stay. Other plans stay.
List<ClientPlanEnrollment> clearPlanOverrides(List<ClientPlanEnrollment> plans, String planId) {
  return [
    for (final e in plans)
      if (e.planId == planId && e.status == "active")
        e.copyWith(clearMaxSessionsOverride: true, clearRolloverMaxOverride: true)
      else
        e,
  ];
}

/// Write this client's numbers onto [planId] only. A plan entry that is not
/// there yet is added, with none of another plan's overrides on it.
List<ClientPlanEnrollment> withPlanAllowance(
  List<ClientPlanEnrollment> plans, {
  required String planId,
  required String today,
  bool touchSessions = false,
  int? maxSessionsOverride,
  String? maxSessionsOverrideMonth,
  bool clearSessions = false,
  bool touchRollover = false,
  int? rolloverMaxOverride,
  bool clearRollover = false,
}) {
  var found = false;
  final next = <ClientPlanEnrollment>[];
  for (final e in plans) {
    if (!found && e.planId == planId && e.status == "active") {
      found = true;
      var updated = e;
      if (touchSessions) {
        updated = updated.copyWith(
          clearMaxSessionsOverride: clearSessions,
          maxSessionsOverride: clearSessions ? null : maxSessionsOverride,
          maxSessionsOverrideMonth: clearSessions ? null : maxSessionsOverrideMonth,
        );
      }
      if (touchRollover) {
        updated = updated.copyWith(
          clearRolloverMaxOverride: clearRollover,
          rolloverMaxOverride: clearRollover ? null : rolloverMaxOverride,
        );
      }
      next.add(updated);
    } else {
      next.add(e);
    }
  }
  final addingSessions = touchSessions && !clearSessions;
  final addingRollover = touchRollover && !clearRollover;
  if (!found && (addingSessions || addingRollover)) {
    next.add(ClientPlanEnrollment(
      planId: planId,
      status: "active",
      startDate: today,
      maxSessionsOverride: addingSessions ? maxSessionsOverride : null,
      maxSessionsOverrideMonth: addingSessions ? maxSessionsOverrideMonth : null,
      rolloverMaxOverride: addingRollover ? rolloverMaxOverride : null,
    ));
  }
  return next;
}
