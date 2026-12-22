import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "../../../core/navigation/local_back_stack.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/challenge_utils.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/challenge.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/trainer_providers.dart";
import "../shell/client_shell_state.dart";
import "challenge_detail_screen.dart";
import "challenge_invite_host.dart" show showOneActiveChallengeWarning;
import "pr_join_gate.dart";

/// Mirrors ClientChallengesPage.jsx: joined/available challenge lists that
/// drill into ChallengeDetailScreen.
class ChallengesScreen extends ConsumerStatefulWidget {
  const ChallengesScreen({super.key});

  @override
  ConsumerState<ChallengesScreen> createState() => _ChallengesScreenState();
}

class _ChallengesScreenState extends ConsumerState<ChallengesScreen> {
  String? _viewId;
  MorphOrigin? _origin;

  void _close() => setState(() => _viewId = null);

  void _open(BuildContext card, String id) {
    setState(() {
      _origin = MorphOrigin.capture(card, radius: AppCard.radius);
      _viewId = id;
    });
  }

  @override
  Widget build(BuildContext context) {
    final challenges = ref.watch(challengesProvider);
    final info = ref.watch(clientInfoProvider);
    final pendingId = ref.watch(pendingChallengeIdProvider);
    if (pendingId != null && _viewId != pendingId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _viewId = pendingId);
        ref.read(pendingChallengeIdProvider.notifier).set(null);
      });
    }

    Widget? detail;
    if (_viewId != null) {
      final matches = challenges.where((c) => c.id == _viewId);
      if (matches.isNotEmpty) {
        detail = LocalBackScope(
          isOpen: true,
          onBack: _close,
          child: ChallengeDetailScreen(
            challenge: matches.first,
            onBack: _close,
          ),
        );
      }
    }

    final now = isoToday();
    // Every client can see every coach's challenge. trainerId on the
    // challenge is who created it, not a client assignment.
    final joined = challenges
        .where((c) => isClientRegistered(c, info.id))
        .toList();
    final available = challenges
        .where(
          (c) =>
              !isClientRegistered(c, info.id) && c.endDate.compareTo(now) >= 0,
        )
        .toList();
    final occupying = occupyingChallenge(challenges, info.id, now);

    final list = SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionLabel("Challenges"),
          if (joined.isNotEmpty) ...[
            Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                "YOU'RE IN",
                style: TextStyle(
                  fontSize: 11,
                  color: AppColors.gold,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1,
                ),
              ),
            ),
            ...joined.map(
              (c) => _ChallengeCard(
                challenge: c,
                showJoin: false,
                onOpen: (card) => _open(card, c.id),
                onJoin: null,
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (available.isNotEmpty) ...[
            Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                "AVAILABLE TO JOIN",
                style: TextStyle(
                  fontSize: 11,
                  color: AppColors.mute,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1,
                ),
              ),
            ),
            if (occupying != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: HintBox(text: kOneActiveChallengeMessage),
              ),
            ...available.map(
              (c) => _ChallengeCard(
                challenge: c,
                showJoin: occupying == null,
                onOpen: (card) => _open(card, c.id),
                onJoin: (card) async {
                  if (occupying != null) {
                    showOneActiveChallengeWarning(context);
                    return;
                  }
                  final prChoice = await confirmPrJoin(context, c);
                  if (prChoice == null) return;
                  if (prChoice.exercise.isNotEmpty) {
                    final record = ref.read(clientRecordProvider);
                    final nextTargets = {...record.challengeTargets, c.id: prChoice.exercise};
                    try {
                      await SupabaseService.updateClientChallengeTargets(info.id, nextTargets);
                    } catch (_) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text("Couldn't save your lift — check your connection and try again.")),
                        );
                      }
                      return;
                    }
                    ref.read(clientRecordProvider.notifier).update((r) => r.copyWith(challengeTargets: nextTargets));
                  }
                  try {
                    // join_challenge only adds the signed-in client, and it
                    // still works after clients can no longer edit the row.
                    await SupabaseService.joinChallenge(c.id);
                  } catch (e) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            "Couldn't join — check your connection and try again.",
                          ),
                        ),
                      );
                    }
                    return;
                  }
                  ref.read(challengesProvider.notifier).join(c.id, info.id);
                  _open(card, c.id);
                },
              ),
            ),
          ],
          if (challenges.isEmpty)
            const HintBox(
              text: "No challenges running right now. Check back soon!",
            ),
          if (challenges.isNotEmpty && joined.isEmpty && available.isEmpty)
            const HintBox(text: "No challenges available to join right now."),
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

class _ChallengeCard extends ConsumerWidget {
  const _ChallengeCard({
    required this.challenge,
    required this.showJoin,
    required this.onOpen,
    required this.onJoin,
  });
  final Challenge challenge;
  final bool showJoin;
  final void Function(BuildContext context) onOpen;
  final void Function(BuildContext context)? onJoin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tpl = challengeDisplay(challenge, ref.watch(challengeTemplatesProvider));
    final now = isoToday();
    final daysLeft =
        DateTime.parse(
          challenge.endDate,
        ).difference(DateTime.parse(now)).inDays +
        1;
    final canJoin = showJoin && canJoinChallenge(challenge, now);

    return AppCard(
      onTapFrom: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tpl.emoji, style: const TextStyle(fontSize: 28, height: 1)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      challenge.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        "${tpl.typeLabel} · ${challenge.participantIds.length} registered",
                        style: TextStyle(
                          fontSize: 11,
                          color: AppColors.mute,
                        ),
                      ),
                    ),
                    if (daysLeft > 0)
                      Text(
                        "$daysLeft day${daysLeft != 1 ? 's' : ''} left",
                        style: TextStyle(
                          fontSize: 11,
                          color: AppColors.mute,
                        ),
                      ),
                    if (challenge.prize != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          "\u{1F381} Prize: ${challenge.prize}",
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.gold,
                          ),
                        ),
                      ),
                    if (challenge.rewardPoints != null || challenge.rewardProductId != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          "\u{1F3C6} Reward: ${[
                            if (challenge.rewardPoints != null) "${challenge.rewardPoints} rewards point${challenge.rewardPoints == 1 ? '' : 's'}",
                            if (challenge.rewardProductId != null)
                              ref.watch(productsProvider).where((p) => p.id == challenge.rewardProductId).map((p) => p.name).firstOrNull ?? "a product",
                          ].join(" + ")}",
                          style: TextStyle(fontSize: 11, color: AppColors.gold, fontWeight: FontWeight.w700),
                        ),
                      ),
                  ],
                ),
              ),
              OutlinedButton(
                onPressed: () => onOpen(context),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.mute,
                  side: BorderSide(color: AppColors.line),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                ),
                child: const Text("View", style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          if (canJoin)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: onJoin == null ? null : () => onJoin!(context),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.gold,
                    backgroundColor: AppColors.gold.withValues(alpha: 0.1),
                    side: BorderSide(color: AppColors.goldDim),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  child: const Text(
                    "Join Challenge",
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
