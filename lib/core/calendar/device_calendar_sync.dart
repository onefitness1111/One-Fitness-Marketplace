import "dart:async";

import "package:flutter/foundation.dart";

import "../../data/models/booking.dart";
import "../../data/models/client_info.dart";
import "../../data/models/trainer.dart";
import "../../data/providers/client_providers.dart";
import "../../data/providers/platform_settings_provider.dart";
import "../../data/providers/trainer_providers.dart";
import "../supabase/supabase_service.dart";
import "calendar_sessions.dart";
import "calendar_sync_engine.dart";
import "calendar_sync_hooks.dart";
import "device_calendar_backend.dart";
import "prefs_calendar_store.dart";

enum DeviceCalendarIssue { none, permission, missingCalendar, needsChoice, saveFailed, createFailed, readFailed }

class DeviceCalendarStatus {
  const DeviceCalendarStatus({
    this.supported = false,
    this.accountOn = false,
    this.busy = false,
    this.calendarName,
    this.issue = DeviceCalendarIssue.none,
  });

  final bool supported;
  final bool accountOn;
  final bool busy;
  final String? calendarName;
  final DeviceCalendarIssue issue;

  bool get needsAttention =>
      accountOn &&
      (issue == DeviceCalendarIssue.permission ||
          issue == DeviceCalendarIssue.missingCalendar ||
          issue == DeviceCalendarIssue.needsChoice ||
          issue == DeviceCalendarIssue.readFailed);

  String? get message => switch (issue) {
        DeviceCalendarIssue.permission =>
          "Calendar access is off, so sessions can't be added yet.",
        DeviceCalendarIssue.missingCalendar =>
          "The calendar you chose isn't on this phone anymore.",
        DeviceCalendarIssue.needsChoice => "Choose a calendar and your sessions will be added.",
        DeviceCalendarIssue.saveFailed =>
          "Couldn't save this on your account. Try again in a moment.",
        DeviceCalendarIssue.createFailed =>
          "Couldn't create a ONE Fitness calendar. Pick another one.",
        DeviceCalendarIssue.readFailed => "Couldn't read the calendars on this phone.",
        DeviceCalendarIssue.none => null,
      };

  DeviceCalendarStatus copyWith({
    bool? supported,
    bool? accountOn,
    bool? busy,
    String? calendarName,
    bool clearName = false,
    DeviceCalendarIssue? issue,
  }) =>
      DeviceCalendarStatus(
        supported: supported ?? this.supported,
        accountOn: accountOn ?? this.accountOn,
        busy: busy ?? this.busy,
        calendarName: clearName ? null : (calendarName ?? this.calendarName),
        issue: issue ?? this.issue,
      );
}

/// The account flag. Null from [read] means the server couldn't be asked,
/// which must not be treated as "off" or the phone would drop events.
abstract class CalendarAccount {
  Future<bool?> read();
  Future<void> write(bool on);
  Future<bool> feedExists();
}

class SupabaseCalendarAccount implements CalendarAccount {
  @override
  Future<bool?> read() async {
    try {
      final value = await SupabaseService.client.rpc("my_device_calendar_sync");
      if (value is bool) return value;
    } catch (_) {}
    try {
      final id = SupabaseService.currentUser?.id;
      if (id == null || id.isEmpty) return null;
      final row = await SupabaseService.client
          .from("profiles")
          .select("device_calendar_sync")
          .eq("id", id)
          .maybeSingle();
      if (row == null) return false;
      return row["device_calendar_sync"] == true;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(bool on) async {
    try {
      await SupabaseService.client.rpc("set_my_device_calendar_sync", params: {"p_on": on});
      return;
    } catch (_) {}
    final id = SupabaseService.currentUser?.id;
    if (id == null || id.isEmpty) throw Exception("Not signed in.");
    await SupabaseService.client.from("profiles").update({"device_calendar_sync": on}).eq("id", id);
  }

  @override
  Future<bool> feedExists() async {
    try {
      final value = await SupabaseService.client.rpc("my_calendar_feed_exists");
      return value == true;
    } catch (_) {
      return false;
    }
  }
}

/// Keeps the phone calendar in step with bookings. Calendar failures are
/// reported on [status] and never thrown to the booking screens.
class DeviceCalendarSync {
  DeviceCalendarSync({
    DeviceCalendarGateway? gateway,
    CalendarSyncStore? store,
    CalendarAccount? account,
    this.testUserId,
    bool install = false,
  })  : _gateway = gateway ?? createDeviceCalendarGateway(),
        _store = store,
        _account = account ?? SupabaseCalendarAccount() {
    _flagUser = testUserId;
    if (install) installHooks();
  }

  static final DeviceCalendarSync instance = DeviceCalendarSync(install: true);

  final DeviceCalendarGateway _gateway;
  final CalendarSyncStore? _store;
  final CalendarAccount _account;
  final String? testUserId;

  final ValueNotifier<DeviceCalendarStatus> status = ValueNotifier(const DeviceCalendarStatus());

  bool offeredThisSession = false;
  bool feedNoteShown = false;
  bool _promptOpen = false;

  dynamic _ref;
  String? _flagUser;
  bool? _accountOn;
  DeviceCalendarIssue _issue = DeviceCalendarIssue.none;
  final Set<String> _suppressed = {};
  Future<void> _tail = Future<void>.value();
  CalendarSyncEngine? _engine;
  CalendarSyncStore? _engineStore;
  PrefsCalendarSyncStore? _prefsStore;

  bool get supported => _gateway.supported;

  void installHooks() {
    CalendarSyncHooks.saved = (booking) {
      unawaited(includeBooking(booking));
    };
    CalendarSyncHooks.removed = (id) {
      unawaited(dropBooking(id));
    };
    CalendarSyncHooks.changed = () {
      final ref = _ref;
      if (ref != null) unawaited(reconcileFrom(ref));
    };
  }

  void poke(dynamic ref) {
    unawaited(reconcileFrom(ref));
  }

  Future<void> reconcileFrom(dynamic ref, {bool verify = false}) {
    return _lock(() async {
      try {
        await _applyUnlocked(ref, verify: verify);
      } catch (_) {}
    });
  }

  Future<void> includeBooking(Booking booking) {
    return _lock(() async {
      try {
        _suppressed.remove(booking.id);
        final ref = _ref;
        if (ref == null) return;
        await _applyUnlocked(ref, extra: [booking]);
      } catch (_) {}
    });
  }

  Future<void> dropBooking(String bookingId) {
    return _lock(() async {
      try {
        final userId = _activeUser();
        final on = userId != null && await _flag() == true;
        _suppressed.add(bookingId);
        if (on) await _engineFor(userId).deleteBooking(bookingId);
        final ref = _ref;
        if (ref != null) await _applyUnlocked(ref);
      } catch (_) {}
    });
  }

  /// Used by tests. Production goes through [reconcileFrom].
  Future<CalendarSyncReport?> applyBookings({
    required String userId,
    required CalendarSyncAudience audience,
    required List<Booking> bookings,
    required Map<String, String> coachTitles,
    required Map<String, String> clientNames,
    required String timeZone,
    String? sinceIso,
    bool verify = false,
    bool? enabled,
  }) {
    return _lock(() async {
      if (enabled != null) _accountOn = enabled;
      if (await _flag() != true) return null;
      return _sync(
        userId: userId,
        audience: audience,
        bookings: bookings,
        coachTitles: coachTitles,
        clientNames: clientNames,
        timeZone: timeZone,
        sinceIso: sinceIso ?? calendarWindowStart(DateTime.now().toUtc()),
        verify: verify,
      );
    });
  }

  Future<void> refresh() async {
    if (!supported) {
      _accountOn = false;
      _issue = DeviceCalendarIssue.none;
      _publish(clearName: true);
      return;
    }
    final flag = await _account.read();
    if (flag == null) return;
    _accountOn = flag;
    _flagUser = _activeUser();
    if (!flag) {
      _issue = DeviceCalendarIssue.none;
      _publish(clearName: true);
      return;
    }
    final userId = _activeUser();
    if (userId == null) return;
    final store = _storeFor(userId);
    final name = await store.readCalendarName();
    final id = await store.readCalendarId();
    if (id == null || id.isEmpty) {
      _issue = DeviceCalendarIssue.needsChoice;
      _publish(calendarName: name, clearName: name == null);
      return;
    }
    try {
      final access = await _gateway.access();
      if (access != CalendarAccess.granted) {
        _issue = DeviceCalendarIssue.permission;
      } else if (!await _gateway.calendarExists(id)) {
        _issue = DeviceCalendarIssue.missingCalendar;
      } else if (_issue == DeviceCalendarIssue.permission ||
          _issue == DeviceCalendarIssue.missingCalendar ||
          _issue == DeviceCalendarIssue.needsChoice) {
        _issue = DeviceCalendarIssue.none;
      }
    } catch (_) {
      _issue = DeviceCalendarIssue.readFailed;
    }
    _publish(calendarName: name);
  }

  Future<CalendarAccess> requestAccess() async {
    if (!supported) return CalendarAccess.unsupported;
    try {
      final current = await _gateway.access();
      if (current == CalendarAccess.granted) return current;
      return await _gateway.requestAccess();
    } catch (_) {
      return CalendarAccess.denied;
    }
  }

  Future<List<DeviceCalendarChoice>> writableCalendars() => _gateway.writableCalendars();

  Future<DeviceCalendarChoice> createOneFitnessCalendar() async {
    final existing = await _gateway.writableCalendars();
    for (final calendar in existing) {
      if (calendar.name == oneFitnessCalendarName) return calendar;
    }
    return _gateway.createCalendar(name: oneFitnessCalendarName, colorHex: oneFitnessCalendarColor);
  }

  Future<String?> useCalendar(DeviceCalendarChoice choice) {
    return _lock(() async {
      try {
        await _account.write(true);
      } catch (_) {
        _issue = DeviceCalendarIssue.saveFailed;
        _publish();
        return "Couldn't save this on your account. Try again in a moment.";
      }
      _accountOn = true;
      final userId = _activeUser();
      _flagUser = userId;
      if (userId == null) return "Not signed in.";
      final engine = _engineFor(userId);
      final previous = await engine.store.readCalendarId();
      if (previous != null && previous.isNotEmpty && previous != choice.id) {
        await engine.removeAll();
      }
      await engine.store.writeCalendarId(choice.id);
      await engine.store.writeCalendarName(choice.name);
      _issue = DeviceCalendarIssue.none;
      _publish(calendarName: choice.name);
      final ref = _ref;
      if (ref != null) await _applyUnlocked(ref, verify: true);
      return null;
    });
  }

  Future<String?> turnOff({required bool removeEvents}) {
    return _lock(() async {
      try {
        await _account.write(false);
      } catch (_) {
        _issue = DeviceCalendarIssue.saveFailed;
        _publish();
        return "Couldn't save this on your account. Try again in a moment.";
      }
      _accountOn = false;
      if (removeEvents) {
        final userId = _activeUser();
        if (userId != null) await _engineFor(userId).removeAll();
      }
      _issue = DeviceCalendarIssue.none;
      _publish(clearName: true);
      return null;
    });
  }

  Future<void> noteFeedUsed() async {
    final userId = _activeUser();
    if (userId == null) return;
    await _storeFor(userId).writeFeedUsed(true);
  }

  Future<bool> subscribedFeed() async {
    final userId = _activeUser();
    if (userId != null && await _storeFor(userId).readFeedUsed()) return true;
    return _account.feedExists();
  }

  Future<void> openSystemSettings() async {
    try {
      await _gateway.openSystemSettings();
    } catch (_) {}
  }

  bool beginPrompt() {
    if (_promptOpen) return false;
    _promptOpen = true;
    return true;
  }

  void endPrompt() {
    _promptOpen = false;
  }

  void markIssue(DeviceCalendarIssue issue) {
    _issue = issue;
    _publish();
  }

  Future<T> _lock<T>(Future<T> Function() body) {
    final run = _tail.then((_) => body());
    _tail = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<void> _applyUnlocked(
    dynamic ref, {
    List<Booking> extra = const [],
    bool verify = false,
  }) async {
    _ref = ref;
    try {
      if (!_sessionOpen(ref)) return;
      if (await _flag() != true) return;
      final scope = _scope(ref);
      if (scope == null) return;
      final bookings = <Booking>[...List<Booking>.from(ref.read(allBookingsProvider) as List)];
      for (final booking in extra) {
        if (!bookings.any((row) => row.id == booking.id)) bookings.add(booking);
      }
      if (!_live(bookings)) return;
      await _sync(
        userId: scope.userId,
        audience: scope.audience,
        bookings: bookings,
        coachTitles: _coachTitles(ref),
        clientNames: _clientNames(ref),
        timeZone: (ref.read(platformSettingsProvider).businessTimeZone as String?) ?? "America/Los_Angeles",
        sinceIso: calendarWindowStart(DateTime.now().toUtc()),
        verify: verify,
      );
    } catch (_) {
      _issue = DeviceCalendarIssue.readFailed;
      _publish();
    }
  }

  Future<CalendarSyncReport?> _sync({
    required String userId,
    required CalendarSyncAudience audience,
    required List<Booking> bookings,
    required Map<String, String> coachTitles,
    required Map<String, String> clientNames,
    required String timeZone,
    required String sinceIso,
    required bool verify,
  }) async {
    final suppressed = Set<String>.of(_suppressed);
    final drafts = buildCalendarDrafts(
      bookings: bookings,
      userId: userId,
      audience: audience,
      sinceIso: sinceIso,
      timeZone: timeZone,
      coachTitles: coachTitles,
      clientNames: clientNames,
    ).where((draft) => !suppressed.contains(draft.bookingId)).toList();
    final storeUser = _activeUser() ?? userId;
    final report = await _engineFor(storeUser).reconcile(
      calendarId: await _storeFor(storeUser).readCalendarId(),
      desired: drafts,
      verifyExisting: verify,
    );
    _suppressed.removeAll(suppressed);
    _issue = switch (report.block) {
      CalendarSyncBlock.permissionDenied => DeviceCalendarIssue.permission,
      CalendarSyncBlock.calendarMissing => DeviceCalendarIssue.missingCalendar,
      CalendarSyncBlock.needsChoice => DeviceCalendarIssue.needsChoice,
      CalendarSyncBlock.unsupported => _issue,
      null => _cleared(_issue),
    };
    final name = await _storeFor(storeUser).readCalendarName();
    _publish(calendarName: name);
    return report;
  }

  DeviceCalendarIssue _cleared(DeviceCalendarIssue issue) {
    if (issue == DeviceCalendarIssue.permission ||
        issue == DeviceCalendarIssue.missingCalendar ||
        issue == DeviceCalendarIssue.needsChoice ||
        issue == DeviceCalendarIssue.readFailed) {
      return DeviceCalendarIssue.none;
    }
    return issue;
  }

  Future<bool?> _flag() async {
    final user = _activeUser();
    if (user == null) return null;
    if (_flagUser != user) {
      _flagUser = user;
      _accountOn = null;
      _suppressed.clear();
    }
    if (_accountOn != null) return _accountOn;
    final value = await _account.read();
    if (value != null) _accountOn = value;
    return value;
  }

  String? _activeUser() {
    if (testUserId != null && testUserId!.isNotEmpty) return testUserId;
    try {
      final id = SupabaseService.currentUser?.id;
      if (id == null || id.isEmpty) return null;
      return id;
    } catch (_) {
      return null;
    }
  }

  bool _sessionOpen(dynamic ref) {
    if (_activeUser() == null) return false;
    try {
      if (ref.read(clientSignedInProvider) == true) return true;
      return ref.read(trainerAuthProvider) != null;
    } catch (_) {
      return false;
    }
  }

  ({String userId, CalendarSyncAudience audience})? _scope(dynamic ref) {
    try {
      if (ref.read(clientSignedInProvider) == true && ref.read(trainerAuthProvider) == null) {
        final id = (ref.read(clientInfoProvider).id as String?) ?? "";
        if (id.isEmpty) return null;
        return (userId: id, audience: CalendarSyncAudience.client);
      }
      final auth = ref.read(trainerAuthProvider) as String?;
      if (auth == null || auth.isEmpty) return null;
      if (auth == "owner") {
        final id = _activeUser();
        if (id == null) return null;
        return (userId: id, audience: CalendarSyncAudience.staff);
      }
      return (userId: auth, audience: CalendarSyncAudience.staff);
    } catch (_) {
      return null;
    }
  }

  Map<String, String> _coachTitles(dynamic ref) {
    final trainers = List<Trainer>.from(ref.read(trainersProvider) as List);
    return {for (final trainer in trainers) trainer.id: trainer.displayTitle};
  }

  /// Roster display names only. Email and phone are never copied.
  Map<String, String> _clientNames(dynamic ref) {
    final roster = List<ClientInfo>.from(ref.read(trainerRosterProvider) as List);
    return {for (final client in roster) client.id: client.name};
  }

  bool _live(List<Booking> bookings) {
    for (final booking in bookings) {
      if (booking.id.startsWith("bk-") ||
          booking.clientId.startsWith("demo-") ||
          booking.trainerId.startsWith("demo-")) {
        return false;
      }
    }
    return true;
  }

  CalendarSyncStore _storeFor(String userId) {
    final injected = _store;
    if (injected != null) return injected;
    final prefs = _prefsStore;
    if (prefs != null && prefs.userId == userId) return prefs;
    return _prefsStore = PrefsCalendarSyncStore(userId);
  }

  CalendarSyncEngine _engineFor(String userId) {
    final store = _storeFor(userId);
    if (_engine != null && identical(_engineStore, store)) return _engine!;
    _engineStore = store;
    return _engine = CalendarSyncEngine(gateway: _gateway, store: store);
  }

  void _publish({String? calendarName, bool clearName = false}) {
    status.value = DeviceCalendarStatus(
      supported: supported,
      accountOn: _accountOn == true,
      busy: status.value.busy,
      calendarName: clearName ? null : (calendarName ?? status.value.calendarName),
      issue: _issue,
    );
  }
}

void pokeDeviceCalendar(dynamic ref) {
  DeviceCalendarSync.instance.poke(ref);
}
