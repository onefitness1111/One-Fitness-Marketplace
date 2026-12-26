import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../core/live_log/live_log_sync.dart";
import "../../core/motion/motion.dart";
import "../../core/theme/app_colors.dart";

/// Subtle gold edge shared with the live-session Spot card.
Color get _liveGoldHint => AppColors.statusYellow.withValues(alpha: 0.42);

/// "Live" / "Offline" strip for the shared session log.
class LiveSyncBanner extends StatelessWidget {
  const LiveSyncBanner({
    super.key,
    required this.otherParty,
    this.saving = false,
    this.saved = false,
    this.failed = false,
  });

  /// "your coach" or "your client" — who is on the other end of the log.
  final String otherParty;
  final bool saving;
  final bool saved;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: LiveLogOutbox.pending,
      builder: (context, pending, _) {
        final waiting = pending > 0;
        final gold = AppColors.statusYellow;
        return AnimatedContainer(
          key: const Key("live-sync-banner"),
          duration: motionDurationOf(context, motionLuxury),
          curve: motionLuxuryCurve,
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: AppColors.card,
            border: Border.all(
              color: waiting ? gold.withValues(alpha: 0.55) : _liveGoldHint,
            ),
            borderRadius: BorderRadius.circular(14),
          ),
          child: waiting
              ? Row(
                  children: [
                    Icon(LucideIcons.cloudOff, size: 15, color: gold),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        "Saved on this phone — $pending change${pending == 1 ? "" : "s"} will sync when you're back online.",
                        style: TextStyle(fontSize: 12, height: 1.3, color: gold),
                      ),
                    ),
                  ],
                )
              : Row(
                  children: [
                    const _LivePulseDot(),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            "Live sync active",
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: AppColors.txt,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            "Shared with $otherParty · Changes appear instantly",
                            style: TextStyle(fontSize: 11.5, height: 1.3, color: AppColors.mute),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppColors.bg,
                        border: Border.all(color: AppColors.statusGreen.withValues(alpha: 0.55)),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        "LIVE",
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1,
                          color: AppColors.statusGreen,
                        ),
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }
}

/// Calm green pulse. Instant rest when Reduce Motion is on.
class _LivePulseDot extends StatefulWidget {
  const _LivePulseDot();

  @override
  State<_LivePulseDot> createState() => _LivePulseDotState();
}

class _LivePulseDotState extends State<_LivePulseDot> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: motionEnter,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Repeating tickers keep pumpAndSettle from finishing, so widget tests
    // show a steady live dot. The running app still pulses.
    final pausePulse = reduceMotionOf(context) || bool.fromEnvironment("FLUTTER_TEST");
    if (pausePulse) {
      _pulse.stop();
      _pulse.value = 1;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.42, end: 1).animate(
        CurvedAnimation(parent: _pulse, curve: motionLuxuryCurve),
      ),
      child: Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          color: AppColors.statusGreen,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

/// Notes for one exercise, shared by everyone on the log. Each note is its own
/// entry (who wrote it, when), so two people writing at once both land.
class LiveNotesBox extends StatefulWidget {
  const LiveNotesBox({super.key, required this.controller, required this.exercise});

  final LiveLogController controller;
  final String exercise;

  @override
  State<LiveNotesBox> createState() => _LiveNotesBoxState();
}

class _LiveNotesBoxState extends State<LiveNotesBox> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _send() {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    widget.controller.addNote(widget.exercise, t);
    _text.clear();
  }

  String _label(LiveNote n) {
    final role = n.authorRole == "client" ? "" : " (${n.authorRole == "owner" ? "Admin" : "Coach"})";
    final name = n.authorName.isEmpty ? (n.authorRole == "client" ? "Client" : "Coach") : n.authorName;
    return "$name$role";
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return ValueListenableBuilder<int>(
      valueListenable: c.notesTick,
      builder: (_, _, _) {
        final mine = c.notes.where((n) => n.exercise == widget.exercise).toList();
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text("NOTES", style: TextStyle(fontSize: 9.5, color: AppColors.mute, fontWeight: FontWeight.w800, letterSpacing: 1)),
              for (final n in mine)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: "${_label(n)}: ", style: const TextStyle(fontWeight: FontWeight.w700)),
                        TextSpan(text: n.body),
                      ],
                    ),
                    style: const TextStyle(fontSize: 12.5, height: 1.35),
                  ),
                ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
                      controller: _text,
                      minLines: 1,
                      maxLines: 3,
                      textInputAction: TextInputAction.newline,
                      textCapitalization: TextCapitalization.sentences,
                      style: const TextStyle(fontSize: 13),
                      decoration: const InputDecoration(hintText: "Add a note…", isDense: true),
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  IconButton(onPressed: _send, icon: Icon(LucideIcons.send, size: 18, color: AppColors.gold)),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Saving / saved / failed line for a workout that is not on live sync.
class WorkoutSaveStatusLine extends StatelessWidget {
  const WorkoutSaveStatusLine({
    super.key,
    required this.saving,
    required this.saved,
    required this.failed,
  });

  final bool saving;
  final bool saved;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final gold = AppColors.statusYellow;
    final text = failed
        ? "Couldn't save — your sets are still on this phone."
        : saving
            ? "Saving…"
            : saved
                ? "Saved"
                : "";
    if (text.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const Key("workout-save-status"),
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: failed ? gold : AppColors.txt,
        ),
      ),
    );
  }
}
