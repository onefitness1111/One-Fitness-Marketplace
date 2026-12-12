import "dart:math";

import "package:flutter/material.dart";

import "../../data/models/charge.dart";
import "../../data/models/client_plan.dart";
import "../theme/app_colors.dart";
import "../widgets/tap_highlight.dart";
import "membership_proration.dart";

/// Card is the existing Payment Sheet. Cash is money handed over at the desk.
enum PurchaseTender { card, cash }

String newCashIdempotencyKey() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  return bytes.map((b) => b.toRadixString(16).padLeft(2, "0")).join();
}

/// Plan price after a coupon. This is what cash defaults to.
int cashDefaultCents(int baseCents, {String? couponType, int percentOff = 0, int flatOffCents = 0}) {
  if (baseCents <= 0) return 0;
  if (couponType == null || couponType.isEmpty) return baseCents;
  final off = couponDiscountCents(baseCents, type: couponType, percentOff: percentOff, flatOffCents: flatOffCents);
  final next = baseCents - off;
  return next < 0 ? 0 : next;
}

/// "Record $72.00 cash from Tina?"
String cashConfirmSentence({required int cents, required String firstName}) {
  final amount = "\$${(cents / 100).toStringAsFixed(2)}";
  final who = firstName.trim();
  if (who.isEmpty) return "Record $amount cash?";
  return "Record $amount cash from $who?";
}

/// card, bank, cash, or comp. Older rows with a Stripe id read as card.
/// A purchase with no Stripe id and no dollars reads as comp.
String chargeTender(Charge charge) {
  switch (charge.paymentMethod) {
    case "cash":
    case "bank":
    case "card":
    case "comp":
      return charge.paymentMethod!;
  }
  final intent = charge.stripePaymentIntentId?.trim() ?? "";
  if (intent.isNotEmpty) return "card";
  if (charge.type == "purchase" && (charge.amount ?? 0) <= 0) return "comp";
  return "";
}

String tenderTitle(String tender) {
  switch (tender) {
    case "cash":
      return "Cash";
    case "bank":
      return "Bank";
    case "card":
      return "Card";
    case "comp":
      return "Free";
    default:
      return "";
  }
}

/// What the client sees on a purchase. Cash is paid, and labeled cash.
String clientPurchaseStatus(Charge charge) {
  switch (chargeTender(charge)) {
    case "cash":
      return "Paid · Cash";
    case "bank":
      return "Paid · Bank";
    case "card":
      return "Paid · Card";
    case "comp":
      return "Free";
    default:
      return (charge.amount ?? 0) > 0 ? "Paid" : "Free";
  }
}

class TenderTotals {
  const TenderTotals({this.card = 0, this.bank = 0, this.cash = 0, this.free = 0, this.freeCount = 0});

  final double card;
  final double bank;
  final double cash;
  final double free;
  final int freeCount;

  /// Card, bank, and cash. Free is not included.
  double get paid => card + bank + cash;
}

/// Cash is included in [TenderTotals.paid]. Free stays on its own and is not
/// added into that paid figure.
TenderTotals tenderTotals(Iterable<Charge> charges) {
  var card = 0.0;
  var bank = 0.0;
  var cash = 0.0;
  var free = 0.0;
  var freeCount = 0;
  for (final charge in charges) {
    final amount = charge.amount ?? 0;
    switch (chargeTender(charge)) {
      case "cash":
        cash += amount;
        break;
      case "bank":
        bank += amount;
        break;
      case "card":
        card += amount;
        break;
      case "comp":
        free += amount;
        freeCount += 1;
        break;
      default:
        if (amount > 0 && charge.type == "purchase") card += amount;
    }
  }
  return TenderTotals(card: card, bank: bank, cash: cash, free: free, freeCount: freeCount);
}

/// True while a cash membership is still in the period that was paid for.
/// The due date itself is unpaid: booking stops until cash is recorded again
/// or the client pays in the app.
bool cashEnrollmentCovers(ClientPlanEnrollment enrollment, String today) {
  if (enrollment.paymentMethod != "cash") return true;
  final due = enrollment.renewalDueOn;
  if (due == null || due.isEmpty) return true;
  return today.compareTo(due) < 0;
}

/// Card or cash, in the same black, gray, white, and gold as the rest of the desk.
class CashTenderPicker extends StatelessWidget {
  const CashTenderPicker({super.key, required this.cash, required this.onChanged});

  final bool cash;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: _choice(label: "Card", selected: !cash, onTap: () => onChanged(false), keyName: "tender-card")),
        const SizedBox(width: 8),
        Expanded(child: _choice(label: "Cash", selected: cash, onTap: () => onChanged(true), keyName: "tender-cash")),
      ],
    );
  }

  Widget _choice({required String label, required bool selected, required VoidCallback onTap, required String keyName}) {
    return TapHighlight(
      key: Key(keyName),
      selected: selected,
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? AppColors.gold : AppColors.card,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: selected ? AppColors.gold : AppColors.line),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? AppColors.onGold : AppColors.txt,
            fontWeight: FontWeight.w800,
            fontSize: 13,
          ),
        ),
      ),
    );
  }
}
