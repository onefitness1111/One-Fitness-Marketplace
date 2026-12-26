/// Personalized Training Intake is the only mandatory form for workout
/// program generation. Physical Assessment is optional extra context.
bool canGenerateWorkoutProgram({
  required bool trainingIntakeComplete,
  required bool physicalAssessmentComplete,
}) {
  // [physicalAssessmentComplete] is accepted so callers can pass it, and
  // ignored so a missing assessment never blocks generation.
  return trainingIntakeComplete;
}

String workoutGenerationBlockedReason({
  required bool trainingIntakeComplete,
}) {
  if (!trainingIntakeComplete) {
    return "The Personalized Training Intake isn't marked complete yet.";
  }
  return "";
}
