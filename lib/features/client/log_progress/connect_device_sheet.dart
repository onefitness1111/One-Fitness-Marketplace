import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";

import "../../../core/health/health_stats.dart";
import "../../../core/health/whoop_link.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/widgets/app_card.dart";

/// Explains the source, then returns its id. The system permission sheet
/// is the caller's next step, and only for an option that can actually connect.
/// WHOOP returns "whoop" after the notice, or "whoop_disconnect" when linked.
Future<String?> showConnectDeviceSheet(
  BuildContext context, {
  required HealthPlatform platform,
  WhoopLinkStatus whoop = const WhoopLinkStatus.disconnected(),
  DateTime? now,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.bg,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
    builder: (ctx) => ConnectDeviceSheet(platform: platform, whoop: whoop, now: now),
  );
}

class ConnectDeviceSheet extends StatelessWidget {
  const ConnectDeviceSheet({
    super.key,
    required this.platform,
    this.whoop = const WhoopLinkStatus.disconnected(),
    this.now,
  });

  final HealthPlatform platform;
  final WhoopLinkStatus whoop;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final options = connectOptions(platform);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(4)),
              ),
            ),
            const SizedBox(height: 14),
            const Text("Connect a device", style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(
              "Choose a source. This is read only, and your coach sees nothing until you turn sharing on.",
              style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.mute),
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < options.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              if (options[i].id == "whoop")
                _WhoopTile(status: whoop, now: now ?? DateTime.now())
              else
                _OptionTile(option: options[i]),
            ],
            const SizedBox(height: 8),
            Center(
              child: TextButton(onPressed: () => Navigator.pop(context), child: const Text("Not now")),
            ),
          ],
        ),
      ),
    );
  }
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({required this.option});

  final ConnectOption option;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(_icon(option.id), size: 18, color: AppColors.txt),
              const SizedBox(width: 8),
              Expanded(
                child: Text(option.title, style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
              if (option.comingSoon)
                Container(
                  key: const Key("fitbit-coming-soon"),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    border: Border.all(color: AppColors.line),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    "Coming soon",
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.mute),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(option.body, style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.mute)),
          if (option.canConnect) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: Key("connect-${option.id}"),
                onPressed: () => Navigator.pop(context, option.id),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.txt,
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(option.actionLabel!, style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  IconData _icon(String id) => switch (id) {
    "apple_health" => LucideIcons.apple,
    "apple_watch" => LucideIcons.watch,
    "health_connect" => LucideIcons.smartphone,
    "fitbit" => LucideIcons.activity,
    "whoop" => LucideIcons.heartPulse,
    "samsung" => LucideIcons.smartphone,
    _ => LucideIcons.circle,
  };
}

class _WhoopTile extends StatelessWidget {
  const _WhoopTile({required this.status, required this.now});

  final WhoopLinkStatus status;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final error = status.error == null ? null : whoopErrorMessage(status.error);
    return AppCard(
      key: const Key("whoop-tile"),
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.heartPulse, size: 18, color: AppColors.gold),
              const SizedBox(width: 8),
              const Expanded(
                child: Text("WHOOP", style: TextStyle(fontWeight: FontWeight.w800)),
              ),
              if (status.connected)
                Text(
                  "Connected",
                  key: const Key("whoop-connected"),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppColors.gold),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            status.connected ? whoopConnectedLine(status.lastSyncedAt, now) : kWhoopNotice,
            key: status.connected ? const Key("whoop-last-synced") : const Key("whoop-notice-copy"),
            style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.mute),
          ),
          if (error != null) ...[
            const SizedBox(height: 6),
            Text(
              error,
              key: const Key("whoop-error"),
              style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.danger),
            ),
          ],
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: status.connected
                ? TextButton(
                    key: const Key("disconnect-whoop"),
                    onPressed: () => Navigator.pop(context, "whoop_disconnect"),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.mute,
                      padding: EdgeInsets.zero,
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text("Disconnect", style: TextStyle(fontWeight: FontWeight.w800)),
                  )
                : TextButton(
                    key: const Key("connect-whoop"),
                    onPressed: () async {
                      final agreed = await showWhoopNotice(context);
                      if (agreed && context.mounted) Navigator.pop(context, "whoop");
                    },
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.gold,
                      padding: EdgeInsets.zero,
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text("Connect WHOOP", style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
          ),
        ],
      ),
    );
  }
}

Future<bool> showWhoopNotice(BuildContext context) async {
  final agreed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const Key("whoop-notice"),
      backgroundColor: AppColors.card,
      title: const Text("Connect WHOOP"),
      content: const Text(kWhoopNotice),
      actions: [
        TextButton(
          key: const Key("whoop-notice-cancel"),
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text("Not now"),
        ),
        TextButton(
          key: const Key("whoop-notice-continue"),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text("Continue"),
        ),
      ],
    ),
  );
  return agreed == true;
}
