import "package:flutter/material.dart";

import "../../../core/motion/fluid_sheet.dart";
import "../../../core/motion/tactile_press.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/challenge_utils.dart";
import "../../../core/widgets/app_text_field.dart";
import "../../../data/models/challenge.dart";
import "challenge_invite_card.dart" show challengeInviteGoldHint;

/// Result of the PR join gate. Null means the client cancelled.
class PrJoinChoice {
  const PrJoinChoice({required this.exercise});
  final String exercise;
}

/// Shows the required agreement or lift-choice gate for a PR challenge.
/// Non-PR challenges return an empty exercise and may join immediately.
Future<PrJoinChoice?> confirmPrJoin(BuildContext context, Challenge challenge) async {
  if (scoringKey(challenge) != "pr") return const PrJoinChoice(exercise: "");
  return showFluidSheet<PrJoinChoice>(
    context: context,
    builder: (ctx) => PrJoinGateSheet(challenge: challenge),
  );
}

class PrJoinGateSheet extends StatefulWidget {
  const PrJoinGateSheet({super.key, required this.challenge});

  final Challenge challenge;

  @override
  State<PrJoinGateSheet> createState() => _PrJoinGateSheetState();
}

class _PrJoinGateSheetState extends State<PrJoinGateSheet> {
  final _lift = TextEditingController();
  bool _agreed = false;

  @override
  void dispose() {
    _lift.dispose();
    super.dispose();
  }

  bool get _locked => prJoinRequiresAgreement(widget.challenge);
  String get _lockedLift => challengeLockedExercise(widget.challenge) ?? "";

  bool get _canConfirm {
    if (_locked) return _agreed;
    return _lift.text.trim().isNotEmpty;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const Key("pr-join-gate"),
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _locked ? "Confirm your lift" : "Choose your lift for this PR challenge",
            key: Key(_locked ? "pr-join-agree-title" : "pr-join-choose-title"),
            style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w800, fontSize: 18),
          ),
          const SizedBox(height: 10),
          if (_locked) ...[
            Text(
              "This PR challenge is locked to $_lockedLift. Everyone on the board is ranked on that same lift.",
              style: TextStyle(color: AppColors.mute, fontSize: 13, height: 1.4),
            ),
            const SizedBox(height: 12),
            Text(
              _lockedLift,
              key: const Key("pr-join-locked-exercise"),
              style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 12),
            CheckboxListTile(
              key: const Key("pr-join-agree-checkbox"),
              value: _agreed,
              onChanged: (v) => setState(() => _agreed = v ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              activeColor: Colors.white,
              checkColor: Colors.black,
              title: Text(
                "I agree to participate with $_lockedLift",
                style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w600, fontSize: 14),
              ),
            ),
          ] else ...[
            Text(
              "Pick one exercise and lock it in. This challenge will rank only that lift — not every exercise you log.",
              style: TextStyle(color: AppColors.mute, fontSize: 13, height: 1.4),
            ),
            const SizedBox(height: 12),
            AppField(
              key: const Key("pr-join-lift-field"),
              controller: _lift,
              placeholder: "e.g. Deadlift",
              textInputAction: TextInputAction.go,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                if (!_canConfirm) return;
                Navigator.of(context).pop(
                  PrJoinChoice(exercise: _locked ? _lockedLift : _lift.text.trim()),
                );
              },
            ),
          ],
          const SizedBox(height: 16),
          TactilePress.button(
            child: SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                key: const Key("pr-join-confirm"),
                onPressed: !_canConfirm
                    ? null
                    : () => Navigator.of(context).pop(
                          PrJoinChoice(exercise: _locked ? _lockedLift : _lift.text.trim()),
                        ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black,
                  disabledBackgroundColor: Colors.white24,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: Text(_locked ? "Agree and join" : "Lock in this lift and join"),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Center(
            child: Text(
              "✦",
              style: TextStyle(color: challengeInviteGoldHint, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
