import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../core/feature_flags.dart";
import "../../../core/motion/crisp_entrance.dart";
import "../../../core/motion/morph_origin.dart";
import "../../../core/motion/motion.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/widgets/avatar.dart";
import "../../../core/widgets/tap_highlight.dart";
import "../../../data/models/live_session.dart";
import "../../../data/providers/beep_providers.dart";

/// One person on the coach's live-session client strip.
class CoachLiveClient {
  const CoachLiveClient({
    required this.id,
    required this.name,
    this.photo,
  });

  final String id;
  final String name;
  final String? photo;

  String get firstName {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return "?";
    return trimmed.split(RegExp(r"\s+")).first;
  }
}

/// The open beep that should light this client's tile, if any.
///
/// Spot jumps ahead of Help. Done is never open, so it never badges a tile.
Beep? openBeepForLiveClient({
  required List<Beep> beeps,
  required String clientId,
  required String trainerId,
}) {
  Beep? best;
  for (final beep in beeps) {
    if (!beep.isOpen) continue;
    if (beep.clientId != clientId) continue;
    if (trainerId.isNotEmpty && beep.trainerId != trainerId) continue;
    if (best == null || compareBeepPriority(beep, best) < 0) best = beep;
  }
  return best;
}

/// Top strip of client tiles on a coach-led live session.
///
/// The coach taps a tile to open that client's program. While Beep Your
/// Coach is on, an unacknowledged Spot (or any other open beep) paints a
/// gold badge on that client's tile so the coach can see who needs them
/// without leaving the workout they are already logging.
class CoachLiveClientSwitcher extends ConsumerWidget {
  const CoachLiveClientSwitcher({
    super.key,
    required this.clients,
    required this.selectedClientId,
    required this.trainerId,
    required this.onSelect,
  });

  final List<CoachLiveClient> clients;
  final String selectedClientId;
  final String trainerId;
  final void Function(String clientId, MorphOrigin? origin) onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final beeps = kBeepYourCoachEnabled ? ref.watch(beepsProvider) : const <Beep>[];
    return SizedBox(
      height: 72,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        itemCount: clients.length,
        separatorBuilder: (context, i) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final client = clients[i];
          final active = client.id == selectedClientId;
          final open = openBeepForLiveClient(
            beeps: beeps,
            clientId: client.id,
            trainerId: trainerId,
          );
          return _CoachLiveClientTile(
            client: client,
            active: active,
            openBeep: open,
            onSelect: active ? null : onSelect,
          );
        },
      ),
    );
  }
}

class _CoachLiveClientTile extends StatelessWidget {
  const _CoachLiveClientTile({
    required this.client,
    required this.active,
    required this.openBeep,
    required this.onSelect,
  });

  final CoachLiveClient client;
  final bool active;
  final Beep? openBeep;
  final void Function(String clientId, MorphOrigin? origin)? onSelect;

  @override
  Widget build(BuildContext context) {
    final spotting = openBeep != null;
    final borderColor = spotting
        ? AppColors.gold
        : (active ? AppColors.gold : AppColors.line);
    return TapHighlight(
      key: ValueKey("live-client-tile-${client.id}"),
      onTapFrom: onSelect == null
          ? null
          : (chip) => onSelect!(
                client.id,
                MorphOrigin.capture(chip, radius: BorderRadius.circular(10)),
              ),
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: motionDurationOf(context, motionLuxury),
        curve: motionLuxuryCurve,
        width: 80,
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
        decoration: BoxDecoration(
          color: active ? AppColors.gold : AppColors.card,
          border: Border.all(
            color: borderColor,
            width: spotting ? 1.6 : 1,
          ),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Avatar(
                  src: client.photo,
                  name: client.name,
                  size: 26,
                  active: active || spotting,
                ),
                const SizedBox(height: 3),
                Text(
                  client.firstName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                    color: active ? AppColors.onGold : AppColors.mute,
                  ),
                ),
              ],
            ),
            Positioned(
              top: -6,
              right: -4,
              child: IgnorePointer(
                child: AnimatedSwitcher(
                  duration: motionDurationOf(context, motionLuxury),
                  switchInCurve: motionLuxuryCurve,
                  switchOutCurve: motionLuxuryCurve,
                  transitionBuilder: (child, animation) {
                    return FadeTransition(
                      opacity: animation,
                      child: child,
                    );
                  },
                  child: spotting
                      ? _SpotTileBadge(
                          key: ValueKey("live-client-spot-badge-${client.id}"),
                          label: openBeep!.kind == BeepKind.spot ? "SPOT" : "HELP",
                          onActiveTile: active,
                        )
                      : const SizedBox.shrink(key: ValueKey("live-client-spot-clear")),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact gold "SPOT" badge. Entrance and pulse stay on the shared
/// 300–500ms ease-out kit, with no bounce.
class _SpotTileBadge extends StatefulWidget {
  const _SpotTileBadge({
    super.key,
    required this.label,
    required this.onActiveTile,
  });

  final String label;
  final bool onActiveTile;

  @override
  State<_SpotTileBadge> createState() => _SpotTileBadgeState();
}

class _SpotTileBadgeState extends State<_SpotTileBadge>
    with SingleTickerProviderStateMixin {
  AnimationController? _pulse;
  bool _pulsed = false;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(vsync: this, duration: motionLuxury, value: 1);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final pulse = _pulse;
    if (pulse == null) return;
    if (reduceMotionOf(context)) {
      pulse.stop();
      pulse.value = 1;
      return;
    }
    if (_pulsed) return;
    _pulsed = true;
    pulse.reverse().whenComplete(() {
      if (!mounted) return;
      _pulse?.forward();
    });
  }

  @override
  void dispose() {
    final pulse = _pulse;
    _pulse = null;
    pulse?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fill = widget.onActiveTile ? AppColors.card : AppColors.gold;
    final ink = widget.onActiveTile ? AppColors.gold : AppColors.onGold;
    final badge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppColors.gold, width: 1),
      ),
      child: Text(
        widget.label,
        style: TextStyle(
          fontSize: 8.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.4,
          height: 1.1,
          color: ink,
        ),
      ),
    );

    if (reduceMotionOf(context)) return badge;

    final pulse = _pulse;
    final pulsed = pulse == null
        ? badge
        : AnimatedBuilder(
            animation: pulse,
            builder: (context, child) {
              final t = motionLuxuryCurve.transform(pulse.value);
              return Opacity(
                opacity: 0.82 + (0.18 * t),
                child: child,
              );
            },
            child: badge,
          );

    return CrispEntrance(offset: 8, child: pulsed);
  }
}
