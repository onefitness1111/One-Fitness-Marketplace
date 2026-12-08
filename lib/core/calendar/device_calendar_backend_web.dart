import "calendar_sessions.dart";
import "calendar_sync_engine.dart";

/// Phones have calendars. The website does not.
DeviceCalendarGateway createDeviceCalendarGateway() => WebCalendarGateway();

class WebCalendarGateway implements DeviceCalendarGateway {
  @override
  bool get supported => false;

  @override
  Future<CalendarAccess> access() async => CalendarAccess.unsupported;

  @override
  Future<CalendarAccess> requestAccess() async => CalendarAccess.unsupported;

  @override
  Future<void> openSystemSettings() async {}

  @override
  Future<List<DeviceCalendarChoice>> writableCalendars() async => const [];

  @override
  Future<DeviceCalendarChoice> createCalendar({required String name, String? colorHex}) {
    throw CalendarGatewayException(CalendarGatewayFailure.unavailable);
  }

  @override
  Future<bool> calendarExists(String calendarId) async => false;

  @override
  Future<String> createEvent({required String calendarId, required CalendarEventDraft draft}) {
    throw CalendarGatewayException(CalendarGatewayFailure.unavailable);
  }

  @override
  Future<void> updateEvent({required String eventId, required CalendarEventDraft draft}) {
    throw CalendarGatewayException(CalendarGatewayFailure.unavailable);
  }

  @override
  Future<void> deleteEvent(String eventId) {
    throw CalendarGatewayException(CalendarGatewayFailure.unavailable);
  }

  @override
  Future<bool> eventExists(String eventId) async => false;
}
