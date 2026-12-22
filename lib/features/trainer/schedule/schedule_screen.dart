import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/navigation/local_back_stack.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/utils/domain_labels.dart";
import "../../../data/models/blocked_time.dart";
import "../../../data/providers/platform_settings_provider.dart";
import "../../../core/utils/booking_utils.dart";
import "../../../core/utils/schedule_day_fill.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/booking.dart";
import "../../../data/models/trainer.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/trainer_providers.dart";
import "../shell/trainer_shell_state.dart";
import "add_manual_booking_sheet.dart";
import "create_session_sheet.dart";
import "day_view.dart";
import "month_calendar.dart";

/// Mirrors ScheduleTab.jsx — a single screen switching between a month grid
/// and a drilled-in day view.
/// The day a notification should open on the schedule. Cleared once shown.
class PendingScheduleDate extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? date) => state = date;
}

final pendingScheduleDateProvider = NotifierProvider<PendingScheduleDate, String?>(PendingScheduleDate.new);

class ScheduleScreen extends ConsumerStatefulWidget {
  const ScheduleScreen({super.key});

  @override
  ConsumerState<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends ConsumerState<ScheduleScreen> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month, 1);
  String? _selectedDate;
  MorphOrigin? _origin;

  void _openClient(String clientId) {
    ref.read(trainerModeProvider.notifier).openClient(clientId);
  }

  // Tapping a date always opens the day view listing every session on it,
  // each as a tappable tile into its detail sheet. It used to jump straight
  // to the detail sheet when the day held a single session, which skipped
  // the day's overview and left no way to see the day as a whole.
  void _handleSelectDay(String date, Map<String, List<Booking>> bookingsByDate) {
    setState(() => _selectedDate = date);
  }

  @override
  Widget build(BuildContext context) {
    final focus = ref.watch(pendingScheduleDateProvider);
    if (focus != null && focus != _selectedDate) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _selectedDate = focus);
        if (ref.read(pendingScheduleDateProvider) == focus) {
          ref.read(pendingScheduleDateProvider.notifier).set(null);
        }
      });
    }
    final trainerAuth = ref.watch(trainerAuthProvider);
    final isOwner = trainerAuth == "owner";
    final bookings = ref.watch(allBookingsProvider).where((b) => isOwner || b.trainerId == trainerAuth).toList();
    final relevantTrainers = ref.watch(trainersProvider).where((t) => isOwner || t.id == trainerAuth).toList();
    final blocked = ref.watch(blockedTimesProvider).where((b) => isOwner || b.trainerId == trainerAuth).toList();
    final cap = ref.watch(platformSettingsProvider).semiPrivateCap;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Coaches and the owner both reach Calendar Sync from here (U13).
        Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
            child: Material(
              color: AppColors.card,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: AppColors.line),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => ref.read(trainerModeProvider.notifier).go("calendarsync"),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Row(
                    children: [
                      Icon(LucideIcons.calendar, size: 16, color: AppColors.txt),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text("Calendar Sync", style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.txt)),
                      ),
                      Icon(LucideIcons.chevronRight, size: 16, color: AppColors.mute),
                    ],
                  ),
                ),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
          child: Row(
            children: [
              // Create = publish a bookable session for a coach (no client
              // yet). Book = put a specific client into a session.
              if (isOwner) ...[
                Expanded(
                  child: Builder(
                    builder: (button) => BtnGhost(
                    full: true,
                    onPressed: () => showCreateSessionSheet(button, ref, initialDate: _selectedDate ?? isoToday()),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [Icon(LucideIcons.plus, size: 15), SizedBox(width: 6), Text("Create session")],
                    ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Builder(
                  builder: (button) => BtnGold(
                  full: true,
                  onPressed: () => showAddManualBookingSheet(button, ref, initialDate: _selectedDate ?? isoToday()),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [Icon(LucideIcons.plus, size: 15, color: AppColors.onGold), SizedBox(width: 6), Text("Book session")],
                  ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: LocalBackScope(
            isOpen: _selectedDate != null,
            onBack: () => setState(() {
              _selectedDate = null;
              _origin = null;
            }),
            child: FluidDetailSwitch(
              origin: _origin,
              token: _selectedDate,
              detail: _selectedDate == null
                  ? null
                  : CrispEntrance(
                      child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
                        child: TextButton.icon(
                          onPressed: () => setState(() {
                            _selectedDate = null;
                            _origin = null;
                          }),
                          icon: Icon(LucideIcons.chevronLeft, size: 15, color: AppColors.mute),
                          label: Text("Month", style: TextStyle(color: AppColors.mute, fontSize: 12)),
                          style: TextButton.styleFrom(padding: EdgeInsets.zero, alignment: Alignment.centerLeft),
                        ),
                      ),
                      Expanded(
                        child: DayView(
                          date: _selectedDate!,
                          onOpenClient: _openClient,
                          onPickDate: (d) => setState(() => _selectedDate = d),
                        ),
                      ),
                    ],
                  ),
                    ),
              child: SingleChildScrollView(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        MonthCalendar(
                          month: _month,
                          slotsByDate: _slotsByDate(bookings, relevantTrainers),
                          blockedDates: blocked.map((b) => b.date).toSet(),
                          availableDates: const {},
                          dayFills: _dayFills(relevantTrainers, bookings, blocked, cap),
                          onSelectDay: (d) => _handleSelectDay(d, _bookingsByDate(bookings)),
                          onSelectDayFrom: (cell, d) {
                            _origin = MorphOrigin.capture(cell, radius: BorderRadius.circular(9));
                            _handleSelectDay(d, _bookingsByDate(bookings));
                          },
                          onChangeMonth: (dir) => setState(() => _month = DateTime(_month.year, _month.month + dir, 1)),
                        ),
                        if (isOwner) ...[
                          const SizedBox(height: 14),
                          _AdvancedSettings(
                            onCreateAtLocation: (button, location) => showCreateSessionSheet(
                              button,
                              ref,
                              initialDate: _selectedDate ?? isoToday(),
                              initialLocationName: location,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
            ),
          ),
        ),
      ],
    );
  }

  Map<String, List<Booking>> _bookingsByDate(List<Booking> bookings) {
    final map = <String, List<Booking>>{};
    for (final b in bookings) {
      (map[b.date] ??= []).add(b);
    }
    return map;
  }

  Map<String, ScheduleDayFill> _dayFills(
    List<Trainer> trainers,
    List<Booking> bookings,
    List<BlockedTime> blocked,
    int semiPrivateCap,
  ) {
    final out = <String, ScheduleDayFill>{};
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    for (var d = 1; d <= daysInMonth; d++) {
      final date = isoDate(DateTime(_month.year, _month.month, d));
      final fill = scheduleDayFill(
        trainers: trainers,
        bookings: bookings,
        blocked: blocked,
        date: date,
        semiPrivateCap: semiPrivateCap,
      );
      if (fill != null) out[date] = fill;
    }
    return out;
  }

  /// Times to print under each calendar date: booked sessions plus any
  /// created-but-unbooked ones, so a session the owner just published shows
  /// on the month view before anyone books it.
  Map<String, List<int>> _slotsByDate(List<Booking> bookings, List<Trainer> trainers) {
    final byDate = _bookingsByDate(bookings);
    final out = <String, Set<int>>{
      for (final entry in byDate.entries) entry.key: entry.value.map((b) => b.slot).toSet(),
    };
    for (final t in trainers) {
      for (final block in t.offeredAvailability) {
        block.dates.forEach((date, slots) => out.putIfAbsent(date, () => {}).addAll(slots));
      }
    }
    return {for (final e in out.entries) e.key: (e.value.toList()..sort())};
  }
}

/// Owner-only "Advanced settings" under the month view: which location the
/// gym is scheduling for, and how many clients each session type takes. The
/// lists themselves are managed in Customize Platform (Location / Services);
/// this is where sessions are actually created for a location.
class _AdvancedSettings extends ConsumerStatefulWidget {
  const _AdvancedSettings({required this.onCreateAtLocation});

  /// Opens Create session with this location pre-picked.
  final void Function(BuildContext button, String? location) onCreateAtLocation;

  @override
  ConsumerState<_AdvancedSettings> createState() => _AdvancedSettingsState();
}

class _AdvancedSettingsState extends ConsumerState<_AdvancedSettings> {
  bool _open = false;
  String? _location;

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(platformSettingsProvider);
    final locations = settings.allLocations;
    final selected = _location ?? (locations.isEmpty ? null : locations.first.name);
    final current = locations.where((l) => l.name == selected).firstOrNull;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TapHighlight(
            onTap: () => setState(() => _open = !_open),
            child: Row(
              children: [
                Icon(LucideIcons.settings2, size: 16, color: AppColors.gold),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text("Advanced settings", style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                ),
                Icon(_open ? LucideIcons.chevronUp : LucideIcons.chevronDown, size: 16, color: AppColors.mute),
              ],
            ),
          ),
          if (_open) ...[
            const SizedBox(height: 12),
            Text("LOCATION", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1)),
            const SizedBox(height: 6),
            if (locations.isEmpty)
              const HintBox(text: "No location set yet — add one under Customize Platform → Location.")
            else ...[
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final l in locations)
                    TapHighlight(
                      onTap: () => setState(() => _location = l.name),
                      borderRadius: BorderRadius.circular(7),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          color: l.name == selected ? AppColors.gold : AppColors.bg,
                          border: Border.all(color: l.name == selected ? AppColors.gold : AppColors.line),
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Text(
                          l.name,
                          style: TextStyle(fontSize: 12, color: l.name == selected ? AppColors.onGold : AppColors.txt),
                        ),
                      ),
                    ),
                ],
              ),
              if ((current?.address ?? "").isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(current!.address, style: TextStyle(fontSize: 11, color: AppColors.mute)),
                ),
              if ((current?.hint ?? "").isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(current!.hint, style: TextStyle(fontSize: 11, color: AppColors.mute)),
                ),
              const SizedBox(height: 10),
              Builder(
                builder: (button) => BtnGhost(
                full: true,
                onPressed: () => widget.onCreateAtLocation(button, selected),
                child: Text("Create session at ${selected ?? "this location"}", style: const TextStyle(fontSize: 12)),
                ),
              ),
              const SizedBox(height: 12),
              Text("CLASS SIZE", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1)),
              const SizedBox(height: 6),
              for (final t in settings.activeSessionTypes)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: [
                      Expanded(child: Text(sessionTypeLabel(t), style: const TextStyle(fontSize: 12))),
                      Text(
                        "${capFor(t, semiPrivateCap: settings.semiPrivateCap)} client${capFor(t, semiPrivateCap: settings.semiPrivateCap) == 1 ? "" : "s"}",
                        style: TextStyle(fontSize: 12, color: AppColors.gold, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 4),
              Text(
                "Locations, session types and class sizes are set in Customize Platform (Location and Services).",
                style: TextStyle(fontSize: 11, color: AppColors.mute, height: 1.4),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
