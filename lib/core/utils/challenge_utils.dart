import "../../data/models/booking.dart";
import "../../data/models/challenge.dart";
import "../../data/models/client_info.dart";
import "../../data/models/client_record.dart";
import "../../data/models/measurement.dart";
import "../../data/models/workout_log.dart";
import "date_utils.dart";
import "habit_utils.dart";

class ChallengeTemplateMeta {
  const ChallengeTemplateMeta({
    required this.emoji,
    required this.label,
    required this.metric,
    required this.winnerMode,
    required this.description,
  });
  final String emoji;
  final String label;
  final String metric;
  final String winnerMode; // "auto" | "coach"
  final String description;
}

/// Mirrors challengeHelpers.js `CHALLENGE_TEMPLATES` verbatim (all 8).
const Map<String, ChallengeTemplateMeta> kChallengeTemplates = {
  "attendance": ChallengeTemplateMeta(
    emoji: "\u{1F3CB}\u{FE0F}",
    label: "Attendance Challenge",
    metric: "Sessions attended",
    winnerMode: "auto",
    description: "Show up the most during the challenge window. Every checked-in session counts toward your score.",
  ),
  "fat-loss": ChallengeTemplateMeta(
    emoji: "\u{1F525}",
    label: "Fat Loss Challenge",
    metric: "Lbs lost",
    winnerMode: "auto",
    description: "Track total weight lost from your starting weight. Log your weight regularly to stay on the leaderboard.",
  ),
  "progressive-overload": ChallengeTemplateMeta(
    emoji: "\u{1F4AA}",
    label: "Progressive Overload Challenge",
    metric: "Strength gain (lbs)",
    winnerMode: "auto",
    description: "Track your biggest single-lift improvement. Log your heaviest set for any exercise and beat your starting weight.",
  ),
  "transformation": ChallengeTemplateMeta(
    emoji: "\u{2728}",
    label: "Transformation Challenge",
    metric: "Coach-judged",
    winnerMode: "coach",
    description: "30-day body transformation judged by your coach. Submit a before photo when you join and an after photo at the end.",
  ),
  "30-day": ChallengeTemplateMeta(
    emoji: "\u{1F4C5}",
    label: "30-Day Challenge",
    metric: "Habit consistency %",
    winnerMode: "auto",
    description: "30 days of daily habit completion. Your habit consistency percentage is your score — perfect habits = 100%.",
  ),
  "weight-loss": ChallengeTemplateMeta(
    emoji: "\u{2696}\u{FE0F}",
    label: "Weight Loss Challenge",
    metric: "Lbs lost",
    winnerMode: "auto",
    description: "Track total weight lost during the challenge, straight from your logged measurements — no manual entry needed. Your biggest drop from your starting weight is your score.",
  ),
  "body-fat": ChallengeTemplateMeta(
    emoji: "\u{1F4C9}",
    label: "Body Fat % Challenge",
    metric: "Body fat % lost",
    winnerMode: "auto",
    description: "Track body fat percentage lost during the challenge, straight from your logged measurements. Your biggest drop from your starting body fat % is your score.",
  ),
  "inches-lost": ChallengeTemplateMeta(
    emoji: "\u{1F4CF}",
    label: "Inches Challenge",
    metric: "Inches lost",
    winnerMode: "auto",
    description: "Track total inches lost across chest, waist, hips, arms, and thighs, straight from your logged measurements. Every inch off your starting numbers adds to your score.",
  ),
  "pr": ChallengeTemplateMeta(
    emoji: "\u{1F3C6}",
    label: "PR Challenge",
    metric: "Best lift (lbs)",
    winnerMode: "auto",
    description: "One lift per client. The coach may lock everyone to the same exercise, or leave it open so each client picks one lift when they join.",
  ),
};

ChallengeTemplateMeta templateMeta(String key) =>
    kChallengeTemplates[key] ??
    const ChallengeTemplateMeta(emoji: "\u{1F3C6}", label: "Challenge", metric: "", winnerMode: "auto", description: "");

/// The single exercise a PR challenge is locked to, if the coach chose one.
String? challengeLockedExercise(Challenge c) {
  final named = c.exerciseName?.trim();
  if (named != null && named.isNotEmpty) return named;
  if (scoringKey(c) != "pr") return null;
  final metric = c.metric.trim();
  if (metric.isEmpty || metric == "Best lift (lbs)") return null;
  return metric.split("·").first.trim();
}

bool sameChallengeLift(String? a, String? b) {
  if (a == null || b == null) return false;
  return a.trim().toLowerCase() == b.trim().toLowerCase();
}

/// The lift this client is ranked on: the coach lock, or their own pick.
String? prTargetExercise(Challenge c, ClientRecord? record) {
  return challengeLockedExercise(c) ?? record?.challengeTargets[c.id];
}

bool prJoinRequiresAgreement(Challenge c) =>
    scoringKey(c) == "pr" && challengeLockedExercise(c) != null;

bool prJoinRequiresLiftChoice(Challenge c) =>
    scoringKey(c) == "pr" && challengeLockedExercise(c) == null;

/// One of the leaderboards a gym-defined challenge type can be ranked by.
///
/// The [key] is deliberately an existing template key: [calcChallengeScore]
/// is a switch over those keys, and reusing them means a custom type runs the
/// same scorer that has been ranking that built-in challenge all along — no
/// new branch, no second implementation to keep in step. [label] is what a
/// coach picks from, which is why it describes the measurement rather than
/// naming the challenge it came from.
class ScoringBasis {
  const ScoringBasis({required this.key, required this.label, required this.detail});
  final String key;
  final String label;
  final String detail;
}

const kScoringBases = [
  ScoringBasis(
    key: "attendance",
    label: "Sessions attended",
    detail: "Counts every session the client checked in to between the start and end dates.",
  ),
  ScoringBasis(
    key: "weight-loss",
    label: "Weight lost (lbs)",
    detail: "Biggest drop from the client's first logged weight in the window. Read from their measurements — nothing to enter by hand.",
  ),
  ScoringBasis(
    key: "body-fat",
    label: "Body fat % lost",
    detail: "Biggest drop from the client's first logged body fat % in the window. Read from their measurements.",
  ),
  ScoringBasis(
    key: "inches-lost",
    label: "Inches lost",
    detail: "Total inches off chest, waist, hips, arms and thighs, from the client's logged measurements.",
  ),
  ScoringBasis(
    key: "30-day",
    label: "Habit consistency %",
    detail: "Average daily habit completion across the window — perfect habits every day scores 100.",
  ),
  ScoringBasis(
    key: "fat-loss",
    label: "A number the client logs",
    detail: "Clients log their own figure against the challenge (a lift, a distance, a weigh-in) and their best entry is their score.",
  ),
];

ScoringBasis? scoringBasisFor(String key) =>
    kScoringBases.where((b) => b.key == key).firstOrNull;

/// Which scorer ranks [c]. A gym-defined type copies its basis onto the
/// challenge at creation; a built-in scores from its own template key, as it
/// always has.
String scoringKey(Challenge c) => c.scoringBasis ?? c.template;

/// Whether [c]'s score is a percentage, and so wants a "%" after it.
bool scoreIsPercent(Challenge c) {
  final key = scoringKey(c);
  return key == "30-day" || key == "community" || key == "body-fat";
}

/// Whether clients have to enter their own figure for [c], rather than it
/// being read from their bookings or measurements.
///
/// Routed through [scoringKey] rather than the template, because a
/// gym-defined type scored this way has its own key: checking the template
/// would leave its participants with a leaderboard they have no way to enter
/// a number for, permanently stuck at zero.
bool needsClientLoggedScore(Challenge c) {
  final key = scoringKey(c);
  return key == "progressive-overload" || key == "fat-loss" || key == "pr";
}

/// Rank 1–5 show the live metric. Rank 6 and below show only rank + name.
bool leaderboardShowsStats(int rank) => rank >= 1 && rank <= 5;

/// Whether [viewerId] may see this place's stats on a client leaderboard.
/// Staff admin views pass [staff] so coaches can still review every place.
bool leaderboardStatsVisibleTo({
  required int rank,
  required String entryClientId,
  required String viewerId,
  bool staff = false,
}) {
  if (staff || leaderboardShowsStats(rank)) return true;
  return entryClientId == viewerId;
}

/// Drop stats for every #6+ row the viewer is not allowed to inspect.
LeaderboardEntry redactLeaderboardEntry(
  LeaderboardEntry entry, {
  required int rank,
  required String viewerId,
  bool staff = false,
}) {
  if (leaderboardStatsVisibleTo(
    rank: rank,
    entryClientId: entry.clientId,
    viewerId: viewerId,
    staff: staff,
  )) {
    return entry;
  }
  return LeaderboardEntry(
    clientId: entry.clientId,
    name: entry.name,
    score: 0,
    photo: entry.photo,
    rank: entry.rank ?? rank,
  );
}

/// Client-side privacy pass over a leaderboard payload.
List<LeaderboardEntry> redactLeaderboardPayload(
  List<LeaderboardEntry> entries, {
  required String viewerId,
  bool staff = false,
}) {
  final ranked = [...entries];
  if (ranked.every((e) => e.rank != null)) {
    ranked.sort((a, b) => a.rank!.compareTo(b.rank!));
  } else {
    ranked.sort((a, b) => b.score.compareTo(a.score));
  }
  var rank = 1;
  final out = <LeaderboardEntry>[];
  for (var i = 0; i < ranked.length; i++) {
    if (ranked[i].rank != null) {
      rank = ranked[i].rank!;
    } else if (i > 0 && ranked[i].score < ranked[i - 1].score) {
      rank = i + 1;
    }
    out.add(redactLeaderboardEntry(ranked[i], rank: rank, viewerId: viewerId, staff: staff));
  }
  return out;
}

/// A challenge the client has already joined and that has not ended yet
/// occupies their one active slot.
bool challengeOccupiesSlot(Challenge c, String today) => c.endDate.compareTo(today) >= 0;

/// The unfinished challenge this client is already in, if any.
Challenge? occupyingChallenge(List<Challenge> challenges, String clientId, String today) {
  for (final c in challenges) {
    if (isClientRegistered(c, clientId) && challengeOccupiesSlot(c, today)) return c;
  }
  return null;
}

/// Gold copy used whenever a join is blocked by the one-challenge rule.
const kOneActiveChallengeMessage = "You can participate in 1 active challenge at a time.";

/// How a challenge should be presented, wherever it came from.
///
/// Resolved from the challenge row first and the type catalogue second, so a
/// challenge still renders correctly once its gym-defined type is deleted —
/// which is allowed, and must never reach back into challenges already run.
class ChallengeDisplay {
  const ChallengeDisplay({required this.emoji, required this.typeLabel, required this.metric});
  final String emoji;
  final String typeLabel;
  final String metric;
}

ChallengeDisplay challengeDisplay(Challenge c, List<ChallengeTemplate> customTypes) {
  final builtIn = kChallengeTemplates[c.template];
  if (builtIn != null && c.scoringBasis == null) {
    return ChallengeDisplay(emoji: builtIn.emoji, typeLabel: builtIn.label, metric: c.metric);
  }
  final custom = customTypes.where((t) => t.key == c.template).firstOrNull;
  return ChallengeDisplay(
    emoji: c.emoji ?? custom?.emoji ?? "\u{1F3C6}",
    // The type is gone and the challenge never stored its label, so say what
    // is actually known rather than inventing a type name.
    typeLabel: custom?.label ?? "Custom challenge",
    metric: c.metric,
  );
}

/// The types this coach or owner may build a challenge from: every gym-wide
/// one, plus their own. Mirrors how challenges themselves are scoped.
List<ChallengeTemplate> visibleChallengeTypes(List<ChallengeTemplate> all, String? trainerAuth) =>
    all.where((t) => trainerAuth == "owner" || t.trainerId == null || t.trainerId == trainerAuth).toList();

/// Whether [trainerAuth] may delete [t]. The owner manages everything; a
/// coach manages only their own. Mirrors the table's RLS exactly, so the UI
/// never offers an action the database will refuse.
bool canManageChallengeType(ChallengeTemplate t, String? trainerAuth) =>
    trainerAuth == "owner" || (trainerAuth != null && t.trainerId == trainerAuth);

bool isClientRegistered(Challenge c, String clientId) => c.participantIds.contains(clientId);

/// Mirrors helpers.js `parseLeadingNum` — measurement fields are free text
/// (e.g. "185" or "185 lbs"), so this pulls the leading numeric portion.
double? _parseLeadingNum(String? s) {
  if (s == null || s.isEmpty) return null;
  final m = RegExp(r"\d+(\.\d+)?").firstMatch(s);
  return m == null ? null : double.tryParse(m.group(0)!);
}

String? _measurementField(Measurement m, String field) {
  switch (field) {
    case "weight":
      return m.weight;
    case "bodyfat":
      return m.bodyfat;
    case "chest":
      return m.chest;
    case "waist":
      return m.waist;
    case "hips":
      return m.hips;
    case "arms":
      return m.arms;
    case "thighs":
      return m.thighs;
    default:
      return null;
  }
}

/// Mirrors challengeHelpers.js `measurementSeries` — this client's logged
/// values for one field within the challenge window, oldest first.
List<double> _measurementSeries(ClientRecord? record, String field, String startDate, String endDate) {
  final entries = (record?.measurements ?? const <Measurement>[])
      .where((m) => m.date.compareTo(startDate) >= 0 && m.date.compareTo(endDate) <= 0)
      .toList()
    ..sort((a, b) => a.date.compareTo(b.date));
  return entries.map((m) => _parseLeadingNum(_measurementField(m, field))).whereType<double>().toList();
}

/// Mirrors challengeHelpers.js `measurementDrop` — biggest drop from the
/// first logged value in-window to the lowest logged value in-window.
double _measurementDrop(ClientRecord? record, String field, String startDate, String endDate) {
  final series = _measurementSeries(record, field, startDate, endDate);
  if (series.length < 2) return 0;
  final start = series.first;
  final best = series.reduce((a, b) => a < b ? a : b);
  final drop = ((start - best) * 10).round() / 10;
  return drop > 0 ? drop : 0;
}

/// Mirrors challengeHelpers.js `calcChallengeScore` for all 8 templates, and
/// ranks gym-defined types too — they carry the key of whichever of these
/// scorers they chose, so they arrive here as one of the cases below rather
/// than falling through to 0. See [scoringKey].
double calcChallengeScore(String clientId, Challenge challenge, ClientRecord? clientRecord, List<Booking> bookings) {
  switch (scoringKey(challenge)) {
    case "attendance":
      return bookings
          .where((b) =>
              b.clientId == clientId &&
              b.attendanceStatus == "checked-in" &&
              b.date.compareTo(challenge.startDate) >= 0 &&
              b.date.compareTo(challenge.endDate) <= 0)
          .length
          .toDouble();
    case "fat-loss":
      return challengeLeaderboardStat(clientId, challenge, clientRecord, bookings).score;
    case "progressive-overload":
    case "pr":
      return challengeLeaderboardStat(clientId, challenge, clientRecord, bookings).score;
    case "transformation":
      return challenge.winnerClientId == clientId ? 1 : 0;
    case "weight-loss":
      return _measurementDrop(clientRecord, "weight", challenge.startDate, challenge.endDate);
    case "body-fat":
      return _measurementDrop(clientRecord, "bodyfat", challenge.startDate, challenge.endDate);
    case "inches-lost":
      const fields = ["chest", "waist", "hips", "arms", "thighs"];
      return fields.fold(0.0, (total, field) => total + _measurementDrop(clientRecord, field, challenge.startDate, challenge.endDate));
    case "30-day":
    case "community":
      if (clientRecord == null) return 0;
      final habits = getClientHabits(clientRecord);
      if (habits.isEmpty) return 0;
      final start = DateTime.parse(challenge.startDate);
      final today = DateTime.parse(isoToday());
      final challengeEnd = DateTime.parse(challenge.endDate);
      final end = challengeEnd.isBefore(today) ? challengeEnd : today;
      if (end.isBefore(start)) return 0;
      final pcts = <double>[];
      for (var d = start; !d.isAfter(end); d = d.add(const Duration(days: 1))) {
        final log = getHabitLog(clientRecord, isoDate(d));
        final done = habits.where((h) => log.checked[h.id] == true).length;
        pcts.add((done / habits.length) * 100);
      }
      if (pcts.isEmpty) return 0;
      return (pcts.reduce((a, b) => a + b) / pcts.length).roundToDouble();
    default:
      return 0;
  }
}

/// Registration opens 6 days before the challenge starts.
String registrationOpensDate(Challenge c) {
  final d = DateTime.parse(c.startDate).subtract(const Duration(days: 6));
  return isoDate(d);
}

/// Whether [c] can still be joined on [today].
///
/// Registration used to close on the start date, which left a running
/// challenge that nobody could enter: a gym's Weight Loss Challenge ran
/// 21 Oct to 11 Nov with a join window of 15–21 Oct, so from the 22nd the
/// Join button was simply gone and the leaderboard stayed empty for the rest
/// of its three weeks. Every client who found the challenge after it started
/// was locked out of it.
///
/// It now stays open until the challenge ends. Joining late carries its own
/// penalty under every scorer this app has — fewer days to drop weight,
/// fewer sessions to attend, fewer habit days to average — so a late entrant
/// takes the disadvantage rather than handing anyone else one.
bool canJoinChallenge(Challenge c, String today) =>
    today.compareTo(registrationOpensDate(c)) >= 0 && today.compareTo(c.endDate) <= 0;

/// Live numbers behind one leaderboard place.
class ChallengeLeaderboardStat {
  const ChallengeLeaderboardStat({
    required this.score,
    required this.display,
    this.exerciseName,
    this.startWeight,
    this.currentWeight,
    this.delta,
    this.isNewPr = false,
  });
  final double score;
  final String display;
  final String? exerciseName;
  final double? startWeight;
  final double? currentWeight;
  final double? delta;
  final bool isNewPr;
}

/// One ranked leaderboard row.
class RankedParticipant {
  const RankedParticipant({
    required this.clientId,
    required this.name,
    required this.score,
    required this.isWinner,
    required this.rank,
    this.photo,
    this.stat,
  });
  final String clientId;
  final String name;
  final double score;
  final bool isWinner;
  final int rank;
  final String? photo;
  final ChallengeLeaderboardStat? stat;

  /// Places 1–5 show the metric. Place 6 and below show rank and name only.
  bool get showsStats => leaderboardShowsStats(rank);
}

/// Mirrors challengeHelpers.js `rankChallengeParticipants` — the canonical
/// leaderboard + placement builder, shared by the list/detail screens.
List<RankedParticipant> rankChallengeParticipants(
  Challenge challenge,
  List<ClientInfo> roster,
  Map<String, ClientRecord> clientRecords,
  List<Booking> bookings,
) {
  final unranked = challenge.participantIds.map((id) {
    final matches = roster.where((r) => r.id == id);
    final name = matches.isNotEmpty ? matches.first.name : "Unknown";
    final photo = matches.isNotEmpty ? matches.first.photo : null;
    final stat = challengeLeaderboardStat(id, challenge, clientRecords[id], bookings);
    return (clientId: id, name: name, photo: photo, score: stat.score, stat: stat, isWinner: challenge.winnerClientId == id);
  }).toList()
    ..sort((a, b) => b.score.compareTo(a.score));

  var rank = 1;
  final out = <RankedParticipant>[];
  for (var i = 0; i < unranked.length; i++) {
    if (i > 0 && unranked[i].score < unranked[i - 1].score) rank = i + 1;
    final e = unranked[i];
    out.add(RankedParticipant(
      clientId: e.clientId,
      name: e.name,
      score: e.score,
      isWinner: e.isWinner,
      rank: rank,
      photo: e.photo,
      stat: e.stat,
    ));
  }
  return out;
}

String formatChallengeNumber(double n) => n % 1 == 0 ? n.toInt().toString() : n.toStringAsFixed(1);

String _lbs(double n) => "${formatChallengeNumber(n)} lbs";

/// Score + display string for one participant on [challenge].
ChallengeLeaderboardStat challengeLeaderboardStat(
  String clientId,
  Challenge challenge,
  ClientRecord? clientRecord,
  List<Booking> bookings,
) {
  final key = scoringKey(challenge);
  switch (key) {
    case "fat-loss":
      final logged = _bestLoggedValue(clientRecord, challenge.id);
      final measured = _measurementDrop(clientRecord, "weight", challenge.startDate, challenge.endDate);
      final lost = logged > 0 ? logged : measured;
      return ChallengeLeaderboardStat(score: lost, display: lost > 0 ? "-${_lbs(lost)}" : "0 lbs");
    case "weight-loss":
      final lost = _measurementDrop(clientRecord, "weight", challenge.startDate, challenge.endDate);
      return ChallengeLeaderboardStat(score: lost, display: lost > 0 ? "-${_lbs(lost)}" : "0 lbs");
    case "body-fat":
      final lost = _measurementDrop(clientRecord, "bodyfat", challenge.startDate, challenge.endDate);
      return ChallengeLeaderboardStat(
        score: lost,
        display: lost > 0 ? "-${formatChallengeNumber(lost)}% body fat" : "0% body fat",
      );
    case "progressive-overload":
      return _progressiveOverloadStat(challenge, clientRecord);
    case "pr":
      return _prStat(challenge, clientRecord);
    case "attendance":
      final n = calcChallengeScore(clientId, challenge, clientRecord, bookings);
      return ChallengeLeaderboardStat(
        score: n,
        display: "${formatChallengeNumber(n)} session${n == 1 ? "" : "s"}",
      );
    case "inches-lost":
      final n = calcChallengeScore(clientId, challenge, clientRecord, bookings);
      return ChallengeLeaderboardStat(score: n, display: n > 0 ? "-${formatChallengeNumber(n)} in" : "0 in");
    case "30-day":
    case "community":
      final n = calcChallengeScore(clientId, challenge, clientRecord, bookings);
      return ChallengeLeaderboardStat(score: n, display: "${formatChallengeNumber(n)}%");
    case "transformation":
      final n = calcChallengeScore(clientId, challenge, clientRecord, bookings);
      return ChallengeLeaderboardStat(score: n, display: n > 0 ? "Winner" : "Coach-judged");
    default:
      final n = calcChallengeScore(clientId, challenge, clientRecord, bookings);
      final metric = challenge.metric.trim();
      return ChallengeLeaderboardStat(
        score: n,
        display: metric.isEmpty ? formatChallengeNumber(n) : "${formatChallengeNumber(n)} $metric",
      );
  }
}

double _bestLoggedValue(ClientRecord? record, String challengeId) {
  final entries = record?.challengeProgress[challengeId] ?? const <ChallengeProgressEntry>[];
  if (entries.isEmpty) return 0;
  return entries.map((e) => e.value).reduce((a, b) => a > b ? a : b);
}

ChallengeLeaderboardStat _progressiveOverloadStat(Challenge challenge, ClientRecord? record) {
  final fromLogs = _bestLiftDelta(record, challenge.startDate, challenge.endDate);
  final fromEntries = _progressiveFromEntries(record?.challengeProgress[challenge.id] ?? const []);
  final pick = _betterDelta(fromEntries, fromLogs);
  if (pick == null) {
    return const ChallengeLeaderboardStat(score: 0, display: "+0 lbs");
  }
  return ChallengeLeaderboardStat(
    score: pick.delta,
    display: _overloadDisplay(pick),
    exerciseName: pick.exercise,
    startWeight: pick.start,
    currentWeight: pick.current,
    delta: pick.delta,
  );
}

ChallengeLeaderboardStat _prStat(Challenge challenge, ClientRecord? record) {
  final locked = prTargetExercise(challenge, record);
  final fromLogs = _bestLiftTotal(record, challenge.startDate, challenge.endDate, locked: locked);
  final fromEntries = _prFromEntries(record?.challengeProgress[challenge.id] ?? const [], locked: locked);
  final pick = _heavierLift(fromEntries, fromLogs);
  if (pick == null) {
    return ChallengeLeaderboardStat(score: 0, display: locked == null ? "0 lbs" : "$locked · 0 lbs", exerciseName: locked);
  }
  final exercise = locked ?? pick.exercise;
  final weight = _lbs(pick.current);
  final start = _prStart(challenge, record);
  final isNewPr = start != null && pick.current > start;
  return ChallengeLeaderboardStat(
    score: pick.current,
    display: exercise == null || exercise.isEmpty ? weight : "$exercise · $weight",
    exerciseName: exercise,
    startWeight: start,
    currentWeight: pick.current,
    isNewPr: isNewPr,
  );
}

double? _prStart(Challenge challenge, ClientRecord? record) {
  final locked = prTargetExercise(challenge, record);
  final entries = record?.challengeProgress[challenge.id] ?? const <ChallengeProgressEntry>[];
  final scoped = locked == null
      ? entries
      : entries.where((e) => e.exercise == null || e.exercise!.trim().isEmpty || sameChallengeLift(e.exercise, locked)).toList();
  if (scoped.isNotEmpty) {
    return scoped.first.startWeight ?? scoped.first.currentWeight ?? scoped.first.value;
  }
  final logs = record?.workoutLogs ?? const [];
  double? first;
  String? firstDate;
  for (final log in logs) {
    if (log.date.compareTo(challenge.startDate) < 0 || log.date.compareTo(challenge.endDate) > 0) continue;
    for (final ex in log.exercises) {
      if (locked != null && !sameChallengeLift(ex.name, locked)) continue;
      for (final set in ex.sets) {
        final w = set.completedWeight;
        if (w == null || w <= 0) continue;
        if (firstDate == null || log.date.compareTo(firstDate) < 0) {
          firstDate = log.date;
          first = w;
        }
      }
    }
  }
  return first;
}

class _LiftMark {
  const _LiftMark({this.exercise, this.start, required this.current, required this.delta});
  final String? exercise;
  final double? start;
  final double current;
  final double delta;
}

_LiftMark? _betterDelta(_LiftMark? a, _LiftMark? b) {
  if (a == null) return b;
  if (b == null) return a;
  return b.delta > a.delta ? b : a;
}

_LiftMark? _heavierLift(_LiftMark? a, _LiftMark? b) {
  if (a == null) return b;
  if (b == null) return a;
  return b.current > a.current ? b : a;
}

_LiftMark? _progressiveFromEntries(List<ChallengeProgressEntry> entries) {
  if (entries.isEmpty) return null;
  ChallengeProgressEntry? bestRich;
  for (final e in entries) {
    if (e.startWeight != null && e.currentWeight != null) {
      if (bestRich == null || (e.currentWeight! - e.startWeight!) > (bestRich.currentWeight! - bestRich.startWeight!)) {
        bestRich = e;
      }
    }
  }
  if (bestRich != null) {
    final start = bestRich.startWeight!;
    final current = bestRich.currentWeight!;
    final delta = ((current - start) * 10).round() / 10;
    return _LiftMark(
      exercise: bestRich.exercise,
      start: start,
      current: current,
      delta: delta > 0 ? delta : 0,
    );
  }
  if (entries.length >= 2) {
    final start = entries.first.startWeight ?? entries.first.currentWeight ?? entries.first.value;
    final current = entries.map((e) => e.currentWeight ?? e.value).reduce((a, b) => a > b ? a : b);
    final delta = ((current - start) * 10).round() / 10;
    final exercise = entries.map((e) => e.exercise).whereType<String>().where((s) => s.isNotEmpty).lastOrNull;
    return _LiftMark(exercise: exercise, start: start, current: current, delta: delta > 0 ? delta : 0);
  }
  // A single legacy log stored the gain itself ("Strength gain (lbs)").
  final only = entries.first;
  final gain = only.value;
  return _LiftMark(
    exercise: only.exercise,
    start: only.startWeight,
    current: only.currentWeight ?? ((only.startWeight ?? 0) + gain),
    delta: gain > 0 ? gain : 0,
  );
}

_LiftMark? _prFromEntries(List<ChallengeProgressEntry> entries, {String? locked}) {
  final scoped = locked == null
      ? entries
      : entries.where((e) => e.exercise == null || e.exercise!.trim().isEmpty || sameChallengeLift(e.exercise, locked)).toList();
  if (scoped.isEmpty) return null;
  ChallengeProgressEntry best = scoped.first;
  for (final e in scoped) {
    final w = e.currentWeight ?? e.value;
    final bestW = best.currentWeight ?? best.value;
    if (w > bestW) best = e;
  }
  return _LiftMark(
    exercise: locked ?? best.exercise,
    current: best.currentWeight ?? best.value,
    delta: 0,
  );
}

_LiftMark? _bestLiftDelta(ClientRecord? record, String startDate, String endDate) {
  final logs = record?.workoutLogs ?? const [];
  if (logs.isEmpty) return null;
  final names = <String>{};
  for (final log in logs) {
    for (final ex in log.exercises) {
      if (ex.name.trim().isNotEmpty) names.add(ex.name);
    }
  }
  _LiftMark? best;
  for (final name in names) {
    final before = _maxLift(logs, name, before: startDate);
    final during = _maxLift(logs, name, from: startDate, to: endDate);
    if (during == null) continue;
    final start = before ?? _firstLift(logs, name, from: startDate, to: endDate);
    if (start == null) continue;
    final delta = ((during - start) * 10).round() / 10;
    if (delta <= 0) continue;
    final mark = _LiftMark(exercise: name, start: start, current: during, delta: delta);
    if (best == null || mark.delta > best.delta) best = mark;
  }
  return best;
}

_LiftMark? _bestLiftTotal(ClientRecord? record, String startDate, String endDate, {String? locked}) {
  final logs = record?.workoutLogs ?? const [];
  _LiftMark? best;
  for (final log in logs) {
    if (log.date.compareTo(startDate) < 0 || log.date.compareTo(endDate) > 0) continue;
    for (final ex in log.exercises) {
      if (locked != null && !sameChallengeLift(ex.name, locked)) continue;
      for (final set in ex.sets) {
        final w = set.completedWeight;
        if (w == null || w <= 0) continue;
        if (best == null || w > best.current) {
          best = _LiftMark(exercise: ex.name, current: w, delta: 0);
        }
      }
    }
  }
  return best;
}

double? _maxLift(List<WorkoutLogEntry> logs, String name, {String? before, String? from, String? to}) {
  double? best;
  for (final log in logs) {
    if (before != null && log.date.compareTo(before) >= 0) continue;
    if (from != null && log.date.compareTo(from) < 0) continue;
    if (to != null && log.date.compareTo(to) > 0) continue;
    for (final ex in log.exercises) {
      if (ex.name != name) continue;
      for (final set in ex.sets) {
        final w = set.completedWeight;
        if (w == null || w <= 0) continue;
        if (best == null || w > best) best = w;
      }
    }
  }
  return best;
}

double? _firstLift(List<WorkoutLogEntry> logs, String name, {required String from, required String to}) {
  final ordered = [...logs]..sort((a, b) => a.date.compareTo(b.date));
  for (final log in ordered) {
    if (log.date.compareTo(from) < 0 || log.date.compareTo(to) > 0) continue;
    for (final ex in log.exercises) {
      if (ex.name != name) continue;
      for (final set in ex.sets) {
        final w = set.completedWeight;
        if (w != null && w > 0) return w;
      }
    }
  }
  return null;
}

String _overloadDisplay(_LiftMark mark) {
  final gain = "+${_lbs(mark.delta)}";
  final exercise = mark.exercise?.trim();
  final weights = (mark.start != null && mark.current > 0)
      ? "${formatChallengeNumber(mark.start!)} → ${_lbs(mark.current)}"
      : (mark.current > 0 ? _lbs(mark.current) : null);
  return [
    if (exercise != null && exercise.isNotEmpty) exercise,
    gain,
    ?weights,
  ].join(" · ");
}

/// Display string for a server-provided leaderboard row, filling gaps from
/// the optional extra fields the edge function can return.
String formatLeaderboardEntry(Challenge challenge, LeaderboardEntry entry) {
  if (entry.metricLabel != null && entry.metricLabel!.trim().isNotEmpty) {
    return entry.metricLabel!;
  }
  final key = scoringKey(challenge);
  if (key == "progressive-overload") {
    final delta = entry.delta ?? entry.score;
    return _overloadDisplay(_LiftMark(
      exercise: entry.exerciseName,
      start: entry.startWeight,
      current: entry.currentWeight ?? 0,
      delta: delta,
    ));
  }
  if (key == "pr") {
    final weight = _lbs(entry.currentWeight ?? entry.score);
    final exercise = entry.exerciseName?.trim();
    return (exercise == null || exercise.isEmpty) ? weight : "$exercise · $weight";
  }
  if (key == "fat-loss" || key == "weight-loss") {
    return entry.score > 0 ? "-${_lbs(entry.score)}" : "0 lbs";
  }
  if (key == "body-fat") {
    return entry.score > 0 ? "-${formatChallengeNumber(entry.score)}% body fat" : "0% body fat";
  }
  if (scoreIsPercent(challenge)) return "${formatChallengeNumber(entry.score)}%";
  return formatChallengeNumber(entry.score);
}

/// Start → finish numbers for a personal share tile.
class ChallengeProgressSpan {
  const ChallengeProgressSpan({
    required this.startLabel,
    required this.finishLabel,
    required this.summary,
    this.headline,
    this.exerciseName,
  });
  final String startLabel;
  final String finishLabel;
  final String summary;
  final String? headline;
  final String? exerciseName;

  String get posterHeadline => (headline ?? summary).toUpperCase();
}

/// Where this client started and where they ended [challenge].
ChallengeProgressSpan challengeProgressSpan(
  String clientId,
  Challenge challenge,
  ClientRecord? record,
  List<Booking> bookings,
) {
  final key = scoringKey(challenge);
  final stat = challengeLeaderboardStat(clientId, challenge, record, bookings);
  switch (key) {
    case "fat-loss":
    case "weight-loss":
      final series = _measurementSeries(record, "weight", challenge.startDate, challenge.endDate);
      if (series.length >= 2) {
        final start = series.first;
        final end = series.reduce((a, b) => a < b ? a : b);
        final lost = ((start - end) * 10).round() / 10;
        return ChallengeProgressSpan(
          startLabel: _lbs(start),
          finishLabel: _lbs(end),
          summary: lost > 0 ? "Lost ${_lbs(lost)}" : "Lost 0 lbs",
          headline: lost > 0 ? "−${formatChallengeNumber(lost)} LBS" : "0 LBS",
        );
      }
      return ChallengeProgressSpan(
        startLabel: "Start",
        finishLabel: "Finish",
        summary: stat.display,
        headline: stat.score > 0 ? "−${formatChallengeNumber(stat.score)} LBS" : "0 LBS",
      );
    case "body-fat":
      final series = _measurementSeries(record, "bodyfat", challenge.startDate, challenge.endDate);
      if (series.length >= 2) {
        final start = series.first;
        final end = series.reduce((a, b) => a < b ? a : b);
        final lost = ((start - end) * 10).round() / 10;
        return ChallengeProgressSpan(
          startLabel: "${formatChallengeNumber(start)}%",
          finishLabel: "${formatChallengeNumber(end)}%",
          summary: lost > 0 ? "Lost ${formatChallengeNumber(lost)}% body fat" : "Lost 0% body fat",
          headline: lost > 0 ? "−${formatChallengeNumber(lost)}%" : "0%",
        );
      }
      return ChallengeProgressSpan(startLabel: "Start", finishLabel: "Finish", summary: stat.display, headline: stat.display);
    case "progressive-overload":
      final exercise = stat.exerciseName ?? "Lift";
      final start = stat.startWeight;
      final end = stat.currentWeight;
      return ChallengeProgressSpan(
        startLabel: start != null ? _lbs(start) : exercise,
        finishLabel: end != null ? _lbs(end) : stat.display,
        summary: stat.delta != null ? "+${_lbs(stat.delta!)}" : stat.display,
        headline: stat.delta != null ? "+${formatChallengeNumber(stat.delta!)} LBS" : "+0 LBS",
        exerciseName: exercise,
      );
    case "pr":
      final start = stat.startWeight ?? _firstLoggedValue(record, challenge.id);
      final end = stat.currentWeight ?? stat.score;
      final exercise = challengeLockedExercise(challenge) ?? stat.exerciseName;
      return ChallengeProgressSpan(
        startLabel: start != null && start > 0 ? _lbs(start) : "Starting best",
        finishLabel: end > 0 ? _lbs(end) : "New PR",
        summary: exercise == null || exercise.isEmpty ? "New PR ${_lbs(end)}" : "$exercise · New PR ${_lbs(end)}",
        headline: end > 0 ? "${formatChallengeNumber(end)} LBS" : "0 LBS",
        exerciseName: exercise,
      );
    case "attendance":
      return ChallengeProgressSpan(
        startLabel: "DAY 1",
        finishLabel: "DAY ${DateTime.parse(challenge.endDate).difference(DateTime.parse(challenge.startDate)).inDays + 1}",
        summary: "Completed ${formatChallengeNumber(stat.score)} workouts",
        headline: "${formatChallengeNumber(stat.score)} SESSIONS",
      );
    case "30-day":
    case "community":
      return ChallengeProgressSpan(
        startLabel: "DAY 1",
        finishLabel: "DAY ${DateTime.parse(challenge.endDate).difference(DateTime.parse(challenge.startDate)).inDays + 1}",
        summary: "Completed ${formatChallengeNumber(stat.score)}% consistency",
        headline: "${formatChallengeNumber(stat.score)}%",
      );
    default:
      return ChallengeProgressSpan(
        startLabel: "DAY 1",
        finishLabel: "FINISH",
        summary: stat.display,
        headline: stat.display.toUpperCase(),
      );
  }
}

double? _firstLoggedValue(ClientRecord? record, String challengeId) {
  final entries = record?.challengeProgress[challengeId] ?? const <ChallengeProgressEntry>[];
  if (entries.isEmpty) return null;
  return entries.first.currentWeight ?? entries.first.startWeight ?? entries.first.value;
}

/// Share tile kind for a competing client.
enum ChallengeShareKind { none, podium, progress, both }

/// Which share tiles a competing client may post.
///
/// #1–#3 may share the Top-3 podium and their personal Start → Finish tile.
/// #4 and below may share only the personal tile.
ChallengeShareKind challengeShareKind({required bool registered, required int? rank}) {
  if (!registered || rank == null) return ChallengeShareKind.none;
  if (rank >= 1 && rank <= 3) return ChallengeShareKind.both;
  return ChallengeShareKind.progress;
}

bool challengeShareOffersPodium(ChallengeShareKind kind) =>
    kind == ChallengeShareKind.podium || kind == ChallengeShareKind.both;

bool challengeShareOffersProgress(ChallengeShareKind kind) =>
    kind == ChallengeShareKind.progress || kind == ChallengeShareKind.both;

/// Challenges this client should be invited to right now.
List<Challenge> challengeInviteQueue({
  required List<Challenge> challenges,
  required String clientId,
  required String today,
  required Set<String> deniedIds,
  required Set<String> skippedIds,
  required Set<String> handledIds,
}) {
  if (occupyingChallenge(challenges, clientId, today) != null) return const [];
  return challenges
      .where(
        (c) =>
            !isClientRegistered(c, clientId) &&
            c.endDate.compareTo(today) >= 0 &&
            !deniedIds.contains(c.id) &&
            !skippedIds.contains(c.id) &&
            !handledIds.contains(c.id),
      )
      .toList();
}
