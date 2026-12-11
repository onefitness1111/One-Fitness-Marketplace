import "../../data/models/booking.dart";
import "../../data/models/client_info.dart";
import "../../data/models/membership_plan.dart";
import "membership_rollover.dart";
import "membership_utils.dart";

const _months = [
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December",
];

/// The day a membership's sessions come back. A saved billing day is the
/// renewal day. With no billing day, the count comes back on the 1st.
String nextRefillLabel({
  required int year,
  required int month,
  required int day,
  int? anchorDay,
}) {
  final anchor = anchorDay == null || anchorDay < 1 ? null : (anchorDay > 28 ? 28 : anchorDay);
  late int y;
  late int m;
  late int d;
  if (anchor == null) {
    final next = DateTime(year, month + 1, 1);
    y = next.year;
    m = next.month;
    d = 1;
  } else if (day < anchor) {
    y = year;
    m = month;
    d = anchor;
  } else {
    final next = DateTime(year, month + 1, 1);
    y = next.year;
    m = next.month;
    d = anchor;
  }
  return "${_months[m - 1]} $d, $y";
}

String packageUsedUpBody(String planName) {
  final name = planName.trim().isEmpty ? "package" : planName.trim();
  return "Your $name is used up. Renew now to keep booking.";
}

String membershipUsedUpBody(String refillLabel) {
  final when = refillLabel.trim().isEmpty ? "your renewal date" : refillLabel.trim();
  return "You've used all your sessions this cycle. They refill on $when.";
}

String membershipZeroNote(String refillLabel) {
  final when = refillLabel.trim().isEmpty ? "your renewal date" : refillLabel.trim();
  return "0 left, refills $when";
}

String packageEndNote(String whenLabel) {
  final when = whenLabel.trim();
  return when.isEmpty ? "Used up" : "Used up, ends $when";
}

String zeroSessionsWarning(String planName) {
  final plan = planName.trim().isEmpty ? "this plan" : planName.trim();
  return "This client has 0 sessions left on $plan. Book anyway?";
}

String lastChangedLine(String staffName, String whenLabel) {
  final who = staffName.trim().isEmpty ? "a staff member" : staffName.trim();
  final when = whenLabel.trim();
  return when.isEmpty ? "Last changed by $who" : "Last changed by $who on $when";
}

String ownerPlanKindLabel(PlanKind? kind) {
  switch (kind) {
    case PlanKind.package:
      return "PACKAGE";
    case PlanKind.membership:
      return "MEMBERSHIP";
    case PlanKind.program:
      return "PROGRAM";
    case PlanKind.nutritionProgram:
      return "NUTRITION";
    case null:
      return "PLAN";
  }
}

/// True when this plan has a session count that can reach 0.
bool planHasSessionCount(ClientInfo info, MembershipPlan plan) {
  if (isProgramKind(plan.kind)) return false;
  if (sessionOverrideIsSet(info, plan, _monthNow())) return true;
  if ((plan.maxSessions ?? 0) > 0) return true;
  if (rolloverSessionsFor(info, plan) > 0) return true;
  return false;
}

String _monthNow() {
  final now = DateTime.now();
  return "${now.year.toString().padLeft(4, "0")}-${now.month.toString().padLeft(2, "0")}";
}

/// The plan name when staff are about to book someone who has 0 left.
/// Null when there is nothing to warn about.
String? zeroSessionPlanName({
  required ClientInfo info,
  required String? planId,
  required List<Booking> bookings,
  required List<MembershipPlan> plans,
}) {
  if (planId == null || planId.isEmpty || planId.startsWith("single:")) return null;
  MembershipPlan? plan;
  for (final candidate in plans) {
    if (candidate.id == planId) plan = candidate;
  }
  if (plan == null || !planHasSessionCount(info, plan)) return null;
  if (sessionsRemainingBalance(info, plan, bookings) > 0) return null;
  return plan.name;
}

/// Notes for the owner profile. A package that is counting down, and a
/// membership that is at 0 for this cycle.
List<String> ownerPlanSessionNotes(
  ClientInfo info,
  List<MembershipPlan> plans,
  List<Booking> bookings,
) {
  final now = DateTime.now();
  final refill = nextRefillLabel(
    year: now.year,
    month: now.month,
    day: now.day,
    anchorDay: info.billingAnchorDay,
  );
  final notes = <String>[];
  for (final plan in heldAccessPlans(info, plans)) {
    final entry = activeEnrollment(info, plan.id);
    final named = plan.id == info.membershipPlanId ? "" : "${plan.name}: ";
    if (plan.kind == PlanKind.package) {
      final label = entry?.packageEndsLabel?.trim() ?? "";
      if (label.isNotEmpty) notes.add("$named${packageEndNote(label)}");
    } else if (plan.kind == PlanKind.membership &&
        planHasSessionCount(info, plan) &&
        sessionsRemainingBalance(info, plan, bookings) == 0) {
      notes.add("$named${membershipZeroNote(refill)}");
    }
  }
  return notes;
}
