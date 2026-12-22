import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/booking.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/platform_settings_provider.dart";
import "../../../data/providers/trainer_providers.dart";
import "session_drag.dart";
import "session_move.dart";

/// Lets a coach or owner move one booked client to another session, or to a
/// custom date and start time. Only that client moves.
Future<void> showClientMoveSheet(
  BuildContext context,
  WidgetRef ref, {
  required Booking booking,
  required String clientName,
}) {
  return showFluidSheet(
    context: context,
    background: AppColors.card,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: _ClientMoveBody(booking: booking, clientName: clientName),
    ),
  );
}

class _ClientMoveBody extends ConsumerStatefulWidget {
  const _ClientMoveBody({required this.booking, required this.clientName});

  final Booking booking;
  final String clientName;

  @override
  ConsumerState<_ClientMoveBody> createState() => _ClientMoveBodyState();
}

class _ClientMoveBodyState extends ConsumerState<_ClientMoveBody> {
  late String _customDate = widget.booking.date;
  late int _customSlot = widget.booking.slot;
  bool _busy = false;
  String? _warning;

  List<String> get _weekDates {
    final start = DateTime.parse(isoToday());
    return [for (var i = 0; i < 14; i++) isoDate(start.add(Duration(days: i)))];
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final first = DateTime(now.year, now.month, now.day);
    final initial = DateTime.parse(_customDate);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(first) ? first : initial,
      firstDate: first,
      lastDate: DateTime(now.year + 2),
    );
    if (picked == null) return;
    setState(() {
      _customDate = isoDate(picked);
      _warning = null;
    });
  }

  Future<void> _moveTo(StaffSessionSlot target) async {
    if (_busy) return;
    setState(() => _busy = true);
    final trainers = ref.read(trainersProvider).where((t) => t.id == target.trainerId);
    final trainerName = trainers.isEmpty ? "Coach" : trainers.first.displayTitle;
    await performClientMove(
      context,
      ref,
      drag: ClientDragData(booking: widget.booking, clientName: widget.clientName),
      toTrainerId: target.trainerId,
      toTrainerName: trainerName,
      toDate: target.date,
      toSlot: target.slot,
      toSessionType: target.sessionType,
      toDiscipline: target.discipline,
      toDurationMin: target.durationMin,
      toLocationName: target.locationName,
    );
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _moveCustom() async {
    final settings = ref.read(platformSettingsProvider);
    final existing = compatibleSessionAt(
      all: ref.read(allBookingsProvider),
      trainers: ref.read(trainersProvider),
      trainerId: widget.booking.trainerId,
      date: _customDate,
      slot: _customSlot,
      sessionType: widget.booking.sessionType,
      discipline: widget.booking.discipline,
      semiPrivateCap: settings.semiPrivateCap,
    );
    if (existing != null && existing.atCap) {
      setState(() {
        _warning =
            "${staffSessionTitle(existing.sessionType)} at ${fmtSlot(existing.slot)} is at its limit of ${existing.cap}.";
      });
    }
    final target = existing ??
        StaffSessionSlot(
          trainerId: widget.booking.trainerId,
          date: _customDate,
          slot: _customSlot,
          sessionType: widget.booking.sessionType,
          discipline: widget.booking.discipline,
          durationMin: widget.booking.durationMin,
          locationName: widget.booking.locationName,
        );
    await _moveTo(target);
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(platformSettingsProvider);
    final isOwner = ref.watch(trainerAuthProvider) == "owner";
    final auth = ref.watch(trainerAuthProvider);
    final sessions = staffSessionsOnDates(
      all: ref.watch(allBookingsProvider),
      trainers: ref.watch(trainersProvider),
      dates: _weekDates,
      trainerId: isOwner ? widget.booking.trainerId : auth,
      semiPrivateCap: settings.semiPrivateCap,
    ).where((s) =>
        !(s.trainerId == widget.booking.trainerId &&
            s.date == widget.booking.date &&
            s.slot == widget.booking.slot)).toList();

    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
      children: [
        Text(
          "Edit / Move ${widget.clientName}",
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        Text(
          "Moves only ${widget.clientName}. Everyone else stays in the original session.",
          style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.4),
        ),
        const SizedBox(height: 14),
        Text("EXISTING SESSIONS", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1)),
        const SizedBox(height: 8),
        if (sessions.isEmpty)
          Text(
            "No other sessions this week. Pick a custom date and time below to open a new one.",
            style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.4),
          ),
        for (final s in sessions)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TactilePress.card(
              child: AppCard(
                margin: EdgeInsets.zero,
                borderColor: s.atCap ? AppColors.gold : null,
                onTap: _busy ? null : () => _moveTo(s),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            staffSessionTitle(s.sessionType, s.discipline),
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            "${niceDate(s.date)} · ${fmtSlot(s.slot)}",
                            style: TextStyle(fontSize: 12, color: AppColors.mute),
                          ),
                          if (s.atCap)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                "At capacity (${s.count}/${s.cap})",
                                style: TextStyle(fontSize: 12, color: AppColors.gold, fontWeight: FontWeight.w700),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Tag(text: "${s.count}/${s.cap}", gold: s.atCap),
                  ],
                ),
              ),
            ),
          ),
        const SizedBox(height: 10),
        Text("CUSTOM DATE & START TIME", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1)),
        const SizedBox(height: 8),
        TactilePress.card(
          child: AppCard(
            margin: EdgeInsets.zero,
            onTap: _busy ? null : _pickDate,
            child: Row(
              children: [
                Icon(LucideIcons.calendar, size: 16, color: AppColors.gold),
                const SizedBox(width: 10),
                Expanded(child: Text(niceDate(_customDate), style: const TextStyle(fontWeight: FontWeight.w700))),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        TimeField(
          minutes: _customSlot,
          onChanged: (m) => setState(() {
            _customSlot = m;
            _warning = null;
          }),
        ),
        if (_warning != null) ...[
          const SizedBox(height: 8),
          Text(_warning!, style: TextStyle(fontSize: 12, color: AppColors.gold, fontWeight: FontWeight.w700)),
        ],
        const SizedBox(height: 12),
        FluidActionButton(
          full: true,
          busy: _busy,
          onPressed: _busy ? null : _moveCustom,
          child: const Text("Move to this time"),
        ),
      ],
    );
  }
}
