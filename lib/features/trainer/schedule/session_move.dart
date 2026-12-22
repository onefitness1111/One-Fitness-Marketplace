/// Whether a drag-and-drop on the Schedule screen is allowed, decided before
/// anything is written.
///
/// Kept apart from the widgets because a move is mostly rules, not gesture:
/// the same question ("can this land here?") has to be answered while a
/// finger is still hovering — to tint the card — and again on release, before
/// the writes start. One pure function answers both, and can be tested
/// without pumping a widget.
///
/// The live `enforce_booking_limits` trigger currently fires BEFORE INSERT
/// only, so a move that updates the existing booking row has to run these
/// checks first. Updating in place is what keeps the booking id, plan, and
/// single-session credit link intact. These checks exist to say *why* in a
/// sentence a coach can act on. A coach overlap uses the same hour as the
/// trigger ([kTrainerOverlapMinutes]): starts under 60 minutes apart, excluding
/// the shared session being joined. An owner is allowed through after they
/// confirm, because an owner override can still be stamped on the row.
library;

import "../../../core/utils/booking_limits.dart";
import "../../../core/utils/booking_utils.dart" show trainerOfferingsOn;
import "../../../core/utils/domain_labels.dart";
import "../../../core/utils/membership_utils.dart";
import "../../../core/utils/scheduling_utils.dart";
import "../../../data/models/booking.dart";
import "../../../data/models/trainer.dart";

sealed class MoveCheck {
  const MoveCheck();
}

/// Dropped back where it started. Not an error, and nothing to say about it.
class MoveNoop extends MoveCheck {
  const MoveNoop();
}

/// Can't be done, with the sentence to show the coach.
class MoveRefused extends MoveCheck {
  const MoveRefused(this.reason);

  final String reason;
}

/// Go ahead. [overBy] above zero means the target ends up past its class
/// limit — allowed, because staff know the room, but never silently: the
/// caller confirms first. Only ever set for an owner; a coach gets a
/// [MoveRefused] instead, since the database would refuse their insert.
class MoveAllowed extends MoveCheck {
  const MoveAllowed({
    required this.count,
    required this.cap,
    this.overBy = 0,
    this.conflict,
  });

  /// What the target session holds now, before the move.
  final int count;
  final int cap;
  final int overBy;

  /// Another session this coach is already running within the hour.
  /// Set only for an owner, who can book over it. A coach is refused first.
  final Booking? conflict;

  bool get needsCapacityOverride => overBy > 0;
  bool get needsOverride => needsCapacityOverride || conflict != null;
}

/// Bookings that still hold a seat. A cancelled one occupies nothing, and
/// counting it would make a half-empty class look full.
List<Booking> _live(List<Booking> all) =>
    all.where((b) => b.status != "cancelled").toList();

/// Any booking of [clientId]'s that overlaps [date] at [slot], ignoring the
/// ones listed in [ignoreIds] and anything belonging to [exceptTrainerId] at
/// that exact slot — that last one is the session being dropped onto, which
/// callers report separately and more precisely.
Booking? _clientClash(
  List<Booking> live,
  String clientId,
  String date,
  int slot, {
  required Set<String> ignoreIds,
  String? exceptTrainerId,
}) {
  final clashes = live.where(
    (b) =>
        b.clientId == clientId &&
        b.date == date &&
        !ignoreIds.contains(b.id) &&
        !(b.trainerId == exceptTrainerId && b.slot == slot) &&
        (b.slot - slot).abs() < kTrainerOverlapMinutes,
  );
  return clashes.isEmpty ? null : clashes.first;
}

/// Moving one client out of their session and into another one.
///
/// [toSessionType] and [toDiscipline] describe the target, which may differ
/// from what [booking] was for — dropping someone from a semi-private into a
/// large group is a legitimate thing to want. The caller re-picks the plan to
/// charge when they differ.
MoveCheck checkClientMove({
  required List<Booking> all,
  required Booking booking,
  required String toTrainerId,
  required String toDate,
  required int toSlot,
  required String toSessionType,
  required String toDiscipline,
  required bool isOwner,
  required String clientName,
  int semiPrivateCap = 4,
}) {
  if (booking.trainerId == toTrainerId &&
      booking.date == toDate &&
      booking.slot == toSlot) {
    return const MoveNoop();
  }

  final live = _live(all);
  final target = sessionGroup(live, toTrainerId, toDate, toSlot);

  if (target.any((b) => b.clientId == booking.clientId)) {
    return MoveRefused("$clientName is already in that session.");
  }

  // Same rule as the database: this coach already has a session starting
  // within the hour, and it isn't the shared session being joined. The
  // booking being moved doesn't count — a 30-minute slide of the only
  // person in it is not a clash with itself. Anyone staying behind does.
  final conflict = findTrainerConflict(
    live.where((b) => b.id != booking.id).toList(),
    toTrainerId,
    toDate,
    toSlot,
    toSessionType,
    toDiscipline,
  );
  if (conflict != null && !isOwner) {
    return const MoveRefused(coachOverlapRefusal);
  }

  // The client's own diary. Being double-booked with two coaches at once is
  // the one clash the target session's own capacity can't catch. An owner
  // override covers the coach's schedule, not this.
  final clash = _clientClash(
    live,
    booking.clientId,
    toDate,
    toSlot,
    ignoreIds: {booking.id},
    exceptTrainerId: toTrainerId,
  );
  if (clash != null) {
    return MoveRefused(
      "$clientName already has a session at ${_hhmm(clash.slot)} that day.",
    );
  }

  if (conflict != null) {
    final cap = capFor(toSessionType, semiPrivateCap: semiPrivateCap);
    return MoveAllowed(count: target.length, cap: cap, conflict: conflict);
  }

  final cap = capFor(toSessionType, semiPrivateCap: semiPrivateCap);
  if (target.length >= cap) {
    if (!isOwner) {
      return MoveRefused(
        "That session is at its limit of $cap — only the owner can move someone in past it.",
      );
    }
    return MoveAllowed(
      count: target.length,
      cap: cap,
      overBy: target.length + 1 - cap,
    );
  }
  return MoveAllowed(count: target.length, cap: cap);
}

/// Moving a whole session — every client in it — to another date, keeping the
/// same coach and the same time.
MoveCheck checkSessionMove({
  required List<Booking> all,
  required List<Booking> group,
  required String toDate,
  required String today,
  required bool isOwner,
  int semiPrivateCap = 4,
}) {
  if (group.isEmpty)
    return const MoveRefused("There's nothing in that session to move.");
  final first = group.first;
  if (toDate == first.date) return const MoveNoop();
  if (toDate.compareTo(today) < 0) {
    return const MoveRefused("A session can't be moved into the past.");
  }

  final movingIds = {for (final b in group) b.id};
  // The group itself is on the old date, so it can't be part of what the new
  // date already holds — but filtering by id keeps that true even if a
  // caller hands in a group that overlaps the target.
  final live = _live(all).where((b) => !movingIds.contains(b.id)).toList();
  final target = sessionGroup(live, first.trainerId, toDate, first.slot);

  final dayConflict = findTrainerConflict(
    live,
    first.trainerId,
    toDate,
    first.slot,
    first.sessionType,
    first.discipline,
  );
  if (dayConflict != null && !isOwner) {
    return const MoveRefused(coachOverlapRefusal);
  }

  for (final b in group) {
    final clash = _clientClash(
      live,
      b.clientId,
      toDate,
      first.slot,
      ignoreIds: movingIds,
      exceptTrainerId: first.trainerId,
    );
    if (clash != null) {
      return const MoveRefused(
        "Someone in this session is already booked at that time on that day.",
      );
    }
  }

  final cap = capFor(first.sessionType, semiPrivateCap: semiPrivateCap);
  if (dayConflict != null) {
    return MoveAllowed(count: target.length, cap: cap, conflict: dayConflict);
  }
  final after = target.length + group.length;
  if (after > cap) {
    if (!isOwner) {
      return MoveRefused(
        "That day's ${_hhmm(first.slot)} slot only takes $cap — moving ${group.length} there would make it $after.",
      );
    }
    return MoveAllowed(count: target.length, cap: cap, overBy: after - cap);
  }
  return MoveAllowed(count: target.length, cap: cap);
}

/// Bare "9:30"/"14:00" for the middle of a sentence, where [fmtSlot]'s
/// "9:30 AM" reads as shouting.
String _hhmm(int minutes) =>
    "${minutes ~/ 60}:${(minutes % 60).toString().padLeft(2, '0')}";

/// Staff-facing session name. Semi-private stays "Semi-Private Coaching".
/// A one-on-one is named "One-on-One Personal Training".
String staffSessionTitle(String sessionType, [String? discipline]) {
  if (sessionType == "one-on-one") return "One-on-One Personal Training";
  return sessionTypeLabel(sessionType);
}

/// One coach + date + start time. Sessions are booking groups, not a
/// separate table, so this is the identity a move aims at.
class StaffSessionSlot {
  const StaffSessionSlot({
    required this.trainerId,
    required this.date,
    required this.slot,
    required this.sessionType,
    required this.discipline,
    required this.durationMin,
    this.locationName,
    this.count = 0,
    this.cap = 1,
    this.open = false,
  });

  final String trainerId;
  final String date;
  final int slot;
  final String sessionType;
  final String discipline;
  final int durationMin;
  final String? locationName;
  final int count;
  final int cap;
  final bool open;

  bool get atCap => count >= cap;

  String get key => "$trainerId|$date|$slot";
}

/// Rebuilds [original] onto [target] without changing id, client, plan, or
/// attendance. That is the credit-safe write: the same booking row moves.
Booking bookingAfterMove(
  Booking original, {
  required String trainerId,
  required String date,
  required int slot,
  required String sessionType,
  required String discipline,
  required int durationMin,
  String? locationName,
  String? overrideReason,
}) {
  var next = original.copyWith(
    trainerId: trainerId,
    date: date,
    slot: slot,
    sessionType: sessionType,
    discipline: discipline,
    durationMin: durationMin,
    locationName: locationName,
    clearLocation: locationName == null,
    clearOverride: overrideReason == null,
  );
  if (overrideReason != null) next = next.withOwnerOverride(overrideReason);
  return next;
}

/// Replaces one booking in [all] by id. Other attendees stay where they are.
List<Booking> applyMovedBooking(List<Booking> all, Booking moved) => [
      for (final b in all) b.id == moved.id ? moved : b,
    ];

/// How many of this client's bookings currently occupy [planId]. A move
/// must leave this number unchanged.
int occupyingPlanCount(List<Booking> all, String clientId, String? planId) {
  if (planId == null || planId.isEmpty) return 0;
  return all
      .where((b) => b.clientId == clientId && b.planId == planId && bookingOccupiesLimit(b))
      .length;
}

/// Compatible session already running at this coach, date, and start, with
/// the same session type. Null when the move has to open a new session.
StaffSessionSlot? compatibleSessionAt({
  required List<Booking> all,
  required List<Trainer> trainers,
  required String trainerId,
  required String date,
  required int slot,
  required String sessionType,
  required String discipline,
  int semiPrivateCap = 4,
}) {
  final live = all.where(bookingHoldsSeat).toList();
  final group = sessionGroup(live, trainerId, date, slot)
      .where((b) => b.sessionType == sessionType)
      .toList();
  if (group.isNotEmpty) {
    final first = group.first;
    return StaffSessionSlot(
      trainerId: trainerId,
      date: date,
      slot: slot,
      sessionType: first.sessionType,
      discipline: first.discipline,
      durationMin: first.durationMin,
      locationName: first.locationName,
      count: group.length,
      cap: capFor(first.sessionType, semiPrivateCap: semiPrivateCap),
    );
  }
  final trainer = trainers.where((t) => t.id == trainerId);
  if (trainer.isEmpty) return null;
  for (final o in trainerOfferingsOn(trainer.first, date)) {
    if (o.slot == slot && o.sessionType == sessionType) {
      return StaffSessionSlot(
        trainerId: trainerId,
        date: date,
        slot: slot,
        sessionType: o.sessionType,
        discipline: o.discipline,
        durationMin: o.durationMin,
        locationName: o.locationName,
        count: 0,
        cap: capFor(o.sessionType, semiPrivateCap: semiPrivateCap),
        open: true,
      );
    }
  }
  return null;
}

/// Sessions a coach or owner can move a client into, for [dates].
List<StaffSessionSlot> staffSessionsOnDates({
  required List<Booking> all,
  required List<Trainer> trainers,
  required List<String> dates,
  String? trainerId,
  int semiPrivateCap = 4,
}) {
  final seen = <String>{};
  final out = <StaffSessionSlot>[];
  final live = all.where(bookingHoldsSeat).toList();
  for (final date in dates) {
    for (final b in live) {
      if (b.date != date) continue;
      if (trainerId != null && b.trainerId != trainerId) continue;
      final key = "${b.trainerId}|${b.date}|${b.slot}";
      if (!seen.add(key)) continue;
      final group = sessionGroup(live, b.trainerId, b.date, b.slot);
      out.add(StaffSessionSlot(
        trainerId: b.trainerId,
        date: b.date,
        slot: b.slot,
        sessionType: b.sessionType,
        discipline: b.discipline,
        durationMin: b.durationMin,
        locationName: b.locationName,
        count: group.length,
        cap: capFor(b.sessionType, semiPrivateCap: semiPrivateCap),
      ));
    }
    for (final t in trainers) {
      if (trainerId != null && t.id != trainerId) continue;
      for (final o in trainerOfferingsOn(t, date)) {
        if (!o.oneOff) continue;
        final key = "${t.id}|$date|${o.slot}";
        if (!seen.add(key)) continue;
        out.add(StaffSessionSlot(
          trainerId: t.id,
          date: date,
          slot: o.slot,
          sessionType: o.sessionType,
          discipline: o.discipline,
          durationMin: o.durationMin,
          locationName: o.locationName,
          count: 0,
          cap: capFor(o.sessionType, semiPrivateCap: semiPrivateCap),
          open: true,
        ));
      }
    }
  }
  out.sort((a, b) {
    final byDate = a.date.compareTo(b.date);
    if (byDate != 0) return byDate;
    final bySlot = a.slot.compareTo(b.slot);
    if (bySlot != 0) return bySlot;
    return a.trainerId.compareTo(b.trainerId);
  });
  return out;
}

/// Editing a whole session: every booking in [group] moves together.
MoveCheck checkSessionEdit({
  required List<Booking> all,
  required List<Booking> group,
  required String toDate,
  required int toSlot,
  required String toSessionType,
  required String today,
  required bool isOwner,
  String? toTrainerId,
  int semiPrivateCap = 4,
}) {
  if (group.isEmpty) {
    return const MoveRefused("There's nothing in that session to edit.");
  }
  final first = group.first;
  final trainerId = toTrainerId ?? first.trainerId;
  if (toDate.compareTo(today) < 0) {
    return const MoveRefused("A session can't be moved into the past.");
  }
  if (toDate == first.date &&
      toSlot == first.slot &&
      toSessionType == first.sessionType &&
      trainerId == first.trainerId) {
    return const MoveNoop();
  }

  final movingIds = {for (final b in group) b.id};
  final live = _live(all).where((b) => !movingIds.contains(b.id)).toList();
  final target = sessionGroup(live, trainerId, toDate, toSlot);

  final dayConflict = findTrainerConflict(
    live,
    trainerId,
    toDate,
    toSlot,
    toSessionType,
    first.discipline,
  );
  if (dayConflict != null && !isOwner) {
    return const MoveRefused(coachOverlapRefusal);
  }

  for (final b in group) {
    final clash = _clientClash(
      live,
      b.clientId,
      toDate,
      toSlot,
      ignoreIds: movingIds,
      exceptTrainerId: trainerId,
    );
    if (clash != null) {
      return const MoveRefused(
        "Someone in this session is already booked at that time on that day.",
      );
    }
  }

  final cap = capFor(toSessionType, semiPrivateCap: semiPrivateCap);
  if (dayConflict != null) {
    return MoveAllowed(count: target.length, cap: cap, conflict: dayConflict);
  }
  final after = target.length + group.length;
  if (after > cap) {
    if (!isOwner) {
      return MoveRefused(
        "That day's ${_hhmm(toSlot)} slot only takes $cap — moving ${group.length} there would make it $after.",
      );
    }
    return MoveAllowed(count: target.length, cap: cap, overBy: after - cap);
  }
  if (group.length > cap && !isOwner) {
    return MoveRefused(
      "This session has ${group.length} clients, and ${staffSessionTitle(toSessionType)} takes $cap.",
    );
  }
  if (group.length > cap && isOwner) {
    return MoveAllowed(count: 0, cap: cap, overBy: group.length - cap);
  }
  return MoveAllowed(count: target.length, cap: cap);
}
