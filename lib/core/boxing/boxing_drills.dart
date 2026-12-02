import "../../data/models/exercise_def.dart";

/// The starter boxing drills. The same ten are inserted by the boxing
/// drills migration. Until that file is run, the app still shows these
/// so a coach can build a day. A row in the exercise library with the
/// same id replaces the built-in copy, so an edit sticks.
const kBoxingPresetDrills = <ExerciseDef>[
  ExerciseDef(
    id: "boxing-speed-endurance",
    name: "Speed & Endurance",
    movementPattern: "Conditioning",
    primaryMuscle: "Boxing",
    library: "boxing",
    description: "Fast punches and steady movement to build a long gas tank.",
  ),
  ExerciseDef(
    id: "boxing-power-punches",
    name: "Power Punches",
    movementPattern: "Conditioning",
    primaryMuscle: "Boxing",
    library: "boxing",
    description: "Heavy shots with the hip and shoulder behind each punch.",
  ),
  ExerciseDef(
    id: "boxing-combos",
    name: "Combos",
    movementPattern: "Conditioning",
    primaryMuscle: "Boxing",
    library: "boxing",
    description: "Linked punches in order, then reset and go again.",
  ),
  ExerciseDef(
    id: "boxing-conditioning",
    name: "Conditioning",
    movementPattern: "Conditioning",
    primaryMuscle: "Boxing",
    library: "boxing",
    description: "Full-body work between the bells so the round stays hard.",
  ),
  ExerciseDef(
    id: "boxing-footwork",
    name: "Footwork",
    movementPattern: "Conditioning",
    primaryMuscle: "Boxing",
    library: "boxing",
    description: "Steps, pivots, and angles without dropping the hands.",
  ),
  ExerciseDef(
    id: "boxing-general",
    name: "Boxing drills (general)",
    movementPattern: "Conditioning",
    primaryMuscle: "Boxing",
    library: "boxing",
    description: "A mixed round of punches, defense, and movement.",
  ),
  ExerciseDef(
    id: "boxing-jab-cross",
    name: "Jab-Cross",
    movementPattern: "Conditioning",
    primaryMuscle: "Boxing",
    library: "boxing",
    description: "The one-two, thrown clean and brought back to the guard.",
  ),
  ExerciseDef(
    id: "boxing-defense-slips",
    name: "Defense & Slips",
    movementPattern: "Conditioning",
    primaryMuscle: "Boxing",
    library: "boxing",
    description: "Slips, rolls, and blocks, then back to the stance.",
  ),
  ExerciseDef(
    id: "boxing-heavy-bag",
    name: "Heavy Bag",
    movementPattern: "Conditioning",
    primaryMuscle: "Boxing",
    library: "boxing",
    description: "Power and rhythm on the bag for the full round.",
  ),
  ExerciseDef(
    id: "boxing-shadowboxing",
    name: "Shadowboxing",
    movementPattern: "Conditioning",
    primaryMuscle: "Boxing",
    library: "boxing",
    description: "Hands, feet, and balance with no bag in the way.",
  ),
];

/// Presets first, then drills a coach created. A saved edit of a preset
/// wins over the built-in wording.
List<ExerciseDef> boxingDrillLibrary(List<ExerciseDef> catalog) {
  final saved = catalog.where((e) => e.isBoxingDrill);
  final byId = {for (final drill in kBoxingPresetDrills) drill.id: drill};
  for (final drill in saved) {
    byId[drill.id] = drill;
  }
  final presets = [for (final drill in kBoxingPresetDrills) byId[drill.id]!];
  final extras = saved.where((drill) => kBoxingPresetDrills.every((preset) => preset.id != drill.id)).toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return [...presets, ...extras];
}

ExerciseDef newBoxingDrill({
  required String title,
  required String description,
  String? id,
}) {
  return ExerciseDef(
    id: id ?? "boxing-custom-${DateTime.now().microsecondsSinceEpoch}",
    name: title.trim(),
    movementPattern: "Conditioning",
    primaryMuscle: "Boxing",
    library: "boxing",
    description: description.trim(),
  );
}
