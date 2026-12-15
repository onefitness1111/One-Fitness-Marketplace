/// Off-session card charges a coach or the owner can start.
///
/// Amounts a coach or the owner can charge by hand: the late fee ($15) or
/// the short-notice fee ($25). The Late Cancel button itself always uses
/// the late fee. The server charges these amounts. Card numbers are never
/// part of this.

const lateFeeCents = 1500;
const shortNoticeFeeCents = 2500;

int feeCentsFor(String kind) {
  switch (kind) {
    case "late":
      return lateFeeCents;
    case "close":
    case "noshow":
      return shortNoticeFeeCents;
    default:
      return 0;
  }
}

String feeLabelFor(String kind) {
  switch (kind) {
    case "late":
      return "Late cancellation";
    case "close":
      return "Short-notice cancellation";
    case "noshow":
      return "No-show";
    default:
      return "Fee";
  }
}

/// A coach may charge any client. The owner may too. A signed-out caller may not.
bool mayChargeClient({
  required bool senderIsOwner,
  required String senderId,
}) {
  if (senderIsOwner) return true;
  return senderId.trim().isNotEmpty;
}

/// Stripe asks for the card again when the bank wants a new check, or the
/// card itself was declined.
bool chargeNeedsNewCard(String? code) {
  switch (code) {
    case "authentication_required":
    case "card_declined":
    case "expired_card":
    case "incorrect_cvc":
    case "incorrect_number":
    case "processing_error":
      return true;
    default:
      return false;
  }
}

/// A saved card with no street address has to be completed before it is charged.
bool chargeNeedsBillingAddress({required bool hasCard, required bool cardHasAddress}) {
  if (!hasCard) return false;
  return !cardHasAddress;
}
