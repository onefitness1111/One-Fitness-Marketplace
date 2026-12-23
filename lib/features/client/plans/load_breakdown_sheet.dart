import "package:flutter/material.dart";

import "../../../core/motion/fluid_sheet.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/load_breakdown.dart";
import "../../../core/utils/weight_logging_prefs.dart";

/// Opens the plate or dumbbell loading sheet for a stored total weight.
void showLoadBreakdownSheet(
  BuildContext context, {
  required LoadKind kind,
  required double? totalLbs,
  WeightLoggingPrefs? prefs,
}) {
  final breakdown = loadBreakdownFor(
    kind: kind,
    totalLbs: totalLbs,
    prefs: prefs ?? WeightLoggingStore.instance.prefs,
  );
  if (breakdown == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text("Loading breakdown is for a barbell or a pair of dumbbells.")),
    );
    return;
  }
  showFluidSheet<void>(
    context: context,
    background: AppColors.card,
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            breakdown.title,
            style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w800, fontSize: 16),
          ),
          const SizedBox(height: 6),
          Text(breakdown.subtitle, style: TextStyle(color: AppColors.mute, fontSize: 12, height: 1.35)),
          const SizedBox(height: 10),
          Text(
            breakdown.body,
            style: TextStyle(color: AppColors.txt, fontSize: 15, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    ),
  );
}
