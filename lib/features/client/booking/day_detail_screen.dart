import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/calendar/device_calendar_sync.dart";
import "../../../core/programs/program_edit.dart";
import "../../../core/navigation/local_back_stack.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/utils/late_fee_notice.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/booking_utils.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/utils/domain_labels.dart";
import "../../../core/utils/pr_increases.dart";
import "../../../core/utils/session_share.dart";
import "../log_progress/pr_share_card.dart";
import "../log_progress/session_share_card.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/booking.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/platform_settings_provider.dart";
import "../../../data/providers/trainer_providers.dart";
import "booking_cancel_screen.dart";

/// Mirrors DayDetail.jsx — what a tapped Workout Calendar date "is": either
/// the logged workout that happened that day, the booking scheduled for it
/// (with Reschedule/Cancel for a not-yet-past one), or nothing at all.
/// Reached only for a date that has a dot (see calendarDayStatus) — anywhere
/// else routes straight into the booking flow instead (see client_shell.dart
/// pickCalendarDate).
class DayDetailScreen extends ConsumerStatefulWidget {
  const DayDetailScreen({
    super.key,
    required this.date,
    required this.onBack,
    required this.onReschedule,
    required this.onGoPlans,
  });

  final String date;
  final VoidCallback onBack;
  final ValueChanged<Booking> onReschedule;
  final VoidCallback onGoPlans;

  @override
  ConsumerState<DayDetailScreen> createState() => _DayDetailScreenState();
}

class _DayDetailScreenState extends ConsumerState<DayDetailScreen> {
  Booking? _cancelTarget;
  bool _busy = false;
  String? _error;

  Future<void> _confirmCancel() async {
    if (_busy) return;
    final b = _cancelTarget!;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Fee first: it is worked out from the booking, which is deleted next.
      // Always asked: the server decides early vs late and sends the right email.
      final feeRes = await takeLateCancelFee(b.id);
      await SupabaseService.deleteBooking(b.id, archive: true);
      ref.read(clientBookingsProvider.notifier).cancelBooking(b.id);
      // Also the gym-wide list the booking slots read, so the cancelled
      // session stops showing as booked.
      ref.read(allBookingsProvider.notifier).cancelBooking(b.id);
      pokeDeviceCalendar(ref);
      // A client cancelling their own booking can only ever be "free" or
      // "late" — a no-show is by definition something the client never
      // reported, so self-cancel never produces one (see cancelWindow).
      final notice = lateFeeNotice(feeRes);
      if (notice != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(notice), duration: const Duration(seconds: 8)));
      }
      widget.onBack();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = "Couldn't cancel that session — check your connection and try again.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final trainers = ref.watch(trainersProvider);
    final settings = ref.watch(platformSettingsProvider);
    bool canRescheduleNow(Booking b) => canReschedule(
          b,
          blockRescheduleInWindow: settings.blockRescheduleInWindow,
          lateCancellationHours: settings.lateCancellationHours,
          noShowCancelHours: settings.noShowCancelHours,
        );

    if (_cancelTarget != null) {
      return LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _cancelTarget = null),
        child: Column(
          children: [
            Expanded(
              child: BookingCancelScreen(
                booking: _cancelTarget!,
                trainers: trainers,
                onBack: () => setState(() => _cancelTarget = null),
                onConfirmCancel: _confirmCancel,
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                child: Text(_error!, style: TextStyle(color: AppColors.errorText, fontSize: 12)),
              ),
          ],
        ),
      );
    }

    final client = ref.watch(clientRecordProvider);
    final info = ref.watch(clientInfoProvider);
    final bookings = ref.watch(clientBookingsProvider);
    final isPast = widget.date.compareTo(isoToday()) < 0;

    final logs = client.workoutLogs.where((l) => l.date == widget.date).toList();
    final log = logs.isNotEmpty ? logs.first : null;
    final dayBookings = bookings.where((b) => b.clientId == info.id && b.date == widget.date).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextButton.icon(
            onPressed: widget.onBack,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.mute,
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: const Icon(LucideIcons.chevronLeft, size: 15),
            label: const Text("Dashboard", style: TextStyle(fontSize: 13)),
          ),
          const SizedBox(height: 10),
          Text(dayLabel(widget.date), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 16),
          if (log != null) ...[
            const SectionLabel("Your workout that day"),
            if (log.dayTitle.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 8),
                child: Text(log.dayTitle, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              ),
            AppCard(
              child: Column(
                children: log.exercises.map((ex) {
                  final doneSets = ex.sets.where((s) => s.completed).toList();
                  final summary = doneSets.isEmpty
                      ? "logged"
                      : doneSets.map((s) => "${s.completedReps ?? 0}×${s.completedWeight != null ? "${s.completedWeight} lb" : "BW"}").join(", ");
                  return Container(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (doneSets.isNotEmpty) ...[
                              Icon(LucideIcons.check, size: 13, color: AppColors.gold),
                              const SizedBox(width: 6),
                            ],
                            Text(ex.name, style: const TextStyle(fontSize: 13)),
                          ],
                        ),
                        Text(summary, style: TextStyle(fontSize: 12, color: AppColors.mute)),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 10),
            SessionShareButton(log: log, padded: false),
            PrShareBanner(
              lifts: visibleCoachPrs(log, client.workoutLogs),
              clientFirstName: shareFirstName(info.name),
            ),
            if (log.coachComment != null && log.coachComment!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.gold.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.goldDim),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text("COACH'S NOTE", style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.gold, letterSpacing: 0.5)),
                      const SizedBox(height: 4),
                      Text(log.coachComment!, style: const TextStyle(fontSize: 13)),
                    ],
                  ),
                ),
              ),
          ] else if (dayBookings.isNotEmpty) ...[
            ...dayBookings.map((b) {
              final matches = trainers.where((t) => t.id == b.trainerId);
              final trainer = matches.isNotEmpty ? matches.first : null;
              return AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(LucideIcons.calendarCheck, size: 17, color: AppColors.gold),
                        const SizedBox(width: 10),
                        Text(fmtSlot(b.slot), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      disciplineCoachLine(b.discipline, trainer?.displayTitle ?? "your coach"),
                      style: TextStyle(fontSize: 13, color: AppColors.mute),
                    ),
                    if (b.locationName != null) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(LucideIcons.mapPin, size: 12, color: AppColors.gold),
                          const SizedBox(width: 4),
                          Text(b.locationName!, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.gold)),
                        ],
                      ),
                    ],
                    if (isPast) ...[
                      const SizedBox(height: 12),
                      Text(
                        "This session wasn't logged.",
                        style: TextStyle(fontSize: 12, color: AppColors.mute, fontStyle: FontStyle.italic),
                      ),
                    ] else ...[
                      TapHighlight(
                        onTap: widget.onGoPlans,
                        child: Container(
                          margin: const EdgeInsets.only(top: 14),
                          padding: const EdgeInsets.only(top: 12),
                          decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      "YOUR ASSIGNED WORKOUT",
                                      style: TextStyle(fontSize: 11, color: AppColors.gold, fontWeight: FontWeight.w700, letterSpacing: 1),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      assignedWorkoutBookingLine(
                                        programs: client.savedPrograms,
                                        liveDays: client.programDays,
                                      ),
                                      style: TextStyle(fontSize: 13, color: AppColors.txt),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(LucideIcons.chevronRight, size: 16, color: AppColors.mute),
                            ],
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 14),
                        child: Row(
                          children: [
                            if (canRescheduleNow(b))
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () => widget.onReschedule(b),
                                  style: OutlinedButton.styleFrom(
                                    backgroundColor: AppColors.gold.withValues(alpha: 0.12),
                                    side: BorderSide(color: AppColors.goldDim),
                                    foregroundColor: AppColors.gold,
                                    padding: const EdgeInsets.symmetric(vertical: 9),
                                  ),
                                  child: const Text("Reschedule", style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                                ),
                              ),
                            if (canRescheduleNow(b)) const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () => setState(() => _cancelTarget = b),
                                style: OutlinedButton.styleFrom(
                                  side: BorderSide(color: AppColors.line),
                                  foregroundColor: AppColors.errorText,
                                  padding: const EdgeInsets.symmetric(vertical: 9),
                                ),
                                child: const Text("Cancel", style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              );
            }),
          ] else
            const HintBox(text: "Nothing booked or logged this day."),
        ],
      ),
    );
  }
}
