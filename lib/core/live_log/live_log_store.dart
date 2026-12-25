import "dart:async";
import "dart:convert";

import "package:shared_preferences/shared_preferences.dart";

/// One typed value, kept as the exact text that was entered.
///
/// "20" stays "20". A later reload must not replace it with an earlier
/// keystroke such as "2".
class LiveLogCell {
  const LiveLogCell({required this.raw, required this.at});
  final String raw;
  final DateTime at;

  Map<String, dynamic> toJson(String key) => {
        "k": key,
        "raw": raw,
        "at": at.toUtc().toIso8601String(),
      };

  static LiveLogCell? fromJson(Map<String, dynamic> j) {
    final at = DateTime.tryParse(j["at"]?.toString() ?? "");
    if (at == null) return null;
    return LiveLogCell(raw: j["raw"]?.toString() ?? "", at: at.toUtc());
  }
}

/// Where one open live session was left: which day, and which exercise.
///
/// This is per session (and per client in that session). It is not the old
/// global "last exercise" value, which a fresh open of a program still
/// ignores. The split picker is what shows when [started] is false.
class LiveSessionPlace {
  const LiveSessionPlace({
    this.clientId,
    this.programId,
    this.dayId,
    this.exerciseIndex = 0,
    this.started = false,
  });

  final String? clientId;
  final String? programId;
  final String? dayId;
  final int exerciseIndex;
  final bool started;

  Map<String, dynamic> toJson() => {
        "clientId": clientId,
        "programId": programId,
        "dayId": dayId,
        "exercise": exerciseIndex,
        "started": started,
      };

  static LiveSessionPlace? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final exercise = raw["exercise"];
    return LiveSessionPlace(
      clientId: raw["clientId"]?.toString(),
      programId: raw["programId"]?.toString(),
      dayId: raw["dayId"]?.toString(),
      exerciseIndex: exercise is num ? exercise.toInt() : 0,
      started: raw["started"] == true,
    );
  }
}

/// Every logged rep and weight, keyed by session + client + exercise + set.
///
/// Nothing is shared between clients, and a set is never identified by its
/// position alone. Each change is written here immediately, then this store
/// is what the screen reads when the coach comes back.
class LiveLogStore {
  LiveLogStore({this.persist, this.loadRaw});

  /// The store the running app uses. Tests build their own.
  static final instance = LiveLogStore(
    persist: _persistPrefs,
    loadRaw: _loadPrefs,
  );

  static const prefsKey = "live_log_store_v1";

  final Future<void> Function(String encoded)? persist;
  final Future<String?> Function()? loadRaw;

  final Map<String, LiveLogCell> _cells = {};
  final Map<String, LiveSessionPlace> _places = {};
  String? openClientId;
  int? openSlot;

  /// A fresh open of a program, day, or workout still starts at the first
  /// exercise. That global page is not saved. An open live session is
  /// different: its day and exercise are kept under [rememberSessionPlace]
  /// so switching sessions, or the dashboard rebuilding, can put that
  /// session back on the screen it left.
  bool _loaded = false;
  Future<void>? _loading;
  Future<void> _tail = Future<void>.value();

  static String key({
    required String sessionId,
    required String clientId,
    required String exerciseId,
    required int setIndex,
    required String field,
    String programId = "",
    String dayId = "",
    String attemptId = "",
  }) {
    if (programId.isEmpty && dayId.isEmpty && attemptId.isEmpty) {
      return [sessionId, clientId, exerciseId, "$setIndex", field].join("\u001f");
    }
    return [
      sessionId,
      clientId,
      programId,
      dayId,
      attemptId,
      exerciseId,
      "$setIndex",
      field,
    ].join("\u001f");
  }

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

  /// Saves [raw] when [at] is newer than what is already stored.
  /// Returns the text that should be shown.
  String remember({
    required String sessionId,
    required String clientId,
    required String exerciseId,
    required int setIndex,
    required String field,
    required String raw,
    required DateTime at,
    String programId = "",
    String dayId = "",
    String attemptId = "",
  }) {
    final k = key(
      sessionId: sessionId,
      clientId: clientId,
      exerciseId: exerciseId,
      setIndex: setIndex,
      field: field,
      programId: programId,
      dayId: dayId,
      attemptId: attemptId,
    );
    final cur = _cells[k];
    final stamp = at.toUtc();
    if (cur != null && !stamp.isAfter(cur.at)) return cur.raw;
    _cells[k] = LiveLogCell(raw: raw, at: stamp);
    unawaited(_write());
    return raw;
  }

  String? raw({
    required String sessionId,
    required String clientId,
    required String exerciseId,
    required int setIndex,
    required String field,
    String programId = "",
    String dayId = "",
    String attemptId = "",
  }) {
    final scoped = _cells[key(
      sessionId: sessionId,
      clientId: clientId,
      exerciseId: exerciseId,
      setIndex: setIndex,
      field: field,
      programId: programId,
      dayId: dayId,
      attemptId: attemptId,
    )]
        ?.raw;
    if (scoped != null) return scoped;
    if (programId.isEmpty && dayId.isEmpty && attemptId.isEmpty) return null;
    // Older drafts used session + client + exercise only. Read them once so
    // a reopen still shows the typed numbers, then later writes stay scoped.
    return _cells[key(
      sessionId: sessionId,
      clientId: clientId,
      exerciseId: exerciseId,
      setIndex: setIndex,
      field: field,
    )]
        ?.raw;
  }

  /// Drops only this completed attempt's draft cells.
  void dropAttempt({
    required String sessionId,
    required String clientId,
    required String programId,
    required String dayId,
    required String attemptId,
  }) {
    if (attemptId.isEmpty) return;
    final prefix = [sessionId, clientId, programId, dayId, attemptId].join("\u001f");
    final before = _cells.length;
    _cells.removeWhere((k, _) => k.startsWith("$prefix\u001f"));
    if (_cells.length != before) unawaited(_write());
  }

  /// The open workout for one live session and one client.
  ///
  /// [key] is date, slot, coach, and client. [started] false means the
  /// split picker is the right screen. Ending the session drops the key.
  LiveSessionPlace? sessionPlace(String key) => _places[key];

  void rememberSessionPlace({
    required String key,
    String? clientId,
    String? programId,
    String? dayId,
    int exerciseIndex = 0,
    bool started = false,
  }) {
    if (key.isEmpty) return;
    _places[key] = LiveSessionPlace(
      clientId: clientId,
      programId: programId,
      dayId: dayId,
      exerciseIndex: exerciseIndex < 0 ? 0 : exerciseIndex,
      started: started,
    );
    unawaited(_write());
  }

  /// Copies logged sets from [from] onto [to] when [from] is newer.
  ///
  /// A session used to change its id once the server row arrived, so some
  /// sets were stored under that row and some under the slot. The screen
  /// now keeps one id. This brings the older copies across without
  /// replacing a newer value, and it does not write a second copy back.
  void adoptSession({required String from, required String to}) {
    if (from.isEmpty || to.isEmpty || from == to) return;
    final prefix = "$from\u001f";
    var changed = false;
    for (final key in _cells.keys.toList()) {
      if (!key.startsWith(prefix)) continue;
      final dest = "$to\u001f${key.substring(prefix.length)}";
      final src = _cells[key]!;
      final cur = _cells[dest];
      if (cur != null && !src.at.isAfter(cur.at)) continue;
      _cells[dest] = src;
      changed = true;
    }
    if (changed) unawaited(_write());
  }

  /// Drops every saved workout whose key starts with [prefix].
  /// Used when that live session ends.
  void dropSessionPlaces({required String prefix}) {
    if (prefix.isEmpty) return;
    final before = _places.length;
    _places.removeWhere((k, _) => k.startsWith(prefix));
    if (_places.length != before) unawaited(_write());
  }

  void rememberPlace({
    String? clientId,
    int? slot,
    bool clear = false,
  }) {
    if (clear) {
      openClientId = null;
      openSlot = null;
    } else {
      if (clientId != null) openClientId = clientId;
      if (slot != null) openSlot = slot;
    }
    unawaited(_write());
  }

  Future<void> flush() => _write();

  Future<void> _write() {
    final saver = persist;
    if (saver == null) return Future<void>.value();
    // Snapshot now and write in order. A later drop must not be overwritten
    // by an earlier save that finishes second.
    final encoded = jsonEncode({
      "cells": [for (final e in _cells.entries) e.value.toJson(e.key)],
      "ui": {
        "clientId": openClientId,
        "slot": openSlot,
      },
      if (_places.isNotEmpty)
        "sessions": {for (final e in _places.entries) e.key: e.value.toJson()},
    });
    _tail = _tail.then((_) async {
      try {
        await saver(encoded);
      } catch (_) {}
    });
    return _tail;
  }

  void _read(String encoded) {
    final decoded = jsonDecode(encoded);
    if (decoded is! Map) return;
    final cells = decoded["cells"];
    if (cells is List) {
      for (final item in cells) {
        if (item is! Map) continue;
        final cell = LiveLogCell.fromJson(item.cast<String, dynamic>());
        final k = item["k"]?.toString();
        if (cell == null || k == null || k.isEmpty) continue;
        final cur = _cells[k];
        if (cur == null || cell.at.isAfter(cur.at)) _cells[k] = cell;
      }
    }
    final ui = decoded["ui"];
    if (ui is Map) {
      openClientId = ui["clientId"]?.toString();
      openSlot = ui["slot"] is num ? (ui["slot"] as num).toInt() : null;
      // Older builds stored ui.exercise (the one-at-a-time page). It is
      // ignored on purpose: the next open of that workout starts at exercise 1.
      // A live session's own day and exercise live under "sessions", not here.
    }
    final sessions = decoded["sessions"];
    if (sessions is Map) {
      sessions.forEach((key, value) {
        final place = LiveSessionPlace.fromJson(value);
        final k = key?.toString() ?? "";
        if (place == null || k.isEmpty) return;
        _places[k] = place;
      });
    }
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

/// Parses a finished entry for colours and history. Partial text such as
/// "2" while "20" is still being typed is not written back over the field.
double? liveLogWeight(String? raw) {
  if (raw == null) return null;
  final t = raw.trim();
  if (t.isEmpty || t == "." || t == "-") return null;
  return double.tryParse(t);
}

int? liveLogReps(String? raw) {
  if (raw == null) return null;
  final t = raw.trim();
  if (t.isEmpty || t == "-") return null;
  return int.tryParse(t);
}
