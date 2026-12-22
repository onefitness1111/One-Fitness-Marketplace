import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../core/motion/motion.dart";
import "../../../core/session/login_prompts.dart";
import "../../../core/session/prompt_data.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/challenge_invite.dart";
import "../../../core/utils/challenge_utils.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/utils/date_utils.dart";
import "../../../data/models/challenge.dart";
import "../../../data/providers/client_providers.dart";
import "challenge_invite_card.dart";
import "pr_join_gate.dart";

/// Shows the new-challenge spotlight when an eligible client lands on the
/// shell. One host per shell visit; skip/deny/accept decide whether it
/// comes back.
class ChallengeInviteHost extends ConsumerStatefulWidget {
  const ChallengeInviteHost({
    super.key,
    required this.child,
    required this.onOpenChallenge,
  });

  final Widget child;
  final void Function(String challengeId) onOpenChallenge;

  @override
  ConsumerState<ChallengeInviteHost> createState() => _ChallengeInviteHostState();
}

class _ChallengeInviteHostState extends ConsumerState<ChallengeInviteHost> {
  bool _showing = false;

  @override
  Widget build(BuildContext context) {
    ref.listen(challengesProvider, (_, _) => _maybeShow());
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShow());
    return widget.child;
  }

  Future<void> _maybeShow() async {
    if (!mounted || _showing) return;
    if (LoginPrompts.armed || LoginPrompts.holding) return;
    if (!PromptData.ready.value) return;
    final info = ref.read(clientInfoProvider);
    if (info.id.isEmpty) return;
    final challenges = ref.read(challengesProvider);
    final queue = await loadChallengeInviteQueue(
      challenges: challenges,
      clientId: info.id,
      today: isoToday(),
    );
    if (!mounted || queue.isEmpty) return;
    _showing = true;
    await _present(queue);
    _showing = false;
  }

  Future<void> _present(List<Challenge> queue) async {
    final store = ChallengeInviteStore();
    final info = ref.read(clientInfoProvider);
    final trainers = ref.read(trainersProvider);

    String hostName(Challenge c) {
      if (c.trainerId == null) return "ONE Fitness";
      return trainers.where((t) => t.id == c.trainerId).map((t) => t.displayTitle).firstOrNull ?? "Coach";
    }

    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierLabel: "New challenge",
      barrierColor: Colors.black.withValues(alpha: 0.72),
      transitionDuration: motionDurationOf(context, motionCrisp),
      pageBuilder: (ctx, anim, _) {
        return SafeArea(
          child: Center(
            child: ChallengeInviteCard(
              challenges: queue,
              hostNameFor: hostName,
              onAccept: (challenge) async {
                final prChoice = await confirmPrJoin(ctx, challenge);
                if (prChoice == null) return;
                if (prChoice.exercise.isNotEmpty) {
                  final record = ref.read(clientRecordProvider);
                  final nextTargets = {...record.challengeTargets, challenge.id: prChoice.exercise};
                  try {
                    await SupabaseService.updateClientChallengeTargets(info.id, nextTargets);
                    ref.read(clientRecordProvider.notifier).update((r) => r.copyWith(challengeTargets: nextTargets));
                  } catch (_) {}
                }
                await store.markHandled(info.id, challenge.id);
                if (ctx.mounted) Navigator.of(ctx).pop();
                widget.onOpenChallenge(challenge.id);
              },
              onSkip: (challenge) {
                ChallengeInviteSession.skip(challenge.id);
                if (queue.length == 1 && ctx.mounted) Navigator.of(ctx).pop();
              },
              onSkipAll: () {
                ChallengeInviteSession.skipAll(queue.map((c) => c.id));
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              onDeny: (challenge) async {
                await store.deny(info.id, challenge.id);
                if (queue.length == 1 && ctx.mounted) Navigator.of(ctx).pop();
              },
              onDenyAll: () async {
                await store.denyAll(info.id, queue.map((c) => c.id));
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
            ),
          ),
        );
      },
      transitionBuilder: (ctx, anim, _, child) {
        final curved = CurvedAnimation(parent: anim, curve: motionCrispCurve);
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(scale: Tween(begin: 0.96, end: 1.0).animate(curved), child: child),
        );
      },
    );
  }
}

void showOneActiveChallengeWarning(BuildContext context) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      backgroundColor: AppColors.statusYellow,
      content: const Text(
        kOneActiveChallengeMessage,
        style: TextStyle(color: Colors.black, fontWeight: FontWeight.w700),
      ),
    ),
  );
}
