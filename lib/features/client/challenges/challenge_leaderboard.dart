import "package:flutter/material.dart";

import "../../../core/motion/crisp_entrance.dart";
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
    this.emptyText,
  });

  final Challenge challenge;
  final List<ChallengeLeaderboardRow> rows;
  final String signedInClientId;
  final ChallengeProgressSpan? progressSpan;
  final bool registered;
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
            ),
          ),
        if (shareKind != ChallengeShareKind.none &&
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
  });

  final String clientId;
  final String name;
  final int rank;
  final double score;
  final String? photo;
  final String? statLabel;
  final bool isWinner;

  bool get showsStats => leaderboardShowsStats(rank);
}

class ChallengeLeaderboardRowTile extends StatelessWidget {
  const ChallengeLeaderboardRowTile({super.key, required this.row, required this.isMe});

  final ChallengeLeaderboardRow row;
  final bool isMe;

  @override
  Widget build(BuildContext context) {
    final first = row.rank == 1;
    return Container(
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
            child: Text(
              isMe ? "${row.name} (you)" : row.name,
              key: Key("leaderboard-name-${row.rank}"),
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.txt),
            ),
          ),
          if (row.isWinner) const Padding(padding: EdgeInsets.only(right: 8), child: Text("🏆")),
          if (row.showsStats)
            Flexible(
              child: Text(
                row.statLabel ?? formatChallengeNumber(row.score),
                key: Key("leaderboard-stat-${row.rank}"),
                textAlign: TextAlign.right,
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppColors.txt),
              ),
            ),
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

/// Personal Start → Finish tile for competitors ranked 4th or below.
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
    return Container(
      key: const Key("progress-share-card"),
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
          const SizedBox(height: 10),
          Text(challenge.name, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
          if (clientName.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(clientName, style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontSize: 13)),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(child: _SpanBlock(label: "START", value: span.startLabel)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text("→", style: TextStyle(color: challengeInviteGoldHint, fontSize: 20, fontWeight: FontWeight.w800)),
              ),
              Expanded(child: _SpanBlock(label: "FINISH", value: span.finishLabel)),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            span.summary,
            key: const Key("progress-share-summary"),
            style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

class _SpanBlock extends StatelessWidget {
  const _SpanBlock({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF161617),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(color: AppColors.mute, fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
          const SizedBox(height: 4),
          Text(value, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
        ],
      ),
    );
  }
}
