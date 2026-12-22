import "package:flutter/material.dart";

import "../../../core/motion/crisp_entrance.dart";
import "../../../core/motion/fluid_sheet.dart";
import "../../../core/motion/tactile_press.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/challenge_utils.dart";
import "../../../core/widgets/avatar.dart";
import "../../../data/models/challenge.dart";
import "../log_progress/session_share_card.dart" show shareToSocialsLabel, shareWidgetPng;
import "challenge_invite_card.dart" show challengeInviteGoldHint;

/// Share is offered only to the signed-in client in 1st, 2nd, or 3rd
/// when the tile is the podium leaderboard.
bool leaderboardShareVisible(int? signedInRank) =>
    signedInRank != null && signedInRank >= 1 && signedInRank <= 3;

/// Social podium cards show only the top 3.
List<T> leaderboardShareTop3<T>(List<T> ranked) => ranked.take(3).toList();

class ChallengeLeaderboardView extends StatelessWidget {
  const ChallengeLeaderboardView({
    super.key,
    required this.challenge,
    required this.rows,
    required this.signedInClientId,
    this.progressSpan,
    this.registered = false,
    this.revealAllStats = false,
    this.challengeCompleted = false,
    this.emptyText,
  });

  final Challenge challenge;
  final List<ChallengeLeaderboardRow> rows;
  final String signedInClientId;
  final ChallengeProgressSpan? progressSpan;
  final bool registered;
  final bool revealAllStats;
  final bool challengeCompleted;
  final String? emptyText;

  int? get _myRank {
    for (final row in rows) {
      if (row.clientId == signedInClientId) return row.rank;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(emptyText ?? "Be the first to join!", style: TextStyle(color: AppColors.mute, fontSize: 13)),
      );
    }
    final shareKind = challengeShareKind(registered: registered, rank: _myRank);
    final myName = rows.where((r) => r.clientId == signedInClientId).map((r) => r.name).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < rows.length; i++)
          CrispEntrance(
            index: i,
            child: ChallengeLeaderboardRowTile(
              row: rows[i],
              isMe: rows[i].clientId == signedInClientId,
              revealAllStats: revealAllStats,
              onInspectSelf: rows[i].clientId == signedInClientId &&
                      !revealAllStats &&
                      !leaderboardShowsStats(rows[i].rank)
                  ? () => _openSelfInspect(context, rows[i])
                  : null,
            ),
          ),
        if (shareKind != ChallengeShareKind.none &&
            leaderboardShowsStats(_myRank ?? 99) &&
            (challengeShareOffersPodium(shareKind) || progressSpan != null)) ...[
          const SizedBox(height: 8),
          ChallengeShareBar(
            challenge: challenge,
            kind: shareKind,
            rows: rows,
            progressSpan: progressSpan,
            clientName: myName,
          ),
        ],
      ],
    );
  }

  Future<void> _openSelfInspect(BuildContext context, ChallengeLeaderboardRow row) {
    return showFluidSheet<void>(
      context: context,
      builder: (ctx) => ChallengeSelfInspectSheet(
        challenge: challenge,
        row: row,
        span: progressSpan,
        completed: challengeCompleted,
        registered: registered,
      ),
    );
  }
}

class ChallengeLeaderboardRow {
  const ChallengeLeaderboardRow({
    required this.clientId,
    required this.name,
    required this.rank,
    required this.score,
    this.photo,
    this.statLabel,
    this.isWinner = false,
    this.isNewPr = false,
  });

  final String clientId;
  final String name;
  final int rank;
  final double score;
  final String? photo;
  final String? statLabel;
  final bool isWinner;
  final bool isNewPr;

  bool get showsStats => leaderboardShowsStats(rank);
}

class ChallengeLeaderboardRowTile extends StatelessWidget {
  const ChallengeLeaderboardRowTile({
    super.key,
    required this.row,
    required this.isMe,
    this.revealAllStats = false,
    this.onInspectSelf,
  });

  final ChallengeLeaderboardRow row;
  final bool isMe;
  final bool revealAllStats;
  final VoidCallback? onInspectSelf;

  bool get _showsStats => revealAllStats || row.showsStats;

  @override
  Widget build(BuildContext context) {
    final first = row.rank == 1;
    final inspectable = onInspectSelf != null;
    final card = Container(
      key: Key("leaderboard-row-${row.rank}"),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: isMe ? Colors.white.withValues(alpha: 0.35) : AppColors.line),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 36,
            child: Text(
              "#${row.rank}",
              key: Key("leaderboard-rank-${row.rank}"),
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 16,
                color: first ? challengeInviteGoldHint : AppColors.txt,
              ),
            ),
          ),
          Avatar(src: row.photo, name: row.name, size: 32),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isMe ? "${row.name} (you)" : row.name,
                  key: Key("leaderboard-name-${row.rank}"),
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.txt),
                ),
                if (inspectable)
                  Text(
                    "Tap to view",
                    key: const Key("leaderboard-self-inspect-hint"),
                    style: TextStyle(fontSize: 11, color: AppColors.mute, fontWeight: FontWeight.w600),
                  ),
              ],
            ),
          ),
          if (row.isWinner) const Padding(padding: EdgeInsets.only(right: 8), child: Text("🏆")),
          if (_showsStats)
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    row.statLabel ?? formatChallengeNumber(row.score),
                    key: Key("leaderboard-stat-${row.rank}"),
                    textAlign: TextAlign.right,
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppColors.txt),
                  ),
                  if (row.isNewPr)
                    Text(
                      "✦ NEW PR",
                      key: Key("leaderboard-new-pr-${row.rank}"),
                      style: TextStyle(color: challengeInviteGoldHint, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.6),
                    ),
                ],
              ),
            ),
          if (inspectable)
            Icon(Icons.chevron_right, key: const Key("leaderboard-self-inspect-chevron"), color: AppColors.mute, size: 20),
        ],
      ),
    );
    if (!inspectable) return card;
    return TactilePress.card(
      child: GestureDetector(
        key: const Key("leaderboard-self-inspect"),
        onTap: onInspectSelf,
        child: card,
      ),
    );
  }
}

/// Private stats sheet for the signed-in client ranked #6 or below.
class ChallengeSelfInspectSheet extends StatelessWidget {
  const ChallengeSelfInspectSheet({
    super.key,
    required this.challenge,
    required this.row,
    required this.completed,
    required this.registered,
    this.span,
  });

  final Challenge challenge;
  final ChallengeLeaderboardRow row;
  final ChallengeProgressSpan? span;
  final bool completed;
  final bool registered;

  @override
  Widget build(BuildContext context) {
    final shareKind = challengeShareKind(registered: registered, rank: row.rank);
    return Padding(
      key: const Key("leaderboard-self-inspect-sheet"),
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text("#${row.rank}  ·  ${row.name}", style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 12),
          _InspectLine(label: "Started", value: span?.startLabel ?? "—"),
          _InspectLine(label: "Now", value: span?.finishLabel ?? (row.statLabel ?? "—")),
          _InspectLine(label: "Progress", value: span?.summary ?? (row.statLabel ?? "—")),
          if (completed && shareKind != ChallengeShareKind.none && span != null) ...[
            const SizedBox(height: 12),
            ChallengeShareBar(
              challenge: challenge,
              kind: shareKind,
              rows: [row],
              progressSpan: span,
              clientName: row.name,
            ),
          ],
        ],
      ),
    );
  }
}

class _InspectLine extends StatelessWidget {
  const _InspectLine({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          SizedBox(width: 72, child: Text(label, style: TextStyle(color: AppColors.mute, fontSize: 12, fontWeight: FontWeight.w700))),
          Expanded(child: Text(value, key: Key("inspect-$label"), style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w700))),
        ],
      ),
    );
  }
}

class ChallengeShareBar extends StatefulWidget {
  const ChallengeShareBar({
    super.key,
    required this.challenge,
    required this.kind,
    required this.rows,
    this.progressSpan,
    this.clientName,
  });

  final Challenge challenge;
  final ChallengeShareKind kind;
  final List<ChallengeLeaderboardRow> rows;
  final ChallengeProgressSpan? progressSpan;
  final String? clientName;

  @override
  State<ChallengeShareBar> createState() => _ChallengeShareBarState();
}

class _ChallengeShareBarState extends State<ChallengeShareBar> {
  final _boundary = GlobalKey();
  late ChallengeShareKind _selected;

  bool get _offersPodium => challengeShareOffersPodium(widget.kind);
  bool get _offersProgress =>
      challengeShareOffersProgress(widget.kind) && widget.progressSpan != null;

  @override
  void initState() {
    super.initState();
    _selected = _offersPodium ? ChallengeShareKind.podium : ChallengeShareKind.progress;
  }

  Future<void> _share() async {
    await shareWidgetPng(
      boundaryKey: _boundary,
      origin: context,
      filename: _selected == ChallengeShareKind.podium
          ? "one-fitness-challenge-leaderboard.png"
          : "one-fitness-challenge-progress.png",
    );
  }

  @override
  Widget build(BuildContext context) {
    final podium = _selected == ChallengeShareKind.podium && _offersPodium;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_offersPodium && _offersProgress) ...[
          Row(
            children: [
              Expanded(
                child: _ShareChoice(
                  key: const Key("share-option-podium"),
                  label: "Top 3 Leaderboard",
                  selected: podium,
                  onTap: () => setState(() => _selected = ChallengeShareKind.podium),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _ShareChoice(
                  key: const Key("share-option-progress"),
                  label: "My Start → Finish",
                  selected: !podium,
                  onTap: () => setState(() => _selected = ChallengeShareKind.progress),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        Center(
          child: RepaintBoundary(
            key: _boundary,
            child: podium
                ? ChallengeLeaderboardShareCard(
                    challenge: widget.challenge,
                    rows: leaderboardShareTop3(widget.rows),
                  )
                : ChallengeProgressShareCard(
                    challenge: widget.challenge,
                    span: widget.progressSpan!,
                    clientName: widget.clientName ?? "",
                  ),
          ),
        ),
        const SizedBox(height: 10),
        TactilePress.button(
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: Key(podium ? "leaderboard-share-button" : "progress-share-button"),
              onPressed: _share,
              icon: const Icon(Icons.share, size: 18),
              label: Text(podium ? shareToSocialsLabel : "Share my progress"),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white, width: 1.5),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ShareChoice extends StatelessWidget {
  const _ShareChoice({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TactilePress.button(
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          foregroundColor: selected ? Colors.black : Colors.white,
          backgroundColor: selected ? Colors.white : Colors.transparent,
          side: BorderSide(color: selected ? Colors.white : Colors.white.withValues(alpha: 0.28)),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
        ),
        child: Text(label, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
      ),
    );
  }
}

/// Black-and-white podium card. Always built from the top 3 only.
class ChallengeLeaderboardShareCard extends StatelessWidget {
  const ChallengeLeaderboardShareCard({super.key, required this.challenge, required this.rows});

  final Challenge challenge;
  final List<ChallengeLeaderboardRow> rows;

  @override
  Widget build(BuildContext context) {
    final top3 = leaderboardShareTop3(rows);
    return Container(
      key: const Key("leaderboard-share-card"),
      width: 320,
      padding: const EdgeInsets.all(20),
      color: Colors.black,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            "ONE FITNESS",
            style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.4),
          ),
          const SizedBox(height: 2),
          Text("@onefitness.workout", style: TextStyle(color: challengeInviteGoldHint, fontSize: 11, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Text(
            challenge.name,
            style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text("Leaderboard", style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 12)),
          const SizedBox(height: 16),
          for (final row in top3)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                key: Key("share-card-rank-${row.rank}"),
                children: [
                  SizedBox(
                    width: 32,
                    child: Text(
                      "#${row.rank}",
                      style: TextStyle(
                        color: row.rank == 1 ? challengeInviteGoldHint : Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(row.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                  ),
                  Text(
                    row.statLabel ?? formatChallengeNumber(row.score),
                    key: Key("share-card-stat-${row.rank}"),
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Option 2 Bold Editorial Poster — personal Start → Finish share tile.
class ChallengeProgressShareCard extends StatelessWidget {
  const ChallengeProgressShareCard({
    super.key,
    required this.challenge,
    required this.span,
    required this.clientName,
  });

  final Challenge challenge;
  final ChallengeProgressSpan span;
  final String clientName;

  @override
  Widget build(BuildContext context) {
    final exercise = span.exerciseName ?? challengeLockedExercise(challenge);
    return Container(
      key: const Key("progress-share-card"),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
      color: Colors.black,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text("✦ ", style: TextStyle(color: challengeInviteGoldHint, fontSize: 11, fontWeight: FontWeight.w800)),
                const Text(
                  "CHALLENGE COMPLETE",
                  key: Key("progress-share-complete-pill"),
                  style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.1),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            challenge.name,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
          ),
          if (exercise != null && exercise.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(exercise, style: TextStyle(color: Colors.white.withValues(alpha: 0.72), fontSize: 13, fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 18),
          Text(
            span.posterHeadline,
            key: const Key("progress-share-summary"),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 42, fontWeight: FontWeight.w900, height: 1, letterSpacing: -0.5),
          ),
          const SizedBox(height: 6),
          Text("✦", style: TextStyle(color: challengeInviteGoldHint, fontSize: 12, fontWeight: FontWeight.w800)),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  "START: ${span.startLabel}",
                  key: const Key("progress-share-start"),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
                ),
              ),
              Expanded(
                child: Container(height: 1, color: Colors.white.withValues(alpha: 0.28)),
              ),
              Expanded(
                child: Text(
                  "FINISH: ${span.finishLabel}",
                  key: const Key("progress-share-finish"),
                  textAlign: TextAlign.right,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (clientName.isNotEmpty)
            Text(clientName, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700)),
          Text(
            "${challenge.startDate} → ${challenge.endDate}",
            style: TextStyle(color: Colors.white.withValues(alpha: 0.62), fontSize: 11),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Image.asset("assets/images/logo.png", width: 18, height: 18),
              const SizedBox(width: 8),
              const Flexible(
                child: Text(
                  "ONE FITNESS · @onefitness.workout",
                  key: Key("progress-share-footer"),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.6),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
