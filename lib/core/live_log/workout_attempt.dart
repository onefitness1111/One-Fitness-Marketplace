import "dart:convert";

import "package:shared_preferences/shared_preferences.dart";
import "package:uuid/uuid.dart";

/// One open workout attempt. Drafts and live rows stay under this id so a
/// later workout on the same day cannot overwrite the earlier one.
class WorkoutAttempt {
  const WorkoutAttempt({
    required this.id,
    required this.clientId,
    required this.programId,
    required this.dayId,
    required this.sessionId,
    required this.startedAt,
  });

  final String id;
  final String clientId;
  final String programId;
  final String dayId;
  final String sessionId;
  final DateTime startedAt;

  Map<String, dynamic> toJson() => {
        "id": id,
        "clientId": clientId,
        "programId": programId,
        "dayId": dayId,
        "sessionId": sessionId,
        "startedAt": startedAt.toUtc().toIso8601String(),
      };

  static WorkoutAttempt? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw["id"]?.toString() ?? "";
    final clientId = raw["clientId"]?.toString() ?? "";
    if (id.isEmpty || clientId.isEmpty) return null;
    return WorkoutAttempt(
      id: id,
      clientId: clientId,
      programId: raw["programId"]?.toString() ?? "",
      dayId: raw["dayId"]?.toString() ?? "",
      sessionId: raw["sessionId"]?.toString() ?? "",
      startedAt: DateTime.tryParse(raw["startedAt"]?.toString() ?? "")?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
}

/// Scope key: client + program + day + session. Attempt id is stored on
/// the open attempt, not in this lookup, so a reopen finds the same draft.
String workoutAttemptScope({
  required String clientId,
  required String programId,
  required String dayId,
  required String sessionId,
}) =>
    [clientId, programId, dayId, sessionId].join("\u001f");

/// Phone-local open attempts. Closing the app or losing the network keeps
/// the same attempt until that workout is saved.
class WorkoutAttemptStore {
  WorkoutAttemptStore({this.persist, this.loadRaw});

  static final instance = WorkoutAttemptStore(
    persist: _persistPrefs,
    loadRaw: _loadPrefs,
  );

  static const prefsKey = "workout_attempt_store_v1";

  final Future<void> Function(String encoded)? persist;
  final Future<String?> Function()? loadRaw;

  final Map<String, WorkoutAttempt> _open = {};
  bool _loaded = false;
  Future<void>? _loading;

  Future<void> ensureLoaded() {
    if (_loaded) return Future.value();
    return _loading ??= () async {
      try {
        final raw = await loadRaw?.call();
        if (raw != null && raw.isNotEmpty) _read(raw);
      } catch (_) {}
      _loaded = true;
    }();
  }

  /// Returns the open attempt for this client/program/day/session, or
  /// starts a new one. A saved workout must call [clear] first so the next
  /// start gets a fresh id.
  WorkoutAttempt openOrCreate({
    required String clientId,
    required String programId,
    required String dayId,
    required String sessionId,
  }) {
    final scope = workoutAttemptScope(
      clientId: clientId,
      programId: programId,
      dayId: dayId,
      sessionId: sessionId,
    );
    final existing = _open[scope];
    if (existing != null) return existing;
    final created = WorkoutAttempt(
      id: const Uuid().v4(),
      clientId: clientId,
      programId: programId,
      dayId: dayId,
      sessionId: sessionId,
      startedAt: DateTime.now().toUtc(),
    );
    _open[scope] = created;
    _write();
    return created;
  }

  WorkoutAttempt? current({
    required String clientId,
    required String programId,
    required String dayId,
    required String sessionId,
  }) {
    return _open[workoutAttemptScope(
      clientId: clientId,
      programId: programId,
      dayId: dayId,
      sessionId: sessionId,
    )];
  }

  /// Drops only this completed attempt. Other programs, days, and sessions
  /// keep their drafts.
  void clear({
    required String clientId,
    required String programId,
    required String dayId,
    required String sessionId,
  }) {
    final scope = workoutAttemptScope(
      clientId: clientId,
      programId: programId,
      dayId: dayId,
      sessionId: sessionId,
    );
    if (_open.remove(scope) != null) _write();
  }

  void debugReset() {
    _open.clear();
    _loaded = true;
    _loading = Future.value();
  }

  void _write() {
    final saver = persist;
    if (saver == null) return;
    final encoded = jsonEncode({
      for (final e in _open.entries) e.key: e.value.toJson(),
    });
    saver(encoded);
  }

  void _read(String encoded) {
    final decoded = jsonDecode(encoded);
    if (decoded is! Map) return;
    decoded.forEach((key, value) {
      final attempt = WorkoutAttempt.fromJson(value);
      final scope = key?.toString() ?? "";
      if (attempt == null || scope.isEmpty) return;
      _open[scope] = attempt;
    });
  }

  static Future<void> _persistPrefs(String encoded) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefsKey, encoded);
  }

  static Future<String?> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(prefsKey);
  }
}
