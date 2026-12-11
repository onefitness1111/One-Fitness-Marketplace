/// Math for the owner's Adjust balance dialog.
///
/// A stored balance below zero means the client owes the gym. Above zero
/// is credit. The dialog never sends a new total. It sends the typed
/// amount as a change: Owes subtracts, Credit adds. The database adds
/// that change to whatever is stored, so two saves cannot wipe each other.
library;

/// One adjustment the owner is about to save.
class BalanceAdjustment {
  const BalanceAdjustment({
    required this.deltaCents,
    required this.nextCents,
    this.note,
  });

  /// Signed change in cents. Negative means they owe more.
  final int deltaCents;

  /// What the balance would be if this change were applied to the
  /// amount currently on screen. The server does not receive this.
  final int nextCents;

  /// Optional note stored with the history row. Empty means none.
  final String? note;
}

/// Dollars from whole cents, without a minus sign. $25.00
String formatAdjustmentDollars(int cents) {
  final abs = cents.abs();
  final dollars = abs ~/ 100;
  final remainder = (abs % 100).toString().padLeft(2, "0");
  return "\$$dollars.$remainder";
}

/// "Currently owes $25.00" or "Current credit $10.00".
String currentBalanceLabel(int cents) {
  if (cents < 0) return "Currently owes ${formatAdjustmentDollars(cents)}";
  if (cents > 0) return "Current credit ${formatAdjustmentDollars(cents)}";
  return "Current balance \$0.00";
}

/// "New balance: owes $40.00" or "New balance: credit $15.00".
String newBalanceLabel(int cents) {
  if (cents < 0) return "New balance: owes ${formatAdjustmentDollars(cents)}";
  if (cents > 0) return "New balance: credit ${formatAdjustmentDollars(cents)}";
  return "New balance: \$0.00";
}

/// The typed amount in cents, or null when it is blank, not money, or
/// not greater than zero. At most two decimal places. No rounding.
int? parseAdjustmentAmountCents(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final match = RegExp(r"^(\d{1,8})(?:\.(\d{0,2}))?$").firstMatch(text);
  if (match == null) return null;
  final dollars = int.parse(match.group(1)!);
  final frac = match.group(2) ?? "";
  final cents = frac.isEmpty ? 0 : int.parse(frac.padRight(2, "0"));
  final total = dollars * 100 + cents;
  if (total <= 0 || total > 2000000000) return null;
  return total;
}

/// Owes makes the change negative. Credit makes it positive.
/// [amountCents] must be greater than zero.
int signedAdjustmentCents({required int amountCents, required bool owes}) {
  if (amountCents <= 0) {
    throw ArgumentError.value(
      amountCents,
      "amountCents",
      "Amount must be greater than zero.",
    );
  }
  return owes ? -amountCents : amountCents;
}

/// Add a signed change to a stored balance. This is the same addition
/// the database runs as `balance_cents + delta`.
int applyBalanceDelta({required int currentCents, required int deltaCents}) {
  return currentCents + deltaCents;
}

/// Live preview. Null when the typed amount is not greater than zero.
BalanceAdjustment? previewBalanceAdjustment({
  required int currentCents,
  required String amountText,
  required bool owes,
  String? note,
}) {
  final amount = parseAdjustmentAmountCents(amountText);
  if (amount == null) return null;
  final delta = signedAdjustmentCents(amountCents: amount, owes: owes);
  final trimmed = note?.trim();
  return BalanceAdjustment(
    deltaCents: delta,
    nextCents: applyBalanceDelta(currentCents: currentCents, deltaCents: delta),
    note: (trimmed == null || trimmed.isEmpty) ? null : trimmed,
  );
}
