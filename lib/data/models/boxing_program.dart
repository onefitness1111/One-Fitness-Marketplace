import "exercise_prescription.dart";

/// One stretch of rounds that share a round length and a rest.
///
/// A day saved before blocks existed has no list. It loads as one block
/// covering every round.
class BoxingBlock {
  const BoxingBlock({
    required this.rounds,
    required this.roundSeconds,
    required this.breakSeconds,
    this.drillName,
    this.workUnset = false,
    this.restUnset = false,
  });

  final int rounds;
  final int roundSeconds;
  final int breakSeconds;

  /// Optional name for every round in this block. Blank means the timer
  /// uses the drill already on the round, or the word WORK.
  final String? drillName;

  /// True when a structure template left the round length blank. A saved
  /// program never has this set. The stepper shows the blank until the
  /// coach picks a length.
  final bool workUnset;

  /// True when a structure template left the rest blank. Zero rest is a
  /// real choice the coach makes; it is not this flag.
  final bool restUnset;

  BoxingBlock copyWith({
    int? rounds,
    int? roundSeconds,
    int? breakSeconds,
    String? drillName,
    bool keepName = true,
    bool? workUnset,
    bool? restUnset,
  }) =>
      BoxingBlock(
        rounds: rounds ?? this.rounds,
        roundSeconds: roundSeconds ?? this.roundSeconds,
        breakSeconds: breakSeconds ?? this.breakSeconds,
        drillName: keepName ? this.drillName : _cleanName(drillName),
        workUnset: workUnset ?? this.workUnset,
        restUnset: restUnset ?? this.restUnset,
      );

  Map<String, dynamic> toJson() => {
        "rounds": rounds,
        "roundSeconds": roundSeconds,
        "breakSeconds": breakSeconds,
        if (drillName != null && drillName!.trim().isNotEmpty) "drillName": drillName!.trim(),
      };

  static BoxingBlock? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final rounds = _asInt(raw["rounds"]);
    final round = _asInt(raw["roundSeconds"]);
    final rest = _asInt(raw["breakSeconds"]);
    if (rounds == null || round == null || rest == null) return null;
    if (rounds < 1 || round < 1 || rest < 0) return null;
    return BoxingBlock(
      rounds: rounds,
      roundSeconds: round,
      breakSeconds: rest,
      drillName: _cleanName(raw["drillName"] as String?),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is BoxingBlock &&
      other.rounds == rounds &&
      other.roundSeconds == roundSeconds &&
      other.breakSeconds == breakSeconds &&
      other.drillName == drillName &&
      other.workUnset == workUnset &&
      other.restUnset == restUnset;

  @override
  int get hashCode => Object.hash(rounds, roundSeconds, breakSeconds, drillName, workUnset, restUnset);
}

String? _cleanName(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  // Keep the text as typed so a space between words is not eaten mid-entry.
  // Saved JSON trims it.
  return raw;
}

/// The rounds on a boxing day, split into blocks.
///
/// [roundSeconds] and [breakSeconds] are the first block. They stay in the
/// saved JSON so a day written before blocks existed, and an older build of
/// the app, still has one length to read. [blocks] is the schedule the timer
/// follows. When [blocks] is empty, the day is one block of [totalRounds].
class BoxingProgram {
  const BoxingProgram({
    required this.totalRounds,
    required this.roundSeconds,
    required this.breakSeconds,
    this.blocks = const [],
  });

  /// A program whose total is the sum of [blocks]. The first block is copied
  /// onto [roundSeconds] and [breakSeconds] for older readers.
  factory BoxingProgram.fromBlocks(List<BoxingBlock> blocks) {
    final kept = [
      for (final block in blocks)
        if (block.rounds >= 1 && block.roundSeconds >= 1 && block.breakSeconds >= 0) block,
    ];
    final safe = kept.isEmpty
        ? const [BoxingBlock(rounds: 1, roundSeconds: 180, breakSeconds: 60)]
        : kept;
    return BoxingProgram(
      totalRounds: safe.fold<int>(0, (sum, block) => sum + block.rounds),
      roundSeconds: safe.first.roundSeconds,
      breakSeconds: safe.first.breakSeconds,
      blocks: safe,
    );
  }

  final int totalRounds;
  final int roundSeconds;
  final int breakSeconds;

  /// Empty on a day saved before blocks existed.
  final List<BoxingBlock> blocks;

  /// The blocks the builder and the timer use. Never empty.
  List<BoxingBlock> get effectiveBlocks {
    if (blocks.isNotEmpty) return blocks;
    final rounds = totalRounds < 1 ? 1 : totalRounds;
    final work = roundSeconds < 1 ? 1 : roundSeconds;
    final rest = breakSeconds < 0 ? 0 : breakSeconds;
    return [BoxingBlock(rounds: rounds, roundSeconds: work, breakSeconds: rest)];
  }

  /// Work length for [programRound], counting from 1 across the whole day.
  int roundSecondsFor(int programRound) => _span(programRound).roundSeconds;

  /// Rest after [programRound]. The last round of the day still has a rest
  /// on the block; the timer skips it when nothing follows.
  int breakSecondsFor(int programRound) => _span(programRound).breakSeconds;

  /// The name the coach typed for the block that owns [programRound].
  /// Null when that block has no name of its own.
  String? blockDrillName(int programRound) => _span(programRound).drillName;

  BoxingBlock _span(int programRound) {
    final list = effectiveBlocks;
    var left = programRound < 1 ? 1 : programRound;
    for (final block in list) {
      if (left <= block.rounds) return block;
      left -= block.rounds;
    }
    return list.last;
  }

  Map<String, dynamic> toJson() {
    final list = effectiveBlocks;
    return {
      "totalRounds": list.fold<int>(0, (sum, block) => sum + block.rounds),
      "roundSeconds": list.first.roundSeconds,
      "breakSeconds": list.first.breakSeconds,
      "blocks": [for (final block in list) block.toJson()],
    };
  }

  static BoxingProgram? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final parsed = <BoxingBlock>[];
    final rawBlocks = raw["blocks"];
    if (rawBlocks is List) {
      for (final entry in rawBlocks) {
        final block = BoxingBlock.tryParse(entry);
        if (block != null) parsed.add(block);
      }
    }
    if (parsed.isNotEmpty) return BoxingProgram.fromBlocks(parsed);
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
