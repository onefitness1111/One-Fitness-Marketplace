import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";

import "../../../core/motion/motion.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/attention_utils.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/client_info.dart";

/// One Needs Attention bucket on the coach and owner dashboard.
///
/// The header shows the group's label, the client count, and a chevron.
/// It starts collapsed. Tapping the header opens that group only; a second
/// tap closes it. The list and the chevron animate. The open/closed choice
/// lives on this widget, so it lasts for the current visit and starts
/// closed again the next time the screen is created. It is not stored.
class AttentionGroupSection extends StatefulWidget {
  const AttentionGroupSection({
    super.key,
    required this.label,
    required this.items,
    required this.roster,
    required this.onOpen,
  });

  final String label;
  final List<AttentionItem> items;
  final List<ClientInfo> roster;

  /// Opens the client, or the day of an unlogged session. Same action the
  /// row used when the list was always expanded.
  final void Function(AttentionItem item, ClientInfo client) onOpen;

  /// "NO WORKOUT PROGRAM (3)" — the existing header, plus the count.
  static String header(String label, int count) =>
      "${label.toUpperCase()} ($count)";

  @override
  State<AttentionGroupSection> createState() => _AttentionGroupSectionState();
}

class _AttentionGroupSectionState extends State<AttentionGroupSection> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final count = widget.items.length;
    final reduce = reduceMotionOf(context);
    final duration = reduce ? const Duration(milliseconds: 80) : motionExpand;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            button: true,
            expanded: _open,
            child: TapHighlight(
              key: Key("attention-header-${widget.label}"),
              onTap: () => setState(() => _open = !_open),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        AttentionGroupSection.header(widget.label, count),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: AppColors.warning,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                    AnimatedRotation(
                      turns: _open ? 0.5 : 0,
                      duration: duration,
                      curve: Curves.easeOut,
                      child: Icon(
                        LucideIcons.chevronDown,
                        size: 16,
                        color: AppColors.mute,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: duration,
            curve: Curves.easeOut,
            alignment: Alignment.topCenter,
            clipBehavior: Clip.hardEdge,
            child: _open
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 6),
                      for (final item in widget.items) _row(item),
                    ],
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  Widget _row(AttentionItem item) {
    final matches = widget.roster.where((c) => c.id == item.clientId);
    if (matches.isEmpty) return const SizedBox.shrink();
    final client = matches.first;
    return AppCard(
      onTapFrom: (card) => armMorph(card, () => widget.onOpen(item, client), radius: AppCard.radius),
      child: Row(
        children: [
          Avatar(src: client.photo, name: client.name, size: 30),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  client.name,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (item.bookingId != null)
                  Text(
                    "${dayLabel(item.date!)}${item.date == isoToday() ? ' · Today' : ''} · ${fmtSlot(item.slot!)}",
                    style: TextStyle(fontSize: 12, color: AppColors.mute),
                  ),
              ],
            ),
          ),
          Icon(LucideIcons.chevronRight, size: 15, color: AppColors.mute),
        ],
      ),
    );
  }
}
