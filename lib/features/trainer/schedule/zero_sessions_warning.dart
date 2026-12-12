import "package:flutter/material.dart";

import "../../../core/theme/app_colors.dart";
import "../../../core/utils/session_low.dart";
import "../../../data/models/booking.dart";
import "../../../data/models/client_info.dart";
import "../../../data/models/membership_plan.dart";

/// Asks before staff book a client who is already at 0. Cancel stops it.
/// Book anyway does not. A client booking themselves is still blocked by
/// the server.
Future<bool> confirmZeroSessionsBooking(
  BuildContext context, {
  required ClientInfo info,
  required String? planId,
  required List<Booking> bookings,
  required List<MembershipPlan> plans,
}) async {
  if (planId == null || planId.isEmpty) return true;
  MembershipPlan? plan;
  for (final candidate in plans) {
    if (candidate.id == planId) {
      plan = candidate;
      break;
    }
  }
  if (plan == null || !clientHasZeroSessionsLeft(info, plan, bookings)) return true;
  if (!context.mounted) return false;
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => ZeroSessionsDialog(warning: zeroSessionsStaffWarning(plan!.name)),
  );
  return go == true;
}

class ZeroSessionsDialog extends StatelessWidget {
  const ZeroSessionsDialog({super.key, required this.warning});

  final String warning;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.card,
      title: const Text("No sessions left"),
      content: Text(warning, style: const TextStyle(fontSize: 14, height: 1.4)),
      actions: [
        TextButton(
          key: const Key("zero-sessions-cancel"),
          onPressed: () => Navigator.pop(context, false),
          child: const Text("Cancel"),
        ),
        TextButton(
          key: const Key("zero-sessions-book"),
          onPressed: () => Navigator.pop(context, true),
          child: const Text("Book anyway"),
        ),
      ],
    );
  }
}
