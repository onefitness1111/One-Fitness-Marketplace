// What "Charge balance & book" does with the owner's collect-balance answer.
//
// The amount charged is the balance the client already owes. Unpaid fee
// rows are not charged again. A bank debit that is still processing books
// the session. A decline does not. Messages never include a card number,
// bank digits, a phone number, or an email address.

const balanceBankProcessingNotice = "Bank payment processing, usually 3 to 5 business days";

const noPaymentMethodBookingMessage =
    "No card or bank on file. Nothing was booked.";

const declinedBookingMessage = "The charge was declined. Nothing was booked.";

const failedBookingMessage =
    "The charge didn't go through. Nothing was booked.";

const ownerOnlyBookingMessage =
    "Only the owner can collect a balance. Nothing was booked.";

/// Collecting the balance at booking time is the owner's action.
/// A coach keeps Book session anyway, and does not see a charge button.
bool staffMayCollectBalanceOnBooking({
  required bool isOwner,
  required bool chargeFeesAllowed,
}) => isOwner && chargeFeesAllowed;

/// The sentence under the outstanding-balance title.
/// Coaches do not see card or bank wording.
String staffBalanceDialogBody({
  required String warning,
  required bool canCharge,
}) {
  final lead = warning.trim();
  final grace = "You can add them to one session while this is unpaid.";
  if (!canCharge) return "$lead $grace";
  return "$lead $grace The charge uses the card or bank on file. "
      "The session is booked when the charge goes through, including while a bank payment is still processing.";
}

class BookingChargeOutcome {
  const BookingChargeOutcome.booked({this.notice}) : book = true, error = null;

  const BookingChargeOutcome.blocked(this.error) : book = false, notice = null;

  final bool book;
  final String? notice;
  final String? error;
}

/// A collect-balance body. Processing and a completed charge both book.
/// An error field on a processing body is the bank note, not a decline.
BookingChargeOutcome interpretBalanceCollection(Map<String, dynamic>? result) {
  if (result == null) {
    return const BookingChargeOutcome.blocked(failedBookingMessage);
  }
  final processing = result["processing"] == true || result["pending"] == true;
  final paid = result["paid"] == true && result["processing"] != true;
  if (paid) {
    return BookingChargeOutcome.booked(
      notice: safeChargedOnFileNotice(result["message"]?.toString()),
    );
  }
  if (processing) {
    return const BookingChargeOutcome.booked(notice: balanceBankProcessingNotice);
  }
  final error = result["error"]?.toString();
  if (error != null && error.trim().isNotEmpty) {
    return interpretBalanceCollectionFailure(error);
  }
  return const BookingChargeOutcome.blocked(failedBookingMessage);
}

/// A thrown collect-balance error. The raw text is never shown.
BookingChargeOutcome interpretBalanceCollectionFailure(Object error) {
  final text = _failureText(error).toLowerCase();
  if (text.contains("doesn't owe") || text.contains("does not owe")) {
    return const BookingChargeOutcome.booked();
  }
  if (text.contains("no card") ||
      text.contains("no payment method") ||
      text.contains("no bank")) {
    return const BookingChargeOutcome.blocked(noPaymentMethodBookingMessage);
  }
  if (text.contains("only the owner")) {
    return const BookingChargeOutcome.blocked(ownerOnlyBookingMessage);
  }
  if (text.contains("declin") ||
      text.contains("didn't go through") ||
      text.contains("did not go through") ||
      text.contains("insufficient")) {
    return const BookingChargeOutcome.blocked(declinedBookingMessage);
  }
  return const BookingChargeOutcome.blocked(failedBookingMessage);
}

/// The two sentences collect-balance returns after a completed charge.
/// Anything else, including a last four or an email, is dropped.
String? safeChargedOnFileNotice(String? message) {
  final text = message?.trim() ?? "";
  if (text.contains("@")) return null;
  final match = RegExp(
    r"^Charged \$(\d+\.\d{2}) to the (card|bank account) on file\.$",
  ).firstMatch(text);
  if (match == null) return null;
  return text;
}

String _failureText(Object error) {
  var text = error.toString().trim();
  const prefix = "Exception: ";
  while (text.startsWith(prefix)) {
    text = text.substring(prefix.length).trim();
  }
  return text;
}
