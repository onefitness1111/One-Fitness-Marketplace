import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";

import "../../core/motion/crisp_entrance.dart";
import "../../core/motion/motion.dart";
import "../../core/motion/tactile_press.dart";
import "../../core/programs/superset_blocks.dart";
import "../../core/theme/app_colors.dart";
import "../../core/widgets/tap_highlight.dart";
import "../../data/models/exercise_prescription.dart";
import "../client/plans/exercise_set_grid.dart";

/// Hairline gold used as a hint on the workout logger. Never a fill.
const Color kWorkoutGoldHint = Color(0xFFD4AF37);

/// Concise target line for a Full List row: sets × reps, rest, weight.
String workoutExerciseTargetSummary(ExercisePrescription exercise) {
  final parts = <String>[];
  final sets = exercise.sets;
  final reps = exercise.reps;
  if (sets > 0 && reps > 0) {
    parts.add("$sets × $reps");
  } else if (sets > 0) {
    parts.add("$sets ${sets == 1 ? "set" : "sets"}");
  } else if (reps > 0) {
    parts.add("$reps reps");
  }

  final time = (exercise.time ?? "").trim();
  if (time.isNotEmpty) parts.add(time);

  final distance = (exercise.distance ?? "").trim();
  if (distance.isNotEmpty) parts.add(distance);

  final rest = (exercise.rest ?? "").trim();
  if (rest.isNotEmpty) {
    parts.add(rest.toLowerCase().contains("rest") ? rest : "Rest $rest");
  }

  final weight = (exercise.weight ?? "").trim();
  if (weight.isNotEmpty) parts.add(weight);

  return parts.join(" · ");
}

/// How many prescribed sets already have a logged reps or weight value.
int workoutLoggedSetCount({
  required ExercisePrescription exercise,
  required Map<String, SetDraft> sessionData,
}) {
  final sets = exercise.sets > 0 ? exercise.sets : 3;
  var logged = 0;
  for (var n = 1; n <= sets; n++) {
    final draft = sessionData["${exercise.id}__$n"] ??
        sessionData["${exercise.exerciseId}__$n"] ??
        sessionData["${exercise.name}__$n"];
    if (draft == null) continue;
    final hasReps = draft.reps != null && draft.reps! > 0;
    final hasWeight = draft.weight != null && draft.weight != 0;
    final hasTime = (draft.time ?? "").trim().isNotEmpty;
    final hasDistance = (draft.distance ?? "").trim().isNotEmpty;
    if (hasReps || hasWeight || hasTime || hasDistance) logged++;
  }
  return logged;
}

/// Scannable Full List of the day's exercises. Each row jumps back into
/// Single View. Consecutive partners that share a `supersetId` sit in one
/// group, and tapping any of them opens that whole block.
class WorkoutFullList extends StatelessWidget {
  const WorkoutFullList({
    super.key,
    required this.exercises,
    required this.shownOf,
    required this.sessionData,
    required this.currentIndex,
    required this.onOpenExercise,
  });

  final List<ExercisePrescription> exercises;
  final ExercisePrescription Function(ExercisePrescription exercise) shownOf;
  final Map<String, SetDraft> sessionData;
  final int currentIndex;
  final ValueChanged<int> onOpenExercise;

  @override
  Widget build(BuildContext context) {
    final steps = groupWorkoutSteps(exercises);
    final currentStep = workoutStepIndexForExercise(
      steps,
      exercises.isEmpty ? 0 : currentIndex.clamp(0, exercises.length - 1),
    );
    return Column(
      key: const Key("workout-full-list"),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var s = 0; s < steps.length; s++)
          CrispEntrance(
            index: steps[s].start,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: steps[s].isSuperset
                  ? _FullListSupersetGroup(
                      exercises: exercises,
                      shownOf: shownOf,
                      sessionData: sessionData,
                      step: steps[s],
                      currentIndex: currentIndex,
                      blockCurrent: s == currentStep,
                      onOpenExercise: onOpenExercise,
                    )
                  : WorkoutFullListRow(
                      index: steps[s].start,
                      exercise: shownOf(exercises[steps[s].start]),
                      sessionData: sessionData,
                      current: steps[s].start == currentIndex,
                      onTap: () => onOpenExercise(steps[s].start),
                    ),
            ),
          ),
      ],
    );
  }
}

/// Consecutive Full List rows that belong to one programmed superset.
class _FullListSupersetGroup extends StatelessWidget {
  const _FullListSupersetGroup({
    required this.exercises,
    required this.shownOf,
    required this.sessionData,
    required this.step,
    required this.currentIndex,
    required this.blockCurrent,
    required this.onOpenExercise,
  });

  final List<ExercisePrescription> exercises;
  final ExercisePrescription Function(ExercisePrescription exercise) shownOf;
  final Map<String, SetDraft> sessionData;
  final WorkoutStep step;
  final int currentIndex;
  final bool blockCurrent;
  final ValueChanged<int> onOpenExercise;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      key: Key("full-list-superset-${step.start}"),
      duration: motionDurationOf(context, motionLuxury),
      curve: motionLuxuryCurve,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: blockCurrent ? kWorkoutGoldHint : AppColors.line,
          width: blockCurrent ? 1.2 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
            child: Text(
              workoutSupersetLabel(step.length),
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: kWorkoutGoldHint,
                letterSpacing: 1,
              ),
            ),
          ),
          for (var i = step.start; i <= step.end; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: WorkoutFullListRow(
                index: i,
                exercise: shownOf(exercises[i]),
                sessionData: sessionData,
                current: i == currentIndex,
                onTap: () => onOpenExercise(i),
              ),
            ),
        ],
      ),
    );
  }
}

/// One tappable Full List card: index or check, title, target summary, chevron.
class WorkoutFullListRow extends StatelessWidget {
  const WorkoutFullListRow({
    super.key,
    required this.index,
    required this.exercise,
    required this.sessionData,
    required this.current,
    required this.onTap,
  });

  final int index;
  final ExercisePrescription exercise;
  final Map<String, SetDraft> sessionData;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final sets = exercise.sets > 0 ? exercise.sets : 3;
    final logged = workoutLoggedSetCount(exercise: exercise, sessionData: sessionData);
    final completed = sets > 0 && logged >= sets;
    final summary = workoutExerciseTargetSummary(exercise);
    final status = completed
        ? "completed"
        : (logged > 0 ? "$logged of $sets sets logged" : "not started");

    return Semantics(
      button: true,
      selected: current,
      label: "Exercise ${index + 1}, ${exercise.name}, $status",
      child: TactilePress.card(
        pulseRadius: BorderRadius.circular(12),
        child: TapHighlight(
          key: Key("full-list-exercise-$index"),
          onTap: onTap,
          selected: current,
          borderRadius: BorderRadius.circular(12),
          child: AnimatedContainer(
            duration: motionDurationOf(context, motionLuxury),
            curve: motionLuxuryCurve,
            padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
            decoration: BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: current ? kWorkoutGoldHint : AppColors.line,
                width: current ? 1.4 : 1,
              ),
            ),
            child: Row(
              children: [
                _StatusMark(
                  index: index,
                  completed: completed,
                  current: current,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        exercise.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppColors.txt,
                          height: 1.25,
                        ),
                      ),
                      if (summary.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          summary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: current ? kWorkoutGoldHint : AppColors.mute,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  LucideIcons.chevronRight,
                  size: 16,
                  color: current ? kWorkoutGoldHint : AppColors.mute,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusMark extends StatelessWidget {
  const _StatusMark({
    required this.index,
    required this.completed,
    required this.current,
  });

  final int index;
  final bool completed;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final ring = current ? kWorkoutGoldHint : AppColors.line;
    return Container(
      width: 28,
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppColors.bg,
        border: Border.all(color: ring, width: current ? 1.4 : 1),
      ),
      child: completed
          ? Icon(LucideIcons.check, size: 14, color: current ? kWorkoutGoldHint : AppColors.txt)
          : Text(
              "${index + 1}",
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: current ? kWorkoutGoldHint : AppColors.txt,
              ),
            ),
    );
  }
}
