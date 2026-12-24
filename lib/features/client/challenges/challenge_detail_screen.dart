import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/challenge_utils.dart";
import "../../../core/utils/notification_triggers.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/challenge.dart";
import "../../../data/providers/client_providers.dart";
import "challenge_invite_host.dart" show showOneActiveChallengeWarning;
import "challenge_leaderboard.dart";
import "pr_join_gate.dart";

/// Mirrors ClientChallengeDetail.jsx — description/prize, a manual-progress
/// logger for templates that need one, my score, and the leaderboard.
class ChallengeDetailScreen extends ConsumerStatefulWidget {
  const ChallengeDetailScreen({super.key, required this.challenge, required this.onBack});

  final Challenge challenge;
  final VoidCallback onBack;

  @override
  ConsumerState<ChallengeDetailScreen> createState() => _ChallengeDetailScreenState();
}

class _ChallengeDetailScreenState extends ConsumerState<ChallengeDetailScreen> {
  final _progressController = TextEditingController();
  final _exerciseController = TextEditingController();
  final _startController = TextEditingController();
  final _currentController = TextEditingController();

  /// The standings, fetched from the server — a client may only read their
  /// own record, so everyone else's score has to be worked out there. Null
  /// while loading, so the board doesn't flash "no one has joined" first.
  List<LeaderboardEntry>? _board;
  bool _boardFailed = false;

  @override
  void initState() {
    super.initState();
    _loadBoard();
  }

  Future<void> _loadBoard() async {
    try {
      final entries = await SupabaseService.loadChallengeLeaderboard(
        widget.challenge.id,
        viewerId: ref.read(clientInfoProvider).id,
      );
      if (!mounted) return;
      setState(() {
        _board = entries;
        _boardFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _boardFailed = true);
    }
  }

  @override
  void dispose() {
    _progressController.dispose();
    _exerciseController.dispose();
    _startController.dispose();
    _currentController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final challenge = widget.challenge;
    final info = ref.watch(clientInfoProvider);
    final client = ref.watch(clientRecordProvider);
    final bookings = ref.watch(clientBookingsProvider);
    final tpl = challengeDisplay(challenge, ref.watch(challengeTemplatesProvider));

    final myStat = challengeLeaderboardStat(info.id, challenge, client, bookings);
    final myScore = myStat.score;
    final registered = isClientRegistered(challenge, info.id);
    final now = isoToday();
    final occupying = occupyingChallenge(ref.watch(challengesProvider), info.id, now);
    final blockedByOther = occupying != null && occupying.id != challenge.id;
    final canJoin = !registered && canJoinChallenge(challenge, now);
    final isEnded = challenge.endDate.compareTo(now) < 0;
    final needsManualLog = needsClientLoggedScore(challenge);

    // The server's standings when they arrive. The old board was "me, plus
    // challenge.otherLeaderboard" — a field nothing but sample data ever
    // filled — so a real challenge always showed one person, and showed them
    // even when they hadn't joined: a leaderboard of one, ranked #1, under a
    // heading saying 0 participants.
    //
    // While it loads, fall back to the client's own score if they're in the
    // challenge, so their number is there immediately rather than appearing
    // a beat later.
    final board = redactLeaderboardPayload(
      [
        ...(_board ??
            (registered
                ? [LeaderboardEntry(clientId: info.id, name: info.name, score: myScore, photo: info.photo)]
                : const <LeaderboardEntry>[])),
      ],
      viewerId: info.id,
    );
    var rank = 1;
    final ranked = <(LeaderboardEntry, int)>[];
    for (var i = 0; i < board.length; i++) {
      if (board[i].rank != null) {
        rank = board[i].rank!;
      } else if (i > 0 && board[i].score < board[i - 1].score) {
        rank = i + 1;
      }
      ranked.add((board[i], rank));
    }
    final rows = [
      for (final entry in ranked)
        ChallengeLeaderboardRow(
          clientId: entry.$1.clientId,
          name: entry.$1.name,
          rank: entry.$2,
          score: entry.$1.clientId == info.id ? myStat.score : entry.$1.score,
          photo: entry.$1.photo ?? (entry.$1.clientId == info.id ? info.photo : null),
          statLabel: entry.$1.clientId == info.id
              ? myStat.display
              : (leaderboardShowsStats(entry.$2) ? formatLeaderboardEntry(challenge, entry.$1) : null),
          isWinner: challenge.winnerClientId == entry.$1.clientId,
          isNewPr: entry.$1.clientId == info.id ? myStat.isNewPr : entry.$1.isNewPr,
        ),
    ];
    void logEntry() async {
      final key = scoringKey(challenge);
      final lift = key == "progressive-overload" || key == "pr";
      final start = double.tryParse(_startController.text);
      final current = double.tryParse(_currentController.text);
      final v = lift
          ? (key == "progressive-overload"
              ? ((current ?? 0) - (start ?? 0))
              : (current ?? double.tryParse(_progressController.text)))
          : double.tryParse(_progressController.text);
      if (v == null || v < 0) return;
      if (lift && (current == null || current <= 0)) return;
      final prev = client.challengeProgress[challenge.id] ?? const [];
      final nextMap = {
        ...client.challengeProgress,
        challenge.id: [
          ...prev,
          ChallengeProgressEntry(
            value: v,
            loggedAt: stamp(),
            exercise: scoringKey(challenge) == "pr"
                ? (prTargetExercise(challenge, client) ?? (_exerciseController.text.trim().isEmpty ? null : _exerciseController.text.trim()))
                : (_exerciseController.text.trim().isEmpty ? null : _exerciseController.text.trim()),
            startWeight: start,
            currentWeight: current,
          ),
        ],
      };
      try {
        await SupabaseService.updateClientChallengeProgress(info.id, nextMap);
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't log that — check your connection and try again.")));
        }
        return;
      }
      ref.read(clientRecordProvider.notifier).update((r) => r.copyWith(challengeProgress: nextMap));
      _progressController.clear();
      _exerciseController.clear();
      _startController.clear();
      _currentController.clear();
      // The logged number is this client's score, so their place on the
      // board may have just changed.
      _loadBoard();
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BackBar(onBack: widget.onBack, title: "All challenges"),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tpl.emoji, style: const TextStyle(fontSize: 36)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(challenge.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        "${tpl.typeLabel} · ${challenge.startDate} → ${challenge.endDate}",
                        style: TextStyle(fontSize: 12, color: AppColors.mute),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (challenge.prize != null)
            AppCard(
              borderColor: AppColors.goldDim,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text("\u{1F381} PRIZE", style: TextStyle(fontSize: 12, color: AppColors.gold, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(challenge.prize!, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          if (challenge.description != null)
            AppCard(child: Text(challenge.description!, style: TextStyle(fontSize: 13, color: AppColors.txt, height: 1.5))),
          if (canJoin && blockedByOther)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: HintBox(text: kOneActiveChallengeMessage),
            ),
          if (canJoin)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: BtnGold(
                onPressed: () async {
                  if (blockedByOther) {
                    showOneActiveChallengeWarning(context);
                    return;
                  }
                  final prChoice = await confirmPrJoin(context, challenge);
                  if (prChoice == null) return;
                  if (prChoice.exercise.isNotEmpty) {
                    final nextTargets = {...client.challengeTargets, challenge.id: prChoice.exercise};
                    try {
                      await SupabaseService.updateClientChallengeTargets(info.id, nextTargets);
                    } catch (_) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't save your lift — check your connection and try again.")));
                      }
                      return;
                    }
                    ref.read(clientRecordProvider.notifier).update((r) => r.copyWith(challengeTargets: nextTargets));
                  }
                  try {
                    await SupabaseService.joinChallenge(challenge.id);
                  } catch (e) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't join — check your connection and try again.")));
                    }
                    return;
                  }
                  ref.read(challengesProvider.notifier).join(challenge.id, info.id);
                  notifyClientAndCoach(
                    clientId: info.id,
                    coachId: challenge.trainerId,
                    clientTitle: "You're in",
                    clientBody: "You joined ${challenge.name}.",
                    coachTitle: "Challenge joined",
                    coachBody: "${info.name} joined ${challenge.name}.",
                  );
                  // Joining is what entitles them to see the standings, so
                  // fetch them now rather than leaving the board empty until
                  // the screen is reopened.
                  _loadBoard();
                },
                full: true,
                child: const Text("Join Challenge"),
              ),
            ),
          if (registered && !isEnded && needsManualLog)
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "LOG MY ${challenge.metric.toUpperCase()}",
                    style: TextStyle(fontSize: 11, color: AppColors.gold, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  if (scoringKey(challenge) == "progressive-overload" || scoringKey(challenge) == "pr") ...[
                    if (scoringKey(challenge) == "pr" && prTargetExercise(challenge, client) != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          "Locked lift: ${prTargetExercise(challenge, client)}",
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.txt),
                        ),
                      )
                    else ...[
                      AppField(controller: _exerciseController, placeholder: "Exercise name", textInputAction: TextInputAction.next),
                      const SizedBox(height: 8),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: AppField(
                            controller: _startController,
                            placeholder: "Start lbs",
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            textInputAction: TextInputAction.next,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: AppField(
                            controller: _currentController,
                            placeholder: scoringKey(challenge) == "pr" ? "PR lbs" : "Now lbs",
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            textInputAction: TextInputAction.go,
                            onSubmitted: (_) => logEntry(),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SizedBox(width: double.infinity, height: 42, child: BtnGold(onPressed: logEntry, child: const Text("Log"))),
                  ] else
                    Row(
                      children: [
                        Expanded(
                          child: AppField(
                            controller: _progressController,
                            placeholder: "Enter ${challenge.metric}…",
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            textInputAction: TextInputAction.go,
                            onSubmitted: (_) => logEntry(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          height: 42,
                          child: BtnGold(onPressed: logEntry, child: const Text("Log")),
                        ),
                      ],
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: RichText(
                      text: TextSpan(
                        style: TextStyle(fontSize: 12, color: AppColors.mute),
                        children: [
                          const TextSpan(text: "My best: "),
                          TextSpan(text: _fmtNum(myScore), style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w700)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (registered)
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "MY SCORE",
                    style: TextStyle(fontSize: 11, color: AppColors.mute, fontWeight: FontWeight.w700, letterSpacing: 1),
                  ),
                  const SizedBox(height: 4),
                  Text(myStat.display, style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: AppColors.txt)),
                  Text(challenge.metric, style: TextStyle(fontSize: 12, color: AppColors.mute)),
                ],
              ),
            ),
          SectionLabel(
            "Leaderboard (${challenge.participantIds.length} participant${challenge.participantIds.length == 1 ? "" : "s"})",
          ),
          if (rows.isEmpty)
            // Four different reasons for an empty board, and "Be the first to
            // join!" was shown for all of them — including to someone looking
            // at a challenge eleven people had already joined.
            HintBox(
              text: _boardFailed
                  ? "Couldn't load the standings just now. Pull back and open the challenge again."
                  : _board == null
                      ? "Loading the standings…"
                      : challenge.participantIds.isEmpty
                          ? "Be the first to join!"
                          : "Join this challenge to see how you compare.",
            )
          else
            ChallengeLeaderboardView(
              challenge: challenge,
              rows: rows,
              signedInClientId: info.id,
              registered: registered,
              challengeCompleted: isEnded,
              progressSpan: registered
                  ? challengeProgressSpan(info.id, challenge, client, bookings)
                  : null,
            ),
        ],
      ),
    );
  }
}

String _fmtNum(double n) => n % 1 == 0 ? n.toInt().toString() : n.toString();
