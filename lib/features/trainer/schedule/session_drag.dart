import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "../../../core/motion/motion.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/booking_limits.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/utils/membership_utils.dart";
import "../../../core/utils/notification_triggers.dart";
import "../../../data/models/availability_block.dart";
import "../../../data/models/booking.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/platform_settings_provider.dart";
import "../../../data/providers/trainer_providers.dart";
import "booking_move_store.dart";
import "session_move.dart";

/// Carrying out client moves and session edits, once [session_move.dart]
/// has said they're allowed.
///
/// A move updates the existing booking row. The id, client, plan, and
/// attendance stay put, so a membership session is not counted twice and a
/// single-session credit stays linked to the same booking. The live
/// `enforce_booking_limits` trigger currently fires BEFORE INSERT only, so
/// capacity and coach-overlap are checked here before the write. Other
/// clients in the original session are never touched.

/// One client being carried out of their session.
class ClientDragData {
  const ClientDragData({required this.booking, required this.clientName});

  final Booking booking;
  final String clientName;
}

/// A whole session — every booking in one coach+date+slot group — being
/// carried to another date.
class SessionDragData {
  const SessionDragData({required this.group, required this.label});

  final List<Booking> group;

  /// What to show under the finger, e.g. "Semi-Private · 9:00 AM".
  final String label;
}

void _say(ScaffoldMessengerState messenger, String message, {SnackBarAction? action}) {
  if (!messenger.mounted) return;
  messenger.showSnackBar(SnackBar(content: Text(message), action: action));
}

String _rosterName(WidgetRef ref, String clientId) {
  final matches = ref
      .read(trainerRosterProvider)
      .where((c) => c.id == clientId);
  return matches.isEmpty ? "another client" : matches.first.name;
}

String _coachTitle(WidgetRef ref, String trainerId) {
  final matches = ref.read(trainersProvider).where((t) => t.id == trainerId);
  if (matches.isEmpty) return "This coach";
  return matches.first.displayTitle;
}

Future<bool> _confirmGold(
  BuildContext context, {
  required String title,
  required String detail,
  String confirmLabel = "Move anyway",
}) async {
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.card,
      title: Text(title, style: TextStyle(color: AppColors.gold)),
      content: Text(detail, style: TextStyle(color: AppColors.gold)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("Cancel")),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(confirmLabel)),
      ],
    ),
  );
  return go == true;
}

Future<void> _ensureOneOffSession(
  WidgetRef ref, {
  required String trainerId,
  required String date,
  required int slot,
  required String sessionType,
  required String discipline,
  required int durationMin,
  String? locationName,
}) async {
  final matches = ref.read(trainersProvider).where((t) => t.id == trainerId);
  if (matches.isEmpty) return;
  final trainer = matches.first;
  final already = trainer.availability.any((b) =>
      b.sessionType == sessionType &&
      b.discipline == discipline &&
      (b.dates[date] ?? const <int>[]).contains(slot));
  if (already) return;
  final blocks = [...trainer.availability];
  final i = blocks.indexWhere((b) =>
      b.sessionType == sessionType &&
      b.discipline == discipline &&
      b.durationMin == durationMin &&
      b.locationName == locationName);
  final base = i >= 0
      ? blocks[i]
      : AvailabilityBlock(
          sessionType: sessionType,
          discipline: discipline,
          byDay: const {},
          durationMin: durationMin,
          locationName: locationName,
        );
  final dates = {for (final e in base.dates.entries) e.key: [...e.value]};
  final list = dates.putIfAbsent(date, () => []);
  if (!list.contains(slot)) list.add(slot);
  list.sort();
  final next = base.copyWith(dates: dates);
  if (i >= 0) {
    blocks[i] = next;
  } else {
    blocks.add(next);
  }
  try {
    await SupabaseService.updateTrainerRow(trainer.id, availability: blocks);
    ref.read(trainersProvider.notifier).upsert(trainer.copyWith(availability: blocks));
  } catch (_) {
    // The booking itself is the session. Availability is only so remaining
    // spots can be offered; a failed publish must not undo the move.
  }
}

Future<Booking> _writeMoved(Booking draft) =>
    bookingMoveStore.saveMovedBooking(draft);

/// Moves one client from the session they're in into another one, or into a
/// newly opened time. Only that client's booking changes.
Future<void> performClientMove(
  BuildContext context,
  WidgetRef ref, {
  required ClientDragData drag,
  required String toTrainerId,
  required String toTrainerName,
  required String toDate,
  required int toSlot,
  required String toSessionType,
  required String toDiscipline,
  required int toDurationMin,
  String? toLocationName,
  bool offerUndo = true,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final all = ref.read(allBookingsProvider);
  final settings = ref.read(platformSettingsProvider);
  final isOwner = ref.read(trainerAuthProvider) == "owner";
  final original = drag.booking;

  if (original.planId != null &&
      original.planId!.startsWith("single:") &&
      toSessionType != original.sessionType) {
    _say(messenger, "${drag.clientName}'s single session is for ${staffSessionTitle(original.sessionType)}.");
    return;
  }

  final existing = compatibleSessionAt(
    all: all,
    trainers: ref.read(trainersProvider),
    trainerId: toTrainerId,
    date: toDate,
    slot: toSlot,
    sessionType: toSessionType,
    discipline: toDiscipline,
    semiPrivateCap: settings.semiPrivateCap,
  );
  final creatingNew = existing == null;
  final targetType = existing?.sessionType ?? toSessionType;
  final targetDisc = existing?.discipline ?? toDiscipline;
  final targetDuration = existing?.durationMin ?? toDurationMin;
  final targetLocation = existing?.locationName ?? toLocationName ?? original.locationName;

  final check = checkClientMove(
    all: all,
    booking: original,
    toTrainerId: toTrainerId,
    toDate: toDate,
    toSlot: toSlot,
    toSessionType: targetType,
    toDiscipline: targetDisc,
    isOwner: isOwner,
    clientName: drag.clientName,
    semiPrivateCap: settings.semiPrivateCap,
  );

  String? overrideReason;
  switch (check) {
    case MoveNoop():
      return;
    case MoveRefused(:final reason):
      _say(messenger, reason);
      return;
    case MoveAllowed(
      :final conflict,
      :final needsCapacityOverride,
      :final cap,
      :final count,
    ):
      if (conflict != null) {
        final message = ownerOverlapOverrideMessage(
          coachName: toTrainerName,
          conflictSlot: conflict.slot,
          clientName: _rosterName(ref, conflict.clientId),
        );
        final ok = await _confirmGold(
          context,
          title: "Scheduling conflict",
          detail: message,
          confirmLabel: "Override",
        );
        if (!ok || !context.mounted) return;
        overrideReason = overrideReasonFor(
          BookingLimitKind.overlap,
          detail: overrideDetail(message),
        );
      } else if (needsCapacityOverride) {
        final ok = await _confirmGold(
          context,
          title: "Session at capacity",
          detail:
              "${staffSessionTitle(targetType)} at ${fmtSlot(toSlot)} is limited to $cap. "
              "Moving ${drag.clientName} in makes it ${count + 1} of $cap — more than the limit for this class.",
        );
        if (!ok || !context.mounted) return;
        overrideReason = "capacity";
      }
  }

  var planId = original.planId;
  if (targetType != original.sessionType) {
    final matches = ref
        .read(trainerRosterProvider)
        .where((c) => c.id == original.clientId);
    planId = matches.isEmpty
        ? original.planId
        : planToChargeFor(
            matches.first,
            targetType,
            all,
            ref.read(membershipPlansProvider),
          );
  }

  if (creatingNew) {
    await _ensureOneOffSession(
      ref,
      trainerId: toTrainerId,
      date: toDate,
      slot: toSlot,
      sessionType: original.sessionType,
      discipline: original.discipline,
      durationMin: original.durationMin,
      locationName: original.locationName,
    );
  }

  var draft = bookingAfterMove(
    original,
    trainerId: toTrainerId,
    date: toDate,
    slot: toSlot,
    sessionType: creatingNew ? original.sessionType : targetType,
    discipline: creatingNew ? original.discipline : targetDisc,
    durationMin: creatingNew ? original.durationMin : targetDuration,
    locationName: creatingNew ? original.locationName : targetLocation,
    overrideReason: overrideReason,
  );
  if (planId != original.planId) {
    draft = draft.copyWith(planId: planId);
  }

  Booking saved;
  try {
    saved = await _writeMoved(draft);
  } catch (e) {
    _say(
      messenger,
      moveFailureMessage(e, whatFailed: "Couldn't move ${drag.clientName}"),
    );
    return;
  }

  ref.read(allBookingsProvider.notifier).upsert(saved);
  await bookingMoveStore.offerFreedSlot(
    trainerId: original.trainerId,
    date: original.date,
    slot: original.slot,
  );
  notifyPush(
    profileId: original.clientId,
    title: "Session moved",
    body:
        "Your session is now ${niceDate(toDate)} at ${fmtSlot(toSlot)} with $toTrainerName.",
    sms: true,
    data: notificationFields("session-moved", {
      "booking_id": saved.id,
      "client_id": original.clientId,
      "date": toDate,
      "slot": "$toSlot",
    }),
  );

  if (!offerUndo) {
    _say(messenger, "Moved ${drag.clientName} to ${fmtSlot(toSlot)}");
    return;
  }
  _say(
    messenger,
    "Moved ${drag.clientName} to ${fmtSlot(toSlot)}",
    action: SnackBarAction(
      label: "Undo",
      onPressed: () {
        performClientMove(
          context,
          ref,
          drag: ClientDragData(booking: saved, clientName: drag.clientName),
          toTrainerId: original.trainerId,
          toTrainerName: _coachTitle(ref, original.trainerId),
          toDate: original.date,
          toSlot: original.slot,
          toSessionType: original.sessionType,
          toDiscipline: original.discipline,
          toDurationMin: original.durationMin,
          toLocationName: original.locationName,
          offerUndo: false,
        );
      },
    ),
  );
}

/// Moves a whole session to another date, same coach and same time.
Future<void> performSessionMove(
  BuildContext context,
  WidgetRef ref, {
  required SessionDragData drag,
  required String toDate,
}) async {
  final first = drag.group.first;
  await performSessionEdit(
    context,
    ref,
    group: drag.group,
    toDate: toDate,
    toSlot: first.slot,
    toDurationMin: first.durationMin,
    toSessionType: first.sessionType,
    toDiscipline: first.discipline,
    toLocationName: first.locationName,
    successLabel: "${drag.label} moved to ${niceDate(toDate)}"
        "${drag.group.length > 1 ? " · ${drag.group.length} clients" : ""}.",
  );
}

/// Edits a session's date, time, duration, type, location, or coach. Every
/// client in the group moves together; nobody is cancelled or rebooked.
Future<void> performSessionEdit(
  BuildContext context,
  WidgetRef ref, {
  required List<Booking> group,
  required String toDate,
  required int toSlot,
  required int toDurationMin,
  required String toSessionType,
  required String toDiscipline,
  String? toLocationName,
  String? toTrainerId,
  String? successLabel,
}) async {
  if (group.isEmpty) return;
  final messenger = ScaffoldMessenger.of(context);
  final settings = ref.read(platformSettingsProvider);
  final isOwner = ref.read(trainerAuthProvider) == "owner";
  final first = group.first;
  final trainerId = toTrainerId ?? first.trainerId;
  final check = checkSessionEdit(
    all: ref.read(allBookingsProvider),
    group: group,
    toDate: toDate,
    toSlot: toSlot,
    toSessionType: toSessionType,
    today: isoToday(),
    isOwner: isOwner,
    toTrainerId: trainerId,
    semiPrivateCap: settings.semiPrivateCap,
  );

  String? overrideReason;
  switch (check) {
    case MoveNoop():
      if (toDurationMin == first.durationMin &&
          toLocationName == first.locationName &&
          toDiscipline == first.discipline &&
          trainerId == first.trainerId) {
        return;
      }
    case MoveRefused(:final reason):
      _say(messenger, reason);
      return;
    case MoveAllowed(
      :final conflict,
      :final needsCapacityOverride,
      :final cap,
      :final count,
    ):
      if (conflict != null) {
        final message = ownerOverlapOverrideMessage(
          coachName: _coachTitle(ref, trainerId),
          conflictSlot: conflict.slot,
          clientName: _rosterName(ref, conflict.clientId),
        );
        final ok = await _confirmGold(
          context,
          title: "Scheduling conflict",
          detail: message,
          confirmLabel: "Override",
        );
        if (!ok || !context.mounted) return;
        overrideReason = overrideReasonFor(
          BookingLimitKind.overlap,
          detail: overrideDetail(message),
        );
      } else if (needsCapacityOverride) {
        final ok = await _confirmGold(
          context,
          title: "Session at capacity",
          detail:
              "${niceDate(toDate)} at ${fmtSlot(toSlot)} would hold ${count + group.length} of $cap. "
              "That's over the limit for this class.",
        );
        if (!ok || !context.mounted) return;
        overrideReason = "capacity";
      }
  }

  if (toDate != first.date || toSlot != first.slot || trainerId != first.trainerId) {
    await _ensureOneOffSession(
      ref,
      trainerId: trainerId,
      date: toDate,
      slot: toSlot,
      sessionType: toSessionType,
      discipline: toDiscipline,
      durationMin: toDurationMin,
      locationName: toLocationName,
    );
  }

  final saved = <Booking>[];
  try {
    for (final b in group) {
      var draft = bookingAfterMove(
        b,
        trainerId: trainerId,
        date: toDate,
        slot: toSlot,
        sessionType: toSessionType,
        discipline: toDiscipline,
        durationMin: toDurationMin,
        locationName: toLocationName ?? b.locationName,
        overrideReason: overrideReason,
      );
      saved.add(await bookingMoveStore.saveMovedBooking(draft));
    }
  } catch (e) {
    for (final b in group) {
      try {
        await bookingMoveStore.saveMovedBooking(b);
      } catch (_) {}
    }
    _say(
      messenger,
      moveFailureMessage(e, whatFailed: "Couldn't update the session"),
    );
    return;
  }

  final bookings = ref.read(allBookingsProvider.notifier);
  for (final s in saved) {
    bookings.upsert(s);
  }
  if (toDate != first.date || toSlot != first.slot || trainerId != first.trainerId) {
    await bookingMoveStore.offerFreedSlot(
      trainerId: first.trainerId,
      date: first.date,
      slot: first.slot,
    );
  }
  final coachChanged = trainerId != first.trainerId;
  final coachName = _coachTitle(ref, trainerId);
  for (final b in saved) {
    notifyPush(
      profileId: b.clientId,
      title: "Session moved",
      body: coachChanged
          ? "Your session is now ${niceDate(toDate)} at ${fmtSlot(toSlot)} with $coachName."
          : "Your session is now ${niceDate(toDate)} at ${fmtSlot(toSlot)}.",
      sms: true,
      data: notificationFields("session-moved", {
        "booking_id": b.id,
        "client_id": b.clientId,
        "date": toDate,
        "slot": "$toSlot",
      }),
    );
  }
  _say(
    messenger,
    successLabel ??
        "Session updated to ${niceDate(toDate)} · ${fmtSlot(toSlot)}.",
  );
}

/// What a dragged thing looks like under the finger.
class DragChip extends StatelessWidget {
  const DragChip({super.key, required this.label, this.icon});

  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.card,
          border: Border.all(color: AppColors.gold),
          borderRadius: BorderRadius.circular(9),
          boxShadow: [
            BoxShadow(color: Colors.black.withValues(alpha: 0.45), blurRadius: 14, offset: const Offset(0, 4)),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 13, color: AppColors.gold),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.txt),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pickup / drop haptics used by the schedule cards.
void sessionDragHapticPickup([BuildContext? context]) => motionHapticMedium(context);

void sessionDragHapticDrop([BuildContext? context]) => motionHapticLight(context);
