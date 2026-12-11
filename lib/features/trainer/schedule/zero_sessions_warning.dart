import "package:flutter/material.dart";

import "../../../core/theme/app_colors.dart";
import "../../../core/utils/session_threshold_copy.dart";
import "../../../data/models/booking.dart";
import "../../../data/models/client_info.dart";
import "../../../data/models/membership_plan.dart";

/// Asks before staff book a client who has 0 sessions left. Cancel stops
/// the booking. Book anyway does not.
Future<bool> confirmStaffZeroSessions(
  BuildContext context, {
  required ClientInfo client,
  required String? planId,
  required List<Booking> bookings,
  required List<MembershipPlan> plans,
}) async {
  final planName = zeroSessionPlanName(
    info: client,
    planId: planId,
    bookings: bookings,
    plans: plans,
  );
  if (planName == null) return true;
  if (!context.mounted) return false;
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.card,
      title: const Text("0 sessions left"),
      content: Text(zeroSessionsWarning(planName)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("Cancel")),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text("Book anyway")),
      ],
    ),
  );
  return go == true;
}
