import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";

import "../motion/button_to_progress.dart";
import "../theme/app_colors.dart";
import "../widgets/app_buttons.dart";
import "suggested_days.dart";

/// The client's "Suggested to reach your goal" meter.
///
/// Five segments. Committed days are filled solid. Suggested days use the
/// gold accent. At 5 or more committed days the bar is full, with no
/// suggested segments. A safety stop hides it.
class SuggestedDaysMeter extends StatelessWidget {
  const SuggestedDaysMeter({
    super.key,
    required this.committed,
    required this.suggested,
    required this.hasSuggestedDays,
    this.hardStop = false,
    this.goalPhrase,
  });

  final int committed;
  final int suggested;
  final bool hasSuggestedDays;
  final bool hardStop;
  final String? goalPhrase;

  @override
  Widget build(BuildContext context) {
    if (!showSuggestedMeter(committed: committed, hasSuggestedDays: hasSuggestedDays, hardStop: hardStop)) {
      return const SizedBox.shrink();
    }
    final segments = meterSegments(committed: committed, suggested: suggested);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(LucideIcons.sparkles, size: 14, color: AppColors.gold),
            const SizedBox(width: 7),
            const Expanded(
              child: Text(
                "Suggested to reach your goal",
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            for (var i = 0; i < segments.length; i++) ...[
              if (i > 0) const SizedBox(width: 4),
              Expanded(
                child: Container(
                  key: Key("suggested-meter-segment-$i"),
                  height: 8,
                  decoration: BoxDecoration(
                    color: _fill(segments[i]),
                    borderRadius: BorderRadius.circular(4),
                    border: segments[i] == MeterSegment.empty ? Border.all(color: AppColors.line) : null,
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        Text(
          suggestedMeterLabel(committed: committed, suggested: suggested),
          key: const Key("suggested-meter-label"),
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(
            suggestedMeterDetail(committed: committed, goalPhrase: goalPhrase),
            style: TextStyle(fontSize: 11.5, color: AppColors.mute, height: 1.4),
          ),
        ),
      ],
    );
  }

  Color _fill(MeterSegment segment) {
    return switch (segment) {
      MeterSegment.committed => AppColors.txt,
      MeterSegment.suggested => AppColors.gold,
      MeterSegment.empty => AppColors.line,
    };
  }
}

/// Effort and minutes for one suggested card, plus the Start here tag.
class SuggestedDaySummary extends StatelessWidget {
  const SuggestedDaySummary({
    super.key,
    required this.title,
    this.effortLine,
    this.rationale,
    this.startHere = false,
  });

  final String title;
  final String? effortLine;
  final String? rationale;
  final bool startHere;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
        if (startHere)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Container(
              key: const Key("start-here-tag"),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.gold,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                "Start here",
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.onGold),
              ),
            ),
          ),
        if (effortLine != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              effortLine!,
              key: const Key("suggested-effort-line"),
              style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.3),
            ),
          ),
        if (rationale != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              rationale!,
              style: TextStyle(fontSize: 11.5, color: AppColors.mute, height: 1.4, fontStyle: FontStyle.italic),
            ),
          ),
      ],
    );
  }
}

/// Owner-only notice when the membership and the program disagree.
///
/// An upgrade offers one tap that creates a draft. A downgrade is a notice
/// with no button. Nothing here edits the program the client is following.
class PlanDaysBanner extends StatelessWidget {
  const PlanDaysBanner({
    super.key,
    required this.supported,
    required this.programmed,
    required this.owner,
    this.onCreateDraft,
    this.busy = false,
    this.busyLabel = "Creating draft…",
    this.building = false,
    this.failed = false,
    this.startedAt,
  });

  final int supported;
  final int programmed;
  final bool owner;
  final VoidCallback? onCreateDraft;
  final bool busy;
  final String busyLabel;
  final bool building;
  final bool failed;
  final DateTime? startedAt;

  @override
  Widget build(BuildContext context) {
    if (!owner || supported == programmed || programmed < 1) return const SizedBox.shrink();
    final upgrade = supported > programmed;
    return Container(
      key: const Key("plan-days-banner"),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: upgrade ? AppColors.gold : AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "Plan now supports $supported days; program has $programmed.",
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, height: 1.35),
          ),
          if (!upgrade)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                "The program is unchanged.",
                style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.35),
              ),
            ),
          if (upgrade) ...[
            const SizedBox(height: 8),
            building || failed
                ? ButtonToProgressBar(
                    running: building,
                    failed: failed,
                    startedAt: startedAt,
                    onPressed: busy ? null : onCreateDraft,
                    child: const Text("Create draft"),
                  )
                : BtnGold(
                    onPressed: busy ? null : onCreateDraft,
                    child: Text(busy ? busyLabel : "Create draft"),
                  ),
          ],
        ],
      ),
    );
  }
}
