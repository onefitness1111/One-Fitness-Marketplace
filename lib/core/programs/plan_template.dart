import "dart:convert";

import "../../data/models/boxing_program.dart";
import "../../data/models/exercise_prescription.dart";
import "../../data/models/program_day.dart";
import "../../data/models/saved_program.dart";

/// A coach-owned structure. Days, exercise order, set counts, round counts,
/// and boxing blocks are filled in. Times, rest, weights, and distance are
/// empty. Nothing here is a client's name, note, or log.
class PlanTemplate {
  const PlanTemplate({
    required this.id,
    required this.coachId,
    required this.name,
    required this.days,
    this.coachName,
    this.note,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String coachId;
  final String? coachName;
  final String name;
  final String? note;

  /// Opaque day maps. Boxing objects are kept whole so a later block shape
  /// still round-trips; only the time and rest keys inside them are cleared.
  final List<Map<String, dynamic>> days;
  final String? createdAt;
  final String? updatedAt;

  PlanTemplate copyWith({
    String? name,
    String? note,
    bool setNote = false,
    String? updatedAt,
  }) =>
      PlanTemplate(
        id: id,
        coachId: coachId,
        coachName: coachName,
        name: name ?? this.name,
        note: setNote ? note : this.note,
        days: days,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );
}

/// Shown under the title field when a coach saves a template.
const String kTemplateSaveHelp =
    "Saves the days, exercises, and blocks. Times, rest, and weights are left blank, and this client's name and progress are not included.";

/// Shown when a coach picks a template for a client.
const String kTemplateUseHelp =
    "This client gets their own copy. Times and rest stay blank until you fill them in. Changing the copy does not change the template.";

/// Shown at the top of the template list.
const String kTemplateListHelp =
    "Blank structures every coach can reuse. The name shows who saved it. Only that coach, or the owner, can rename or delete it. A program already given to a client is a separate copy.";

/// Shown on a client program that still has empty clocks.
const String kTemplateFillIntro =
    "Times and rest are blank. Fill them in before this program can be saved for the client.";

/// Weights and distance are cleared but not required.
const String kTemplateWeightHint =
    "Weight and distance are blank too. Add them if this client needs them. You can save without them.";

/// The owner can rename or delete any template. A coach can rename or
/// delete only the ones they saved. Anyone else cannot.
bool canManagePlanTemplate({
  required String templateCoachId,
  required String? viewerId,
  required bool isOwner,
}) {
  if (isOwner) return true;
  final me = viewerId?.trim() ?? "";
  return me.isNotEmpty && me == templateCoachId;
}

/// The coach's name for a template row. An id or an email is not a name.
String templateCoachCredit(String? coachName) {
  final name = (coachName ?? "").trim();
  if (name.isEmpty || name.contains("@")) return "";
  return name;
}

/// Null when [name] can be stored. A template has to be titled.
String? templateNameError(String name) {
  if (name.trim().isEmpty) return "Give the template a title.";
  return null;
}

typedef TemplateIdFactory = String Function();

/// Personal and progress keys. Dropped at every level, not blanked.
const Set<String> _personalKeys = {
  "clientFlag",
  "assignedClientId",
  "assignedClientName",
  "rationale",
  "rationaleExerciseId",
  "rationaleExerciseName",
  "rationaleByCoach",
  "why",
  "whyExerciseId",
  "whyExerciseName",
  "aiNote",
  "aiNoteExerciseId",
  "aiNoteExerciseName",
  "purpose",
  "purposeExerciseId",
  "purposeExerciseName",
  "programNote",
  "suggestedNote",
  "repGoalWarning",
  "workoutLogs",
  "logs",
  "clientNoteText",
  "clientNoteAt",
  "source",
  "createdBy",
};

/// Per-client values. Cleared, and the key is kept so the blank is visible.
/// Reps, sets, and round counts are not in this set: they are the structure.
const Set<String> _valueKeys = {
  "time",
  "rest",
  "weight",
  "distance",
  "roundSeconds",
  "breakSeconds",
  "workSeconds",
  "restSeconds",
  "roundLength",
  "breakLength",
  "workTime",
  "restTime",
  "workTimeSeconds",
  "restTimeSeconds",
};

/// Builds a template from stored day maps. [days] is not modified.
///
/// Ids on the template are new, so it does not match the client's program
/// by day or exercise id. [name] must be non-blank.
PlanTemplate capturePlanTemplate({
  required List<Map<String, dynamic>> days,
  required String name,
  String? note,
  required String coachId,
  String? coachName,
  required String id,
  String? createdAt,
  required TemplateIdFactory newId,
}) {
  final error = templateNameError(name);
  if (error != null) {
    throw ArgumentError(error);
  }
  final scrubbed = _scrub(_deepCopy(days), newId);
  final trimmedNote = note?.trim();
  return PlanTemplate(
    id: id,
    coachId: coachId,
    coachName: coachName,
    name: name.trim(),
    note: trimmedNote == null || trimmedNote.isEmpty ? null : trimmedNote,
    days: scrubbed,
    createdAt: createdAt,
  );
}

/// The same capture, starting from the program the coach is looking at.
/// Client ids, client notes, and logs are not on the maps this builds.
PlanTemplate captureProgramAsTemplate({
  required SavedProgram program,
  required String name,
  String? note,
  required String coachId,
  String? coachName,
  required String id,
  String? createdAt,
  required TemplateIdFactory newId,
}) =>
    capturePlanTemplate(
      days: [for (final day in program.programDays) daySourceMap(day)],
      name: name,
      note: note,
      coachId: coachId,
      coachName: coachName,
      id: id,
      createdAt: createdAt,
      newId: newId,
    );

/// A new client program. Its day and exercise ids are not the template's,
/// and its list does not share maps with [template].
///
/// [clientId] is stored on the program only. It is not written back onto
/// the template.
SavedProgram programFromPlanTemplate({
  required PlanTemplate template,
  required String programId,
  String? clientId,
  String? clientName,
  String? coachName,
  String? createdAt,
  required TemplateIdFactory newId,
}) {
  final days = _remapIds(_deepCopy(template.days), newId);
  return SavedProgram(
    id: programId,
    name: template.name,
    status: "active",
    coachName: coachName,
    programDays: [for (final day in days) programDayFromMap(day)],
    createdAt: createdAt,
    modifiedAt: createdAt,
    assignedClientId: clientId,
    assignedClientName: clientName,
    sourceTemplateId: template.id,
  );
}

/// What is still empty on a program that was started from a template.
class TemplateFill {
  const TemplateFill({
    required this.blocking,
    required this.openWeights,
    required this.openDistances,
  });

  /// Time, rest, and boxing clocks. Saving stays off while this is not empty.
  final List<String> blocking;

  /// Cleared on purpose and highlighted. Saving does not wait on these,
  /// because a bodyweight plan and a non-distance plan have nothing to put here.
  final int openWeights;
  final int openDistances;

  bool get canSave => blocking.isEmpty;

  String get summary {
    if (blocking.isEmpty) return "";
    final shown = blocking.take(4).join(" ");
    final more = blocking.length > 4 ? " ${blocking.length - 4} more." : "";
    return "$kTemplateFillIntro $shown$more";
  }
}

TemplateFill templateFill(List<ProgramDay> days) {
  final blocking = <String>[];
  var weights = 0;
  var distances = 0;
  for (final day in days) {
    final title = day.title.trim().isEmpty ? "This day" : day.title.trim();
    if (_boxingClocksBlank(day)) {
      blocking.add("$title: add the round length and the rest.");
    }
    for (final exercise in day.exercises) {
      if (exercise.boxingDrill) continue;
      final name = exercise.name.trim().isEmpty ? "Exercise" : exercise.name.trim();
      if (_blank(exercise.time)) blocking.add("$title · $name: add a time.");
      if (_blank(exercise.rest)) blocking.add("$title · $name: add a rest.");
      if (_blank(exercise.weight)) weights++;
      if (_blank(exercise.distance)) distances++;
    }
  }
  return TemplateFill(blocking: blocking, openWeights: weights, openDistances: distances);
}

/// Banner copy for a program that still needs the coach's numbers.
String templateFillBanner(TemplateFill fill) {
  final lines = <String>[];
  if (!fill.canSave) {
    lines.add(kTemplateFillIntro);
    for (final line in fill.blocking.take(4)) {
      lines.add(line);
    }
    if (fill.blocking.length > 4) lines.add("${fill.blocking.length - 4} more.");
  }
  if (fill.openWeights > 0 || fill.openDistances > 0) lines.add(kTemplateWeightHint);
  return lines.join("\n");
}

bool _boxingClocksBlank(ProgramDay day) {
  if (!day.isBoxingDay) return false;
  final boxing = day.boxing;
  if (day.boxingClocksUnset || boxing == null) return true;
  if (boxing.blocks.any((block) => block.workUnset || block.restUnset)) return true;
  if (boxing.blocks.isEmpty && boxing.roundSeconds < 1) return true;
  return false;
}

bool _blank(String? value) => value == null || value.trim().isEmpty;

/// Day map in the shape the program JSON already uses, plus any boxing
/// keys that were stored beside the typed clocks.
Map<String, dynamic> daySourceMap(ProgramDay day) => {
      ...programDayFieldsJson(day),
      "exercises": [for (final exercise in day.exercises) exerciseSourceMap(exercise)],
      if (day.boxing != null || (day.boxingPayload != null && day.boxingPayload!.isNotEmpty))
        "boxing": boxingStorageMap(day),
    };

Map<String, dynamic> exerciseSourceMap(ExercisePrescription exercise) => {
      "id": exercise.id,
      "name": exercise.name,
      "exerciseId": exercise.exerciseId,
      "group": exercise.group,
      "sets": exercise.sets,
      "reps": exercise.reps,
      "weight": exercise.weight,
      "time": exercise.time,
      "distance": exercise.distance,
      "rest": exercise.rest,
      "notes": exercise.notes,
      if (exercise.notesByCoach) "notesByCoach": true,
      if (exercise.notesExerciseId != null) "notesExerciseId": exercise.notesExerciseId,
      if (exercise.notesExerciseName != null) "notesExerciseName": exercise.notesExerciseName,
      if (exercise.rationale != null && exercise.rationale!.trim().isNotEmpty) "rationale": exercise.rationale,
      if (exercise.rationaleExerciseId != null) "rationaleExerciseId": exercise.rationaleExerciseId,
      if (exercise.rationaleExerciseName != null) "rationaleExerciseName": exercise.rationaleExerciseName,
      if (exercise.rationaleByCoach) "rationaleByCoach": true,
      "laterality": exercise.laterality,
      "supersetId": exercise.supersetId,
      if (exercise.clientNoteText != null)
        "clientFlag": {"note": exercise.clientNoteText, "at": exercise.clientNoteAt},
      if (exercise.rounds != null) "rounds": exercise.rounds,
      if (exercise.boxingDrill) "boxingDrill": true,
    };

/// Boxing JSON written with a client program. Unknown keys stay.
/// When the clocks were left blank, the time keys are null on the day and
/// on each block. Round counts and drill names stay.
Map<String, dynamic> boxingStorageMap(ProgramDay day) {
  final map = <String, dynamic>{...?day.boxingPayload};
  final boxing = day.boxing;
  if (boxing != null && !day.boxingClocksUnset) {
    map.addAll(boxing.toJson());
    return map;
  }
  if (boxing != null) map["totalRounds"] = boxing.totalRounds;
  if (day.boxingClocksUnset || boxing == null) {
    map["roundSeconds"] = null;
    map["breakSeconds"] = null;
    final blocks = map["blocks"];
    if (blocks is List) {
      map["blocks"] = [
        for (final block in blocks)
          if (block is Map) _blankBlockClocks(block) else block,
      ];
    }
  }
  return map;
}

Map<String, dynamic> _blankBlockClocks(Map block) {
  final copy = <String, dynamic>{};
  block.forEach((key, value) => copy[key.toString()] = value);
  copy["roundSeconds"] = null;
  copy["breakSeconds"] = null;
  return copy;
}

class BoxingDayRead {
  const BoxingDayRead({this.program, this.payload, this.clocksUnset = false});

  final BoxingProgram? program;
  final Map<String, dynamic>? payload;
  final bool clocksUnset;
}

/// Reads a boxing object without dropping keys this build does not model.
///
/// A block list is kept even when its round length and rest are blank.
/// Those blanks are marked unset so the coach has to fill them in. A day
/// saved before blocks existed, with one round length and one rest, still
/// loads as a single block. A break of 0 is a real value, not a blank.
BoxingDayRead readBoxingDay(Object? raw) {
  if (raw is! Map || raw.isEmpty) return const BoxingDayRead();
  final payload = <String, dynamic>{};
  raw.forEach((key, value) => payload[key.toString()] = value);
  final fromBlocks = _blocksFromPayload(payload);
  if (fromBlocks.blocks.isNotEmpty) {
    final list = fromBlocks.blocks;
    final total = list.fold<int>(0, (sum, block) => sum + block.rounds);
    if (!fromBlocks.anyUnset) {
      return BoxingDayRead(
        program: BoxingProgram.fromBlocks(list),
        payload: payload,
        clocksUnset: false,
      );
    }
    return BoxingDayRead(
      program: BoxingProgram(
        totalRounds: total < 1 ? 1 : total,
        roundSeconds: list.first.roundSeconds < 1 ? 0 : list.first.roundSeconds,
        breakSeconds: list.first.breakSeconds < 0 ? 0 : list.first.breakSeconds,
        blocks: list,
      ),
      payload: payload,
      clocksUnset: true,
    );
  }
  final total = _asInt(payload["totalRounds"]);
  final roundMissing = !_clockPresent(payload, "roundSeconds");
  final restMissing = !_clockPresent(payload, "breakSeconds");
  final round = _asInt(payload["roundSeconds"]);
  final rest = _asInt(payload["breakSeconds"]);
  if (total == null || total < 1) {
    return BoxingDayRead(payload: payload, clocksUnset: roundMissing || restMissing);
  }
  if (roundMissing || restMissing || (round != null && round < 1) || (rest != null && rest < 0)) {
    return BoxingDayRead(
      program: BoxingProgram(
        totalRounds: total,
        roundSeconds: 0,
        breakSeconds: 0,
        blocks: [
          BoxingBlock(
            rounds: total,
            roundSeconds: 0,
            breakSeconds: 0,
            workUnset: true,
            restUnset: true,
          ),
        ],
      ),
      payload: payload,
      clocksUnset: true,
    );
  }
  return BoxingDayRead(
    program: BoxingProgram(
      totalRounds: total,
      roundSeconds: round ?? 0,
      breakSeconds: rest ?? 0,
    ),
    payload: payload,
    clocksUnset: false,
  );
}

class _ParsedBlocks {
  const _ParsedBlocks(this.blocks, {required this.anyUnset});

  final List<BoxingBlock> blocks;
  final bool anyUnset;
}

_ParsedBlocks _blocksFromPayload(Map<String, dynamic> payload) {
  final rawBlocks = payload["blocks"];
  if (rawBlocks is! List || rawBlocks.isEmpty) return const _ParsedBlocks([], anyUnset: false);
  final blocks = <BoxingBlock>[];
  var anyUnset = false;
  for (final entry in rawBlocks) {
    if (entry is! Map) continue;
    final strict = BoxingBlock.tryParse(entry);
    if (strict != null) {
      blocks.add(strict);
      continue;
    }
    final rounds = _asInt(entry["rounds"]);
    if (rounds == null || rounds < 1) continue;
    final roundMissing = !_clockPresent(entry, "roundSeconds");
    final restMissing = !_clockPresent(entry, "breakSeconds");
    final round = _asInt(entry["roundSeconds"]);
    final rest = _asInt(entry["breakSeconds"]);
    anyUnset = true;
    blocks.add(BoxingBlock(
      rounds: rounds,
      roundSeconds: round != null && round >= 1 ? round : 0,
      breakSeconds: rest != null && rest >= 0 ? rest : 0,
      drillName: entry["drillName"]?.toString(),
      workUnset: roundMissing || round == null || round < 1,
      restUnset: restMissing || rest == null || rest < 0,
    ));
  }
  return _ParsedBlocks(blocks, anyUnset: anyUnset);
}

bool _clockPresent(Map map, String key) {
  if (!map.containsKey(key) || map[key] == null) return false;
  return _asInt(map[key]) != null;
}

ProgramDay programDayFromMap(Map<String, dynamic> json) {
  final exercises = <ExercisePrescription>[];
  final list = json["exercises"];
  if (list is List) {
    for (final entry in list) {
      if (entry is Map) exercises.add(exerciseFromMap(entry));
    }
  }
  final boxing = readBoxingDay(json["boxing"]);
  return ProgramDay(
    id: json["id"]?.toString() ?? "",
    title: json["title"]?.toString() ?? "",
    exercises: exercises,
    suggested: json["kind"] == "suggested",
    rationale: json["rationale"] as String?,
    suggestionType: json["suggestionType"]?.toString(),
    minutes: dayJsonInt(json["minutes"]),
    effort: json["effort"]?.toString(),
    priority: dayJsonInt(json["priority"]),
    startHere: json["startHere"] == true,
    countsTowardFive: json["countsTowardFive"] != false,
    extra: unknownDayFields(json),
    boxing: boxing.program,
    boxingPayload: boxing.payload,
    boxingClocksUnset: boxing.clocksUnset && (boxing.program != null || boxing.payload != null),
  );
}

ExercisePrescription exerciseFromMap(Map<dynamic, dynamic> json) {
  final flag = json["clientFlag"];
  return ExercisePrescription(
    id: json["id"]?.toString() ?? "",
    name: json["name"]?.toString() ?? "",
    exerciseId: json["exerciseId"]?.toString(),
    group: json["group"]?.toString(),
    sets: _asInt(json["sets"]) ?? 3,
    reps: _asInt(json["reps"]) ?? 0,
    weight: json["weight"]?.toString(),
    time: json["time"]?.toString(),
    distance: json["distance"]?.toString(),
    rest: json["rest"]?.toString(),
    notes: json["notes"]?.toString(),
    notesByCoach: json["notesByCoach"] == true,
    notesExerciseId: json["notesExerciseId"]?.toString(),
    notesExerciseName: json["notesExerciseName"]?.toString(),
    rationale: json["rationale"]?.toString(),
    rationaleExerciseId: json["rationaleExerciseId"]?.toString(),
    rationaleExerciseName: json["rationaleExerciseName"]?.toString(),
    rationaleByCoach: json["rationaleByCoach"] == true,
    laterality: json["laterality"]?.toString() ?? "bilateral",
    supersetId: json["supersetId"]?.toString(),
    clientNoteText: flag is Map ? flag["note"]?.toString() : null,
    clientNoteAt: flag is Map ? flag["at"]?.toString() : null,
    rounds: _asInt(json["rounds"]),
    boxingDrill: json["boxingDrill"] == true,
  );
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

List<Map<String, dynamic>> _deepCopy(List<Map<String, dynamic>> days) {
  final encoded = jsonDecode(jsonEncode(days));
  if (encoded is! List) return [];
  return [
    for (final day in encoded)
      if (day is Map) day.map((key, value) => MapEntry(key.toString(), value)),
  ];
}

List<Map<String, dynamic>> _scrub(List<Map<String, dynamic>> days, TemplateIdFactory newId) {
  final ids = <String, String>{};
  String remap(String old) => ids.putIfAbsent(old, newId);
  Object? walk(Object? node) {
    if (node is List) return [for (final item in node) walk(item)];
    if (node is Map) {
      final out = <String, dynamic>{};
      node.forEach((key, value) {
        final name = key.toString();
        if (_personalKeys.contains(name)) return;
        if (_valueKeys.contains(name)) {
          out[name] = null;
          return;
        }
        if (name == "id" && value != null) {
          out[name] = remap(value.toString());
          return;
        }
        if (name == "supersetId" && value != null) {
          out[name] = remap("superset:$value");
          return;
        }
        out[name] = walk(value);
      });
      return out;
    }
    return node;
  }

  final out = <Map<String, dynamic>>[];
  for (final day in days) {
    final walked = walk(day);
    if (walked is Map<String, dynamic>) out.add(walked);
  }
  return out;
}

List<Map<String, dynamic>> _remapIds(List<Map<String, dynamic>> days, TemplateIdFactory newId) {
  final ids = <String, String>{};
  String remap(String old) => ids.putIfAbsent(old, newId);
  Object? walk(Object? node) {
    if (node is List) return [for (final item in node) walk(item)];
    if (node is Map) {
      final out = <String, dynamic>{};
      node.forEach((key, value) {
        final name = key.toString();
        if ((name == "id" || name == "supersetId") && value != null) {
          final prefix = name == "supersetId" ? "superset:" : "";
          out[name] = remap("$prefix$value");
          return;
        }
        out[name] = walk(value);
      });
      return out;
    }
    return node;
  }

  final out = <Map<String, dynamic>>[];
  for (final day in days) {
    final walked = walk(day);
    if (walked is Map<String, dynamic>) out.add(walked);
  }
  return out;
}
