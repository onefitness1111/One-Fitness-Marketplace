import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/navigation/local_back_stack.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/challenge_utils.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/challenge.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/trainer_providers.dart";

/// Mirrors CoachChallengesPage.jsx + CreateChallengeForm + CoachChallengeDetail.jsx
/// — the coach side of the client-facing Challenges feature: create/manage
/// challenges, pick winners (when winnerMode is coach-judged), award badges,
/// and view the full roster leaderboard for one.
class CoachChallengesScreen extends ConsumerStatefulWidget {
  const CoachChallengesScreen({super.key});

  @override
  ConsumerState<CoachChallengesScreen> createState() => _CoachChallengesScreenState();
}

class _CoachChallengesScreenState extends ConsumerState<CoachChallengesScreen> {
  String? _viewId;
  MorphOrigin? _origin;
  bool _creating = false;

  void _close() => setState(() => _viewId = null);

  void _open(BuildContext card, String id) {
    setState(() {
      _origin = MorphOrigin.capture(card, radius: AppCard.radius);
      _viewId = id;
    });
  }

  @override
  Widget build(BuildContext context) {
    final trainerAuth = ref.watch(trainerAuthProvider);
    // The owner sees every challenge. A coach sees the gym-wide ones and
    // their own — not another coach's client-scoped ones.
    final challenges = ref.watch(challengesProvider).where((c) => trainerAuth == "owner" || c.trainerId == null || c.trainerId == trainerAuth).toList();

    if (_creating) {
      return LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _creating = false),
        child: _CreateChallengeForm(
          onCancel: () => setState(() => _creating = false),
          onSave: (c) async {
            try {
              await SupabaseService.insertChallenge(c, createdBy: trainerAuth ?? "");
            } catch (e) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text("Couldn't create — check your connection and try again.")),
                );
              }
              return;
            }
            ref.read(challengesProvider.notifier).add(c);
            setState(() => _creating = false);
          },
        ),
      );
    }

    Widget? detail;
    if (_viewId != null) {
      final matches = challenges.where((c) => c.id == _viewId);
      if (matches.isNotEmpty) {
        detail = LocalBackScope(
          isOpen: true,
          onBack: _close,
          child: _CoachChallengeDetail(
            challengeId: _viewId!,
            onBack: _close,
          ),
        );
      }
    }

    final now = isoToday();
    final sorted = [...challenges]..sort((a, b) => b.startDate.compareTo(a.startDate));
    final active = sorted.where((c) => c.startDate.compareTo(now) <= 0 && c.endDate.compareTo(now) >= 0).toList();
    final upcoming = sorted.where((c) => c.startDate.compareTo(now) > 0).toList();
    final ended = sorted.where((c) => c.endDate.compareTo(now) < 0).toList();

    final list = SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const SectionLabel("Challenges"),
              TextButton.icon(
                onPressed: () => setState(() => _creating = true),
                icon: Icon(LucideIcons.plus, size: 14, color: AppColors.gold),
                label: Text(
                  "Create",
                  style: TextStyle(color: AppColors.gold, fontWeight: FontWeight.w700, fontSize: 12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (challenges.isEmpty)
            const HintBox(text: "No challenges yet. Create one to engage your clients."),
          _ChallengeSection(title: "Active", items: active, onTap: _open),
          _ChallengeSection(title: "Upcoming", items: upcoming, onTap: _open),
          _ChallengeSection(title: "Ended", items: ended, onTap: _open),
        ],
      ),
    );
    return FluidDetailSwitch(
      origin: _origin,
      detail: detail == null ? null : CrispEntrance(child: detail),
      child: list,
    );
  }
}

class _ChallengeSection extends StatelessWidget {
  const _ChallengeSection({required this.title, required this.items, required this.onTap});
  final String title;
  final List<Challenge> items;
  final void Function(BuildContext card, String id) onTap;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionLabel(title),
          const SizedBox(height: 6),
          ...items.map(
            (c) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _ChallengeRow(challenge: c, onTap: (card) => onTap(card, c.id)),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChallengeRow extends ConsumerWidget {
  const _ChallengeRow({required this.challenge, required this.onTap});
  final Challenge challenge;
  final void Function(BuildContext card) onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tpl = challengeDisplay(challenge, ref.watch(challengeTemplatesProvider));
    final end = DateTime.parse("${challenge.endDate}T00:00:00");
    final daysLeft = (end.difference(DateTime.now()).inMilliseconds / 86400000).ceil();
    return AppCard(
      onTapFrom: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tpl.emoji, style: const TextStyle(fontSize: 28)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(challenge.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 2),
                RollingNumber.formatted(
                  "${tpl.typeLabel} · ${challenge.participantIds.length} registered",
                  style: TextStyle(fontSize: 11, color: AppColors.mute),
                ),
                Text(
                  "${challenge.startDate} → ${challenge.endDate}${daysLeft > 0 ? " · ${daysLeft}d left" : " · Ended"}",
                  style: TextStyle(fontSize: 11, color: AppColors.mute),
                ),
                if (challenge.prize != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      "\u{1F381} ${challenge.prize}",
                      style: TextStyle(fontSize: 11, color: AppColors.gold),
                    ),
                  ),
              ],
            ),
          ),
          Icon(LucideIcons.chevronRight, size: 15, color: AppColors.mute),
        ],
      ),
    );
  }
}

/// Mirrors CoachChallengeDetail.jsx — info card, coach-picks-winner section
/// (only when applicable), award-badges action, ranked leaderboard, delete.
class _CoachChallengeDetail extends ConsumerStatefulWidget {
  const _CoachChallengeDetail({required this.challengeId, required this.onBack});
  final String challengeId;
  final VoidCallback onBack;

  @override
  ConsumerState<_CoachChallengeDetail> createState() => _CoachChallengeDetailState();
}

class _CoachChallengeDetailState extends ConsumerState<_CoachChallengeDetail> {
  bool _awarding = false;

  Future<void> _pickWinner(String clientId) async {
    try {
      await SupabaseService.updateChallengeRow(widget.challengeId, winnerClientId: clientId);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't save — check your connection and try again.")),
        );
      }
      return;
    }
    ref.read(challengesProvider.notifier).update(widget.challengeId, (c) => c.copyWith(winnerClientId: clientId));
    await _grantRewardPoints(clientId);
  }

  /// Rewards points promised on the challenge go through the ledger the
  /// moment a winner is set. Best-effort: a failure here is reported, not
  /// allowed to undo the winner.
  Future<void> _grantRewardPoints(String clientId) async {
    final challenge = ref.read(challengesProvider).where((c) => c.id == widget.challengeId).firstOrNull;
    final pts = challenge?.rewardPoints;
    if (challenge == null || pts == null || pts <= 0) return;
    try {
      await SupabaseService.grantPoints(clientId, pts, "Won challenge: ${challenge.name}");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("$pts rewards point${pts == 1 ? '' : 's'} granted to the winner.")));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Winner saved, but the points couldn't be granted: ${e.toString().replaceFirst("Exception: ", "")}")),
        );
      }
    }
  }

  Future<void> _awardBadges(Challenge challenge, List<RankedParticipant> ranked) async {
    final winnerId = challenge.winnerMode == "auto"
        ? (ranked.isNotEmpty ? ranked.first.clientId : null)
        : challenge.winnerClientId;
    if (winnerId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Pick a winner first. Then this awards the Champion badge.")),
      );
      return;
    }
    setState(() => _awarding = true);
    String? problem;
    try {
      final result = await SupabaseService.awardMeritBadge(winnerId, "champion", sourceRefId: challenge.id);
      if (result["ok"] == false) {
        problem = result["reason"]?.toString() ?? "The winner did not earn Champion.";
      }
    } catch (e) {
      problem = e.toString().replaceFirst("Exception: ", "");
    }
    for (final cid in challenge.participantIds) {
      await SupabaseService.awardAutomaticPoints(cid, "challenge_participation", challenge.id);
    }
    for (final row in ranked) {
      if (row.rank == 1) await SupabaseService.awardAutomaticPoints(row.clientId, "challenge_1st", challenge.id);
      if (row.rank == 2) await SupabaseService.awardAutomaticPoints(row.clientId, "challenge_2nd", challenge.id);
    }
    if (!mounted) return;
    setState(() => _awarding = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(problem == null ? "Champion badge awarded, and the reward points were checked." : "Points were checked, but Champion was not awarded: $problem"),
      ),
    );
  }

  Future<void> _confirmAndDelete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        content: const Text("Delete this challenge?"),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text("Cancel")),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text("Delete")),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await SupabaseService.deleteChallenge(widget.challengeId);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't delete — check your connection and try again.")),
        );
      }
      return;
    }
    ref.read(challengesProvider.notifier).remove(widget.challengeId);
    widget.onBack();
  }

  @override
  Widget build(BuildContext context) {
    final challenges = ref.watch(challengesProvider);
    final matches = challenges.where((c) => c.id == widget.challengeId);
    if (matches.isEmpty) return const SizedBox.shrink();
    final challenge = matches.first;

    final roster = ref.watch(trainerRosterProvider);
    final records = ref.watch(trainerClientRecordsProvider);
    final bookings = ref.watch(allBookingsProvider);

    final tpl = challengeDisplay(challenge, ref.watch(challengeTemplatesProvider));
    final now = isoToday();
    final isEnded = challenge.endDate.compareTo(now) < 0;
    final isActive = challenge.startDate.compareTo(now) <= 0 && !isEnded;
    final ranked = rankChallengeParticipants(challenge, roster, records, bookings);
    final showPickWinner = (isEnded || isActive) && challenge.winnerMode == "coach";
    final showPercent = scoreIsPercent(challenge);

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
              Text(tpl.emoji, style: const TextStyle(fontSize: 32)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(challenge.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                    Text(
                      "${tpl.typeLabel} · ${isEnded ? "Ended" : isActive ? "Active" : "Upcoming"}",
                      style: TextStyle(fontSize: 12, color: AppColors.mute),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _InfoLine(label: "Dates:", value: "${challenge.startDate} → ${challenge.endDate}"),
                _InfoLine(label: "Metric:", value: challenge.metric),
                _InfoLine(
                  label: "Winner:",
                  value: challenge.winnerMode == "auto" ? "Auto (highest score)" : "Coach picks",
                ),
                if (challenge.prize != null)
                  _InfoLine(label: "Prize:", value: challenge.prize!, labelColor: AppColors.gold),
                if (challenge.rewardPoints != null || challenge.rewardProductId != null)
                  _InfoLine(
                    label: "Reward:",
                    value: [
                      if (challenge.rewardPoints != null) "${challenge.rewardPoints} rewards point${challenge.rewardPoints == 1 ? '' : 's'}",
                      if (challenge.rewardProductId != null)
                        ref.watch(productsProvider).where((p) => p.id == challenge.rewardProductId).map((p) => p.name).firstOrNull ?? "a product",
                    ].join(" + "),
                    labelColor: AppColors.gold,
                  ),
                if (challenge.trainerId != null)
                  _InfoLine(
                    label: "For:",
                    value: "${ref.watch(trainersProvider).where((t) => t.id == challenge.trainerId).map((t) => t.displayTitle).firstOrNull ?? "a coach"}'s clients",
                  ),
                if (challenge.description != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      challenge.description!,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.mute,
                        fontStyle: FontStyle.italic,
                        height: 1.5,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (showPickWinner) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.card,
                border: Border.all(color: AppColors.goldDim),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "PICK WINNER",
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.gold),
                  ),
                  const SizedBox(height: 8),
                  if (ranked.isEmpty)
                    Text("No one registered yet.", style: TextStyle(fontSize: 12, color: AppColors.mute))
                  else
                    ...ranked.map((e) {
                      final isWinner = challenge.winnerClientId == e.clientId;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: TapHighlight(
                          onTap: () => _pickWinner(e.clientId),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                              color: isWinner ? AppColors.gold.withValues(alpha: 0.15) : Colors.transparent,
                              border: Border.all(color: isWinner ? AppColors.gold : AppColors.line),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              children: [
                                Icon(LucideIcons.trophy, size: 14, color: isWinner ? AppColors.gold : AppColors.mute),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(e.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                                ),
                                if (isWinner) const Tag(text: "Winner ✓", gold: true),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                ],
              ),
            ),
          ],
          if (isEnded) ...[
            const SizedBox(height: 14),
            BtnGold(
              full: true,
              onPressed: _awarding ? null : () => _awardBadges(challenge, ranked),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(LucideIcons.award, size: 15),
                  const SizedBox(width: 6),
                  Text(_awarding ? "Awarding…" : "Award badges to all participants"),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          SectionLabel("Leaderboard (${ranked.length} registered)"),
          const SizedBox(height: 6),
          if (ranked.isEmpty)
            const HintBox(text: "No clients registered yet.")
          else
            ...ranked.map(
              (e) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: AppCard(
                  child: Row(
                    children: [
                      SizedBox(
                        width: 30,
                        child: Text(
                          "#${e.rank}",
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                            color: e.rank <= 3 ? AppColors.gold : AppColors.mute,
                          ),
                        ),
                      ),
                      Avatar(
                              src: roster
                                  .where((c) => c.id == e.clientId)
                                  .map((c) => c.photo)
                                  .firstOrNull,
                              name: e.name,
                              size: 32,
                            ),
                      const SizedBox(width: 10),
                      Expanded(child: Text(e.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14))),
                      if (e.isWinner)
                        const Padding(padding: EdgeInsets.only(right: 8), child: Text("\u{1F3C6}", style: TextStyle(fontSize: 16))),
                      Text(
                        "${_fmtScore(e.score)}${showPercent ? "%" : ""}",
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: AppColors.txt),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.only(top: 14),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.line))),
            child: OutlinedButton(
              onPressed: _confirmAndDelete,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.errorText,
                side: BorderSide(color: AppColors.danger),
              ),
              child: const Text("Delete challenge"),
            ),
          ),
        ],
      ),
    );
  }
}

String _fmtScore(double score) => score % 1 == 0 ? score.toInt().toString() : score.toString();

class _InfoLine extends StatelessWidget {
  _InfoLine({required this.label, required this.value, this.labelColor});
  final String label;
  final String value;
  /// Null means ordinary body text. Can't default to
  /// AppColors.txt in the constructor any more — it's a getter now.
  final Color? labelColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: RichText(
        text: TextSpan(
          style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.6),
          children: [
            TextSpan(text: "$label ", style: TextStyle(color: labelColor ?? AppColors.txt, fontWeight: FontWeight.w700)),
            TextSpan(text: value),
          ],
        ),
      ),
    );
  }
}

/// Mirrors CreateChallengeForm — a two-step wizard: choose a template (all
/// 8, matching CHALLENGE_TEMPLATES exactly), then fill in its details.
class _CreateChallengeForm extends ConsumerStatefulWidget {
  const _CreateChallengeForm({required this.onCancel, required this.onSave});
  final VoidCallback onCancel;
  final ValueChanged<Challenge> onSave;

  @override
  ConsumerState<_CreateChallengeForm> createState() => _CreateChallengeFormState();
}

class _CreateChallengeFormState extends ConsumerState<_CreateChallengeForm> {
  String? _templateKey;

  /// Set when the chosen type is one the gym defined rather than one of the
  /// eight built in. Its emoji and scorer are copied onto the challenge at
  /// save time, so the challenge never needs this type to exist again.
  ChallengeTemplate? _customType;

  /// Whether the "new challenge type" form is showing instead of the picker.
  bool _definingType = false;

  final _name = TextEditingController();
  final _description = TextEditingController();
  final _prize = TextEditingController();
  DateTime? _startDate;
  DateTime? _endDate;
  String _winnerMode = "auto";
  int? _rewardPoints;
  String? _rewardProductId;

  /// Which coach's clients this is for. Null = every client. A coach
  /// creating one is always its coach; the owner picks.
  String? _trainerId;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _prize.dispose();
    super.dispose();
  }

  void _selectTemplate(String key) {
    final tpl = templateMeta(key);
    setState(() {
      _templateKey = key;
      _customType = null;
      syncControllerText(_name, tpl.label);
      syncControllerText(_description, tpl.description);
      _winnerMode = tpl.winnerMode;
    });
  }

  void _selectCustomType(ChallengeTemplate t) {
    setState(() {
      _templateKey = t.key;
      _customType = t;
      syncControllerText(_name, t.label);
      syncControllerText(_description, t.description);
      // A gym-defined type always has a scorer behind it, so there is always
      // a leaderboard and the top of it wins. Coach-judging is Transformation's
      // alone — it is the one type with nothing to measure.
      _winnerMode = "auto";
    });
  }

  /// Deleting a type only takes it out of this list. Challenges already built
  /// from it copied its emoji and scorer, so they are untouched — which is
  /// what the confirmation says, because "delete" next to a challenge type
  /// otherwise reads as though it would take the challenges with it.
  Future<void> _deleteType(ChallengeTemplate t) async {
    final inUse = ref.read(challengesProvider).where((c) => c.template == t.key).length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        content: Text(
          inUse == 0
              ? "Remove “${t.label}” from the list of challenge types?"
              : "Remove “${t.label}” from the list of challenge types?\n\n"
                    "The $inUse challenge${inUse == 1 ? "" : "s"} already created from it will keep running and keep their leaderboards. "
                    "You just won't be able to start new ones from this type.",
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text("Cancel")),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text("Remove")),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await SupabaseService.deleteChallengeTemplate(t.key);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't remove — check your connection and try again.")),
        );
      }
      return;
    }
    ref.read(challengeTemplatesProvider.notifier).remove(t.key);
  }

  Future<void> _pickDate({required bool isStart}) async {
    final now = DateTime.now();
    final initial = (isStart ? _startDate : _endDate) ?? now;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 3),
    );
    if (picked == null) return;
    setState(() {
      if (isStart) {
        _startDate = picked;
      } else {
        _endDate = picked;
      }
    });
  }

  void _save() {
    final tplKey = _templateKey;
    if (tplKey == null) {
      setState(() => _error = "Choose a challenge type.");
      return;
    }
    if (_name.text.trim().isEmpty) {
      setState(() => _error = "Name is required.");
      return;
    }
    if (_startDate == null) {
      setState(() => _error = "Start date is required.");
      return;
    }
    if (_endDate == null) {
      setState(() => _error = "End date is required.");
      return;
    }
    final startIso = isoDate(_startDate!);
    final endIso = isoDate(_endDate!);
    if (endIso.compareTo(startIso) <= 0) {
      setState(() => _error = "End date must be after start date.");
      return;
    }
    setState(() => _error = null);
    final custom = _customType;
    widget.onSave(
      Challenge(
        id: "challenge-${DateTime.now().microsecondsSinceEpoch}",
        template: tplKey,
        name: _name.text.trim(),
        description: _description.text.trim().isEmpty ? null : _description.text.trim(),
        prize: _prize.text.trim().isEmpty ? null : _prize.text.trim(),
        metric: custom?.metric ?? templateMeta(tplKey).metric,
        // Only Transformation is judged — every other type, built-in or
        // gym-defined, has a measurable score, so the winner is always the
        // top of the board.
        winnerMode: custom == null && tplKey == "transformation" ? _winnerMode : "auto",
        startDate: startIso,
        endDate: endIso,
        rewardPoints: _rewardPoints,
        rewardProductId: _rewardProductId,
        trainerId: ref.read(trainerAuthProvider) == "owner" ? _trainerId : ref.read(trainerAuthProvider),
        // Copied, not referenced: this challenge must keep its icon and its
        // leaderboard even if the type it came from is deleted later.
        emoji: custom?.emoji,
        scoringBasis: custom?.basis,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tplKey = _templateKey;

    if (_definingType) {
      return LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _definingType = false),
        child: _CreateChallengeTypeForm(
          onCancel: () => setState(() => _definingType = false),
          onCreated: (t) {
            setState(() => _definingType = false);
            // Straight into setting it up — defining a type is nearly always
            // the first step of creating a challenge with it.
            _selectCustomType(t);
          },
        ),
      );
    }

    if (tplKey == null) {
      final trainerAuth = ref.watch(trainerAuthProvider);
      final customTypes = visibleChallengeTypes(ref.watch(challengeTemplatesProvider), trainerAuth);
      return SingleChildScrollView(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BackBar(onBack: widget.onCancel),
            const SizedBox(height: 10),
            const SectionLabel("Choose a challenge type"),
            const SizedBox(height: 10),
            ...kChallengeTemplates.entries.map(
              (e) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _TypeCard(
                  emoji: e.value.emoji,
                  label: e.value.label,
                  description: e.value.description,
                  footer: "Tracked: ${e.value.metric} · Winner: ${e.value.winnerMode == "auto" ? "Auto" : "Coach picks"}",
                  onTap: () => _selectTemplate(e.key),
                ),
              ),
            ),
            if (customTypes.isNotEmpty) ...[
              const SizedBox(height: 8),
              const SectionLabel("Your gym's own types"),
              const SizedBox(height: 10),
              ...customTypes.map(
                (t) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _TypeCard(
                    emoji: t.emoji,
                    label: t.label,
                    description: t.description,
                    footer: "Tracked: ${t.metric.isEmpty ? scoringBasisFor(t.basis)?.label ?? "" : t.metric}"
                        "${t.trainerId == null ? " · Gym-wide" : " · Yours only"}",
                    onTap: () => _selectCustomType(t),
                    onDelete: canManageChallengeType(t, trainerAuth) ? () => _deleteType(t) : null,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            BtnGhost(
              full: true,
              onPressed: () => setState(() => _definingType = true),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(LucideIcons.plus, size: 15, color: AppColors.mute),
                  SizedBox(width: 7),
                  Text("New challenge type"),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final custom = _customType;
    final tplEmoji = custom?.emoji ?? templateMeta(tplKey).emoji;
    final tplLabel = custom?.label ?? templateMeta(tplKey).label;
    final tplMetric = custom?.metric ?? templateMeta(tplKey).metric;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextButton.icon(
            onPressed: () => setState(() {
              _templateKey = null;
              _customType = null;
            }),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.mute,
              padding: EdgeInsets.zero,
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: const Icon(LucideIcons.chevronLeft, size: 15),
            label: const Text("Choose type", style: TextStyle(fontSize: 13)),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Text(tplEmoji, style: const TextStyle(fontSize: 32)),
              const SizedBox(width: 10),
              Expanded(child: SectionLabel("Set up $tplLabel")),
            ],
          ),
          const SizedBox(height: 16),
          FieldLabeled(label: "Challenge name *", child: AppField(kind: FieldKind.name, controller: _name)),
          const SizedBox(height: 10),
          FieldLabeled(
            label: "Description — clients will see this when registering *",
            child: AppField(
              controller: _description,
              minLines: 4,
              maxLines: 4,
              placeholder: "Describe what the challenge is, how it works, what clients need to do to win…",
            ),
          ),
          const SizedBox(height: 10),
          FieldLabeled(
            label: "Prize \u{1F381} (what does the winner get?)",
            child: AppField(controller: _prize, placeholder: "e.g. Free month of training, ONE Fitness gear, Gift card…"),
          ),
          const SizedBox(height: 10),
          // Reward, all on one line: points chips then a product. Either,
          // both, or neither — the free-text prize above still stands.
          FieldLabeled(
            label: "Reward",
            child: Builder(builder: (context) {
              final products = ref.watch(productsProvider).where((p) => !p.archived).toList();
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final pts in const [1, 2, 3, 5]) ...[
                      TapHighlight(
                        onTap: () => setState(() => _rewardPoints = _rewardPoints == pts ? null : pts),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: _rewardPoints == pts ? AppColors.gold : AppColors.bg,
                            border: Border.all(color: _rewardPoints == pts ? AppColors.gold : AppColors.line),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text("$pts pt${pts == 1 ? '' : 's'}", style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _rewardPoints == pts ? AppColors.onGold : AppColors.txt)),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    const SizedBox(width: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(color: AppColors.bg, border: Border.all(color: _rewardProductId != null ? AppColors.gold : AppColors.line), borderRadius: BorderRadius.circular(8)),
                      child: DropdownButton<String?>(
                        value: _rewardProductId,
                        underline: const SizedBox(),
                        dropdownColor: AppColors.card,
                        hint: Text("Product", style: TextStyle(color: AppColors.mute, fontSize: 12)),
                        style: TextStyle(color: AppColors.txt, fontSize: 12),
                        items: [
                          const DropdownMenuItem<String?>(value: null, child: Text("No product")),
                          for (final p in products) DropdownMenuItem<String?>(value: p.id, child: Text(p.name)),
                        ],
                        onChanged: (v) => setState(() => _rewardProductId = v),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ),
          const SizedBox(height: 10),
          Builder(builder: (context) {
            final isOwner = ref.watch(trainerAuthProvider) == "owner";
            final trainers = ref.watch(trainersProvider);
            if (!isOwner) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: FieldLabeled(
                label: "Coach (whose clients can see this)",
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(color: AppColors.bg, border: Border.all(color: AppColors.line), borderRadius: BorderRadius.circular(8)),
                  child: DropdownButton<String?>(
                    value: _trainerId,
                    isExpanded: true,
                    underline: const SizedBox(),
                    dropdownColor: AppColors.card,
                    style: TextStyle(color: AppColors.txt, fontSize: 14),
                    items: [
                      const DropdownMenuItem<String?>(value: null, child: Text("All clients")),
                      for (final t in trainers) DropdownMenuItem<String?>(value: t.id, child: Text("${t.displayTitle} — their clients only")),
                    ],
                    onChanged: (v) => setState(() => _trainerId = v),
                  ),
                ),
              ),
            );
          }),
          Row(
            children: [
              Expanded(
                child: FieldLabeled(
                  label: "Start date *",
                  child: _DateField(date: _startDate, onTap: () => _pickDate(isStart: true)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FieldLabeled(
                  label: "End date *",
                  child: _DateField(date: _endDate, onTap: () => _pickDate(isStart: false)),
                ),
              ),
            ],
          ),
          if (_startDate != null)
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 4),
              child: Text(
                "Registration opens ${isoDate(_startDate!.subtract(const Duration(days: 6)))} · Closes on start date",
                style: TextStyle(fontSize: 11, color: AppColors.mute),
              ),
            ),
          const SizedBox(height: 10),
          // Transformation is the one challenge with nothing to measure —
          // it's judged from photos, so the coach picks. Every other
          // template has a score, and the highest score wins, full stop.
          // `custom == null` guards the case of a gym-defined type that
          // happens to be named Transformation: it has a real scorer, so it
          // must not be offered coach-judging on the strength of its name.
          if (custom == null && _templateKey == "transformation") ...[
            FieldLabeled(
              label: "Winner determination",
              child: Row(
                children: [
                  Expanded(
                    child: _WinnerModeOption(
                      label: "Auto (highest score wins)",
                      selected: _winnerMode == "auto",
                      onTap: () => setState(() => _winnerMode = "auto"),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _WinnerModeOption(
                      label: "Coach picks winner",
                      selected: _winnerMode == "coach",
                      onTap: () => setState(() => _winnerMode = "coach"),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _winnerMode == "auto"
                    ? 'Auto: highest "$tplMetric" at end date wins.'
                    : "Coach picks winner manually after the challenge ends.",
                style: TextStyle(fontSize: 11, color: AppColors.mute),
              ),
            ),
          ] else
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                custom == null
                    ? 'Winner: highest "$tplMetric" at the end date. Only Transformation challenges are judged by the coach.'
                    // For a gym-defined type, naming the scorer behind it is
                    // the useful thing to say — the metric is the gym's own
                    // wording and doesn't reveal how the ranking is produced.
                    : 'Winner: highest "$tplMetric" at the end date, from ${scoringBasisFor(custom.basis)?.label.toLowerCase() ?? "the tracking you chose"}.',
                style: TextStyle(fontSize: 11, color: AppColors.mute),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(_error!, style: TextStyle(color: AppColors.danger, fontSize: 13)),
            ),
          const SizedBox(height: 16),
          FluidActionButton(full: true, onPressed: _save, child: const Text("Create Challenge")),
        ],
      ),
    );
  }
}

/// One row in the "choose a challenge type" list. Shared by the eight built
/// in and the gym's own so the two read as one list rather than as a
/// first-class set and an afterthought — the only difference a coach sees is
/// that their own carry a remove button.
class _TypeCard extends StatelessWidget {
  const _TypeCard({
    required this.emoji,
    required this.label,
    required this.description,
    required this.footer,
    required this.onTap,
    this.onDelete,
  });

  final String emoji;
  final String label;
  final String description;
  final String footer;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(emoji, style: const TextStyle(fontSize: 32)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                if (description.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(description, style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.4)),
                ],
                const SizedBox(height: 4),
                Text(footer, style: TextStyle(fontSize: 11, color: AppColors.gold)),
              ],
            ),
          ),
          if (onDelete != null)
            IconButton(
              onPressed: onDelete,
              icon: Icon(LucideIcons.trash2, size: 15, color: AppColors.mute),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              tooltip: "Remove this type",
            )
          else
            Icon(LucideIcons.chevronRight, size: 15, color: AppColors.mute),
        ],
      ),
    );
  }
}

/// Defining a new challenge type.
///
/// The one field that isn't cosmetic is the tracking basis. Every leaderboard
/// in the app is produced by `calcChallengeScore`, which only knows the
/// scorers it has branches for, so a type has to adopt one of them — pick how
/// it's measured, then name and describe it however the gym likes.
class _CreateChallengeTypeForm extends ConsumerStatefulWidget {
  const _CreateChallengeTypeForm({required this.onCancel, required this.onCreated});
  final VoidCallback onCancel;
  final ValueChanged<ChallengeTemplate> onCreated;

  @override
  ConsumerState<_CreateChallengeTypeForm> createState() => _CreateChallengeTypeFormState();
}

class _CreateChallengeTypeFormState extends ConsumerState<_CreateChallengeTypeForm> {
  final _label = TextEditingController();
  final _metric = TextEditingController();
  final _description = TextEditingController();
  String _emoji = "\u{1F3C6}";
  String? _basis;

  /// Owner only: whether this type is offered to every coach or kept to the
  /// owner. A coach's type is always their own — the table's RLS enforces
  /// that too, so this is never the only thing standing in the way.
  bool _gymWide = true;

  bool _saving = false;
  String? _error;

  /// A small spread rather than a text field: a keyboard-entered emoji is
  /// fiddly on mobile and easy to get wrong (a multi-codepoint sequence that
  /// renders as tofu), and the icon only has to be recognisable in a list.
  static const _emojiChoices = [
    "\u{1F3C6}", "\u{1F525}", "\u{1F4AA}", "\u{26A1}", "\u{1F3C3}", "\u{1F6B4}",
    "\u{1F3CB}\u{FE0F}", "\u{1F9D8}", "\u{1F457}", "\u{1F34E}", "\u{1F4A7}", "\u{1F634}",
    "\u{1F4C5}", "\u{1F4CF}", "\u{2696}\u{FE0F}", "\u{2728}", "\u{1F31F}", "\u{1F3AF}",
  ];

  @override
  void dispose() {
    _label.dispose();
    _metric.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final label = _label.text.trim();
    final basis = _basis;
    if (label.isEmpty) {
      setState(() => _error = "Give the type a name.");
      return;
    }
    if (basis == null) {
      setState(() => _error = "Choose how it's tracked — that's what ranks the leaderboard.");
      return;
    }
    final trainerAuth = ref.read(trainerAuthProvider);
    final isOwner = trainerAuth == "owner";
    final template = ChallengeTemplate(
      // Prefixed so it can never collide with one of the eight built-in keys,
      // which would silently route scoring down the built-in's branch.
      key: "custom-${DateTime.now().microsecondsSinceEpoch}",
      emoji: _emoji,
      label: label,
      metric: _metric.text.trim().isEmpty ? scoringBasisFor(basis)?.label ?? "" : _metric.text.trim(),
      description: _description.text.trim(),
      basis: basis,
      // An owner's gym-wide type has no coach; everything else belongs to
      // whoever made it.
      trainerId: isOwner && _gymWide ? null : trainerAuth,
    );
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await SupabaseService.insertChallengeTemplate(template, createdBy: trainerAuth ?? "");
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = "Couldn't save this type — check your connection and try again.";
      });
      return;
    }
    ref.read(challengeTemplatesProvider.notifier).add(template);
    if (!mounted) return;
    setState(() => _saving = false);
    widget.onCreated(template);
  }

  @override
  Widget build(BuildContext context) {
    final isOwner = ref.watch(trainerAuthProvider) == "owner";
    final basis = _basis;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BackBar(onBack: widget.onCancel),
          const SizedBox(height: 10),
          const SectionLabel("New challenge type"),
          const SizedBox(height: 6),
          Text(
            "Define a type once and build as many challenges from it as you like, the same way you would from the built-in ones.",
            style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.45),
          ),
          const SizedBox(height: 16),
          FieldLabeled(
            label: "Type name *",
            child: AppField(kind: FieldKind.name, controller: _label, placeholder: "e.g. Step Count Challenge"),
          ),
          const SizedBox(height: 12),
          FieldLabeled(
            label: "Icon",
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _emojiChoices.map((e) {
                final selected = _emoji == e;
                return TapHighlight(
                  onTap: () => setState(() => _emoji = e),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    width: 42,
                    height: 42,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected ? AppColors.gold.withValues(alpha: 0.15) : AppColors.bg,
                      border: Border.all(color: selected ? AppColors.gold : AppColors.line),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(e, style: const TextStyle(fontSize: 21)),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 14),
          FieldLabeled(
            label: "How is it tracked? *",
            child: Column(
              children: kScoringBases.map((b) {
                final selected = basis == b.key;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TapHighlight(
                    onTap: () => setState(() => _basis = b.key),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: selected ? AppColors.gold.withValues(alpha: 0.08) : AppColors.bg,
                        border: Border.all(color: selected ? AppColors.gold : AppColors.line),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            selected ? LucideIcons.checkCircle2 : LucideIcons.circle,
                            size: 16,
                            color: selected ? AppColors.gold : AppColors.mute,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  b.label,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: selected ? AppColors.gold : AppColors.txt,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  b.detail,
                                  style: TextStyle(fontSize: 11, color: AppColors.mute, height: 1.4),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 4),
          FieldLabeled(
            label: "What the score is called",
            child: AppField(
              controller: _metric,
              placeholder: basis == null ? "Pick how it's tracked first" : scoringBasisFor(basis)!.label,
            ),
          ),
          Padding(
            padding: EdgeInsets.only(top: 5),
            child: Text(
              "Wording only — it's the label clients see above the leaderboard. Leave it blank to use the tracking name.",
              style: TextStyle(fontSize: 11, color: AppColors.mute, height: 1.4),
            ),
          ),
          const SizedBox(height: 12),
          FieldLabeled(
            label: "Description — the starting text for challenges of this type",
            child: AppField(
              controller: _description,
              minLines: 3,
              maxLines: 4,
              placeholder: "Describe what the challenge is and what clients need to do to win…",
            ),
          ),
          if (isOwner) ...[
            const SizedBox(height: 14),
            FieldLabeled(
              label: "Who can build challenges from this type",
              child: Row(
                children: [
                  Expanded(
                    child: _WinnerModeOption(
                      label: "Every coach",
                      selected: _gymWide,
                      onTap: () => setState(() => _gymWide = true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _WinnerModeOption(
                      label: "Only me",
                      selected: !_gymWide,
                      onTap: () => setState(() => _gymWide = false),
                    ),
                  ),
                ],
              ),
            ),
          ] else
            Padding(
              padding: EdgeInsets.only(top: 14),
              child: Text(
                "This type will be yours — it won't appear for other coaches.",
                style: TextStyle(fontSize: 11, color: AppColors.mute, height: 1.4),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(_error!, style: TextStyle(color: AppColors.danger, fontSize: 13)),
            ),
          const SizedBox(height: 16),
          FluidActionButton(
            full: true,
            busy: _saving,
            onPressed: _save,
            child: const Text("Create type"),
          ),
        ],
      ),
    );
  }
}

class _DateField extends StatelessWidget {
  const _DateField({required this.date, required this.onTap});
  final DateTime? date;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TapHighlight(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(color: AppColors.bg, border: Border.all(color: AppColors.line), borderRadius: BorderRadius.circular(8)),
        child: Text(
          date != null ? isoDate(date!) : "Select date",
          style: TextStyle(fontSize: 14, color: date != null ? AppColors.txt : AppColors.mute),
        ),
      ),
    );
  }
}

class _WinnerModeOption extends StatelessWidget {
  const _WinnerModeOption({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TapHighlight(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? AppColors.gold : AppColors.bg,
          border: Border.all(color: selected ? AppColors.gold : AppColors.line),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: selected ? AppColors.onGold : AppColors.mute,
          ),
        ),
      ),
    );
  }
}
