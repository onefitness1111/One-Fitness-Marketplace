// Goal type and rep ranges for a generated program.
//
// Worked out here, in code, from the Primary Goal answers plus free-text
// mentions of tone or lean, then handed to the model as a CLIENT GOAL line.
// The same ranges are used afterwards to report a mismatch. Nothing in this
// file rewrites a rep count that the model already gave as one number.

const TONE_OR_LEAN =
  /\bton(?:e|es|ed|ing)\b|\blean(?:er|s|ed)?\b|\bleaning out\b|\blean out\b/i;

function asList(value) {
  if (Array.isArray(value)) return value.map((v) => String(v));
  if (value == null || value === "") return [];
  return [String(value)];
}

/** True when free text says tone, toned, toning, lean, leaner, or leaning out. */
export function mentionsToneOrLean(answers) {
  const parts = [];
  for (const key of ["primaryGoalOther", "success", "improve", "anythingElse"]) {
    parts.push(String(answers?.[key] ?? ""));
  }
  parts.push(asList(answers?.style).join(" "));
  return TONE_OR_LEAN.test(parts.join("\n"));
}

const GOAL_SPECS = {
  tone: {
    id: "tone",
    label: "Tone / Lean",
    warning: "Tone / Lean: 15-30",
    reps: "15-30. Compounds 15-20, accessories 18-25, isolation 20-30.",
    sets: "3 (2 for beginners).",
    rest: "60s-90s on compounds, 30s-60s on accessories.",
    spans: [[15, 30]],
  },
  muscle: {
    id: "muscle",
    label: "Muscle Building",
    warning: "Muscle Building: 8-12",
    reps: "8-12. Compounds 8-10, accessories and isolation 8-12.",
    sets: "3-4 (fewer for beginners).",
    rest: "90s-2m on compounds, 60s-90s on accessories.",
    spans: [[8, 12]],
  },
  strength: {
    id: "strength",
    label: "Strength",
    warning: "Strength: main lifts 4-6, accessories 6-8, isolation 8-12",
    reps: "main lifts 4-6, accessories 6-8, isolation 8-12.",
    sets: "3-4 (fewer for beginners).",
    rest: "2m on main lifts, 60s-90s on accessories.",
    spans: [[4, 12]],
  },
  recomp: {
    id: "recomp",
    label: "Body Recomposition",
    warning: "Body Recomposition: compounds 12-15, isolation 20-25",
    reps: "compounds 12-15, accessories 15-20, isolation 20-25.",
    sets: "3 (2 for beginners).",
    rest: "60s-90s on compounds, 45s-60s on accessories.",
    spans: [[12, 25]],
  },
  strengthTone: {
    id: "strengthTone",
    label: "Strength + Tone",
    warning: "Strength + Tone: main lifts 6-10, accessories 12-25",
    reps: "main lifts 6-10, accessories 12-25 (isolation toward the high end).",
    sets: "3-4 (fewer for beginners).",
    rest: "90s-2m on main lifts, 45s-60s on accessories.",
    spans: [[6, 10], [12, 25]],
  },
  strengthMuscle: {
    id: "strengthMuscle",
    label: "Strength + Muscle",
    warning: "Strength + Muscle: main lifts 5-8, accessories 8-12",
    reps: "main lifts 5-8, accessories 8-12, isolation 10-12.",
    sets: "3-4 (fewer for beginners).",
    rest: "2m on main lifts, 60s-90s on accessories.",
    spans: [[5, 12]],
  },
  // Strength on top of body recomposition, or on top of both tone and muscle.
  // The default is the strength + tone range. Free text may instead call for
  // the muscle or recomposition ranges, so a rep is inside the goal when it
  // sits in any of those three.
  strengthMixed: {
    id: "strengthMixed",
    label: "Strength mixed with tone and muscle",
    warning: "Strength mixed with tone and muscle: main lifts 6-10, accessories 12-25",
    reps: "main lifts 6-10, accessories 12-25, unless the free-text answers clearly favor muscle building (main lifts 5-8, accessories 8-12, isolation 10-12) or body recomposition (compounds 12-15, isolation 20-25).",
    sets: "3-4 (fewer for beginners).",
    rest: "90s-2m on main lifts, never more than 2m.",
    spans: [[5, 25]],
  },
  general: {
    id: "general",
    label: "General Health",
    warning: "General Health: 10-15",
    reps: "10-15 (compounds toward the low end, isolation toward the high end).",
    sets: "2-3.",
    rest: "60s-90s on compounds, 45s-60s on accessories.",
    spans: [[10, 15]],
  },
};

function hasGoal(goals, name) {
  const wanted = name.toLowerCase();
  return goals.some((goal) => goal.toLowerCase() === wanted);
}

/**
 * One goal type for this intake.
 *
 * Primary Goal labels decide it. Free text only adds tone or lean: the words
 * tone, toned, toning, lean, leaner, or leaning out. Fat Loss counts as tone
 * only when Muscle Gain and Strength are not also picked. Fat Loss together
 * with Muscle Gain, and Body Recomposition, are the mixed recomposition type.
 */
export function deriveClientGoal(answers = {}) {
  const rawGoals = asList(answers.primaryGoal);
  const fatLoss = hasGoal(rawGoals, "Fat Loss");
  const muscle = hasGoal(rawGoals, "Muscle Gain");
  const strength = hasGoal(rawGoals, "Strength");
  const recompLabel = hasGoal(rawGoals, "Body Recomposition");
  const toneOption = hasGoal(rawGoals, "Toning / Leaning Out") || hasGoal(rawGoals, "Endurance");
  const freeTextTone = mentionsToneOrLean(answers);
  const tone = toneOption || freeTextTone || (fatLoss && !muscle && !strength);
  const recomp = recompLabel || (fatLoss && muscle) || (tone && muscle);

  let id = "general";
  if (strength && recomp) id = "strengthMixed";
  else if (strength && tone) id = "strengthTone";
  else if (strength && muscle) id = "strengthMuscle";
  else if (recomp) id = "recomp";
  else if (tone) id = "tone";
  else if (muscle) id = "muscle";
  else if (strength) id = "strength";

  const experience = String(answers.experience ?? "").trim().toLowerCase();
  return {
    ...GOAL_SPECS[id],
    rawGoals,
    freeTextTone,
    beginner: experience === "beginner",
  };
}

/** The CLIENT GOAL block inserted ahead of the raw intake JSON. */
export function formatClientGoal(goal) {
  const picked = goal.rawGoals.length ? goal.rawGoals.join(", ") : "none";
  const toneNote = goal.freeTextTone ? " Free text mentions tone or lean." : "";
  const beginner = goal.beginner
    ? "  Experience: Beginner. Use easier exercises and fewer sets. Keep this rep range.\n"
    : "";
  return (
    "CLIENT GOAL (from the intake):\n" +
    `  Goals picked: ${picked}.${toneNote}\n` +
    `  Goal type: ${goal.label}.\n` +
    `  Reps: ${goal.reps}\n` +
    `  Sets: ${goal.sets} Rest: ${goal.rest}\n` +
    beginner
  ).trimEnd();
}

/**
 * A model rep value as one whole number.
 *
 * A single number is kept. A range such as "15-30" becomes the midpoint,
 * rounded to a whole number (22.5 rounds to 23). The caller logs that case.
 * This does not look at the client's goal and does not "fix" a number that
 * is already a single rep count.
 */
export function repsFromModel(value) {
  if (value == null) return { reps: "", ranged: false };
  const text = String(value).trim();
  if (!text) return { reps: "", ranged: false };
  const range = text.match(/(\d+)\s*(?:-|–|—|to)\s*(\d+)/i);
  if (range) {
    const low = Number(range[1]);
    const high = Number(range[2]);
    const mid = Math.round((low + high) / 2);
    return { reps: String(mid), ranged: true, low, high };
  }
  const single = text.match(/\d+/);
  return { reps: single ? single[0] : "", ranged: false };
}

function repNumber(value) {
  if (value == null) return 0;
  const match = String(value).match(/\d+/);
  return match ? Number(match[0]) : 0;
}

function inRange(reps, goal) {
  return goal.spans.some(([low, high]) => reps >= low && reps <= high);
}

/** Timed holds and cardio pieces that were not given a rep count. */
function ignoreTimedCardioWithNoReps(exercise) {
  if (repNumber(exercise?.reps) !== 0) return false;
  const time = String(exercise?.time ?? "").trim();
  if (time) return true;
  const muscle = String(exercise?.group ?? exercise?.primaryMuscle ?? "").trim().toLowerCase();
  return muscle === "cardio";
}

/**
 * A coach-facing warning when most rep-based exercises sit outside the
 * goal's range. Returns null when they don't. Does not change any reps.
 */
export function repMismatchWarning(goal, exercises) {
  let counted = 0;
  let outside = 0;
  for (const exercise of exercises || []) {
    if (ignoreTimedCardioWithNoReps(exercise)) continue;
    counted += 1;
    if (!inRange(repNumber(exercise?.reps), goal)) outside += 1;
  }
  if (counted === 0 || outside / counted <= 0.5) return null;
  return `Reps don't match this client's goal (${goal.warning}). Review before approving.`;
}
