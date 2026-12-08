import "calendar_sessions.dart";

enum CalendarAccess { granted, denied, unsupported }

enum CalendarSyncBlock { permissionDenied, calendarMissing, needsChoice, unsupported }

enum CalendarGatewayFailure { permission, missingCalendar, missingEvent, unavailable }

class CalendarGatewayException implements Exception {
  CalendarGatewayException(this.failure);
  final CalendarGatewayFailure failure;
}

class DeviceCalendarChoice {
  const DeviceCalendarChoice({required this.id, required this.name});
  final String id;
  final String name;
}

class EventLink {
  const EventLink({required this.eventId, required this.fingerprint});
  final String eventId;
  final String fingerprint;
}

class CalendarSyncReport {
  const CalendarSyncReport({
    this.block,
    this.created = 0,
    this.updated = 0,
    this.deleted = 0,
  });

  final CalendarSyncBlock? block;
  final int created;
  final int updated;
  final int deleted;
}

/// The phone's calendars. Tests pass a fake. The app passes the plugin.
abstract class DeviceCalendarGateway {
  bool get supported;
  Future<CalendarAccess> access();
  Future<CalendarAccess> requestAccess();
  Future<void> openSystemSettings();
  Future<List<DeviceCalendarChoice>> writableCalendars();
  Future<DeviceCalendarChoice> createCalendar({required String name, String? colorHex});
  Future<bool> calendarExists(String calendarId);
  Future<String> createEvent({required String calendarId, required CalendarEventDraft draft});
  Future<void> updateEvent({required String eventId, required CalendarEventDraft draft});
  Future<void> deleteEvent(String eventId);
  Future<bool> eventExists(String eventId);
}

/// booking id -> event id, plus which calendar was chosen. On the phone
/// this is shared_preferences. The calendar id never goes to the server.
abstract class CalendarSyncStore {
  Future<String?> readCalendarId();
  Future<void> writeCalendarId(String? id);
  Future<String?> readCalendarName();
  Future<void> writeCalendarName(String? name);
  Future<Map<String, EventLink>> readLinks();
  Future<void> writeLinks(Map<String, EventLink> links);
  Future<bool> readFeedUsed();
  Future<void> writeFeedUsed(bool used);
}

/// Adds what's missing, moves what changed, and takes off anything
/// cancelled, deleted, or no longer in [desired]. Never throws for a
/// calendar problem: the report says what blocked it.
class CalendarSyncEngine {
  CalendarSyncEngine({required this.gateway, required this.store});

  final DeviceCalendarGateway gateway;
  final CalendarSyncStore store;

  Future<CalendarSyncReport> reconcile({
    required String? calendarId,
    required List<CalendarEventDraft> desired,
    bool verifyExisting = false,
  }) async {
    if (!gateway.supported) {
      return const CalendarSyncReport(block: CalendarSyncBlock.unsupported);
    }
    final access = await _access();
    if (access == CalendarAccess.unsupported) {
      return const CalendarSyncReport(block: CalendarSyncBlock.unsupported);
    }
    if (access != CalendarAccess.granted) {
      return const CalendarSyncReport(block: CalendarSyncBlock.permissionDenied);
    }
    if (calendarId == null || calendarId.isEmpty) {
      return const CalendarSyncReport(block: CalendarSyncBlock.needsChoice);
    }
    try {
      if (!await gateway.calendarExists(calendarId)) {
        return const CalendarSyncReport(block: CalendarSyncBlock.calendarMissing);
      }
    } on CalendarGatewayException catch (error) {
      return CalendarSyncReport(block: _blockFor(error.failure));
    }

    final links = Map<String, EventLink>.from(await store.readLinks());
    final wanted = {for (final draft in desired) draft.bookingId: draft};
    var created = 0;
    var updated = 0;
    var deleted = 0;

    try {
      for (final draft in wanted.values) {
        final link = links[draft.bookingId];
        if (link == null) {
          final eventId = await gateway.createEvent(calendarId: calendarId, draft: draft);
          links[draft.bookingId] = EventLink(eventId: eventId, fingerprint: draft.fingerprint);
          created++;
          continue;
        }
        final moved = link.fingerprint != draft.fingerprint;
        final missing = verifyExisting && !moved && !await gateway.eventExists(link.eventId);
        if (!moved && !missing) continue;
        if (moved) {
          try {
            await gateway.updateEvent(eventId: link.eventId, draft: draft);
            links[draft.bookingId] = EventLink(eventId: link.eventId, fingerprint: draft.fingerprint);
            updated++;
            continue;
          } on CalendarGatewayException catch (error) {
            if (error.failure != CalendarGatewayFailure.missingEvent) rethrow;
          }
        }
        final eventId = await gateway.createEvent(calendarId: calendarId, draft: draft);
        links[draft.bookingId] = EventLink(eventId: eventId, fingerprint: draft.fingerprint);
        created++;
      }

      final stale = links.keys.where((id) => !wanted.containsKey(id)).toList();
      for (final id in stale) {
        final link = links[id];
        if (link != null) {
          try {
            await gateway.deleteEvent(link.eventId);
          } on CalendarGatewayException catch (error) {
            if (error.failure != CalendarGatewayFailure.missingEvent) rethrow;
          }
        }
        links.remove(id);
        deleted++;
      }
    } on CalendarGatewayException catch (error) {
      await store.writeLinks(links);
      return CalendarSyncReport(
        block: _blockFor(error.failure),
        created: created,
        updated: updated,
        deleted: deleted,
      );
    }

    await store.writeLinks(links);
    return CalendarSyncReport(created: created, updated: updated, deleted: deleted);
  }

  /// Deletes one event this sync added. A missing event counts as done.
  Future<void> deleteBooking(String bookingId) async {
    final links = Map<String, EventLink>.from(await store.readLinks());
    final link = links[bookingId];
    if (link == null) return;
    try {
      if (gateway.supported) await gateway.deleteEvent(link.eventId);
    } on CalendarGatewayException catch (error) {
      if (error.failure == CalendarGatewayFailure.permission ||
          error.failure == CalendarGatewayFailure.missingCalendar) {
        return;
      }
      if (error.failure != CalendarGatewayFailure.missingEvent) return;
    }
    links.remove(bookingId);
    await store.writeLinks(links);
  }

  /// Removes every event this sync added. The links stay if the phone
  /// refused, so a later try can still find them.
  Future<CalendarSyncReport> removeAll() async {
    final links = Map<String, EventLink>.from(await store.readLinks());
    if (!gateway.supported) {
      return const CalendarSyncReport(block: CalendarSyncBlock.unsupported);
    }
    final access = await _access();
    if (access != CalendarAccess.granted) {
      return const CalendarSyncReport(block: CalendarSyncBlock.permissionDenied);
    }
    var deleted = 0;
    final remain = <String, EventLink>{};
    for (final entry in links.entries) {
      try {
        await gateway.deleteEvent(entry.value.eventId);
        deleted++;
      } on CalendarGatewayException catch (error) {
        if (error.failure == CalendarGatewayFailure.missingEvent) {
          deleted++;
          continue;
        }
        remain[entry.key] = entry.value;
        if (error.failure == CalendarGatewayFailure.permission ||
            error.failure == CalendarGatewayFailure.missingCalendar) {
          await store.writeLinks({...remain, ..._rest(links, entry.key)});
          return CalendarSyncReport(block: _blockFor(error.failure), deleted: deleted);
        }
      }
    }
    await store.writeLinks(remain);
    return CalendarSyncReport(deleted: deleted);
  }

  Map<String, EventLink> _rest(Map<String, EventLink> links, String from) {
    final keys = links.keys.toList();
    final start = keys.indexOf(from);
    final rest = <String, EventLink>{};
    for (var i = start + 1; i < keys.length; i++) {
      rest[keys[i]] = links[keys[i]]!;
    }
    return rest;
  }

  Future<CalendarAccess> _access() async {
    try {
      return await gateway.access();
    } on CalendarGatewayException catch (error) {
      if (error.failure == CalendarGatewayFailure.permission) return CalendarAccess.denied;
      return CalendarAccess.denied;
    }
  }

  CalendarSyncBlock _blockFor(CalendarGatewayFailure failure) => switch (failure) {
        CalendarGatewayFailure.permission => CalendarSyncBlock.permissionDenied,
        CalendarGatewayFailure.missingCalendar => CalendarSyncBlock.calendarMissing,
        CalendarGatewayFailure.missingEvent => CalendarSyncBlock.calendarMissing,
        CalendarGatewayFailure.unavailable => CalendarSyncBlock.unsupported,
      };
}
