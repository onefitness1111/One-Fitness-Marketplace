import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../core/supabase/supabase_service.dart";
import "../../../core/utils/workout_logging.dart";
import "../../../core/legal/health_sources.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/widgets/source_citations.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/motion/motion.dart";
import "../../../core/programs/exchange_exercise.dart";
import "../../../core/programs/program_edit.dart";
import "program_tips_card.dart";
import "weight_logging_settings.dart";
import "../../../core/motion/stagger_in.dart";
import "../../../core/utils/workout_week.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/client_record.dart";
import "../../../data/models/comm_message.dart";
import "../../../data/models/exercise_prescription.dart";
import "../../../data/models/program_day.dart";
import "../../../data/models/saved_program.dart";
import "../../../data/models/workout_log.dart";
import "../../../data/providers/client_providers.dart";
import "../../../core/feature_flags.dart";
import "../../../core/navigation/local_back_stack.dart";
import "../../shared/session_logger_view.dart";
import "../../../data/providers/beep_providers.dart";
import "../beep/beep_bar.dart";
import "../beep/client_live_session_layer.dart" show coachStartedWorkoutLabel;
import "../shell/client_shell_state.dart";

/// Mirrors ClientWorkoutWithNotes.jsx: overview day list -> active logging
/// session -> saved confirmation (SessionLoggerView, shared with the
/// coach's own Start Session flow — see trainer_home_screen.dart), plus a
/// per-exercise note that can be saved locally or sent straight into the
/// Chat log — a client-only concern, so it wraps the shared logger rather
/// than living inside it.
class WorkoutTab extends ConsumerStatefulWidget {
  const WorkoutTab({super.key});

  @override
  ConsumerState<WorkoutTab> createState() => _WorkoutTabState();
}

class _NoteTarget {
  const _NoteTarget({
    required this.progId,
    required this.dayId,
    required this.exId,
    required this.exName,
  });
  final String progId;
  final String dayId;
  final String exId;
  final String exName;
}

class _WorkoutTabState extends ConsumerState<WorkoutTab> {
  String? _loggingDayId;
  String? _openDayId;
  MorphOrigin? _origin;

  /// The program list's own scroll. A fresh visit starts at the top instead
  /// of inheriting another screen's offset.
  final ScrollController _programScroll = ScrollController(keepScrollOffset: false);

  @override
  void dispose() {
    _programScroll.dispose();
    super.dispose();
  }

  /// Coach-led days already opened here, so stepping back to the program
  /// isn't undone on the next rebuild.
  final Set<String> _followed = {};

  /// L2: when the coach starts a session, open that day in follow-along
  /// mode. Only a day from the active program the page shows; until the
  /// program has loaded this waits and tries again on the next build.
  void _followCoachLedDay(ClientRecord client) {
    final led = ref.read(coachLedDaysProvider.notifier).forClient(client.id);
    if (led == null || _followed.contains(led.dayId)) return;
    final days = visibleTrainingDays(programs: client.savedPrograms, liveDays: client.programDays, forClient: true);
    if (!days.any((d) => d.id == led.dayId)) return;
    _followed.add(led.dayId);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _loggingDayId = led.dayId);
    });
  }

  bool _isCoachLed(String clientId, String? dayId) {
    if (dayId == null) return false;
    return ref.read(coachLedDaysProvider.notifier).forClient(clientId)?.dayId == dayId;
  }

  Future<void> _saveSession(WorkoutLogEntry entry) async {
    final client = ref.read(clientRecordProvider);
    // Same id = the same live session: replace, never log it twice.
    final updatedLogs = [
      ...client.workoutLogs.where((l) => l.id != entry.id),
      entry,
    ];
    await SupabaseService.appendWorkoutLog(client.id, entry);
    final info = ref.read(clientInfoProvider);
    flagSessionSwaps(
      entry: entry,
      clientName: info.name,
    );
    await SupabaseService.awardAutomaticPoints(
      client.id,
      "workout_streak",
      "scan",
    );
    final freshBadges = await SupabaseService.loadMeritBadgesFor(client.id);
    ref
        .read(earnedBadgesProvider.notifier)
        .replaceForClient(client.id, freshBadges);
    ref
        .read(clientRecordProvider.notifier)
        .update(
          (r) => r.copyWith(
            workoutLogs: updatedLogs,
            loggedDates: r.loggedDates.contains(isoToday())
                ? r.loggedDates
                : [...r.loggedDates, isoToday()],
          ),
        );
  }

  /// The swap lands on this client's copy. The shared library is left alone.
  Future<void> _adoptSwap(ClientProgramCopy copy) async {
    final client = ref.read(clientRecordProvider);
    await SupabaseService.updateClientWorkoutProgram(
      client.id,
      savedPrograms: copy.savedPrograms,
      programDays: copy.programDays,
    );
    ref.read(clientRecordProvider.notifier).update(
          (r) => r.copyWith(savedPrograms: copy.savedPrograms, programDays: copy.programDays),
        );
  }

  void _openNoteSheet(_NoteTarget target, String? existingNote) {
    final controller = TextEditingController(text: "");
    showFluidSheet(
      context: context,
      background: AppColors.card,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final hasText = controller.text.trim().isNotEmpty;
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "Note on ${target.exName}",
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    "Your coach will be notified.",
                    style: TextStyle(fontSize: 12, color: AppColors.mute),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: controller,
                    maxLines: 4,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    autofocus: true,
                    style: TextStyle(color: AppColors.txt, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: "e.g. Left shoulder feels tight on this one",
                      hintStyle: TextStyle(color: AppColors.mute),
                      filled: true,
                      fillColor: AppColors.bg,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: AppColors.line),
                      ),
                    ),
                    onChanged: (_) => setSheetState(() {}),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: !hasText
                              ? null
                              : () {
                                  _saveNote(
                                    target,
                                    controller.text.trim(),
                                    sendToCoach: false,
                                  );
                                  Navigator.of(sheetContext).pop();
                                },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.gold,
                            side: BorderSide(color: AppColors.goldDim),
                            padding: const EdgeInsets.symmetric(vertical: 11),
                          ),
                          child: const Text(
                            "Save Note",
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: BtnGold(
                          onPressed: !hasText
                              ? null
                              : () {
                                  _saveNote(
                                    target,
                                    controller.text.trim(),
                                    sendToCoach: true,
                                  );
                                  Navigator.of(sheetContext).pop();
                                },
                          child: const Text(
                            "Send to Coach",
                            style: TextStyle(fontSize: 13),
                          ),
                        ),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    child: Text(
                      "Cancel",
                      style: TextStyle(color: AppColors.mute, fontSize: 12),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _saveNote(_NoteTarget target, String text, {required bool sendToCoach}) {
    ref.read(clientRecordProvider.notifier).update((r) {
      final updatedPrograms = r.savedPrograms.map((prog) {
        if (prog.id != target.progId) return prog;
        return prog.copyWith(
          programDays: prog.programDays.map((day) {
            if (day.id != target.dayId) return day;
            return day.copyWith(
              exercises: day.exercises
                  .map(
                    (ex) => ex.id == target.exId
                        ? ex.copyWith(
                            clientNoteText: text,
                            clientNoteAt: stamp(),
                          )
                        : ex,
                  )
                  .toList(),
            );
          }).toList(),
        );
      }).toList();

      var comms = r.comms;
      if (sendToCoach) {
        final entry = CommMessage(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          who: "client",
          text: "\u{1F4DD} Workout note on ${target.exName}: $text",
          at: stamp(),
          trainerId: null,
        );
        comms = [entry, ...comms];
      }
      return r.copyWith(savedPrograms: updatedPrograms, comms: comms);
    });

    if (sendToCoach && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("✓ Note sent to your coach.")),
      );
    }
  }

  Widget _exerciseFooter(
    SavedProgram prog,
    ProgramDay day,
    ExercisePrescription ex,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (ex.clientNoteText != null && ex.clientNoteText!.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.danger.withValues(alpha: 0.06),
              border: Border.all(color: AppColors.danger),
              borderRadius: BorderRadius.circular(7),
            ),
            child: Text(
              "\u{1F4DD} ${ex.clientNoteText}",
              style: TextStyle(fontSize: 12, color: AppColors.mute),
            ),
          ),
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: OutlinedButton(
              onPressed: () => _openNoteSheet(
                _NoteTarget(
                  progId: prog.id,
                  dayId: day.id,
                  exId: ex.id,
                  exName: ex.name,
                ),
                ex.clientNoteText,
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.mute,
                side: BorderSide(color: AppColors.line),
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                ex.clientNoteText != null && ex.clientNoteText!.isNotEmpty
                    ? "\u{1F4DD} Edit Note"
                    : "+ Note",
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final client = ref.watch(clientRecordProvider);
    ref.watch(coachLedDaysProvider);
    _followCoachLedDay(client);
    final Widget? detail = _loggingDayId == null
        ? null
        : LocalBackScope(
            isOpen: true,
            onBack: () => setState(() {
              _loggingDayId = null;
              _origin = null;
            }),
            child: Column(
        children: [
          if (_isCoachLed(client.id, _loggingDayId))
            const _CoachLedBanner(),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() {
                _loggingDayId = null;
                _origin = null;
              }),
              icon: Icon(Icons.chevron_left, color: AppColors.txt),
              label: Text(
                "Program",
                style: TextStyle(
                  color: AppColors.txt,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          Expanded(
            child: SessionLoggerView(
              client: client,
              authorName: ref.watch(clientInfoProvider).name,
              authorRole: "client",
              onSave: _saveSession,
              onAdoptSwap: _adoptSwap,
              initialDayId: _loggingDayId,
              initialProgramId: currentWorkoutProgram(
                programs: client.savedPrograms,
                liveDays: client.programDays,
              )?.id,
              exerciseFooterBuilder: _exerciseFooter,
              beepBarBuilder: kBeepYourCoachEnabled
                  ? (names, focusIndex, fullView) => BeepBar(
                        exerciseNames: names,
                        focusIndex: focusIndex,
                        fullView: fullView,
                      )
                  : null,
              footer: const Padding(
                padding: EdgeInsets.fromLTRB(18, 0, 18, 18),
                child: SourceCitations(
                  sources: kTrainingSources,
                  disclaimer: kTrainingDisclaimer,
                ),
              ),
            ),
          ),
        ],
            ),
          );
    return FluidDetailSwitch(
      origin: _origin,
      token: _loggingDayId,
      detail: detail == null ? null : CrispEntrance(child: detail),
      child: _programPage(client),
    );
  }

  Widget _programPage(ClientRecord client) {
    // Same days the owner and coach Training tab shows for an assigned
    // program. A live split that belongs to a draft, or that does not match
    // the active program, is not this list.
    final days = visibleTrainingDays(
      programs: client.savedPrograms,
      liveDays: client.programDays,
      forClient: true,
    );
    if (days.isEmpty) {
      return ListView(
        controller: _programScroll,
        primary: false,
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
        children: [
          Text(
            "No active workout program yet. Your coach will assign one to your profile.",
            style: TextStyle(color: AppColors.mute, height: 1.4),
          ),
        ],
      );
    }

    final checked = currentCycleCheckedDays(
      programDayIds: [for (final day in days) day.id],
      logs: client.workoutLogs,
    );
    final openId = days.any((day) => day.id == _openDayId) ? _openDayId : null;
    return ListView(
      key: const ValueKey("client-program-scroll"),
      controller: _programScroll,
      primary: false,
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  currentWorkoutProgram(
                        programs: client.savedPrograms,
                        liveDays: client.programDays,
                      )?.name ??
                      "Program",
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
              ),
              const WeightLoggingGearButton(),
            ],
          ),
        ),
        ProgramTipsCard(
          tips: currentWorkoutProgram(
            programs: client.savedPrograms,
            liveDays: client.programDays,
          )?.tips,
        ),
        checked.isEmpty
            ? Text(
                "New round",
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.mute,
                ),
              )
            : RollingNumber.formatted(
                "${checked.length} of ${days.length} done",
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.mute,
                ),
              ),
        const SizedBox(height: 12),
        for (var i = 0; i < days.length; i++)
          StaggerIn(
            key: ValueKey("program-day-$i-${days[i].id}"),
            index: i,
            child: _ProgramDayTile(
              number: i + 1,
              day: days[i],
              checked: checked.contains(days[i].id),
              open: openId == days[i].id,
              onToggle: () => setState(() {
                _openDayId = _openDayId == days[i].id ? null : days[i].id;
              }),
              onStart: (card) => setState(() {
                _origin = MorphOrigin.capture(card, radius: BorderRadius.circular(12));
                _loggingDayId = days[i].id;
              }),
            ),
          ),
      ],
    );
  }
}

class _ProgramDayTile extends StatelessWidget {
  const _ProgramDayTile({
    required this.number,
    required this.day,
    required this.checked,
    required this.open,
    required this.onToggle,
    required this.onStart,
  });

  final int number;
  final ProgramDay day;
  final bool checked;
  final bool open;
  final VoidCallback onToggle;
  final void Function(BuildContext card) onStart;

  @override
  Widget build(BuildContext context) {
    final reduce = reduceMotionOf(context);
    final title = day.title.trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TactilePress.card(
        child: FluidHero(
          tag: fluidHeroTag("client-workout-day", day.id),
          child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              // A boundary, so the exercises underneath stay their own labels.
              container: true,
              button: true,
              expanded: open,
              excludeSemantics: true,
              label: checked ? "Day $number, completed" : "Day $number",
              value: title.isEmpty ? null : title,
              onTap: onToggle,
              child: TapHighlight(
                onTap: onToggle,
                borderRadius: BorderRadius.vertical(
                  top: const Radius.circular(12),
                  bottom: open ? Radius.zero : const Radius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Day $number",
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppColors.txt,
                        ),
                      ),
                      if (title.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            title,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: AppColors.mute,
                            ),
                          ),
                        ),
                      ] else
                        const Spacer(),
                      if (checked) ...[
                        Icon(Icons.check, size: 16, color: AppColors.txt),
                        const SizedBox(width: 6),
                      ],
                      Icon(
                        open ? Icons.expand_less : Icons.expand_more,
                        size: 18,
                        color: AppColors.mute,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            AnimatedSize(
              duration: reduce
                  ? const Duration(milliseconds: 80)
                  : motionCrisp,
              curve: motionCrispCurve,
              alignment: Alignment.topCenter,
              child: open
                  ? CrispEntrance(child: _openBody())
                  : const SizedBox(width: double.infinity),
            ),
          ],
        ),
          ),
        ),
      ),
    );
  }

  Widget _openBody() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: double.infinity,
            child: TactilePress.button(
              child: Builder(
                builder: (card) => OutlinedButton(
              onPressed: () => onStart(card),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.bg,
                backgroundColor: AppColors.txt,
                side: BorderSide(color: AppColors.txt),
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              child: const Text(
                "Start workout",
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
                ),
              ),
            ),
          ),
          if (day.exercises.isNotEmpty) const SizedBox(height: 12),
          for (var i = 0; i < day.exercises.length; i++)
            CrispEntrance(
              index: i,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(color: AppColors.line),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        day.exercises[i].name,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppColors.txt,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        "${day.exercises[i].sets} sets · ${day.exercises[i].reps} reps${(day.exercises[i].weight ?? "").isEmpty ? "" : " · ${day.exercises[i].weight}"}",
                        style: TextStyle(fontSize: 12, color: AppColors.mute),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// L2: the small banner on a coach-led workout. Following along is the
/// page itself; this keeps "Message your coach" one tap away.
class _CoachLedBanner extends ConsumerWidget {
  const _CoachLedBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      key: const Key("coach-led-banner"),
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.line),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                coachStartedWorkoutLabel,
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.txt),
              ),
            ),
            TextButton(
              onPressed: () => ref.read(clientScreenProvider.notifier).go("chat"),
              style: TextButton.styleFrom(foregroundColor: AppColors.gold),
              child: const Text("Message your coach", style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
  }
}
