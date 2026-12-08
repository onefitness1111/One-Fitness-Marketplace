import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/calendar/calendar_sessions.dart";
import "package:onefitness/core/calendar/calendar_sync_engine.dart";
import "package:onefitness/core/calendar/device_calendar_sync.dart";
import "package:onefitness/data/models/booking.dart";

void main() {
  test("gym wall time becomes the right UTC instant", () {
    expect(
      gymWallToUtc("2026-01-15", 10 * 60, "America/Los_Angeles"),
      DateTime.utc(2026, 1, 15, 18),
    );
    expect(
      gymWallToUtc("2026-07-15", 10 * 60, "America/Los_Angeles"),
      DateTime.utc(2026, 7, 15, 17),
    );
    expect(
      gymWallToUtc("2026-01-15", 10 * 60, "America/New_York"),
      DateTime.utc(2026, 1, 15, 15),
    );
  });

  test("cancel marks leave the calendar and a no-show stays", () {
    expect(attendanceCancelsSession("early-cancel"), isTrue);
    expect(attendanceCancelsSession("late-cancel"), isTrue);
    expect(attendanceCancelsSession("coach-cancelled"), isTrue);
    expect(attendanceCancelsSession("no-show"), isFalse);
    expect(bookingLeavesCalendar(_booking(id: "1", status: "cancelled")), isTrue);
    expect(bookingLeavesCalendar(_booking(id: "2", attendance: "early-cancel")), isTrue);
    expect(bookingLeavesCalendar(_booking(id: "3", attendance: "no-show")), isFalse);
  });

  test("a client event uses the coach display title and names ONE Fitness", () {
    final drafts = buildCalendarDrafts(
      bookings: [_booking(id: "b1", location: "555-010-0199")],
      userId: "client-1",
      audience: CalendarSyncAudience.client,
      sinceIso: "2026-01-01",
      timeZone: "America/Los_Angeles",
      coachTitles: const {"coach-1": "Coach Chris"},
      clientNames: const {"client-1": "Aiden Park"},
    );
    expect(drafts, hasLength(1));
    expect(drafts.single.title, "One-on-One · Boxing — Coach Chris");
    expect(drafts.single.title.contains("Christopher"), isFalse);
    expect(drafts.single.note, contains("Booked through ONE Fitness."));
    expect(drafts.single.note, contains("Coach: Coach Chris"));
    expect(drafts.single.location, isNull);
    expect(drafts.single.startUtc, DateTime.utc(2026, 12, 10, 18));
    expect(drafts.single.endUtc, DateTime.utc(2026, 12, 10, 19));
  });

  test("a staff event names the client, never an email or a phone", () {
    final email = buildCalendarDrafts(
      bookings: [_booking(id: "b1"), _booking(id: "other", client: "client-2", trainer: "coach-2")],
      userId: "coach-1",
      audience: CalendarSyncAudience.staff,
      sinceIso: "2026-01-01",
      timeZone: "America/Los_Angeles",
      coachTitles: const {"coach-1": "Coach Chris"},
      clientNames: const {"client-1": "aiden@example.com", "client-2": "Blair"},
    );
    expect(email, hasLength(1));
    expect(email.single.title, "One-on-One · Boxing");
    expect(email.single.title.contains("@"), isFalse);
    expect(email.single.note.contains("@"), isFalse);
    expect(email.single.note, contains("Booked through ONE Fitness."));

    final phone = buildCalendarDrafts(
      bookings: [_booking(id: "b1")],
      userId: "coach-1",
      audience: CalendarSyncAudience.staff,
      sinceIso: "2026-01-01",
      timeZone: "America/Los_Angeles",
      coachTitles: const {"coach-1": "Coach Chris"},
      clientNames: const {"client-1": "555-010-0199"},
    );
    expect(phone.single.note.contains("555"), isFalse);
    expect(phone.single.title.contains("555"), isFalse);

    final named = buildCalendarDrafts(
      bookings: [_booking(id: "b1")],
      userId: "coach-1",
      audience: CalendarSyncAudience.staff,
      sinceIso: "2026-01-01",
      timeZone: "America/Los_Angeles",
      coachTitles: const {"coach-1": "Coach Chris"},
      clientNames: const {"client-1": "Aiden Park"},
    );
    expect(named.single.title, "One-on-One · Boxing — Aiden Park");
    expect(named.single.note, contains("Client: Aiden Park"));
    expect(named.single.title.contains("Christopher"), isFalse);
  });

  test("old sessions and cancel attendance are left out", () {
    final now = DateTime.utc(2026, 12, 8);
    final drafts = buildCalendarDrafts(
      bookings: [
        _booking(id: "soon", date: "2026-12-20"),
        _booking(id: "recent", date: "2026-11-20"),
        _booking(id: "old", date: "2026-10-01"),
        _booking(id: "late", attendance: "late-cancel"),
        _booking(id: "early", attendance: "early-cancel"),
        _booking(id: "coach", attendance: "coach-cancelled"),
        _booking(id: "gone", status: "cancelled"),
        _booking(id: "missed", attendance: "no-show"),
      ],
      userId: "client-1",
      audience: CalendarSyncAudience.client,
      sinceIso: calendarWindowStart(now),
      timeZone: "America/Los_Angeles",
      coachTitles: const {"coach-1": "Coach Chris"},
      clientNames: const {},
    );
    expect(drafts.map((draft) => draft.bookingId), ["soon", "recent", "missed"]);
  });

  test("reconcile adds, skips duplicates, moves, and removes", () async {
    final calendar = _FakeCalendar();
    final store = _MemoryStore();
    final engine = CalendarSyncEngine(gateway: calendar, store: store);
    await store.writeCalendarId("cal");

    final first = _draft("b1", hour: 18);
    final created = await engine.reconcile(calendarId: "cal", desired: [first]);
    expect(created.created, 1);
    expect(calendar.events, hasLength(1));

    final again = await engine.reconcile(calendarId: "cal", desired: [first]);
    expect(again.created, 0);
    expect(again.updated, 0);
    expect(again.deleted, 0);
    expect(calendar.events, hasLength(1));

    final moved = _draft("b1", hour: 20);
    final updated = await engine.reconcile(calendarId: "cal", desired: [moved]);
    expect(updated.updated, 1);
    expect(calendar.events, hasLength(1));
    expect(calendar.events.values.single.startUtc, moved.startUtc);

    final rescheduled = _draft("b2", hour: 21);
    final shifted = await engine.reconcile(calendarId: "cal", desired: [rescheduled]);
    expect(shifted.deleted, 1);
    expect(shifted.created, 1);
    expect(calendar.events, hasLength(1));
    expect(calendar.ops.where((op) => op.startsWith("delete")), isNotEmpty);
    final links = await store.readLinks();
    expect(links.keys, ["b2"]);

    final removed = await engine.reconcile(calendarId: "cal", desired: const []);
    expect(removed.deleted, 1);
    expect(calendar.events, isEmpty);
    expect(await store.readLinks(), isEmpty);
  });

  test("a deleted phone event is put back on the next check", () async {
    final calendar = _FakeCalendar();
    final store = _MemoryStore();
    final engine = CalendarSyncEngine(gateway: calendar, store: store);
    final draft = _draft("b1");
    await engine.reconcile(calendarId: "cal", desired: [draft]);
    calendar.events.clear();
    final report = await engine.reconcile(calendarId: "cal", desired: [draft], verifyExisting: true);
    expect(report.created, 1);
    expect(calendar.events, hasLength(1));
  });

  test("permission and a missing calendar do not throw", () async {
    final calendar = _FakeCalendar()..accessState = CalendarAccess.denied;
    final engine = CalendarSyncEngine(gateway: calendar, store: _MemoryStore());
    final denied = await engine.reconcile(calendarId: "cal", desired: [_draft("b1")]);
    expect(denied.block, CalendarSyncBlock.permissionDenied);
    expect(calendar.events, isEmpty);

    calendar.accessState = CalendarAccess.granted;
    calendar.exists = false;
    final missing = await engine.reconcile(calendarId: "cal", desired: [_draft("b1")]);
    expect(missing.block, CalendarSyncBlock.calendarMissing);
    expect(calendar.events, isEmpty);

    final unpicked = await engine.reconcile(calendarId: null, desired: [_draft("b1")]);
    expect(unpicked.block, CalendarSyncBlock.needsChoice);
  });

  test("turning sync off keeps events unless asked to remove them", () async {
    final calendar = _FakeCalendar();
    final store = _MemoryStore();
    final account = _FakeAccount();
    final sync = DeviceCalendarSync(
      gateway: calendar,
      store: store,
      account: account,
      testUserId: "client-1",
    );
    await sync.applyBookings(
      userId: "client-1",
      audience: CalendarSyncAudience.client,
      bookings: [_booking(id: "b1")],
      coachTitles: const {"coach-1": "Coach Chris"},
      clientNames: const {},
      timeZone: "America/Los_Angeles",
      sinceIso: "2026-01-01",
      enabled: true,
    );
    expect(calendar.events, hasLength(1));

    expect(await sync.turnOff(removeEvents: false), isNull);
    expect(account.value, isFalse);
    expect(calendar.events, hasLength(1));
    await sync.applyBookings(
      userId: "client-1",
      audience: CalendarSyncAudience.client,
      bookings: [_booking(id: "b1"), _booking(id: "b2")],
      coachTitles: const {"coach-1": "Coach Chris"},
      clientNames: const {},
      timeZone: "America/Los_Angeles",
      sinceIso: "2026-01-01",
    );
    expect(calendar.events, hasLength(1));

    account.value = true;
    await sync.applyBookings(
      userId: "client-1",
      audience: CalendarSyncAudience.client,
      bookings: [_booking(id: "b1")],
      coachTitles: const {"coach-1": "Coach Chris"},
      clientNames: const {},
      timeZone: "America/Los_Angeles",
      sinceIso: "2026-01-01",
      enabled: true,
    );
    expect(await sync.turnOff(removeEvents: true), isNull);
    expect(calendar.events, isEmpty);
  });

  test("a cancel still on the list is taken off, and a stale list does not put it back", () async {
    final calendar = _FakeCalendar();
    final store = _MemoryStore();
    final sync = DeviceCalendarSync(
      gateway: calendar,
      store: store,
      account: _FakeAccount(),
      testUserId: "client-1",
    );
    Future<void> apply(List<Booking> bookings) => sync.applyBookings(
          userId: "client-1",
          audience: CalendarSyncAudience.client,
          bookings: bookings,
          coachTitles: const {"coach-1": "Coach Chris"},
          clientNames: const {},
          timeZone: "America/Los_Angeles",
          sinceIso: "2026-01-01",
          enabled: true,
        );
    await apply([_booking(id: "b1")]);
    expect(calendar.events, hasLength(1));

    await sync.dropBooking("b1");
    await apply([_booking(id: "b1")]);
    expect(calendar.events, isEmpty);

    await apply([_booking(id: "b1", attendance: "late-cancel")]);
    expect(calendar.events, isEmpty);
  });

  test("the migration grants only the new flag", () {
    final sql = File("supabase/migrations/20261208040000_device_calendar_sync.sql").readAsStringSync();
    expect(sql, contains("add column if not exists device_calendar_sync boolean not null default false"));
    expect(sql, contains("grant select (device_calendar_sync) on table public.profiles to authenticated"));
    expect(sql, contains("grant update (device_calendar_sync) on table public.profiles to authenticated"));
    expect(sql, contains("where p.id = (select auth.uid())"));
    expect(sql, contains("where id = (select auth.uid())"));
    expect(sql, contains("revoke select (device_calendar_sync, device_calendar_sync_updated_at)"));
    expect(sql, contains("update (device_calendar_sync, device_calendar_sync_updated_at)"));
    expect(sql, contains("aclexplode(a.attacl)"));
    expect(sql, contains("r.rolname = 'anon'"));
    expect(sql.contains("has_column_privilege('anon'"), isFalse);
    expect(sql.toLowerCase().contains("revoke update on table public.profiles from anon"), isFalse);
    expect(sql.toLowerCase().contains("revoke update on public.profiles from anon"), isFalse);
    expect(sql.toLowerCase().contains("grant select (email"), isFalse);
    expect(sql.toLowerCase().contains("grant select (phone"), isFalse);
    expect(sql.toLowerCase().contains("grant select (name"), isFalse);
    expect(sql.toLowerCase().contains("grant select (first_name"), isFalse);
    expect(sql.toLowerCase().contains("grant select (last_name"), isFalse);
    expect(sql, contains("must not make contact columns readable"));
  });
}

Booking _booking({
  required String id,
  String client = "client-1",
  String trainer = "coach-1",
  String date = "2026-12-10",
  int slot = 600,
  String? attendance,
  String status = "confirmed",
  String? location,
}) =>
    Booking(
      id: id,
      clientId: client,
      trainerId: trainer,
      date: date,
      slot: slot,
      sessionType: "one-on-one",
      discipline: "boxing",
      status: status,
      attendanceStatus: attendance,
      locationName: location,
      durationMin: 60,
    );

CalendarEventDraft _draft(String id, {int hour = 18}) => CalendarEventDraft(
      bookingId: id,
      title: "Session",
      startUtc: DateTime.utc(2026, 12, 10, hour),
      endUtc: DateTime.utc(2026, 12, 10, hour + 1),
      note: "Booked through ONE Fitness.",
    );

class _FakeAccount implements CalendarAccount {
  bool? value = true;

  @override
  Future<bool> feedExists() async => false;

  @override
  Future<bool?> read() async => value;

  @override
  Future<void> write(bool on) async {
    value = on;
  }
}

class _MemoryStore implements CalendarSyncStore {
  String? id = "cal";
  String? name = "Personal";
  bool feed = false;
  Map<String, EventLink> links = {};

  @override
  Future<String?> readCalendarId() async => id;

  @override
  Future<void> writeCalendarId(String? value) async => id = value;

  @override
  Future<String?> readCalendarName() async => name;

  @override
  Future<void> writeCalendarName(String? value) async => name = value;

  @override
  Future<bool> readFeedUsed() async => feed;

  @override
  Future<void> writeFeedUsed(bool used) async => feed = used;

  @override
  Future<Map<String, EventLink>> readLinks() async => Map<String, EventLink>.from(links);

  @override
  Future<void> writeLinks(Map<String, EventLink> value) async {
    links = Map<String, EventLink>.from(value);
  }
}

class _FakeCalendar implements DeviceCalendarGateway {
  CalendarAccess accessState = CalendarAccess.granted;
  bool exists = true;
  final events = <String, CalendarEventDraft>{};
  final ops = <String>[];
  int seq = 0;

  @override
  bool get supported => true;

  void _guard() {
    if (accessState != CalendarAccess.granted) {
      throw CalendarGatewayException(CalendarGatewayFailure.permission);
    }
    if (!exists) throw CalendarGatewayException(CalendarGatewayFailure.missingCalendar);
  }

  @override
  Future<CalendarAccess> access() async => accessState;

  @override
  Future<CalendarAccess> requestAccess() async => accessState;

  @override
  Future<void> openSystemSettings() async {}

  @override
  Future<List<DeviceCalendarChoice>> writableCalendars() async {
    _guard();
    return const [DeviceCalendarChoice(id: "cal", name: "Personal")];
  }

  @override
  Future<DeviceCalendarChoice> createCalendar({required String name, String? colorHex}) async {
    _guard();
    return DeviceCalendarChoice(id: "made", name: name);
  }

  @override
  Future<bool> calendarExists(String calendarId) async {
    _guard();
    return calendarId == "cal";
  }

  @override
  Future<String> createEvent({required String calendarId, required CalendarEventDraft draft}) async {
    _guard();
    final eventId = "evt-${++seq}";
    events[eventId] = draft;
    ops.add("create $eventId ${draft.bookingId}");
    return eventId;
  }

  @override
  Future<void> updateEvent({required String eventId, required CalendarEventDraft draft}) async {
    _guard();
    if (!events.containsKey(eventId)) {
      throw CalendarGatewayException(CalendarGatewayFailure.missingEvent);
    }
    events[eventId] = draft;
    ops.add("update $eventId ${draft.bookingId}");
  }

  @override
  Future<void> deleteEvent(String eventId) async {
    _guard();
    if (events.remove(eventId) == null) {
      throw CalendarGatewayException(CalendarGatewayFailure.missingEvent);
    }
    ops.add("delete $eventId");
  }

  @override
  Future<bool> eventExists(String eventId) async {
    _guard();
    return events.containsKey(eventId);
  }
}
