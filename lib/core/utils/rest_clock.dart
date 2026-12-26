/// Seconds of prescribed rest. Accepts `90`, `90s`, `2m`, `1:30`, `90 sec`.
int? parseRestSeconds(String? raw) {
  if (raw == null) return null;
  final text = raw.trim().toLowerCase();
  if (text.isEmpty) return null;

  final clock = RegExp(r"^(\d+):(\d{1,2})$").firstMatch(text);
  if (clock != null) {
    final minutes = int.parse(clock.group(1)!);
    final seconds = int.parse(clock.group(2)!);
    final total = minutes * 60 + seconds;
    return total > 0 ? total : null;
  }

  final minutes = RegExp(r"^(\d+(?:\.\d+)?)\s*m(?:in(?:ute)?s?)?$").firstMatch(text);
  if (minutes != null) {
    final total = (double.parse(minutes.group(1)!) * 60).round();
    return total > 0 ? total : null;
  }

  final seconds = RegExp(r"^(\d+)\s*s(?:ec(?:ond)?s?)?$").firstMatch(text);
  if (seconds != null) {
    final total = int.parse(seconds.group(1)!);
    return total > 0 ? total : null;
  }

  final bare = int.tryParse(text);
  if (bare != null && bare > 0) return bare;
  return null;
}

/// `1:05` for a remaining rest countdown.
String formatRestClock(int seconds) {
  final safe = seconds < 0 ? 0 : seconds;
  final m = safe ~/ 60;
  final s = safe % 60;
  return "$m:${s.toString().padLeft(2, "0")}";
}
