import "package:device_calendar_plus/device_calendar_plus.dart";

import "../platform/host_platform.dart";
import "calendar_sessions.dart";
import "calendar_sync_engine.dart";

/// device_calendar_plus is the maintained calendar plugin. device_calendar
/// is no longer maintained, and add_2_calendar only opens an editor.
DeviceCalendarGateway createDeviceCalendarGateway() => PlusCalendarGateway();

class PlusCalendarGateway implements DeviceCalendarGateway {
  PlusCalendarGateway({DeviceCalendar? plugin}) : _plugin = plugin;

  final DeviceCalendar? _plugin;

  DeviceCalendar get _calendar => _plugin ?? DeviceCalendar.instance;

  @override
  bool get supported => hostIsIOS || hostIsAndroid;

  @override
  Future<CalendarAccess> access() => _run(() async => _map(await _calendar.hasPermissions()));

  @override
  Future<CalendarAccess> requestAccess() => _run(
        () async => _map(await _calendar.requestPermissions(level: CalendarAccessLevel.full)),
      );

  @override
  Future<void> openSystemSettings() => _run(() => _calendar.openAppSettings());

  @override
  Future<List<DeviceCalendarChoice>> writableCalendars() => _run(() async {
        final calendars = await _calendar.listCalendars();
        return [
          for (final calendar in calendars)
            if (!calendar.readOnly && !calendar.hidden && calendar.name.trim().isNotEmpty)
              DeviceCalendarChoice(id: calendar.id, name: calendar.name.trim()),
        ];
      });

  @override
  Future<DeviceCalendarChoice> createCalendar({required String name, String? colorHex}) => _run(() async {
        final id = await _calendar.createCalendar(name: name, colorHex: colorHex);
        return DeviceCalendarChoice(id: id, name: name);
      });

  @override
  Future<bool> calendarExists(String calendarId) => _run(() async {
        final calendars = await _calendar.listCalendars();
        for (final calendar in calendars) {
          if (calendar.id == calendarId && !calendar.readOnly) return true;
        }
        return false;
      });

  @override
  Future<String> createEvent({required String calendarId, required CalendarEventDraft draft}) => _run(
        () => _calendar.createEvent(
          calendarId: calendarId,
          title: draft.title,
          startDate: draft.startUtc.toLocal(),
          endDate: draft.endUtc.toLocal(),
          description: draft.note,
          location: draft.location,
          availability: EventAvailability.busy,
        ),
      );

  @override
  Future<void> updateEvent({required String eventId, required CalendarEventDraft draft}) => _run(
        () => _calendar.updateEvent(
          instanceId: eventId,
          title: draft.title,
          startDate: draft.startUtc.toLocal(),
          endDate: draft.endUtc.toLocal(),
          description: Patch.set(draft.note),
          location: draft.location == null ? Patch.clear() : Patch.set(draft.location!),
        ),
      );

  @override
  Future<void> deleteEvent(String eventId) => _run(() => _calendar.deleteEvent(instanceId: eventId));

  @override
  Future<bool> eventExists(String eventId) => _run(() async => await _calendar.getEvent(eventId) != null);

  CalendarAccess _map(CalendarPermissionStatus status) {
    if (status == CalendarPermissionStatus.granted) return CalendarAccess.granted;
    return CalendarAccess.denied;
  }

  CalendarGatewayFailure _failure(DeviceCalendarError code) => switch (code) {
        DeviceCalendarError.permissionDenied => CalendarGatewayFailure.permission,
        DeviceCalendarError.notFound => CalendarGatewayFailure.missingEvent,
        DeviceCalendarError.readOnly => CalendarGatewayFailure.missingCalendar,
        _ => CalendarGatewayFailure.unavailable,
      };

  Future<T> _run<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on DeviceCalendarException catch (error) {
      throw CalendarGatewayException(_failure(error.errorCode));
    } on CalendarGatewayException {
      rethrow;
    } catch (_) {
      throw CalendarGatewayException(CalendarGatewayFailure.unavailable);
    }
  }
}
