import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/utils/domain_labels.dart";
import "../../../core/utils/scheduling_utils.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/booking.dart";
import "../../../data/providers/platform_settings_provider.dart";
import "session_drag.dart";
import "session_move.dart";

/// Edits one session's date, time, duration, type, or location. Capacity
/// follows the session type — bookings have no separate capacity column.
Future<void> showSessionEditSheet(
  BuildContext context,
  WidgetRef ref, {
  required List<Booking> group,
}) {
  return showFluidSheet(
    context: context,
    background: AppColors.card,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: _SessionEditBody(group: group),
    ),
  );
}

class _SessionEditBody extends ConsumerStatefulWidget {
  const _SessionEditBody({required this.group});

  final List<Booking> group;

  @override
  ConsumerState<_SessionEditBody> createState() => _SessionEditBodyState();
}

class _SessionEditBodyState extends ConsumerState<_SessionEditBody> {
  late String _date = widget.group.first.date;
  late int _slot = widget.group.first.slot;
  late int _duration = widget.group.first.durationMin;
  late String _sessionType = widget.group.first.sessionType;
  late String _discipline = widget.group.first.discipline;
  late String? _location = widget.group.first.locationName;
  bool _busy = false;

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final first = DateTime(now.year, now.month, now.day);
    final initial = DateTime.parse(_date);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(first) ? first : initial,
      firstDate: first,
      lastDate: DateTime(now.year + 2),
    );
    if (picked == null) return;
    setState(() => _date = isoDate(picked));
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    await performSessionEdit(
      context,
      ref,
      group: widget.group,
      toDate: _date,
      toSlot: _slot,
      toDurationMin: _duration,
      toSessionType: _sessionType,
      toDiscipline: sessionTypeUsesDiscipline(_sessionType) ? _discipline : "",
      toLocationName: _location,
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(platformSettingsProvider);
    final cap = capFor(_sessionType, semiPrivateCap: settings.semiPrivateCap);
    final types = settings.activeSessionTypes;
    final locations = settings.allLocations;

    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
      children: [
        const Text("Edit Session", style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(
          "Updates this session for every client booked into it. To move one person, use Edit / Move on their row.",
          style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.4),
        ),
        const SizedBox(height: 14),
        Text("DATE", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1)),
        const SizedBox(height: 6),
        AppCard(
          margin: EdgeInsets.zero,
          onTap: _busy ? null : _pickDate,
          child: Text(niceDate(_date), style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
        const SizedBox(height: 12),
        Text("START TIME", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1)),
        const SizedBox(height: 6),
        TimeField(minutes: _slot, onChanged: (m) => setState(() => _slot = m)),
        const SizedBox(height: 12),
        Text("DURATION", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1)),
        const SizedBox(height: 6),
        TimeField(
          minutes: _slot + _duration,
          onChanged: (end) {
            if (end > _slot) setState(() => _duration = end - _slot);
          },
        ),
        const SizedBox(height: 12),
        Text("SESSION TYPE", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final t in types)
              ChoiceChip(
                label: Text(staffSessionTitle(t)),
                selected: _sessionType == t,
                onSelected: _busy
                    ? null
                    : (_) => setState(() {
                          _sessionType = t;
                          if (!sessionTypeUsesDiscipline(t)) _discipline = "";
                        }),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          "Capacity follows the session type: $cap.",
          style: TextStyle(fontSize: 12, color: AppColors.mute),
        ),
        if (widget.group.length > cap) ...[
          const SizedBox(height: 6),
          Text(
            "This session already has ${widget.group.length} clients, which is over the $cap limit for ${staffSessionTitle(_sessionType)}.",
            style: TextStyle(fontSize: 12, color: AppColors.gold, fontWeight: FontWeight.w700),
          ),
        ],
        if (locations.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text("LOCATION", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final loc in locations)
                ChoiceChip(
                  label: Text(loc.name),
                  selected: _location == loc.name,
                  onSelected: _busy ? null : (_) => setState(() => _location = loc.name),
                ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        FluidActionButton(
          full: true,
          busy: _busy,
          onPressed: _busy ? null : _save,
          child: const Text("Save session"),
        ),
      ],
    );
  }
}
