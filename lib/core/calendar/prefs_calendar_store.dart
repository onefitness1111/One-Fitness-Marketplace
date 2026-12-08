import "dart:convert";

import "package:shared_preferences/shared_preferences.dart";

import "calendar_sync_engine.dart";

/// The chosen calendar and the booking-to-event map stay on this phone.
class PrefsCalendarSyncStore implements CalendarSyncStore {
  PrefsCalendarSyncStore(this.userId);

  final String userId;

  String get _base => "device_cal_v1_$userId";

  @override
  Future<String?> readCalendarId() async => _prefs.then((prefs) => prefs.getString("${_base}_calendar"));

  @override
  Future<void> writeCalendarId(String? id) async {
    final prefs = await _prefs;
    if (id == null || id.isEmpty) {
      await prefs.remove("${_base}_calendar");
    } else {
      await prefs.setString("${_base}_calendar", id);
    }
  }

  @override
  Future<String?> readCalendarName() async => _prefs.then((prefs) => prefs.getString("${_base}_name"));

  @override
  Future<void> writeCalendarName(String? name) async {
    final prefs = await _prefs;
    if (name == null || name.isEmpty) {
      await prefs.remove("${_base}_name");
    } else {
      await prefs.setString("${_base}_name", name);
    }
  }

  @override
  Future<bool> readFeedUsed() async => _prefs.then((prefs) => prefs.getBool("${_base}_feed") ?? false);

  @override
  Future<void> writeFeedUsed(bool used) async {
    await (await _prefs).setBool("${_base}_feed", used);
  }

  @override
  Future<Map<String, EventLink>> readLinks() async {
    final raw = (await _prefs).getString("${_base}_links");
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final links = <String, EventLink>{};
      for (final entry in decoded.entries) {
        final value = entry.value;
        if (value is! Map) continue;
        final eventId = value["eventId"]?.toString() ?? "";
        final fingerprint = value["fingerprint"]?.toString() ?? "";
        if (eventId.isEmpty) continue;
        links[entry.key.toString()] = EventLink(eventId: eventId, fingerprint: fingerprint);
      }
      return links;
    } catch (_) {
      return {};
    }
  }

  @override
  Future<void> writeLinks(Map<String, EventLink> links) async {
    final encoded = jsonEncode({
      for (final entry in links.entries)
        entry.key: {"eventId": entry.value.eventId, "fingerprint": entry.value.fingerprint},
    });
    await (await _prefs).setString("${_base}_links", encoded);
  }

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();
}
