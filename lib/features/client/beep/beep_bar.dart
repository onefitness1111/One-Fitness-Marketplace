import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";

import "../../../core/feature_flags.dart";
import "../../../core/motion/crisp_entrance.dart";
import "../../../core/motion/motion.dart";
import "../../../core/motion/smooth_collapse.dart";
import "../../../core/motion/tactile_press.dart";
import "../../../core/session/login_prompts.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/widgets/session_timer.dart";
import "../../../core/widgets/tap_highlight.dart";
import "../../../data/models/live_session.dart";
import "../../../data/providers/beep_providers.dart";
import "../../../data/providers/client_providers.dart";

/// Subtle gold edge for the live-session cards. Never a heavy gold fill.
Color get beepGoldHint => AppColors.statusYellow.withValues(alpha: 0.42);

/// The gym is large and a coach running a semi-private session can't watch
/// everyone at once. This is how a client asks for a spot without crossing
/// the floor to find them.
///
/// Only rendered while the coach actually has the session running — see
/// [coachLedDaysProvider] and [liveSessionsProvider]. Nothing here decides
/// eligibility on its own: the database re-checks that the session is live
/// and one this client is booked into before it will accept a beep at all.
///
/// The client UI is Spot-only. [BeepKind.help] and [BeepKind.done] stay on
/// the model so older rows still parse.
class BeepBar extends ConsumerStatefulWidget {
  const BeepBar({
    super.key,
    required this.exerciseNames,
    required this.focusIndex,
    this.fullView = false,
    this.sendSpot,
    this.cancelBeep,
  });

  /// Every exercise in the day, so a Spot can name the right one.
  final List<String> exerciseNames;

  /// Where the client is in the one-at-a-time view. In Full view they're
  /// scrolling freely, so this is only a starting guess.
  final int focusIndex;

  final bool fullView;

  /// Test seam. Production sends through [SupabaseService.sendBeep].
  final Future<Beep?> Function({
    required String sessionRunId,
    required String trainerId,
    required BeepKind kind,
    String? exercise,
  })? sendSpot;

  /// Test seam. Production cancels through [SupabaseService.cancelBeep].
  final Future<void> Function(String beepId)? cancelBeep;

  @override
  ConsumerState<BeepBar> createState() => _BeepBarState();
}

class _BeepBarState extends ConsumerState<BeepBar> {
  late int _exerciseIndex = widget.focusIndex.clamp(
    0,
    widget.exerciseNames.isEmpty ? 0 : widget.exerciseNames.length - 1,
  );
  bool _sending = false;

  @override
  void didUpdateWidget(covariant BeepBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focusIndex != oldWidget.focusIndex && !widget.fullView) {
      _exerciseIndex = widget.focusIndex.clamp(
        0,
        widget.exerciseNames.isEmpty ? 0 : widget.exerciseNames.length - 1,
      );
    }
  }

  String? get _exercise =>
      _exerciseIndex >= 0 && _exerciseIndex < widget.exerciseNames.length
          ? widget.exerciseNames[_exerciseIndex]
          : null;

  Future<void> _sendSpot(LiveSession run) async {
    if (_sending) return;
    if (LoginPrompts.claim()) return;
    motionHapticLight(context);
    setState(() => _sending = true);
    try {
      final send = widget.sendSpot;
      final beep = send != null
          ? await send(
              sessionRunId: run.id,
              trainerId: run.trainerId,
              kind: BeepKind.spot,
              exercise: _exercise,
            )
          : await SupabaseService.sendBeep(
              sessionRunId: run.id,
              trainerId: run.trainerId,
              kind: BeepKind.spot,
              exercise: _exercise,
            );
      if (beep != null) ref.read(beepsProvider.notifier).apply(beep);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Coach notified"),
          duration: Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Couldn't reach your coach — try again.")),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _cancel(Beep beep) async {
    try {
      final cancel = widget.cancelBeep;
      if (cancel != null) {
        await cancel(beep.id);
      } else {
        await SupabaseService.cancelBeep(beep.id);
      }
      ref.read(beepsProvider.notifier).apply(beep.copyWith(
            cancelledAt: DateTime.now().toUtc().toIso8601String(),
          ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Couldn't cancel that — try again.")),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!kBeepYourCoachEnabled) return const SizedBox.shrink();
    final clientId = ref.watch(clientInfoProvider).id;
    final coachLed = ref.watch(coachLedDaysProvider.notifier).forClient(clientId);
    ref.watch(coachLedDaysProvider);
    // A booked clock by itself is not enough. Beep is only on while a coach
    // has started this client's program day, including from Log workout.
    if (coachLed == null) return const SizedBox.shrink();
    final booked = ref.watch(liveSessionsProvider.notifier).beepable;
    ref.watch(liveSessionsProvider);
    final run = booked ??
        LiveSession(
          id: coachLed.fallbackRunId,
          trainerId: coachLed.trainerId ?? "",
          date: isoToday(),
          slotMin: 0,
          sessionType: "log-workout",
          startedAt: DateTime.now().toUtc().toIso8601String(),
        );
    if (run.trainerId.isEmpty) return const SizedBox.shrink();

    final mine = ref.watch(beepsProvider.notifier).mineFor(clientId);
    ref.watch(beepsProvider);
    final standingSpot = mine.where((b) => b.kind == BeepKind.spot).toList();
    // Older Help / Done rows can still be standing. Keep a cancel path so
    // they never stick, without putting those actions back on the client UI.
    final leftover = mine
        .where((b) => b.kind != BeepKind.spot && (b.kind != BeepKind.done || !_isStale(b)))
        .toList();
    final spot = standingSpot.isEmpty ? null : standingSpot.first;
    final showChips = widget.fullView && widget.exerciseNames.length > 1 && spot == null;

    return CrispEntrance(
      child: Container(
        key: const Key("beep-bar-card"),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: AppColors.card,
          border: Border.all(color: beepGoldHint),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    "Need a spot?",
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: AppColors.txt,
                    ),
                  ),
                ),
                SessionTimer(run: run, compact: true),
                const SizedBox(width: 8),
                Text(
                  _sessionLabel(run),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.mute,
                    letterSpacing: 0.2,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            AnimatedSwitcher(
              duration: motionDurationOf(context, motionLuxury),
              switchInCurve: motionLuxuryCurve,
              switchOutCurve: motionLuxuryCurve,
              child: spot != null
                  ? _StandingSpot(
                      key: const ValueKey("standing-spot"),
                      beep: spot,
                      onCancel: () => _cancel(spot),
                    )
                  : Column(
                      key: const ValueKey("spot-idle"),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SmoothCollapse(
                          visible: showChips,
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _ExerciseChips(
                              names: widget.exerciseNames,
                              selected: _exerciseIndex,
                              onSelect: (i) => setState(() => _exerciseIndex = i),
                            ),
                          ),
                        ),
                        _SpotButton(
                          sending: _sending,
                          onPressed: _sending ? null : () => _sendSpot(run),
                        ),
                      ],
                    ),
            ),
            for (final beep in leftover)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _StandingSpot(beep: beep, onCancel: () => _cancel(beep)),
              ),
          ],
        ),
      ),
    );
  }

  /// A Done is information, not a request — it stops being worth showing the
  /// client once a little time has passed.
  bool _isStale(Beep b) {
    final at = b.createdAtTime;
    return at != null && DateTime.now().difference(at) > const Duration(seconds: 30);
  }
}

String _sessionLabel(LiveSession run) {
  final raw = run.sessionType.trim();
  if (raw.isEmpty || raw == "log-workout") return "Semi-private";
  return raw
      .split(RegExp(r"[-_]"))
      .where((part) => part.isNotEmpty)
      .map((part) => "${part[0].toUpperCase()}${part.substring(1)}")
      .join("-");
}

class _SpotButton extends StatelessWidget {
  const _SpotButton({required this.sending, required this.onPressed});

  final bool sending;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return TactilePress.button(
      enabled: onPressed != null,
      child: TapHighlight(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 46,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.bg,
            border: Border.all(color: beepGoldHint),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(LucideIcons.bell, size: 17, color: AppColors.txt),
              const SizedBox(width: 8),
              Text(
                sending ? "Beeping…" : "Beep Your Coach",
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: AppColors.txt,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExerciseChips extends StatelessWidget {
  const _ExerciseChips({
    required this.names,
    required this.selected,
    required this.onSelect,
  });

  final List<String> names;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: names.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (ctx, i) {
          final on = i == selected;
          return TapHighlight(
            onTap: () => onSelect(i),
            selected: on,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: on ? AppColors.selectedOverlay : AppColors.bg,
                border: Border.all(color: on ? beepGoldHint : AppColors.line),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                names[i],
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: on ? AppColors.txt : AppColors.mute,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// What the client sees after beeping, with the way to take it back.
class _StandingSpot extends StatelessWidget {
  const _StandingSpot({super.key, required this.beep, required this.onCancel});
  final Beep beep;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    if (beep.isCancelled) return const SizedBox.shrink();
    final coming = beep.isAcknowledged && beep.kind != BeepKind.done;
    final status = coming ? "Coach is coming" : "Coach notified";
    final accent = coming ? AppColors.statusGreen : AppColors.txt;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.bg,
        border: Border.all(
          color: coming
              ? AppColors.statusGreen.withValues(alpha: 0.55)
              : AppColors.line,
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(LucideIcons.check, size: 14, color: accent),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              beep.exercise == null ? status : "$status · ${beep.exercise}",
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: accent,
              ),
            ),
          ),
          TextButton(
            onPressed: onCancel,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.mute,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(44, 32),
            ),
            child: const Text("Cancel", style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}
