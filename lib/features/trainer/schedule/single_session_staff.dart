import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "../../../data/providers/coach_permissions_provider.dart";
import "../../../core/payments/cash_purchase.dart";
import "../../../core/payments/outstanding_balance.dart";
import "../../../core/utils/notification_triggers.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/booking_limits.dart";
import "../../../core/utils/domain_labels.dart";
import "../../../data/models/single_session_credit.dart";

String _price(int cents) => cents % 100 == 0 ? "\$${cents ~/ 100}" : "\$${(cents / 100).toStringAsFixed(2)}";

final _cashKeys = <String, String>{};

Future<int?> _confirmCash(
  BuildContext context, {
  required int cents,
  required String firstName,
  required bool editable,
}) async {
  final field = TextEditingController(text: (cents / 100).toStringAsFixed(2));
  final amount = await showDialog<int>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.card,
      title: const Text("Paid in cash", style: TextStyle(fontSize: 15)),
      content: StatefulBuilder(
        builder: (context, setLocal) {
          final shown = editable ? ((double.tryParse(field.text.trim()) ?? 0) * 100).round() : cents;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                cashConfirmSentence(cents: shown < 0 ? 0 : shown, firstName: firstName),
                style: const TextStyle(fontSize: 13, height: 1.4),
              ),
              if (editable) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: field,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: TextStyle(color: AppColors.txt),
                  decoration: const InputDecoration(labelText: "Cash received (\$)"),
                  onChanged: (_) => setLocal(() {}),
                ),
              ],
            ],
          );
        },
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text("Cancel")),
        TextButton(
          onPressed: () {
            final parsed = editable ? ((double.tryParse(field.text.trim()) ?? -1) * 100).round() : cents;
            if (parsed <= 0) return;
            Navigator.pop(ctx, parsed);
          },
          child: const Text("Record cash", style: TextStyle(fontWeight: FontWeight.w800)),
        ),
      ],
    ),
  );
  field.dispose();
  return amount;
}

/// A coach or owner is booking a client who holds nothing that covers this
/// session. They choose to charge the single-session price to the client's card
/// on file, record that price as cash, or book it free. Charging the card or
/// booking it free still needs a card on the profile. Cash does not. The
/// server enforces the price.
///
/// Returns null when staff backed out. Otherwise the server's outcome, with
/// [SingleSessionOutcome.booked] telling whether the session now exists.
Future<SingleSessionOutcome?> bookClientWithoutPlan({
  required BuildContext context,
  required String clientName,
  required String clientId,
  required String sessionType,
  required String trainerId,
  required String date,
  required int slot,
  required String discipline,
  String? locationName,
  required int? priceCents, // null = single sessions are off for this type
  required bool isOwner,
}) async {
  // Taking the card payment is the owner's "Charge fees" switch for a coach.
  var mayCharge = true;
  try {
    mayCharge = ProviderScope.containerOf(context, listen: false).read(coachCanProvider(CoachPermission.chargeFees));
  } catch (_) {}
  var account = 0;
  try {
    account = await SupabaseService.loadBalanceCents(clientId);
  } catch (_) {}
  final bill = priceCents == null ? null : singleSessionBill(sessionCents: priceCents, accountBalanceCents: account);
  var used = 0;
  if (!isOwner) {
    try {
      used = await SupabaseService.coachFreeAddsUsed();
    } catch (_) {
      used = 0;
    }
  }
  final needsApproval = !isOwner && used >= 1;
  final chargeLine = bill != null && bill.includesBalance
      ? "${bill.breakdown}. Charged to the card on file, recorded as cash, or booked free."
      : priceCents != null
          ? "Charge the single-session price to their card, record it as cash, or book it free."
          : "Single sessions are turned off for this type, so you can book it free.";
  final choice = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.card,
      title: Text("$clientName has no plan"),
      content: Text(
        "Nothing they hold covers this ${sessionTypeLabel(sessionType)} session. "
        "$chargeLine "
        "${needsApproval ? "The one free add for this week is already used, so another free add waits for the owner." : "A free add does not count toward coach pay."} "
        "Charging a card or booking it free still needs a card on their profile. Cash does not.",
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text("Cancel")),
        TextButton(onPressed: () => Navigator.pop(ctx, "free"), child: Text(needsApproval ? "Ask the owner" : "Book free")),
        if (priceCents != null && mayCharge) ...[
          TextButton(
            onPressed: () => Navigator.pop(ctx, "cash"),
            child: Text(
              "Paid in cash",
              style: TextStyle(color: AppColors.gold, fontWeight: FontWeight.w800),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, "charge"),
            child: Text(
              "Charge ${_price(bill?.totalCents ?? priceCents)}",
              style: TextStyle(color: AppColors.gold, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ],
    ),
  );
  if (choice == null) return null;
  if (choice == "cash" && priceCents != null) {
    final amount = await _confirmCash(
      context,
      cents: priceCents,
      firstName: firstNameFrom(clientName),
      editable: isOwner,
    );
    if (amount == null) return null;
    try {
      return await SupabaseService.staffSingleSession(
        clientId: clientId,
        charge: false,
        cash: true,
        amountCents: amount,
        idempotencyKey: _cashKeys.putIfAbsent("$clientId|$date|$slot", newCashIdempotencyKey),
        sessionType: sessionType,
        trainerId: trainerId,
        date: date,
        slot: slot,
        discipline: discipline,
        locationName: locationName,
      );
    } catch (e) {
      return SingleSessionOutcome(status: "error", message: e.toString().replaceFirst("Exception: ", ""));
    }
  }
  if (choice == "free" && needsApproval) {
    try {
      await SupabaseService.submitCoachRequest(
        kind: "extra_free_session",
        clientId: clientId,
        reason: "Extra free session this week",
        payload: {
          "clientId": clientId,
          "trainerId": trainerId,
          "date": date,
          "slot": slot,
          "sessionType": sessionType,
          "discipline": discipline,
          "locationName": locationName ?? "",
        },
      );
      return const SingleSessionOutcome(
        status: "requested",
        message: "Sent to the owner. Nothing is booked until they approve it.",
      );
    } catch (e) {
      return SingleSessionOutcome(status: "error", message: e.toString().replaceFirst("Exception: ", ""));
    }
  }
  try {
    return await SupabaseService.staffSingleSession(
      clientId: clientId,
      charge: choice == "charge",
      sessionType: sessionType,
      trainerId: trainerId,
      date: date,
      slot: slot,
      discipline: discipline,
      locationName: locationName,
    );
  } catch (e) {
    return SingleSessionOutcome(status: "error", message: e.toString().replaceFirst("Exception: ", ""));
  }
}

/// A one-line explanation for an outcome that did not end in a booking.
///
/// The booking-limit trigger is named in plain words. A dropped connection
/// is the only case that mentions the connection. Anything else keeps the
/// server's own sentence when it has one.
String singleSessionFailureMessage(SingleSessionOutcome o) {
  final kind = classifyBookingLimitError(o.message ?? "");
  final refund = o.refunded ? " The charge was refunded." : "";
  if (kind == BookingLimitKind.overlap) return "$coachOverlapRefusal$refund".trim();
  if (kind == BookingLimitKind.capacity) return "$coachCapacityRefusal$refund".trim();
  if (o.full && o.refunded && (o.message ?? "").trim().isNotEmpty) return o.message!.trim();
  if (o.full) return "That session filled up${o.refunded ? " — the charge was refunded" : ""}. Nothing was booked.";
  final message = (o.message ?? "").trim();
  if (message.isEmpty) return "Couldn't book that session. Please try again.";
  if (isBookingNetworkError(message)) return bookingConnectionMessage;
  return message;
}

/// The on-screen notice when a card was charged and then refunded because
/// the session filled. Not a generic error.
Future<void> showFilledRefundDialog(BuildContext context, String message) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.card,
      title: const Text("Session filled"),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text("OK")),
      ],
    ),
  );
}
