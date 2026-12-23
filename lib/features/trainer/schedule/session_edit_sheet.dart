import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/utils/domain_labels.dart";
import "../../../core/utils/scheduling_utils.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/booking.dart";
import "../../../data/models/trainer.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/coach_permissions_provider.dart";
import "../../../data/providers/platform_settings_provider.dart";
import "../../../data/providers/trainer_providers.dart";
import "coach_search_picker.dart";
import "session_drag.dart";
import "session_move.dart";

/// Edits one session's date, time, duration, type, location, or coach.
/// Capacity follows the session type — bookings have no separate capacity
/// column.
Future<void> showSessionEditSheet(
  BuildContext context,
  WidgetRef ref, {
  required List<Booking> group,
}) {
  return showFluidSheet(
    context: context,
    background: AppColors.card,
    builder: (ctx) => _SessionEditBody(group: group),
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
  late String _trainerId = widget.group.first.trainerId;
  bool _busy = false;
  bool _pickingCoach = false;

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
      toTrainerId: _trainerId,
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(platformSettingsProvider);
    final cap = capFor(_sessionType, semiPrivateCap: settings.semiPrivateCap);
    final types = settings.activeSessionTypes;
    final locations = settings.allLocations;
    final isOwner = ref.watch(trainerAuthProvider) == "owner";
    final canReassign = isOwner || ref.watch(coachCanProvider(CoachPermission.manageOtherSchedules));
    final trainers = canReassign
        ? ref.watch(trainersProvider)
        : ref.watch(trainersProvider).where((t) => t.id == _trainerId).toList();
    final selected = trainers.where((t) => t.id == _trainerId);
    final Trainer? trainer = selected.isEmpty ? null : selected.first;

    if (_pickingCoach) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) setState(() => _pickingCoach = false);
        },
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
          children: [
            BackBar(onBack: () => setState(() => _pickingCoach = false), title: "Choose a coach"),
            const SizedBox(height: 10),
            CoachSearchPicker(
              trainers: trainers,
              selectedId: _trainerId,
              onSelect: (t) => setState(() {
                _trainerId = t.id;
                _pickingCoach = false;
              }),
            ),
          ],
        ),
      );
    }

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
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
        Text("END TIME", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1)),
        const SizedBox(height: 6),
        TimeField(
          minutes: _slot + _duration,
          onChanged: (end) {
            if (end > _slot) setState(() => _duration = end - _slot);
          },
        ),
        if (canReassign) ...[
          const SizedBox(height: 12),
          Text("COACH", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1)),
          const SizedBox(height: 6),
          TapHighlight(
            onTap: _busy ? null : () => setState(() => _pickingCoach = true),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(color: AppColors.bg, border: Border.all(color: AppColors.line), borderRadius: BorderRadius.circular(8)),
              child: Row(
                children: [
                  if (trainer != null) ...[Avatar(src: trainer.photo, name: trainer.displayTitle, size: 26), const SizedBox(width: 8)],
                  Expanded(
                    child: Text(
                      trainer?.displayTitle ?? "Search for a coach…",
                      style: TextStyle(fontSize: 14, color: trainer == null ? AppColors.mute : AppColors.txt),
                    ),
                  ),
                  Icon(LucideIcons.search, size: 15, color: AppColors.mute),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        Text("SESSION TYPE", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final t in types)
              _EditChip(
                label: staffSessionTitle(t),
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
                _EditChip(
                  label: loc.name,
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

/// Selected pills stay readable: light fill with dark label and check, dark
/// fill with light label when idle.
class _EditChip extends StatelessWidget {
  const _EditChip({required this.label, required this.selected, required this.onSelected});

  final String label;
  final bool selected;
  final ValueChanged<bool>? onSelected;

  @override
  Widget build(BuildContext context) {
    final selectedFill = AppColors.gold;
    final selectedInk = AppColors.onGold;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: selected ? selectedInk : AppColors.txt,
        ),
      ),
      selected: selected,
      onSelected: onSelected,
      selectedColor: selectedFill,
      backgroundColor: AppColors.card,
      checkmarkColor: selectedInk,
      side: BorderSide(color: selected ? selectedFill : AppColors.line),
      showCheckmark: true,
    );
  }
}
