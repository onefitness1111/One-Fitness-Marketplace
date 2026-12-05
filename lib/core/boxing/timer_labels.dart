import "../../data/models/boxing_program.dart";

/// Shown when a work round has no block name and no drill name.
const workFallbackLabel = "WORK";

/// The big word during a rest. The drill name is only for the work.
const restPhaseLabel = "REST";

/// The big word on the timer.
///
/// A block name the coach typed wins. Otherwise the drill already assigned
/// to the round is used. The synthetic shared-clock row is named "Round"
/// and does not count. When both are empty, the word is [workFallbackLabel].
/// Rest is always [restPhaseLabel].
String timerPhaseWord({
  required bool resting,
  String? preferredName,
  String? fallbackName,
}) {
  if (resting) return restPhaseLabel;
  final preferred = _usable(preferredName);
  if (preferred != null) return preferred;
  final fallback = _usable(fallbackName);
  if (fallback != null) return fallback;
  return workFallbackLabel;
}

String? _usable(String? raw) {
  final trimmed = raw?.trim() ?? "";
  if (trimmed.isEmpty || trimmed == "Round") return null;
  return trimmed;
}

/// The line under "UP NEXT" during a work round: this round's rest.
String workUpNext({required bool hasNext, required int restSeconds}) {
  if (!hasNext) return "Last round";
  if (restSeconds <= 0) return "Next round";
  return "${formatBoxingClock(restSeconds)} rest";
}

/// The line under "UP NEXT" during a rest. The next round, not "Round X of Y".
String restUpNext({required int round, String? drillName}) {
  if (round < 1) return "";
  final name = drillName?.trim() ?? "";
  if (name.isEmpty || name == "Round") return "Round $round";
  return "Round $round · $name";
}

/// "2:15" becomes "02:15" for the huge clock.
String paddedTimerClock(String clock) {
  final parts = clock.split(":");
  if (parts.length != 2) return clock;
  final minutes = int.tryParse(parts[0].trim());
  final seconds = parts[1].trim();
  if (minutes == null || seconds.length != 2) return clock;
  return "${minutes.toString().padLeft(2, "0")}:$seconds";
}
