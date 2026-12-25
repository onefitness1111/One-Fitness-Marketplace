import "package:flutter/material.dart";

import "../../../core/motion/crisp_entrance.dart";
import "../../../core/programs/client_tips.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/widgets/app_card.dart";

/// Shown on a client's program when a coach wrote tips. Hidden when blank.
class ProgramTipsCard extends StatelessWidget {
  const ProgramTipsCard({super.key, required this.tips});

  final String? tips;

  @override
  Widget build(BuildContext context) {
    final text = clientProgramTips(tips);
    if (text == null) return const SizedBox.shrink();
    return CrispEntrance(
      child: AppCard(
        key: const Key("program-tips"),
        borderColor: AppColors.line,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "Tips",
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: AppColors.statusYellow,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              text,
              style: TextStyle(fontSize: 13, height: 1.4, color: AppColors.txt),
            ),
          ],
        ),
      ),
    );
  }
}
