import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";

import "../../../core/theme/app_colors.dart";
import "../../../data/providers/program_build.dart";

/// In-progress, ready, or failed program build for this client.
///
/// Stays up across tabs. Leaving the client and opening them again shows
/// the same line, because the build is tracked for the client, not the screen.
class ProgramBuildBanner extends ConsumerWidget {
  const ProgramBuildBanner({super.key, required this.clientId});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(programBuildProvider)[clientId];
    if (status == null) return const SizedBox.shrink();
    final notice = status.notice;
    if (!status.running && (notice == null || notice.isEmpty)) return const SizedBox.shrink();
    final text = status.running ? programBuildInProgressText : notice!;
    final failed = !status.running && !status.ok;
    return Container(
      key: const Key("program-build-banner"),
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: AppColors.gold.withValues(alpha: 0.08),
        border: Border.all(color: failed ? AppColors.line : AppColors.gold),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              status.running
                  ? LucideIcons.loader
                  : (status.ok ? LucideIcons.circleCheck : LucideIcons.triangleAlert),
              size: 16,
              color: AppColors.gold,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                fontWeight: FontWeight.w600,
                color: failed ? AppColors.errorText : AppColors.txt,
              ),
            ),
          ),
          if (!status.running)
            IconButton(
              key: const Key("program-build-dismiss"),
              tooltip: "Dismiss",
              visualDensity: VisualDensity.compact,
              onPressed: () => ref.read(programBuildProvider.notifier).dismiss(clientId),
              icon: Icon(LucideIcons.x, size: 16, color: AppColors.mute),
            ),
        ],
      ),
    );
  }
}
