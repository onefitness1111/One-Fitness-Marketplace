import "exercise_prescription.dart";

/// Round length and the break after every round, set once for the whole
/// boxing program. Not per drill.
class BoxingProgram {
  const BoxingProgram({
    required this.totalRounds,
    required this.roundSeconds,
    required this.breakSeconds,
  });

  final int totalRounds;
  final int roundSeconds;
  final int breakSeconds;

  Map<String, dynamic> toJson() => {
        "totalRounds": totalRounds,
        "roundSeconds": roundSeconds,
        "breakSeconds": breakSeconds,
      };

  static BoxingProgram? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final total = _asInt(raw["totalRounds"]);
    final round = _asInt(raw["roundSeconds"]);
    final rest = _asInt(raw["breakSeconds"]);
    if (total == null || round == null || rest == null) return null;
    if (total < 1 || round < 1 || rest < 0) return null;
    return BoxingProgram(totalRounds: total, roundSeconds: round, breakSeconds: rest);
  }
}

/// One saved boxing program a coach can load onto another day.
/// Stored in the same programs library as workout templates, marked
/// type "boxing" so it is not a second client program.
class BoxingTemplate {
  const BoxingTemplate({
    required this.id,
    required this.name,
    required this.program,
    this.items = const [],
  });

  final String id;
  final String name;
  final BoxingProgram program;
  final List<BoxingTemplateItem> items;

  Map<String, dynamic> toJson() => {
        "id": id,
        "name": name,
        "type": "boxing",
        "boxing": program.toJson(),
        "items": [for (final item in items) item.toJson()],
      };

  static BoxingTemplate? tryParse(Object? raw) {
    if (raw is! Map) return null;
    if (raw["type"] != "boxing") return null;
    final program = BoxingProgram.tryParse(raw["boxing"]);
    final id = raw["id"]?.toString() ?? "";
    final name = (raw["name"] as String?)?.trim() ?? "";
    if (program == null || id.isEmpty || name.isEmpty) return null;
    final items = <BoxingTemplateItem>[];
    final list = raw["items"];
    if (list is List) {
      for (final entry in list) {
        final item = BoxingTemplateItem.tryParse(entry);
        if (item != null) items.add(item);
      }
    }
    return BoxingTemplate(id: id, name: name, program: program, items: items);
  }
}

class BoxingTemplateItem {
  const BoxingTemplateItem({
    required this.name,
    required this.rounds,
    this.exerciseId,
    this.drill = false,
    this.group,
  });

  final String name;
  final int rounds;
  final String? exerciseId;
  final bool drill;
  final String? group;

  Map<String, dynamic> toJson() => {
        "name": name,
        "rounds": rounds,
        if (exerciseId != null) "exerciseId": exerciseId,
        "drill": drill,
        if (group != null) "group": group,
      };

  static BoxingTemplateItem? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final name = (raw["name"] as String?)?.trim() ?? "";
    final rounds = _asInt(raw["rounds"]);
    if (name.isEmpty || rounds == null || rounds < 1) return null;
    return BoxingTemplateItem(
      name: name,
      rounds: rounds,
      exerciseId: raw["exerciseId"]?.toString(),
      drill: raw["drill"] == true,
      group: raw["group"] as String?,
    );
  }

  ExercisePrescription toPrescription(String id) => ExercisePrescription(
        id: id,
        name: name,
        exerciseId: exerciseId,
        group: group,
        rounds: rounds,
        boxingDrill: drill,
      );
}

/// "3:00" or "180" (seconds). Null when it isn't a length.
int? parseBoxingClock(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return null;
  if (t.contains(":")) {
    final parts = t.split(":");
    if (parts.length != 2) return null;
    final minutes = int.tryParse(parts[0].trim());
    final seconds = int.tryParse(parts[1].trim());
    if (minutes == null || seconds == null) return null;
    if (minutes < 0 || seconds < 0 || seconds >= 60) return null;
    return minutes * 60 + seconds;
  }
  final seconds = int.tryParse(t);
  if (seconds == null || seconds < 0) return null;
  return seconds;
}

String formatBoxingClock(int totalSeconds) {
  final safe = totalSeconds < 0 ? 0 : totalSeconds;
  final minutes = safe ~/ 60;
  final seconds = safe % 60;
  return "$minutes:${seconds.toString().padLeft(2, "0")}";
}

/// Ceil so the last moments still read 0:01, then 0:00.
String formatTimerRemaining(int remainingMs) {
  if (remainingMs <= 0) return "0:00";
  final seconds = (remainingMs / 1000).ceil();
  return formatBoxingClock(seconds);
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value.trim());
  return null;
}
