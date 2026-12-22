// Same numbers the leaderboard uses, so a 1st-place claim can be checked
// again on the server. Custom challenges carry scoring_basis; reading only
// template scored them as zero.
// deno-lint-ignore no-explicit-any
type AnyRecord = any;

export function parseLeadingNum(v: unknown): number | null {
  if (v == null) return null;
  const m = String(v).match(/-?\d+(\.\d+)?/);
  return m ? parseFloat(m[0]) : null;
}

export function measurementDrop(record: AnyRecord, field: string, startDate: string, endDate: string): number {
  const series = (record?.measurements || [])
    .filter((m: AnyRecord) => m.date >= startDate && m.date <= endDate && parseLeadingNum(m[field]) != null)
    .map((m: AnyRecord) => ({ date: m.date, value: parseLeadingNum(m[field]) as number }))
    .sort((a: AnyRecord, b: AnyRecord) => (a.date < b.date ? -1 : 1));
  if (series.length < 2) return 0;
  const start = series[0].value;
  const best = Math.min(...series.map((s: AnyRecord) => s.value));
  return Math.max(0, Math.round((start - best) * 10) / 10);
}

const DEFAULT_HABITS = ["water", "steps", "sleep"];

function scoringKey(challenge: AnyRecord): string {
  return challenge.scoringBasis ?? challenge.scoring_basis ?? challenge.template;
}

function entriesFor(record: AnyRecord, challengeId: string): AnyRecord[] {
  return (record?.challengeProgress || {})[challengeId] || [];
}

function maxLift(logs: AnyRecord[], name: string, opts: { before?: string; from?: string; to?: string }): number | null {
  let best: number | null = null;
  for (const log of logs || []) {
    if (opts.before && log.date >= opts.before) continue;
    if (opts.from && log.date < opts.from) continue;
    if (opts.to && log.date > opts.to) continue;
    for (const ex of log.exercises || []) {
      if (ex.name !== name) continue;
      for (const set of ex.sets || []) {
        const w = Number(set.completedWeight);
        if (!w || w <= 0) continue;
        if (best == null || w > best) best = w;
      }
    }
  }
  return best;
}

function firstLift(logs: AnyRecord[], name: string, from: string, to: string): number | null {
  const ordered = [...(logs || [])].sort((a, b) => (a.date < b.date ? -1 : 1));
  for (const log of ordered) {
    if (log.date < from || log.date > to) continue;
    for (const ex of log.exercises || []) {
      if (ex.name !== name) continue;
      for (const set of ex.sets || []) {
        const w = Number(set.completedWeight);
        if (w > 0) return w;
      }
    }
  }
  return null;
}

function progressiveFromEntries(entries: AnyRecord[]) {
  if (!entries.length) return null;
  const rich = entries.filter((e) => e.startWeight != null && e.currentWeight != null);
  if (rich.length) {
    let best = rich[0];
    for (const e of rich) {
      if ((e.currentWeight - e.startWeight) > (best.currentWeight - best.startWeight)) best = e;
    }
    const delta = Math.max(0, Math.round((best.currentWeight - best.startWeight) * 10) / 10);
    return { exercise: best.exercise || null, start: best.startWeight, current: best.currentWeight, delta };
  }
  if (entries.length >= 2) {
    const start = entries[0].startWeight ?? entries[0].currentWeight ?? entries[0].value ?? 0;
    const current = Math.max(...entries.map((e) => e.currentWeight ?? e.value ?? 0));
    const delta = Math.max(0, Math.round((current - start) * 10) / 10);
    const exercise = [...entries].reverse().map((e) => e.exercise).find((n) => n) || null;
    return { exercise, start, current, delta };
  }
  const only = entries[0];
  const gain = only.value || 0;
  return {
    exercise: only.exercise || null,
    start: only.startWeight ?? null,
    current: only.currentWeight ?? ((only.startWeight || 0) + gain),
    delta: Math.max(0, gain),
  };
}

function progressiveFromLogs(record: AnyRecord, startDate: string, endDate: string) {
  const logs = record?.workoutLogs || [];
  const names = new Set<string>();
  for (const log of logs) for (const ex of log.exercises || []) if (ex.name) names.add(ex.name);
  let best: AnyRecord = null;
  for (const name of names) {
    const before = maxLift(logs, name, { before: startDate });
    const during = maxLift(logs, name, { from: startDate, to: endDate });
    if (during == null) continue;
    const start = before ?? firstLift(logs, name, startDate, endDate);
    if (start == null) continue;
    const delta = Math.round((during - start) * 10) / 10;
    if (delta <= 0) continue;
    if (!best || delta > best.delta) best = { exercise: name, start, current: during, delta };
  }
  return best;
}

function lockedExercise(challenge: AnyRecord, record?: AnyRecord): string | null {
  const named = String(challenge.exerciseName ?? challenge.exercise_name ?? "").trim();
  if (named) return named;
  const metric = String(challenge.metric ?? "").trim();
  if (metric && metric !== "Best lift (lbs)") return metric.split("·")[0].trim() || null;
  const picked = record?.challengeTargets?.[challenge.id];
  return picked ? String(picked) : null;
}

function sameLift(a: unknown, b: unknown): boolean {
  return String(a ?? "").trim().toLowerCase() === String(b ?? "").trim().toLowerCase();
}

function prFromEntries(entries: AnyRecord[], locked: string | null) {
  const scoped = locked
    ? entries.filter((e) => !e.exercise || sameLift(e.exercise, locked))
    : entries;
  if (!scoped.length) return null;
  let best = scoped[0];
  for (const e of scoped) {
    if ((e.currentWeight ?? e.value ?? 0) > (best.currentWeight ?? best.value ?? 0)) best = e;
  }
  return { exercise: locked || best.exercise || null, current: best.currentWeight ?? best.value ?? 0, start: best.startWeight ?? null };
}

function prFromLogs(record: AnyRecord, startDate: string, endDate: string, locked: string | null) {
  let best: AnyRecord = null;
  for (const log of record?.workoutLogs || []) {
    if (log.date < startDate || log.date > endDate) continue;
    for (const ex of log.exercises || []) {
      if (locked && !sameLift(ex.name, locked)) continue;
      for (const set of ex.sets || []) {
        const w = Number(set.completedWeight);
        if (!w || w <= 0) continue;
        if (!best || w > best.current) best = { exercise: locked || ex.name, current: w };
      }
    }
  }
  return best;
}

function fmt(n: number): string {
  return n % 1 === 0 ? String(n) : n.toFixed(1);
}

export function describeChallengeStat(clientId: string, challenge: AnyRecord, record: AnyRecord, bookings: AnyRecord[]) {
  const key = scoringKey(challenge);
  const score = calcChallengeScore(clientId, challenge, record, bookings);
  if (key === "progressive-overload") {
    const fromEntries = progressiveFromEntries(entriesFor(record, challenge.id));
    const fromLogs = progressiveFromLogs(record, challenge.startDate, challenge.endDate);
    const pick = !fromEntries ? fromLogs : !fromLogs ? fromEntries : (fromLogs.delta > fromEntries.delta ? fromLogs : fromEntries);
    if (!pick) return { score: 0, metricLabel: "+0 lbs" };
    const gain = `+${fmt(pick.delta)} lbs`;
    const weights = pick.start != null ? `${fmt(pick.start)} → ${fmt(pick.current)} lbs` : `${fmt(pick.current)} lbs`;
    const metricLabel = [pick.exercise, gain, weights].filter(Boolean).join(" · ");
    return { score: pick.delta, exerciseName: pick.exercise, startWeight: pick.start, currentWeight: pick.current, delta: pick.delta, metricLabel };
  }
  if (key === "pr") {
    const locked = lockedExercise(challenge, record);
    const fromEntries = prFromEntries(entriesFor(record, challenge.id), locked);
    const fromLogs = prFromLogs(record, challenge.startDate, challenge.endDate, locked);
    const pick = !fromEntries ? fromLogs : !fromLogs ? fromEntries : (fromLogs.current > fromEntries.current ? fromLogs : fromEntries);
    if (!pick) return { score: 0, metricLabel: locked ? `${locked} · 0 lbs` : "0 lbs", exerciseName: locked };
    const exercise = locked || pick.exercise;
    const metricLabel = exercise ? `${exercise} · ${fmt(pick.current)} lbs` : `${fmt(pick.current)} lbs`;
    const start = pick.start ?? null;
    return {
      score: pick.current,
      exerciseName: exercise,
      startWeight: start,
      currentWeight: pick.current,
      metricLabel,
      isNewPr: start != null && pick.current > start,
    };
  }
  if (key === "fat-loss" || key === "weight-loss") {
    return { score, metricLabel: score > 0 ? `-${fmt(score)} lbs` : "0 lbs" };
  }
  if (key === "body-fat") {
    return { score, metricLabel: score > 0 ? `-${fmt(score)}% body fat` : "0% body fat" };
  }
  if (key === "30-day" || key === "community" || key === "body-fat") {
    return { score, metricLabel: `${fmt(score)}%` };
  }
  return { score, metricLabel: fmt(score) };
}

export function calcChallengeScore(clientId: string, challenge: AnyRecord, record: AnyRecord, bookings: AnyRecord[]): number {
  const tpl = scoringKey(challenge);
  if (tpl === "attendance") {
    return bookings.filter((b) => b.client_id === clientId && b.attendance_status === "checked-in" && b.date >= challenge.startDate && b.date <= challenge.endDate).length;
  }
  if (tpl === "fat-loss") {
    const entries = entriesFor(record, challenge.id);
    if (entries.length) return Math.max(...entries.map((e: AnyRecord) => e.value || 0));
    return measurementDrop(record, "weight", challenge.startDate, challenge.endDate);
  }
  if (tpl === "progressive-overload") {
    const fromEntries = progressiveFromEntries(entriesFor(record, challenge.id));
    const fromLogs = progressiveFromLogs(record, challenge.startDate, challenge.endDate);
    const pick = !fromEntries ? fromLogs : !fromLogs ? fromEntries : (fromLogs.delta > fromEntries.delta ? fromLogs : fromEntries);
    return pick?.delta || 0;
  }
  if (tpl === "pr") {
    const locked = lockedExercise(challenge, record);
    const fromEntries = prFromEntries(entriesFor(record, challenge.id), locked);
    const fromLogs = prFromLogs(record, challenge.startDate, challenge.endDate, locked);
    const pick = !fromEntries ? fromLogs : !fromLogs ? fromEntries : (fromLogs.current > fromEntries.current ? fromLogs : fromEntries);
    return pick?.current || 0;
  }
  if (tpl === "transformation") return challenge.winner === clientId ? 1 : 0;
  if (tpl === "weight-loss") return measurementDrop(record, "weight", challenge.startDate, challenge.endDate);
  if (tpl === "body-fat") return measurementDrop(record, "bodyfat", challenge.startDate, challenge.endDate);
  if (tpl === "inches-lost") {
    return ["chest", "waist", "hips", "arms", "thighs"].reduce((total, field) => total + measurementDrop(record, field, challenge.startDate, challenge.endDate), 0);
  }
  if (tpl === "30-day" || tpl === "community") {
    const logs = record?.habitLogs || [];
    const habitIds: string[] = (record?.customHabits?.length ? record.customHabits.map((h: AnyRecord) => h.id) : DEFAULT_HABITS)
      .filter((id: string) => (record?.habitConfig || {})[id] !== false);
    if (!habitIds.length) return 0;
    const start = new Date(challenge.startDate + "T00:00:00Z");
    const end = new Date(Math.min(new Date(challenge.endDate + "T00:00:00Z").getTime(), Date.now()));
    const days: string[] = [];
    for (let d = new Date(start); d <= end; d.setUTCDate(d.getUTCDate() + 1)) days.push(d.toISOString().slice(0, 10));
    if (!days.length) return 0;
    const pcts = days.map((day) => {
      const log = logs.find((l: AnyRecord) => l.date === day) || {};
      const done = habitIds.filter((id) => log.checked?.[id]).length;
      return (done / habitIds.length) * 100;
    });
    return Math.round(pcts.reduce((s, v) => s + v, 0) / pcts.length);
  }
  return 0;
}

export function rankParticipants(challenge: AnyRecord, recordsByClient: Record<string, AnyRecord>, bookings: AnyRecord[]) {
  const participants: string[] = challenge.participants || [];
  const leaderboard = participants
    .map((clientId) => {
      const described = describeChallengeStat(clientId, challenge, recordsByClient[clientId] || {}, bookings);
      return { clientId, ...described };
    })
    .sort((a, b) => b.score - a.score);
  let rank = 1;
  return leaderboard.map((e, i) => {
    if (i > 0 && leaderboard[i].score < leaderboard[i - 1].score) rank = i + 1;
    return { ...e, rank };
  });
}
