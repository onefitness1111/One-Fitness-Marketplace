import "package:flutter/material.dart";

import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/session_low.dart";
import "../../../data/models/booking.dart";
import "../../../data/models/client_info.dart";
import "../../../data/models/membership_plan.dart";
import "../../../core/utils/membership_utils.dart";

/// "Used up, ends December 13, 2026 at 3:45 PM" while a package is in its
/// last 48 hours. Hidden once the end is cancelled or the plan has ended.
class PackageEndNote extends StatelessWidget {
  const PackageEndNote({super.key, required this.clientId, required this.planId});

  final String clientId;
  final String planId;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String?>(
      future: SupabaseService.packageEndLabel(clientId, planId),
      builder: (context, snap) {
        final when = snap.data;
        if (when == null || when.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(
            usedUpEndsLine(when),
            style: TextStyle(fontSize: 11, color: AppColors.gold, fontWeight: FontWeight.w700),
          ),
        );
      },
    );
  }
}

/// "0 left, refills December 15, 2026." Memberships are not ended at 0.
class MembershipZeroNote extends StatelessWidget {
  const MembershipZeroNote({
    super.key,
    required this.info,
    required this.plan,
    required this.bookings,
  });

  final ClientInfo info;
  final MembershipPlan plan;
  final List<Booking> bookings;

  @override
  Widget build(BuildContext context) {
    if (plan.kind != PlanKind.membership) return const SizedBox.shrink();
    if (!sessionCountIsCapped(info, plan)) return const SizedBox.shrink();
    if (sessionsRemainingBalance(info, plan, bookings) > 0) return const SizedBox.shrink();
    String? start;
    for (final e in info.plans) {
      if (e.planId == plan.id && e.status == "active") {
        start = e.startDate;
        break;
      }
    }
    final when = nextRefillLabel(DateTime.now(), anchorDay: info.billingAnchorDay, startDate: start);
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Text(
        membershipZeroLine(when),
        style: TextStyle(fontSize: 11, color: AppColors.gold, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// "Last changed by Alex on December 11, 2026 at 3:45 PM." Owner only.
class LastSessionChangeNote extends StatelessWidget {
  const LastSessionChangeNote({super.key, required this.clientId, required this.planId});

  final String clientId;
  final String planId;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<({String name, String when})?>(
      future: SupabaseService.latestSessionChange(clientId, planId),
      builder: (context, snap) {
        final row = snap.data;
        if (row == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            "Last changed by ${row.name} on ${row.when}.",
            style: TextStyle(fontSize: 11, color: AppColors.mute, height: 1.35),
          ),
        );
      },
    );
  }
}
