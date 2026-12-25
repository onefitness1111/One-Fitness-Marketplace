import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/session/login_prompts.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/booking_utils.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/booking.dart";
import "../../../data/models/client_info.dart";
import "../../../data/models/client_record.dart";

/// Mirrors ClientDashboard.jsx `WorkoutCalendar` — a collapsible month grid
/// with dots marking done/missed/upcoming days, tapping a day routes out via
/// [onPickDate].
class WorkoutCalendar extends StatefulWidget {
  const WorkoutCalendar({
    super.key,
    required this.client,
    required this.info,
    required this.bookings,
    required this.onPickDate,
  });

  final ClientRecord client;
  final ClientInfo info;
  final List<Booking> bookings;
  final ValueChanged<String> onPickDate;

  @override
  State<WorkoutCalendar> createState() => _WorkoutCalendarState();
}

class _WorkoutCalendarState extends State<WorkoutCalendar> {
  bool _open = true;
  late DateTime _view = DateTime(DateTime.now().year, DateTime.now().month, 1);

  String _iso(int day) => isoDate(DateTime(_view.year, _view.month, day));

  CalendarDayStatus? _statusFor(int day) =>
      calendarDayStatus(widget.client, widget.info, widget.bookings, _iso(day));

  Color _dotColor(CalendarDayStatus s) => switch (s) {
    CalendarDayStatus.done => AppColors.txt,
    CalendarDayStatus.missed => AppColors.statusYellow,
    CalendarDayStatus.upcoming => AppColors.goldDim,
  };

  void _shift(int n) =>
      setState(() => _view = DateTime(_view.year, _view.month + n, 1));

  @override
  Widget build(BuildContext context) {
    final daysInMonth = DateTime(_view.year, _view.month + 1, 0).day;
    final startDay = _view.weekday % 7; // Sunday-first, matching JS getDay()
    final monthName = "${_monthNames[_view.month - 1]} ${_view.year}";
    final todayStr = isoToday();

    final counts = {
      CalendarDayStatus.done: 0,
      CalendarDayStatus.missed: 0,
      CalendarDayStatus.upcoming: 0,
    };
    for (var d = 1; d <= daysInMonth; d++) {
      final s = _statusFor(d);
      if (s != null) counts[s] = counts[s]! + 1;
    }

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TapHighlight(
            onTap: () => setState(() => _open = !_open),
            child: Row(
              children: [
                Icon(
                  LucideIcons.calendar,
                  size: 16,
                  color: AppColors.statusYellow,
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    "Workout Calendar",
                    maxLines: 2,
                    softWrap: true,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                ),
                if (!_open) ...[
                  _CountBadge(
                    color: AppColors.txt,
                    value: counts[CalendarDayStatus.done]!,
                  ),
                  const SizedBox(width: 10),
                  _CountBadge(
                    color: AppColors.statusYellow,
                    value: counts[CalendarDayStatus.missed]!,
                  ),
                  const SizedBox(width: 10),
                  _CountBadge(
                    color: AppColors.goldDim,
                    value: counts[CalendarDayStatus.upcoming]!,
                  ),
                  const SizedBox(width: 10),
                ],
                Icon(
                  _open ? LucideIcons.chevronUp : LucideIcons.chevronDown,
                  size: 18,
                  color: AppColors.mute,
                ),
              ],
            ),
          ),
          SmoothCollapse(
            visible: _open,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 14),
                Row(
                  children: [
                    IconButton(
                      onPressed: gateLoginTap(() => _shift(-1)),
                      icon: Icon(
                        LucideIcons.chevronLeft,
                        size: 18,
                        color: AppColors.mute,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                    Expanded(
                      child: Text(
                        monthName,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: gateLoginTap(() => _shift(1)),
                      icon: Icon(
                        LucideIcons.chevronRight,
                        size: 18,
                        color: AppColors.mute,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
                GridView.count(
                  crossAxisCount: 7,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  children: const ["S", "M", "T", "W", "T", "F", "S"]
                      .map(
                        (d) => Center(
                          child: Text(
                            d,
                            style: TextStyle(
                              fontSize: 10,
                              color: AppColors.mute,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      )
                      .toList(),
                ),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 7,
                  ),
                  itemCount: startDay + daysInMonth,
                  itemBuilder: (context, i) {
                    final day = i - startDay + 1;
                    if (day < 1) return const SizedBox.shrink();
                    final status = _statusFor(day);
                    final dateStr = _iso(day);
                    final isToday = dateStr == todayStr;
                    return TapHighlight(
                      onTapFrom: (cell) => armMorph(
                        cell,
                        () => widget.onPickDate(dateStr),
                        radius: BorderRadius.circular(12),
                      ),
                      child: Container(
                        margin: const EdgeInsets.all(1),
                        decoration: BoxDecoration(
                          color: isToday
                              ? AppColors.selectedOverlay
                              : Colors.transparent,
                          border: isToday
                              ? Border.all(
                                  color: AppColors.statusYellow.withValues(
                                    alpha: 0.7,
                                  ),
                                )
                              : null,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              "$day",
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.txt,
                                fontWeight: isToday
                                    ? FontWeight.w700
                                    : FontWeight.normal,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Container(
                              width: 5,
                              height: 5,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: status != null
                                    ? _dotColor(status)
                                    : Colors.transparent,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 14,
                  runSpacing: 6,
                  children: [
                    _Legend(color: AppColors.txt, label: "Completed"),
                    _Legend(color: AppColors.statusYellow, label: "Missed"),
                    _Legend(color: AppColors.goldDim, label: "Upcoming"),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

const _monthNames = [
  "January",
  "February",
  "March",
  "April",
  "May",
  "June",
  "July",
  "August",
  "September",
  "October",
  "November",
  "December",
];

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.color, required this.value});
  final Color color;
  final int value;

  @override
  Widget build(BuildContext context) {
    return Text(
      "$value",
      style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(fontSize: 10, color: AppColors.mute)),
      ],
    );
  }
}
