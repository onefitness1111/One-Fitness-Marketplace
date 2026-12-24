import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";

import "../../../core/health/health_stats.dart";
import "../../../core/health/whoop_link.dart";
import "../../../core/motion/fluid_action_button.dart";
import "../../../core/motion/fluid_sheet.dart";
import "../../../core/motion/sheet_chrome.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/theme/text_scale.dart";
import "../../../core/widgets/app_card.dart";

/// Explains the source, then returns its id. The system permission sheet
/// is the caller's next step, and only for an option that can actually connect.
/// WHOOP returns "whoop" after the notice, or "whoop_disconnect" when linked.
/// Apple Watch and Oura Ring return "apple_health" so they share the same
/// HealthKit / Health Connect flow as the main phone-health card.
Future<String?> showConnectDeviceSheet(
  BuildContext context, {
  required HealthPlatform platform,
  WhoopLinkStatus whoop = const WhoopLinkStatus.disconnected(),
  DateTime? now,
  bool healthConnected = false,
  bool connecting = false,
}) {
  return showFluidSheet<String>(
    context: context,
    background: AppColors.bg,
    builder: (ctx) => ConnectDeviceSheet(
      platform: platform,
      whoop: whoop,
      now: now,
      healthConnected: healthConnected,
      connecting: connecting,
    ),
  );
}

class ConnectDeviceSheet extends StatefulWidget {
  const ConnectDeviceSheet({
    super.key,
    required this.platform,
    this.whoop = const WhoopLinkStatus.disconnected(),
    this.now,
    this.healthConnected = false,
    this.connecting = false,
  });

  final HealthPlatform platform;
  final WhoopLinkStatus whoop;
  final DateTime? now;

  /// True when Apple Health or Health Connect is already linked on this phone.
  final bool healthConnected;

  /// True while the parent is already asking the system for health access.
  final bool connecting;

  @override
  State<ConnectDeviceSheet> createState() => _ConnectDeviceSheetState();
}

class _ConnectDeviceSheetState extends State<ConnectDeviceSheet> {
  bool _healthBusy = false;

  bool get _healthLocked => widget.connecting || _healthBusy;

  bool get _ios => widget.platform == HealthPlatform.ios;

  String get _phoneHealthId => _ios ? "apple_health" : "health_connect";

  Future<void> _connectPhoneHealth() async {
    if (_healthLocked || widget.healthConnected) return;
    setState(() => _healthBusy = true);
    if (!mounted) return;
    Navigator.pop(context, _phoneHealthId);
  }

  @override
  Widget build(BuildContext context) {
    final options = connectOptions(widget.platform);
    final hostedInSheet = context.findAncestorWidgetOfExactType<SheetChrome>() != null;
    return Material(
      color: AppColors.bg,
      child: SafeArea(
        key: const Key("connect-device-safe-area"),
        // A modal sheet already sits below the status bar. A full-screen
        // host still needs the top inset so scrolled cards never paint
        // behind the clock or battery.
        top: !hostedInSheet,
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final bounded = constraints.hasBoundedHeight;
            final list = SingleChildScrollView(
              key: const Key("connect-device-scroll"),
              clipBehavior: Clip.hardEdge,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < options.length; i++) ...[
                    if (i > 0) const SizedBox(height: 8),
                    if (options[i].id == "whoop")
                      _WhoopTile(status: widget.whoop, now: widget.now ?? DateTime.now())
                    else
                      _OptionTile(
                        option: options[i],
                        platform: widget.platform,
                        healthConnected: widget.healthConnected,
                        healthBusy: _healthLocked,
                        onConnectPhoneHealth: _connectPhoneHealth,
                      ),
                  ],
                  const SizedBox(height: 8),
                  Center(
                    child: TextButton(
                      onPressed: _healthLocked ? null : () => Navigator.pop(context),
                      child: const Text("Not now"),
                    ),
                  ),
                ],
              ),
            );
            return Column(
              mainAxisSize: bounded ? MainAxisSize.max : MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ConnectDeviceHeader(connecting: _healthLocked && !widget.healthConnected),
                if (bounded) Expanded(child: list) else list,
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Solid bar that stays put while the device cards scroll, so titles never
/// slide under the status bar or the sheet handle.
class _ConnectDeviceHeader extends StatelessWidget {
  const _ConnectDeviceHeader({required this.connecting});

  final bool connecting;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      key: const Key("connect-device-header"),
      color: AppColors.bg,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text("Connect a device", style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(
              connecting
                  ? "Asking the phone for health access…"
                  : "Choose a source. This is read only, and your coach sees nothing until you turn sharing on.",
              style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.mute),
            ),
            const SizedBox(height: 8),
            Divider(height: 1, thickness: 1, color: AppColors.line),
          ],
        ),
      ),
    );
  }
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.option,
    required this.platform,
    required this.healthConnected,
    required this.healthBusy,
    required this.onConnectPhoneHealth,
  });

  final ConnectOption option;
  final HealthPlatform platform;
  final bool healthConnected;
  final bool healthBusy;
  final Future<void> Function() onConnectPhoneHealth;

  bool get _phoneHealthCard => option.id == "apple_health" || option.id == "health_connect";

  /// Watch and Oura have no login of their own. On iPhone they ride Apple Health.
  bool get _viaAppleHealth =>
      platform == HealthPlatform.ios && (option.id == "apple_watch" || option.id == "oura");

  @override
  Widget build(BuildContext context) {
    final showHealthConnect = (_phoneHealthCard && option.canConnect && !healthConnected) ||
        (_viaAppleHealth && !healthConnected);
    final showHealthBadge = healthConnected && (_phoneHealthCard || _viaAppleHealth);
    final body = _bodyCopy();

    return AppCard(
      key: Key("device-card-${option.id}"),
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (option.comingSoon)
            AdaptiveTitleTrail(
              title: Row(
                children: [
                  Icon(_icon(option.id), size: 18, color: AppColors.txt),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(option.title, style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
              trail: Container(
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
            )
          else
            Row(
              children: [
                Icon(_icon(option.id), size: 18, color: AppColors.txt),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(option.title, style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
              ],
            ),
          if (showHealthBadge) ...[
            const SizedBox(height: 8),
            _HealthConnectedBadge(optionId: option.id, apple: platform == HealthPlatform.ios),
          ],
          const SizedBox(height: 6),
          Text(body, style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.mute)),
          if (showHealthConnect) ...[
            const SizedBox(height: 10),
            FluidActionButton(
              key: Key("connect-${option.id}"),
              ghost: true,
              full: true,
              busy: healthBusy,
              onPressed: healthBusy ? null : onConnectPhoneHealth,
              child: Text(
                _viaAppleHealth ? "Connect via Apple Health" : option.actionLabel!,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ] else if (option.canConnect && !_phoneHealthCard) ...[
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

  String _bodyCopy() {
    if (option.id == "oura" && platform == HealthPlatform.ios && healthConnected) {
      return "Oura comes in through Apple Health. Make sure Apple Health sync is turned on in the Oura app.";
    }
    if (option.id == "apple_watch" && healthConnected) {
      return "Watch data comes in through Apple Health. Wear your watch and keep Health access on.";
    }
    return option.body;
  }

  IconData _icon(String id) => switch (id) {
    "apple_health" => LucideIcons.apple,
    "apple_watch" => LucideIcons.watch,
    "health_connect" => LucideIcons.smartphone,
    "fitbit" => LucideIcons.activity,
    "whoop" => LucideIcons.heartPulse,
    "samsung" => LucideIcons.smartphone,
    "oura" => LucideIcons.circle,
    _ => LucideIcons.circle,
  };
}

/// Monochrome status with a small gold check. Never a filled gold pill.
class _HealthConnectedBadge extends StatelessWidget {
  const _HealthConnectedBadge({required this.optionId, required this.apple});

  final String optionId;
  final bool apple;

  @override
  Widget build(BuildContext context) {
    final label = apple ? "Connected via Apple Health" : "Connected via Health Connect";
    return Row(
      key: Key("$optionId-health-status"),
      children: [
        Icon(LucideIcons.check, size: 14, color: AppColors.gold),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.txt),
          ),
        ),
      ],
    );
  }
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
          if (status.connected)
            AdaptiveTitleTrail(
              title: Row(
                children: [
                  Icon(LucideIcons.heartPulse, size: 18, color: AppColors.gold),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text("WHOOP", style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
              trail: Text(
                "Connected",
                key: const Key("whoop-connected"),
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppColors.gold),
              ),
            )
          else
            Row(
              children: [
                Icon(LucideIcons.heartPulse, size: 18, color: AppColors.gold),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text("WHOOP", style: TextStyle(fontWeight: FontWeight.w800)),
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
              style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.gold),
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
