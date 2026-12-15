import "package:flutter/material.dart";

import "../../core/theme/app_colors.dart";
import "../../core/utils/booking_utils.dart";
import "../../core/widgets/tap_highlight.dart";

/// Checked In, Early Cancel, Late Cancel, and No Show, in one row.
///
/// The dashboard session card and the schedule session sheet both use this.
/// On a phone as narrow as 360pt the four labels share that row: equal
/// widths, a little less side padding, and a slightly smaller size. If a
/// label is still wider than its button, it scales down instead of wrapping,
/// clipping, or turning into an ellipsis. Each button stays at least 44pt
/// tall.
class AttendanceButtonRow extends StatelessWidget {
  const AttendanceButtonRow({
    super.key,
    required this.onTap,
    this.selected,
    this.disabled = const {},
  });

  /// The mark already on this booking, or null when nothing is marked.
  ///
  /// A marked button keeps the colored outline and the light fill. The
  /// caller still decides what a tap does, including clearing the mark.
  final String? selected;

  /// Status keys that stay visible but do not respond to a tap.
  final Set<String> disabled;

  /// The option that was tapped.
  final ValueChanged<AttendanceOption> onTap;

  /// Finder key for the button of an attendance status such as "no-show".
  static Key keyFor(String status) => ValueKey<String>("attendance-$status");

  static const double height = 44;
  static const double gap = 4;

  @override
  Widget build(BuildContext context) {
    final options = kAttendanceOptions;
    return Row(
      children: [
        for (var i = 0; i < options.length; i++) ...[
          if (i > 0) const SizedBox(width: gap),
          Expanded(
            child: _AttendanceChip(
              option: options[i],
              active: selected == options[i].key,
              locked: disabled.contains(options[i].key),
              onTap: () => onTap(options[i]),
            ),
          ),
        ],
      ],
    );
  }
}

class _AttendanceChip extends StatelessWidget {
  const _AttendanceChip({
    required this.option,
    required this.active,
    required this.locked,
    required this.onTap,
  });

  final AttendanceOption option;
  final bool active;
  final bool locked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = locked ? AppColors.mute : (active ? option.color : AppColors.mute);
    return TapHighlight(
      onTap: locked ? null : onTap,
      borderRadius: BorderRadius.circular(7),
      child: Container(
        key: AttendanceButtonRow.keyFor(option.key),
        height: AttendanceButtonRow.height,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: !locked && active
              ? option.color.withValues(alpha: 0.13)
              : Colors.transparent,
          border: Border.all(color: !locked && active ? option.color : AppColors.line),
          borderRadius: BorderRadius.circular(7),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.center,
          child: Text(
            option.label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.visible,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ),
      ),
    );
  }
}
