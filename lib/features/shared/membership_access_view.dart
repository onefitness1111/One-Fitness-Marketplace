import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";

import "../../core/theme/app_colors.dart";
import "../../core/utils/membership_entries.dart";
import "../../core/widgets/widgets.dart";
import "../../data/models/membership_plan.dart";

/// The small PRIMARY tag on the membership that sessions come off.
class PrimaryTag extends StatelessWidget {
  const PrimaryTag({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.txt),
      ),
      child: Text(
        "PRIMARY",
        style: TextStyle(
          color: AppColors.txt,
          fontSize: 10,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}

/// "SESSIONS LEFT" and how many of this membership are left.
class SessionsLeftBlock extends StatelessWidget {
  const SessionsLeftBlock({super.key, required this.membership, this.showNote = true});

  final HeldMembership membership;

  /// The owner card explains when a session is used. The client's own
  /// card keeps the count without that extra line.
  final bool showNote;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                "SESSIONS LEFT",
                style: TextStyle(fontSize: 10, color: AppColors.mute, fontWeight: FontWeight.w700, letterSpacing: 0.8),
              ),
              const Spacer(),
              RollingNumber.formatted(
                sessionsLeftLine(membership),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ],
          ),
          if (showNote) ...[
            const SizedBox(height: 4),
            Text(
              sessionsUsedNote(membership),
              style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.35),
            ),
          ],
        ],
      ),
    );
  }
}

/// Other memberships, closed or open, under the primary card.
class OtherMembershipsFolder extends StatelessWidget {
  const OtherMembershipsFolder({
    super.key,
    required this.memberships,
    required this.open,
    required this.onToggle,
    required this.onOpen,
  });

  final List<HeldMembership> memberships;
  final bool open;
  final VoidCallback onToggle;
  final void Function(BuildContext row, HeldMembership membership) onOpen;

  @override
  Widget build(BuildContext context) {
    if (memberships.isEmpty) return const SizedBox.shrink();
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onToggle,
            child: Row(
              children: [
                Icon(LucideIcons.layers, size: 16, color: AppColors.mute),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    "Other memberships (${memberships.length})",
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                ),
                Icon(open ? LucideIcons.chevronUp : LucideIcons.chevronDown, size: 16, color: AppColors.mute),
              ],
            ),
          ),
          if (open)
            for (final membership in memberships) ...[
              const SizedBox(height: 10),
              Container(height: 1, color: AppColors.line),
              TactilePress.card(
                child: TapHighlight(
                  onTapFrom: (row) => onOpen(row, membership),
                  child: Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(membership.plan.name, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 2),
                            Text(
                              membershipWhenLine(membership.entry),
                              style: TextStyle(fontSize: 12, color: AppColors.mute),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      RollingNumber.formatted(sessionsLeftLine(membership), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                      const SizedBox(width: 4),
                      Icon(LucideIcons.chevronRight, size: 16, color: AppColors.mute),
                    ],
                  ),
                ),
                ),
              ),
            ],
        ],
      ),
    );
  }
}

class _DetailLine extends StatelessWidget {
  const _DetailLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        children: [
          Text(label, style: TextStyle(fontSize: 13, color: AppColors.mute)),
          const Spacer(),
          Text(value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

/// One other membership: its own sessions, and the actions staff already have.
class MembershipDetailsView extends StatelessWidget {
  const MembershipDetailsView({
    super.key,
    required this.membership,
    required this.onBack,
    this.onMakePrimary,
    this.onCancel,
    this.onKeep,
    this.busy = false,
  });

  final HeldMembership membership;
  final VoidCallback onBack;
  final VoidCallback? onMakePrimary;
  final VoidCallback? onCancel;
  final VoidCallback? onKeep;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final entry = membership.entry;
    final cents = entry.priceCents ?? membership.plan.priceCents;
    final price = "\$${(cents / 100).toStringAsFixed(2)}";
    final status = entry.cancelsAt != null
        ? "Ends ${membershipDateLabel(entry.cancelsAt!)}"
        : (entry.status == "active" ? "Active" : entry.status);
    final eyebrow = membership.plan.kind == PlanKind.package ? "PACKAGE" : "MEMBERSHIP";
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        BackBar(onBack: onBack, title: "Membership details"),
        const SizedBox(height: 12),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(LucideIcons.creditCard, size: 15, color: AppColors.mute),
                  const SizedBox(width: 6),
                  Text(
                    eyebrow,
                    style: TextStyle(fontSize: 10, color: AppColors.mute, fontWeight: FontWeight.w700, letterSpacing: 0.8),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(membership.plan.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              SessionsLeftBlock(membership: membership, showNote: false),
              const SizedBox(height: 8),
              Container(height: 1, color: AppColors.line),
              _DetailLine(label: entry.paymentIntentId != null || entry.paymentMethod == "cash" ? "Purchased" : "Started", value: membershipDateLabel(entry.startDate)),
              _DetailLine(label: "Price", value: price),
              _DetailLine(label: "Sessions used", value: "${membership.used}"),
              _DetailLine(label: "Status", value: status),
            ],
          ),
        ),
        if (onMakePrimary != null) ...[
          const SizedBox(height: 8),
          BtnGhost(
            full: true,
            onPressed: busy ? null : onMakePrimary,
            child: const Text("Make this the primary membership"),
          ),
        ],
        if (onKeep != null)
          TextButton(
            onPressed: busy ? null : onKeep,
            style: TextButton.styleFrom(foregroundColor: AppColors.gold),
            child: Text(busy ? "Working…" : "Changed your mind? Keep this membership", style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
        if (onCancel != null)
          SizedBox(
            width: double.infinity,
            child: TextButton.icon(
              onPressed: busy ? null : onCancel,
              style: TextButton.styleFrom(foregroundColor: AppColors.errorText, padding: const EdgeInsets.symmetric(vertical: 10)),
              icon: const Icon(LucideIcons.circleX, size: 14),
              label: Text(busy ? "Cancelling…" : "Cancel membership", style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            ),
          ),
      ],
    );
  }
}
