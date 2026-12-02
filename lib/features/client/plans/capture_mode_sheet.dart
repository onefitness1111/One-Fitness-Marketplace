import "package:flutter/material.dart";

import "../../../core/theme/app_colors.dart";

/// Which camera path the client picked from the Take a pic tab.
enum CaptureMode { photo, barcode }

/// The sheet opened by Take a pic.
///
/// Photo keeps the plate photo the log already uses. Scan barcode is the
/// other way onto that same log.
class CaptureModeSheet extends StatelessWidget {
  const CaptureModeSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Material(
      color: AppColors.card,
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 12, 18, 18 + bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.line,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              "Take a photo",
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: AppColors.txt,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              "Photograph the plate, or scan a barcode on the package.",
              style: TextStyle(fontSize: 13, height: 1.4, color: AppColors.mute),
            ),
            const SizedBox(height: 16),
            _ModeCard(
              key: const Key("capture-mode-photo"),
              icon: Icons.photo_camera_outlined,
              title: "Photo",
              body: "The plate photo. Correct the estimate, then log it.",
              onTap: () => Navigator.pop(context, CaptureMode.photo),
            ),
            const SizedBox(height: 10),
            _ModeCard(
              key: const Key("capture-mode-barcode"),
              icon: Icons.qr_code_scanner,
              title: "Scan barcode",
              body: "Look up the package and confirm the serving.",
              onTap: () => Navigator.pop(context, CaptureMode.barcode),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeCard extends StatelessWidget {
  const _ModeCard({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String body;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.bg,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.gold),
          ),
          child: Row(
            children: [
              Icon(icon, color: AppColors.gold, size: 26),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppColors.txt,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      body,
                      style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.mute),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
