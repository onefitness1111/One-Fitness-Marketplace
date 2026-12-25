import "package:flutter/material.dart";
import "package:flutter/services.dart";

import "../theme/app_colors.dart";
import "../widgets/widgets.dart";
import "client_foreground.dart";
import "motion.dart";

class WorkoutCompleteStats {
  const WorkoutCompleteStats({
    required this.volume,
    required this.sets,
    required this.prs,
    required this.exercises,
    required this.streak,
  });

  final int volume;
  final int sets;
  final int prs;
  final int exercises;
  final int streak;
}

class WorkoutCompleteScreen extends StatefulWidget {
  const WorkoutCompleteScreen({
    super.key,
    required this.stats,
    required this.onDone,
    this.share,
  });

  final WorkoutCompleteStats stats;
  final VoidCallback onDone;

  /// "Share to socials", when the finished session can be sent.
  final Widget? share;

  @override
  State<WorkoutCompleteScreen> createState() => _WorkoutCompleteScreenState();
}

class _WorkoutCompleteScreenState extends State<WorkoutCompleteScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: motionAthletic,
  );

  @override
  void initState() {
    super.initState();
    ClientForeground.pushBlock();
    HapticFeedback.mediumImpact();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (reduceMotionOf(context)) {
        _c.value = 1;
      } else {
        _c.forward();
      }
    });
  }

  @override
  void dispose() {
    ClientForeground.popBlock();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final gold = AppColors.statusYellow;
    return Material(
      color: AppColors.bg,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: AnimatedBuilder(
            animation: _c,
            builder: (context, _) {
              final raw = reduceMotionOf(context) ? 1.0 : _c.value;
              final t = motionLuxuryCurve.transform(raw);
              final s = widget.stats;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Spacer(),
                  CrispEntrance(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "WORKOUT COMPLETE",
                          style: TextStyle(
                            color: gold,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.5,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          "Workout complete",
                          style: TextStyle(
                            color: AppColors.txt,
                            fontSize: 28,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  CrispEntrance(
                    index: 1,
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                      decoration: BoxDecoration(
                        color: AppColors.card,
                        border: Border.all(color: AppColors.line),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        children: [
                          _Stat("Volume", (s.volume * t).round().toString()),
                          _Stat("Sets", (s.sets * t).round().toString()),
                          _Stat(
                            "PRs",
                            (s.prs * t).round().toString(),
                            accent: s.prs > 0 ? gold : null,
                          ),
                          _Stat(
                            "Exercises",
                            (s.exercises * t).round().toString(),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  CrispEntrance(
                    index: 2,
                    child: Row(
                      children: [
                        SizedBox(
                          width: 54,
                          height: 54,
                          child: CircularProgressIndicator(
                            value:
                                (s.streak <= 0
                                    ? 0
                                    : (s.streak / 7).clamp(0.0, 1.0)) *
                                t,
                            strokeWidth: 3,
                            color: gold,
                            backgroundColor: AppColors.line,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          "${s.streak} day streak",
                          style: TextStyle(
                            color: AppColors.txt,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  if (widget.share != null) ...[
                    widget.share!,
                    const SizedBox(height: 10),
                  ],
                  BtnGold(
                    full: true,
                    onPressed: widget.onDone,
                    child: const Text("Done"),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, {this.accent});
  final String label;
  final String value;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(color: AppColors.mute, fontSize: 14),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              color: accent ?? AppColors.txt,
              fontSize: 22,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}
