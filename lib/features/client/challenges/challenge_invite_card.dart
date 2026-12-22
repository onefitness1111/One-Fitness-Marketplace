import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";

import "../../../core/motion/crisp_entrance.dart";
import "../../../core/motion/tactile_press.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/challenge_utils.dart";
import "../../../data/models/challenge.dart";

/// Subtle gold used only on the trophy and spark — never as a fill.
const challengeInviteGoldHint = Color(0xFFD4AF37);

class ChallengeInviteCard extends StatefulWidget {
  const ChallengeInviteCard({
    super.key,
    required this.challenges,
    required this.hostNameFor,
    required this.onAccept,
    required this.onSkip,
    required this.onSkipAll,
    required this.onDeny,
    required this.onDenyAll,
  });

  final List<Challenge> challenges;
  final String Function(Challenge challenge) hostNameFor;
  final void Function(Challenge challenge) onAccept;
  final void Function(Challenge challenge) onSkip;
  final VoidCallback onSkipAll;
  final void Function(Challenge challenge) onDeny;
  final VoidCallback onDenyAll;

  @override
  State<ChallengeInviteCard> createState() => _ChallengeInviteCardState();
}

class _ChallengeInviteCardState extends State<ChallengeInviteCard> {
  late List<Challenge> _queue;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _queue = [...widget.challenges];
  }

  Challenge get _current => _queue[_index];
  bool get _multi => widget.challenges.length > 1;
  int get _shownTotal => widget.challenges.length;

  void _removeCurrentAndStep() {
    setState(() {
      _queue.removeAt(_index);
      if (_index >= _queue.length && _queue.isNotEmpty) {
        _index = _queue.length - 1;
      }
    });
    if (_queue.isEmpty) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    if (_queue.isEmpty) return const SizedBox.shrink();
    final challenge = _current;
    final durationDays =
        DateTime.parse(challenge.endDate).difference(DateTime.parse(challenge.startDate)).inDays + 1;
    final checkIn = _checkInLabel(challenge);

    return CrispEntrance(
      child: Material(
        color: Colors.transparent,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 22),
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
            decoration: BoxDecoration(
              color: const Color(0xFF161617),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
            ),
            child: SingleChildScrollView(
              child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_multi) ...[
                  Row(
                    children: [
                      Flexible(
                        child: _Pill(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text("✦ ", style: TextStyle(color: challengeInviteGoldHint, fontSize: 11, fontWeight: FontWeight.w700)),
                              const Flexible(
                                child: Text(
                                  "NEW CHALLENGES",
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.8),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _Pill(
                        child: Text(
                          "${_index + 1} of $_shownTotal",
                          key: const Key("challenge-invite-stepper"),
                          style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                ],
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
                  ),
                  child: const Icon(LucideIcons.trophy, color: challengeInviteGoldHint, size: 30),
                ),
                const SizedBox(height: 14),
                if (!_multi)
                  _Pill(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text("✦ ", style: TextStyle(color: challengeInviteGoldHint, fontSize: 11, fontWeight: FontWeight.w700)),
                        const Text(
                          "NEW CHALLENGE",
                          style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.8),
                        ),
                      ],
                    ),
                  ),
                if (!_multi) const SizedBox(height: 12),
                Text(
                  challenge.name,
                  key: const Key("challenge-invite-title"),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800, height: 1.15),
                ),
                const SizedBox(height: 8),
                Text(
                  "${_shortRange(challenge)} · ${challenge.metric}",
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.mute, fontSize: 13),
                ),
                if (scoringKey(challenge) == "pr") ...[
                  const SizedBox(height: 8),
                  Text(
                    challengeLockedExercise(challenge) == null
                        ? "You'll choose one lift when you join"
                        : "Required lift: ${challengeLockedExercise(challenge)}",
                    key: const Key("challenge-invite-pr-lift"),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    CircleAvatar(
                      radius: 12,
                      backgroundColor: const Color(0xFF2A2A2C),
                      child: Text(
                        _initials(widget.hostNameFor(challenge)),
                        style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        "Hosted by ${widget.hostNameFor(challenge)}",
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(child: _StatTile(icon: LucideIcons.calendar, value: "$durationDays Days", label: "Duration")),
                    const SizedBox(width: 8),
                    Expanded(child: _StatTile(icon: LucideIcons.users, value: "${challenge.participantIds.length} Joined", label: "Members")),
                    const SizedBox(width: 8),
                    Expanded(child: _StatTile(icon: LucideIcons.circleCheck, value: checkIn, label: "Check-In")),
                  ],
                ),
                if (_multi) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1C1C1E),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Text(
                      kOneActiveChallengeMessage,
                      key: Key("challenge-invite-one-active-note"),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                TactilePress.button(
                  child: SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      key: const Key("challenge-invite-accept"),
                      onPressed: () => widget.onAccept(challenge),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                      ),
                      child: const Text("Accept Challenge  →"),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                if (!_multi) ...[
                  TactilePress.button(
                    child: SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        key: const Key("challenge-invite-skip"),
                        onPressed: () => widget.onSkip(challenge),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        child: const Text("Skip for Now", style: TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    "You'll see this again next time you open the app",
                    style: TextStyle(color: AppColors.mute, fontSize: 11),
                  ),
                  const SizedBox(height: 12),
                  GestureDetector(
                    key: const Key("challenge-invite-deny"),
                    onTap: () => widget.onDeny(challenge),
                    child: const Text(
                      "Deny Challenge",
                      style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600, decoration: TextDecoration.underline),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text("Never show this challenge again", style: TextStyle(color: AppColors.mute, fontSize: 11)),
                ] else ...[
                  Row(
                    children: [
                      Expanded(
                        child: TactilePress.button(
                          child: OutlinedButton(
                            key: const Key("challenge-invite-skip"),
                            onPressed: () {
                              widget.onSkip(challenge);
                              _removeCurrentAndStep();
                            },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            ),
                            child: const Text("Skip", style: TextStyle(fontWeight: FontWeight.w700)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TactilePress.button(
                          child: OutlinedButton(
                            key: const Key("challenge-invite-skip-all"),
                            onPressed: widget.onSkipAll,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            ),
                            child: const Text("Skip All", style: TextStyle(fontWeight: FontWeight.w700)),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text("Shows again next app open", style: TextStyle(color: AppColors.mute, fontSize: 11)),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      GestureDetector(
                        key: const Key("challenge-invite-deny"),
                        onTap: () {
                          widget.onDeny(challenge);
                          _removeCurrentAndStep();
                        },
                        child: const Text(
                          "Deny",
                          style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600, decoration: TextDecoration.underline),
                        ),
                      ),
                      Text("  ·  ", style: TextStyle(color: AppColors.mute)),
                      GestureDetector(
                        key: const Key("challenge-invite-deny-all"),
                        onTap: widget.onDenyAll,
                        child: const Text(
                          "Deny All",
                          style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600, decoration: TextDecoration.underline),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text("Never show again", style: TextStyle(color: AppColors.mute, fontSize: 11)),
                ],
              ],
            ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF1C1C1E),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: child,
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({required this.icon, required this.value, required this.label});
  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF1C1C1E),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        children: [
          Icon(icon, size: 16, color: Colors.white),
          const SizedBox(height: 6),
          Text(value, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12)),
          Text(label, style: TextStyle(color: AppColors.mute, fontSize: 11)),
        ],
      ),
    );
  }
}

String _shortRange(Challenge c) {
  const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  final s = DateTime.parse(c.startDate);
  final e = DateTime.parse(c.endDate);
  return "${months[s.month - 1]} ${s.day} – ${months[e.month - 1]} ${e.day}";
}

String _initials(String name) {
  final parts = name.trim().split(RegExp(r"\s+")).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return "OF";
  if (parts.length == 1) return parts.first.substring(0, parts.first.length >= 2 ? 2 : 1).toUpperCase();
  return "${parts.first[0]}${parts.last[0]}".toUpperCase();
}

String _checkInLabel(Challenge c) {
  switch (scoringKey(c)) {
    case "attendance":
      return "Session";
    case "progressive-overload":
    case "pr":
      return "Log";
    default:
      return "Daily";
  }
}
