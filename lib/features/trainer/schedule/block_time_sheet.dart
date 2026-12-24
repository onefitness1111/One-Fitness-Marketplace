import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/utils/save_error.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/blocked_time.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/trainer_providers.dart";

/// Mirrors BlockTimeForm.jsx — blocking never fails or force-cancels
/// existing bookings; overlapping bookings are shown as a non-blocking FYI.
/// Pass [existing] to edit a block that is already on the day.
Future<void> showBlockTimeSheet(
  BuildContext context,
  WidgetRef ref, {
  required String date,
  required String trainerId,
  BlockedTime? existing,
}) {
  return showFluidSheet(
    context: context,
    background: AppColors.card,
    builder: (ctx) => _BlockTimeBody(date: date, trainerId: trainerId, existing: existing),
  );
}

class _BlockTimeBody extends ConsumerStatefulWidget {
  const _BlockTimeBody({required this.date, required this.trainerId, this.existing});
  final String date;
  final String trainerId;
  final BlockedTime? existing;

  @override
  ConsumerState<_BlockTimeBody> createState() => _BlockTimeBodyState();
}

class _BlockTimeBodyState extends ConsumerState<_BlockTimeBody> {
  late String _trainerId = widget.existing?.trainerId ?? widget.trainerId;
  late bool _allDay = widget.existing?.allDay ?? true;
  late int _startMin = widget.existing?.startMin ?? 9 * 60;
  late int _endMin = widget.existing?.endMin ?? 17 * 60;
  late final _reason = TextEditingController(text: widget.existing?.reason ?? "");
  bool _saving = false;
  String? _error;

  bool get _editing => widget.existing != null;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  String? _invalid() {
    if (!_allDay && _endMin <= _startMin) {
      return "The end time has to be after the start time.";
    }
    return null;
  }

  Future<void> _save() async {
    final problem = _invalid();
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final startMin = _allDay ? null : _startMin;
      final endMin = _allDay ? null : _endMin;
      final draft = BlockedTime(
        id: widget.existing?.id ?? "",
        trainerId: _trainerId,
        date: widget.existing?.date ?? widget.date,
        allDay: _allDay,
        startMin: startMin,
        endMin: endMin,
        reason: _reason.text.trim().isEmpty ? null : _reason.text.trim(),
      );
      if (_editing) {
        final saved = await SupabaseService.updateBlockedTime(draft);
        ref.read(blockedTimesProvider.notifier).upsert(saved);
      } else {
        final saved = await SupabaseService.insertBlockedTime(draft);
        ref.read(blockedTimesProvider.notifier).add(saved);
      }
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = saveErrorMessage(e);
      });
    }
  }

  Future<void> _confirmRemove() async {
    final existing = widget.existing;
    if (existing == null) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text("Remove this blocked time?"),
        content: const Text("Clients will be able to book these times again."),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text("Keep")),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text("Remove")),
        ],
      ),
    );
    if (yes != true) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await SupabaseService.deleteBlockedTime(existing.id);
      ref.read(blockedTimesProvider.notifier).remove(existing.id);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = saveErrorMessage(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final trainerAuth = ref.watch(trainerAuthProvider);
    final isOwner = trainerAuth == "owner";
    final trainers = ref.watch(trainersProvider);
    final bookings = ref.watch(allBookingsProvider);

    final startMin = _allDay ? null : _startMin;
    final endMin = _allDay ? null : _endMin;
    final overlapping = bookings.where((b) {
      if (b.trainerId != _trainerId || b.date != widget.date || b.status == "cancelled") return false;
      if (_allDay) return true;
      return startMin != null && endMin != null && b.slot >= startMin && b.slot < endMin;
    }).toList();

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      shrinkWrap: true,
      padding: const EdgeInsets.all(18),
      children: [
        Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionLabel(_editing ? "Edit blocked time" : "Block Time"),
          if (isOwner) ...[
            Text("COACH", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: trainers.map((t) {
                final selected = _trainerId == t.id;
                return TapHighlight(
                  onTap: () => setState(() => _trainerId = t.id),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: selected ? AppColors.selectedOverlay : AppColors.bg,
                      border: Border.all(color: selected ? AppColors.goldDim : AppColors.line),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(t.displayTitle, style: TextStyle(fontSize: 12, color: AppColors.txt)),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
          ],
          Row(
            children: [
              ElasticSwitch(
                value: _allDay,
                onChanged: (v) => setState(() => _allDay = v),
              ),
              const SizedBox(width: 8),
              const Text("Block the whole day", style: TextStyle(fontSize: 13)),
            ],
          ),
          if (!_allDay) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: FieldLabeled(label: "Start", child: TimeField(minutes: _startMin, onChanged: (v) => setState(() => _startMin = v)))),
                const SizedBox(width: 8),
                Expanded(child: FieldLabeled(label: "End", child: TimeField(minutes: _endMin, onChanged: (v) => setState(() => _endMin = v)))),
              ],
            ),
          ],
          const SizedBox(height: 10),
          FieldLabeled(
            label: "Reason (optional)",
            child: AppField(
              controller: _reason,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) {
                if (!_saving) _save();
              },
            ),
          ),
          if (overlapping.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.statusYellow.withValues(alpha: 0.08),
                border: Border.all(color: AppColors.statusYellow.withValues(alpha: 0.45)),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text("${overlapping.length} existing booking${overlapping.length == 1 ? '' : 's'} overlap this window:", style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.statusYellow)),
                  const SizedBox(height: 4),
                  ...overlapping.map((b) => Text("• ${fmtSlot(b.slot)}", style: TextStyle(fontSize: 12, color: AppColors.mute))),
                  const SizedBox(height: 4),
                  Text("Blocking won't cancel these — you'll need to reach out or cancel them yourself.", style: TextStyle(fontSize: 11, color: AppColors.mute)),
                ],
              ),
            ),
          if (_error != null)
            Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: TextStyle(color: AppColors.statusYellow, fontSize: 12))),
          const SizedBox(height: 16),
          BtnGold(
            full: true,
            onPressed: _saving ? null : _save,
            child: Text(_saving ? "Saving…" : (_editing ? "Save changes" : "Block time")),
          ),
          if (_editing) ...[
            const SizedBox(height: 8),
            BtnGhost(
              full: true,
              onPressed: _saving ? null : _confirmRemove,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(LucideIcons.trash2, size: 14, color: AppColors.mute),
                  const SizedBox(width: 6),
                  const Text("Remove blocked time"),
                ],
              ),
            ),
          ],
        ],
        ),
      ],
    );
  }
}
