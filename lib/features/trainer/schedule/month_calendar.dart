import "../../../core/widgets/tap_highlight.dart";
import "../../../core/motion/tactile_press.dart";
import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/utils/schedule_day_fill.dart";
import "../../../core/widgets/schedule_day_dot.dart";

const _monthNames = [
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December",
];
const _dowLabels = ["S", "M", "T", "W", "T", "F", "S"];

/// Open days use the gray accent, the same highlight as the rest of the app.
/// Today keeps a solid border so an open day and today don't look identical.

/// Mirrors MonthCalendar.jsx's month grid, extended with a per-day session
/// time readout — a coach can see when their day's sessions start without
/// having to tap in, and tapping still opens (see ScheduleScreen) straight
/// to that session's detail sheet when the day only has one.
class MonthCalendar extends StatelessWidget {
  const MonthCalendar({
    super.key,
    required this.month,
    required this.slotsByDate,
    required this.blockedDates,
    this.availableDates = const {},
    this.dayFills = const {},
    required this.onSelectDay,
    this.onSelectDayFrom,
    required this.onChangeMonth,
  });

  final DateTime month;

  /// Distinct, sorted start-minute slots booked on each date — used purely
  /// for the compact time readout under the date number. Tap-target
  /// decisions (open detail directly vs. drill into the day) live in
  /// ScheduleScreen, which has the real Booking objects.
  final Map<String, List<int>> slotsByDate;
  final Set<String> blockedDates;

  /// Future days the coach is working — tinted with the gray accent. Computed by
  /// ScheduleScreen; empty for the owner, whose calendar covers every coach.
  final Set<String> availableDates;

  /// Open, booked, or full. When this is set, it replaces the old gold wash
  /// that painted every working day the same color.
  final Map<String, ScheduleDayFill> dayFills;
  final ValueChanged<String> onSelectDay;
  final void Function(BuildContext cell, String date)? onSelectDayFrom;
  final void Function(int direction) onChangeMonth;

  @override
  Widget build(BuildContext context) {
    final firstWeekday = DateTime(month.year, month.month, 1).weekday % 7; // 0=Sun
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final today = isoToday();
    final cells = <Widget>[];
    for (var i = 0; i < firstWeekday; i++) {
      cells.add(const SizedBox());
    }
    for (var d = 1; d <= daysInMonth; d++) {
      final date = isoDate(DateTime(month.year, month.month, d));
      final slots = slotsByDate[date] ?? const <int>[];
      final blocked = blockedDates.contains(date);
      final isToday = date == today;
      final available = dayFills.isEmpty && availableDates.contains(date);
      final fill = dayFills[date];
      // Four times fit the cell at this aspect ratio; beyond that a "+N"
      // says there's more without the cell growing into the next row.
      final shown = slots.take(4).toList();
      final overflow = slots.length - shown.length;
      cells.add(TactilePress.card(
        child: TapHighlight(
        onTap: onSelectDayFrom == null ? () => onSelectDay(date) : null,
        onTapFrom: onSelectDayFrom == null ? null : (cell) => onSelectDayFrom!(cell, date),
        borderRadius: BorderRadius.circular(9),
        scaleOnPress: false,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            color: available ? AppColors.gold.withValues(alpha: 0.16) : null,
            border: isToday
                ? Border.all(color: AppColors.gold, width: 2)
                : available
                    ? Border.all(color: AppColors.gold.withValues(alpha: 0.55))
                    : null,
          ),
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Stack(
            alignment: Alignment.topCenter,
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text("$d", style: TextStyle(fontSize: 13, fontWeight: isToday || available || fill != null ? FontWeight.w800 : FontWeight.w500, color: isToday || available ? AppColors.gold : AppColors.txt)),
                  const SizedBox(height: 2),
                  ScheduleDayDot(fill: fill),
                  const SizedBox(height: 2),
                  for (final s in shown)
                    Text(fmtSlotCompactAmPm(s), style: TextStyle(fontSize: 8, fontWeight: FontWeight.w700, color: AppColors.gold), maxLines: 1, overflow: TextOverflow.ellipsis),
                  if (overflow > 0) Text("+$overflow", style: TextStyle(fontSize: 9, color: AppColors.mute)),
                ],
              ),
              if (blocked) Positioned(top: 0, right: 2, child: Icon(LucideIcons.lock, size: 8, color: AppColors.mute)),
            ],
          ),
        ),
        ),
      ));
    }

    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            IconButton(onPressed: () => onChangeMonth(-1), icon: Icon(LucideIcons.chevronLeft, size: 18, color: AppColors.mute)),
            Text("${_monthNames[month.month - 1]} ${month.year}", style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
            IconButton(onPressed: () => onChangeMonth(1), icon: Icon(LucideIcons.chevronRight, size: 18, color: AppColors.mute)),
          ],
        ),
        Row(children: _dowLabels.map((l) => Expanded(child: Center(child: Text(l, style: TextStyle(fontSize: 11, color: AppColors.mute))))).toList()),
        const SizedBox(height: 4),
        GridView.count(
          crossAxisCount: 7,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 4,
          crossAxisSpacing: 4,
          // Taller cells than the two-line original so four time lines
          // sit under the date number without clipping.
          childAspectRatio: 0.55,
          children: cells,
        ),
        if (dayFills.isNotEmpty) const ScheduleDayLegend(),
      ],
    );
  }
}
