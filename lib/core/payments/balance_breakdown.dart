/// Items that add up to a client's account balance.
///
/// A negative amount means the client owes more. A positive amount is a
/// credit, a payment, or a waive. The running total of these items must
/// match the number shown on the profile. Staff coach names are the only
/// names used; a legal name is never stored on these rows.
library;

import "outstanding_balance.dart";

enum BalanceEntryKind {
  late,
  close,
  noshow,
  membershipFailed,
  packageFailed,
  penalty,
  adjustment,
  credit,
  payment,
  refund,
  waive,
  earlierBalance,
  other,
}

/// One ledger event that changed the account balance.
class BalanceBreakdownItem {
  const BalanceBreakdownItem({
    required this.id,
    required this.kind,
    required this.deltaCents,
    this.at,
    this.planName,
    this.sessionLabel,
    this.createdByCoachName,
    this.description,
  });

  final String id;
  final BalanceEntryKind kind;

  /// Signed. Negative = they owe more. Positive = credit, payment, or waive.
  final int deltaCents;
  final DateTime? at;
  final String? planName;
  final String? sessionLabel;

  /// trainers.coach_name only. Never a legal first or last name.
  final String? createdByCoachName;
  final String? description;

  bool get isCredit => deltaCents > 0;
}

/// One row in the statement, with the running total after this item.
class BalanceBreakdownLine {
  const BalanceBreakdownLine({required this.item, required this.runningCents});

  final BalanceBreakdownItem item;
  final int runningCents;
}

class BalanceBreakdown {
  const BalanceBreakdown({
    required this.lines,
    required this.totalCents,
  });

  /// Oldest first, ending at [totalCents].
  final List<BalanceBreakdownLine> lines;
  final int totalCents;

  bool get hasEarlierBalance =>
      lines.any((line) => line.item.kind == BalanceEntryKind.earlierBalance);
}

BalanceEntryKind balanceEntryKindFrom(String? raw) {
  switch (raw) {
    case "late":
      return BalanceEntryKind.late;
    case "close":
      return BalanceEntryKind.close;
    case "noshow":
      return BalanceEntryKind.noshow;
    case "membership_failed":
      return BalanceEntryKind.membershipFailed;
    case "package_failed":
      return BalanceEntryKind.packageFailed;
    case "penalty":
      return BalanceEntryKind.penalty;
    case "adjustment":
      return BalanceEntryKind.adjustment;
    case "credit":
      return BalanceEntryKind.credit;
    case "payment":
      return BalanceEntryKind.payment;
    case "refund":
      return BalanceEntryKind.refund;
    case "waive":
      return BalanceEntryKind.waive;
    case "earlier_balance":
      return BalanceEntryKind.earlierBalance;
    default:
      return BalanceEntryKind.other;
  }
}

/// Title shown on the row. No personal names.
String balanceEntryTitle(BalanceEntryKind kind) {
  switch (kind) {
    case BalanceEntryKind.late:
      return "Late cancellation fee";
    case BalanceEntryKind.close:
      return "Short-notice cancellation fee";
    case BalanceEntryKind.noshow:
      return "No-show fee";
    case BalanceEntryKind.membershipFailed:
      return "Failed membership charge";
    case BalanceEntryKind.packageFailed:
      return "Failed package charge";
    case BalanceEntryKind.penalty:
      return "Penalty";
    case BalanceEntryKind.adjustment:
      return "Adjustment";
    case BalanceEntryKind.credit:
      return "Credit";
    case BalanceEntryKind.payment:
      return "Payment";
    case BalanceEntryKind.refund:
      return "Refund";
    case BalanceEntryKind.waive:
      return "Waived";
    case BalanceEntryKind.earlierBalance:
      return "Earlier balance";
    case BalanceEntryKind.other:
      return "Balance change";
  }
}

/// "From Coach Chris". Falls back to "staff" when no coach name is on file.
/// A legal name must never be passed in.
String creditGivenBy(String? coachName) {
  final name = (coachName ?? "").trim();
  if (name.isEmpty) return "From staff";
  return "From $name";
}

const _months = [
  "Jan",
  "Feb",
  "Mar",
  "Apr",
  "May",
  "Jun",
  "Jul",
  "Aug",
  "Sep",
  "Oct",
  "Nov",
  "Dec",
];

/// Nov 20, 2026. Empty when the date is missing.
String formatBreakdownDate(DateTime? at) {
  if (at == null) return "";
  return "${_months[at.month - 1]} ${at.day}, ${at.year}";
}

/// Subtitle under the title: date, plan or session, and who gave a credit.
/// Never includes a legal name.
String balanceEntryDetail(BalanceBreakdownItem item) {
  final parts = <String>[];
  final date = formatBreakdownDate(item.at);
  if (date.isNotEmpty) parts.add(date);
  final session = (item.sessionLabel ?? "").trim();
  if (session.isNotEmpty) parts.add(session);
  final plan = (item.planName ?? "").trim();
  if (plan.isNotEmpty && plan != session) parts.add(plan);
  final note = (item.description ?? "").trim();
  if (note.isNotEmpty &&
      item.kind != BalanceEntryKind.earlierBalance &&
      note != balanceEntryTitle(item.kind)) {
    parts.add(note);
  }
  if (item.isCredit) parts.add(creditGivenBy(item.createdByCoachName));
  return parts.join(" · ");
}

/// Builds a statement that ends at [balanceCents].
///
/// Any amount that cannot be attributed is a clearly labeled
/// "Earlier balance" line, placed first. Items keep their own dates and
/// kinds. The last running total equals [balanceCents].
BalanceBreakdown composeBalanceBreakdown({
  required List<BalanceBreakdownItem> items,
  required int balanceCents,
}) {
  // Failed membership and package charges stay off the account balance
  // and must not change this total or block booking.
  final counted = items.where((item) =>
      item.kind != BalanceEntryKind.membershipFailed &&
      item.kind != BalanceEntryKind.packageFailed);
  final known = [...counted]..sort((a, b) {
      final aAt = a.at ?? DateTime.fromMillisecondsSinceEpoch(0);
      final bAt = b.at ?? DateTime.fromMillisecondsSinceEpoch(0);
      final byDate = aAt.compareTo(bAt);
      if (byDate != 0) return byDate;
      return a.id.compareTo(b.id);
    });
  final knownSum = known.fold<int>(0, (sum, item) => sum + item.deltaCents);
  final gap = balanceCents - knownSum;
  final ordered = <BalanceBreakdownItem>[
    if (gap != 0)
      BalanceBreakdownItem(
        id: "earlier-balance",
        kind: BalanceEntryKind.earlierBalance,
        deltaCents: gap,
        description: "Amount that could not be traced to a later charge, fee, or credit.",
      ),
    ...known,
  ];
  var running = 0;
  final lines = <BalanceBreakdownLine>[];
  for (final item in ordered) {
    running += item.deltaCents;
    lines.add(BalanceBreakdownLine(item: item, runningCents: running));
  }
  return BalanceBreakdown(lines: lines, totalCents: balanceCents);
}

/// Parse one row from `client_balance_breakdown_for`. Stripe ids and legal
/// names are not in that answer.
BalanceBreakdownItem? balanceItemFromRow(Map<dynamic, dynamic> raw) {
  final id = raw["id"]?.toString() ?? "";
  final delta = (raw["delta_cents"] as num?)?.toInt() ??
      (raw["amount_cents"] as num?)?.toInt() ??
      0;
  if (id.isEmpty || delta == 0) return null;
  return BalanceBreakdownItem(
    id: id,
    kind: balanceEntryKindFrom(raw["fee_type"]?.toString()),
    deltaCents: delta,
    at: _parseStamp(raw["related_at"] ?? raw["created_at"]),
    planName: _text(raw["plan_name"]),
    sessionLabel: _text(raw["session_label"] ?? raw["session_type"]),
    createdByCoachName: _text(raw["created_by_coach_name"]),
    description: _text(raw["description"]),
  );
}

String? _text(Object? value) {
  final text = value?.toString().trim() ?? "";
  return text.isEmpty ? null : text;
}

DateTime? _parseStamp(Object? value) {
  if (value is DateTime) return value;
  final text = value?.toString() ?? "";
  if (text.isEmpty) return null;
  return DateTime.tryParse(text);
}

/// Re-export so screens can format the total with the same money helper.
String formatBreakdownMoney(int cents) => formatSignedMoney(cents);
