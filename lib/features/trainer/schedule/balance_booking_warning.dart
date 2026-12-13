import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../data/providers/coach_permissions_provider.dart";
import "../../../core/payments/balance_booking_charge.dart";
import "../../../core/payments/outstanding_balance.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";

export "../../../core/payments/balance_booking_charge.dart";

/// True when staff may continue adding this client.
///
/// A negative balance always shows the outstanding-balance dialog. The owner
/// can charge the balance already owed, on the saved card or bank, and the
/// session is booked only when that charge is accepted or still processing
/// at the bank. Booking anyway is the one grace booking, and only while that
/// grace is still open for a coach. The owner can always book anyway.
Future<bool> confirmStaffBalanceAdd(
  BuildContext context, {
  required String clientId,
  required bool isOwner,
  Future<BookingChargeOutcome> Function(String clientId)? chargeBalance,
}) async {
  final check = await SupabaseService.checkBookingBalance(
    clientId,
    isSelf: false,
    isOwner: isOwner,
    isCoach: !isOwner,
  );
  if (!check.owes) return true;
  if (!context.mounted) return false;
  // The charge-fees switch is read here. Collecting a balance is owner-only,
  // so a coach does not get the charge button even when that switch is on.
  var chargeFeesAllowed = false;
  try {
    chargeFeesAllowed = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(coachCanProvider(CoachPermission.chargeFees));
  } catch (_) {
    chargeFeesAllowed = isOwner;
  }
  final canCharge = staffMayCollectBalanceOnBooking(
    isOwner: isOwner,
    chargeFeesAllowed: chargeFeesAllowed,
  );
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => StaffBalanceDialog(
      warning: check.message ?? staffBalanceWarning(check.balanceCents),
      bookAnywayEnabled: check.allowed,
      canCharge: canCharge,
      blockedNote: check.allowed ? null : kCoachGraceUsedNote,
      onCharge: () =>
          (chargeBalance ?? SupabaseService.chargeBalanceForBooking)(clientId),
    ),
  );
  return go == true;
}

/// The outstanding-balance choice. Buttons are stacked, full width, in a
/// fixed order: charge, book anyway, cancel.
class StaffBalanceDialog extends StatefulWidget {
  const StaffBalanceDialog({
    super.key,
    required this.warning,
    required this.bookAnywayEnabled,
    required this.onCharge,
    this.blockedNote,
    this.canCharge = true,
  });

  /// False for a coach. Collecting the balance is owner-only, so the charge
  /// button is not shown and the copy does not mention a card or a bank.
  final bool canCharge;

  final String warning;
  final bool bookAnywayEnabled;
  final String? blockedNote;
  final Future<BookingChargeOutcome> Function() onCharge;

  @override
  State<StaffBalanceDialog> createState() => _StaffBalanceDialogState();
}

class _StaffBalanceDialogState extends State<StaffBalanceDialog> {
  bool _busy = false;
  String? _error;

  Future<void> _charge() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    BookingChargeOutcome outcome;
    try {
      outcome = await widget.onCharge();
    } catch (e) {
      outcome = interpretBalanceCollectionFailure(e);
    }
    if (!mounted) return;
    if (outcome.book) {
      final note = outcome.notice;
      if (note != null && note.isNotEmpty) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text(note)));
      }
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      _busy = false;
      _error = outcome.error ?? failedBookingMessage;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.card,
      title: const Text("Outstanding balance", textAlign: TextAlign.center),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            staffBalanceDialogBody(
              warning: widget.warning,
              canCharge: widget.canCharge,
            ),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 14, height: 1.4),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.txt, fontWeight: FontWeight.w700),
            ),
          ],
          const SizedBox(height: 18),
          if (widget.canCharge) ...[
            _BalanceButton(
              key: const Key("charge-balance-book"),
              label: "Charge balance & book",
              filled: true,
              busy: _busy,
              onPressed: _busy ? null : _charge,
            ),
            const SizedBox(height: 10),
          ],
          _BalanceButton(
            key: const Key("book-anyway"),
            label: "Book session anyway",
            filled: false,
            onPressed: _busy || !widget.bookAnywayEnabled ? null : () => Navigator.pop(context, true),
          ),
          if (widget.blockedNote != null) ...[
            const SizedBox(height: 8),
            Text(
              widget.blockedNote!,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, height: 1.35, color: AppColors.mute),
            ),
          ],
          const SizedBox(height: 10),
          TextButton(
            key: const Key("balance-cancel"),
            onPressed: _busy ? null : () => Navigator.pop(context, false),
            child: const Text("Cancel"),
          ),
        ],
      ),
    );
  }
}

class _BalanceButton extends StatelessWidget {
  const _BalanceButton({
    super.key,
    required this.label,
    required this.filled,
    required this.onPressed,
    this.busy = false,
  });

  final String label;
  final bool filled;
  final VoidCallback? onPressed;
  final bool busy;

  static const _radius = 12.0;
  static const _height = 48.0;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(_radius));
    final child = busy
        ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
          )
        : Text(label, textAlign: TextAlign.center);
    if (filled) {
      return SizedBox(
        height: _height,
        width: double.infinity,
        child: ElevatedButton(
          onPressed: onPressed,
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.white,
            foregroundColor: Colors.black,
            disabledBackgroundColor: Colors.white,
            disabledForegroundColor: Colors.black,
            elevation: 0,
            shape: shape,
          ),
          child: child,
        ),
      );
    }
    return SizedBox(
      height: _height,
      width: double.infinity,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.txt,
          disabledForegroundColor: AppColors.mute,
          side: BorderSide(color: onPressed == null ? AppColors.line : AppColors.mute),
          shape: shape,
        ),
        child: child,
      ),
    );
  }
}

/// Pulls the warning sentence out of a server refusal.
String staffBalanceWarningFromError(String text) =>
    unpaidBalanceErrorMessage(text) ?? "This client has an outstanding balance.";

bool isUnpaidBalanceError(Object error) => unpaidBalanceErrorMessage(error) != null;
