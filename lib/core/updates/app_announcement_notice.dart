import "package:flutter/material.dart";
import "package:url_launcher/url_launcher.dart";

import "../theme/app_colors.dart";
import "../widgets/widgets.dart";
import "app_announcement.dart";

/// Opens [url] in the system browser. Empty or invalid links are ignored.
Future<bool> openAnnouncementUrl(
  String url, {
  Future<bool> Function(Uri uri)? launch,
}) async {
  if (!announcementUrlReady(url)) return false;
  final uri = Uri.tryParse(url.trim());
  if (uri == null || !(uri.isScheme("http") || uri.isScheme("https"))) {
    return false;
  }
  try {
    final open = launch ??
        ((target) => launchUrl(target, mode: LaunchMode.externalApplication));
    return await open(uri);
  } catch (_) {
    return false;
  }
}

/// In-app notice a client sees after an owner update announcement.
class AppAnnouncementNotice extends StatelessWidget {
  const AppAnnouncementNotice({
    super.key,
    required this.announcement,
    required this.onUpdate,
    required this.onSkip,
  });

  final AppAnnouncement announcement;
  final VoidCallback onUpdate;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          "App update",
          style: TextStyle(
            color: AppColors.gold,
            fontSize: 12,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          announcement.message,
          style: TextStyle(
            color: AppColors.txt,
            fontSize: 16,
            fontWeight: FontWeight.w800,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 16),
        FluidActionButton(
          full: true,
          onPressed: onUpdate,
          child: const Text("Update now"),
        ),
        const SizedBox(height: 8),
        BtnGhost(
          full: true,
          onPressed: onSkip,
          child: const Text("Skip"),
        ),
      ],
    );
  }
}

/// Shows the notice. Skip and Update now both record the announcement id.
Future<void> showAppAnnouncementNotice(
  BuildContext context, {
  required AppAnnouncement announcement,
  AppAnnouncementStore? store,
  Future<bool> Function(Uri uri)? launch,
}) async {
  final skips = store ?? AppAnnouncementStore();
  await showFluidSheet<void>(
    context: context,
    background: AppColors.card,
    dismissible: false,
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: AppAnnouncementNotice(
        announcement: announcement,
        onUpdate: () async {
          await openAnnouncementUrl(announcement.url, launch: launch);
          await skips.skip(announcement.id);
          if (ctx.mounted) Navigator.of(ctx).pop();
        },
        onSkip: () async {
          await skips.skip(announcement.id);
          if (ctx.mounted) Navigator.of(ctx).pop();
        },
      ),
    ),
  );
}
