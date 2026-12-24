import "../../../core/notifications/push_prompt.dart";
import "../../../core/session/login_prompts.dart";
import "../../../data/providers/supabase_bootstrap_provider.dart";
import "../../../core/live_log/live_log_store.dart";
import "../../../core/live_log/live_log_sync.dart";
import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/feature_flags.dart";
import "../../../core/navigation/local_back_stack.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/web/portal_layout.dart";
import "../../../core/utils/attendee_utils.dart";
import "../../../core/utils/attention_utils.dart";
import "../../../core/utils/intake_resubmit.dart";
import "../../../core/utils/quiet_nudge.dart";
import "../../../core/utils/booking_utils.dart";
import "../../../core/utils/coach_fee_note.dart";
import "../../../core/utils/late_fee_notice.dart";
import "../../../core/utils/client_status_utils.dart";
import "../../../core/utils/payments_to_collect.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/boxing/boxing_session.dart";
import "../../../core/programs/exchange_exercise.dart";
import "../../../core/utils/session_start.dart";
import "../../../core/utils/domain_labels.dart";
import "../../../core/utils/notification_triggers.dart";
import "../../../core/utils/workout_logging.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/motion/skeleton.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/booking.dart";
import "../../../data/models/live_session.dart";
import "../../../data/models/client_info.dart";
import "../../../data/models/workout_log.dart";
import "../../../data/providers/beep_providers.dart";
import "../../../data/providers/client_balances_provider.dart";
import "../../../data/providers/platform_settings_provider.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/dashboard_extras.dart";
import "../../../data/providers/trainer_providers.dart";
import "../../client/booking/date_strip.dart";
import "../../shared/session_logger_view.dart";
import "../attendance_button_row.dart";
import "../schedule/client_move_sheet.dart";
import "attention_group_section.dart";
import "needs_attention_section.dart";
import "live_workouts_card.dart";
import "../beep/coach_beep_alerts.dart";
import "../../../core/widgets/session_timer.dart";
import "../shell/trainer_shell_state.dart";
import "../../../core/utils/chat_channels.dart";

/// One live session the coach has opened on this dashboard.
///
/// The workout screen for each of these stays mounted while the coach
/// switches pills. [logSessionId] is chosen once: typed sets stay under it,
/// so the server row arriving later cannot move them to a new id.
class _HeldLiveSession {
  _HeldLiveSession({
    required this.date,
    required this.slot,
    required this.trainerId,
    required this.logSessionId,
    this.run,
  });

  final String date;
  final int slot;
  final String trainerId;
  final String logSessionId;
  String? clientId;
  final Set<String> openedClientIds = {};
  bool boxingTimerUsed = false;
  LiveSession? run;
  List<String> runClientIds = const [];
  bool attaching = false;

  String get placePrefix => "$date|$slot|$trainerId|";
}

String _liveLogSessionId({
  required String date,
  required int slot,
  required String trainerId,
}) =>
    "$date|$slot|$trainerId";

String _livePlaceKey({
  required String date,
  required int slot,
  required String trainerId,
  required String clientId,
}) =>
    "$date|$slot|$trainerId|$clientId";

/// Mirrors TrainerHome.jsx — the coach/owner dashboard: greeting header,
/// owner-only stat row, a collapsible Needs Attention section (each group
/// still opens on its own), a collapsible day calendar, and that day's
/// sessions grouped by time with inline attendance actions.
/// "Start Session" runs the same SessionLoggerView a client uses to log
/// their own session (see workout_tab.dart) — picking a client first if
/// the slot has more than one, then logging on their behalf
/// (`loggedBy: "coach"`). Per-client trainer notes (FlagAlert) aren't
/// built yet.
class TrainerHomeScreen extends ConsumerStatefulWidget {
  const TrainerHomeScreen({super.key});

  @override
  ConsumerState<TrainerHomeScreen> createState() => _TrainerHomeScreenState();
}

class _TrainerHomeScreenState extends ConsumerState<TrainerHomeScreen> {
  late String _viewDate = isoToday();
  bool _calendarOpen = false;
  final Map<String, String> _feeNotes = {};

  /// Every live session opened from this dashboard, in the order they were
  /// opened. Switching pills changes [_activeHeld] only. The panes stay
  /// mounted, so each workout keeps its screen.
  final List<_HeldLiveSession> _held = [];

  /// Which held session is on screen. Null means the dashboard itself.
  int? _activeHeld;

  /// Rectangle of the Start Session button or session card that opened the
  /// live screen, so leaving shrinks back into it.
  MorphOrigin? _sessionOrigin;

  /// Rectangle of the client chip that the workout view should grow from.
  MorphOrigin? _focusOrigin;

  Future<void> _loadFeeNotes() async {
    // Widget tests mount this screen with no Supabase client. The real shell
    // only appears after startup has initialized it.
    if (!SupabaseService.isReady) return;
    final ids = ref
        .read(allBookingsProvider)
        .where((b) => b.date == _viewDate)
        .map((b) => b.id)
        .toList();
    final notes = await SupabaseService.loadCoachFeeNotes(ids);
    if (!mounted || notes.isEmpty) return;
    setState(() => _feeNotes.addAll(notes));
  }

  void _rememberFeeNote(String bookingId, String? status, String clientName, Map<String, dynamic>? fee) {
    final note = coachFacingFeeNote(clientName: clientName, status: status, fee: fee);
    if (note == null || !mounted) return;
    setState(() => _feeNotes[bookingId] = note);
  }

  int _indexOfSession(String date, int slot, String trainerId) {
    for (var i = 0; i < _held.length; i++) {
      final held = _held[i];
      if (held.date == date && held.slot == slot && held.trainerId == trainerId) return i;
    }
    return -1;
  }

  void _showHeld(int index) {
    if (index < 0 || index >= _held.length) return;
    final held = _held[index];
    setState(() {
      _activeHeld = index;
      _viewDate = held.date;
    });
    LiveLogStore.instance.rememberPlace(slot: held.slot, clientId: held.clientId);
  }

  /// Starting a session the coach is already running returns the existing
  /// row rather than a second one, so backing out of this screen and
  /// coming back doesn't split the beeps in two.
  ///
  /// Opening a session that is already on screen only brings it forward.
  /// It does not rebuild that workout.
  Future<void> _beginRun(int slot, List<Booking> group) async {
    final trainerId = ref.read(trainerAuthProvider);
    final first = group.isEmpty ? null : group.first;
    final coachId = first?.trainerId ?? trainerId ?? "";
    final date = _viewDate;
    final existing = _indexOfSession(date, slot, coachId);
    if (existing >= 0) {
      _showHeld(existing);
      if (_held[existing].run == null) unawaited(_attachRun(_held[existing], group));
      return;
    }
    final live = ref
        .read(liveSessionsProvider)
        .where((r) => r.isLive && r.trainerId == coachId);
    final rejoining = live.any((r) => r.date == date && r.slotMin == slot);
    if (startingAnotherLiveSessionIsBlocked(liveCount: live.length, alreadyLive: rejoining)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text(kLiveSessionCapMessage)),
      );
      return;
    }
    final known = live.where((r) => r.date == date && r.slotMin == slot);
    final run = known.isEmpty ? null : known.first;
    final logId = _liveLogSessionId(date: date, slot: slot, trainerId: coachId);
    if (run != null) {
      LiveLogStore.instance.adoptSession(from: run.id, to: logId);
    }
    final held = _HeldLiveSession(
      date: date,
      slot: slot,
      trainerId: coachId,
      logSessionId: logId,
      run: run,
    );
    setState(() {
      _held.add(held);
      _activeHeld = _held.length - 1;
    });
    LiveLogStore.instance.rememberPlace(slot: slot);
    await _attachRun(held, group);
  }

  /// The server row for the clock and for Beep Your Coach.
  ///
  /// The workout's log id is already fixed. This does not change it, so
  /// sets typed before the row arrives stay on the same key.
  Future<void> _attachRun(_HeldLiveSession held, List<Booking> group) async {
    if (held.attaching) return;
    held.attaching = true;
    try {
      held.runClientIds = [for (final b in group) b.clientId];
      if (ref.read(trainerAuthProvider) != "owner") {
        await Future.wait(held.runClientIds.map((id) => ensureFullClientRecord(ref, id)));
      }
      if (!mounted) return;
      final run = await SupabaseService.startSessionRun(
        // The booking's coach, not the signed-in id: an owner's id is the
        // literal "owner", which is not a valid trainer_id.
        trainerId: held.trainerId,
        date: held.date,
        slotMin: held.slot,
        sessionType: group.isEmpty ? "semi-private" : group.first.sessionType,
        durationMin: group.isEmpty ? 60 : group.first.durationMin,
        location: group.isEmpty ? null : group.first.locationName,
      );
      if (!mounted) return;
      if (run != null) {
        LiveLogStore.instance.adoptSession(from: run.id, to: held.logSessionId);
        setState(() => held.run = run);
        ref.read(liveSessionsProvider.notifier).apply(run);
      }
    } catch (e) {
      // The coach can still log the session; only Beep Your Coach is lost,
      // so this says what was lost rather than blocking the session.
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            kBeepYourCoachEnabled
                ? "Session started, but Beep Your Coach couldn't be switched on."
                : "Session started, but the live clock couldn't be switched on.",
          ),
        ),
      );
    } finally {
      held.attaching = false;
    }
  }

  /// The session ran its full length. Closes it off without asking — the
  /// hour is simply up, and the coach has not been presented with a
  /// decision to make.
  ///
  /// The screen stays open: the coach may still be saving the last sets,
  /// and yanking them out of the logging grid at the stroke of the hour
  /// would lose work. Only the clock and Beep Your Coach stop. The workout
  /// place stays, so the exercise they were on is still there.
  Future<void> _autoEndRun(_HeldLiveSession held) async {
    await _stopRun(held);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          kBeepYourCoachEnabled
              ? "Session time is up — your clients can no longer beep you."
              : "Session time is up.",
        ),
      ),
    );
  }

  /// Stops the clock and Beep Your Coach for [held]. The workout screen
  /// stays until the coach ends the session on purpose.
  Future<void> _stopRun(_HeldLiveSession held) async {
    final run = held.run;
    held.run = null;
    if (run == null) return;
    final clients = held.runClientIds;
    held.runClientIds = const [];
    try {
      await SupabaseService.endSessionRun(run.id);
      ref.read(liveSessionsProvider.notifier).remove(run.id);
    } catch (_) {
      // Left live server-side; the next start reuses it rather than
      // stacking a second run.
    }
    for (final clientId in clients) {
      await LiveActivity.closeAllDays(clientId);
    }
    LiveActivity.changed();
    if (mounted) setState(() {});
  }

  /// The coach ended this session. Its workout screen and saved place go
  /// with it. Any other open session stays where it was.
  Future<void> _endHeld(_HeldLiveSession held) async {
    await _stopRun(held);
    LiveLogStore.instance.dropSessionPlaces(prefix: held.placePrefix);
    if (!mounted) return;
    setState(() {
      final index = _held.indexOf(held);
      if (index >= 0) _held.removeAt(index);
      if (_held.isEmpty) {
        _activeHeld = null;
        LiveLogStore.instance.rememberPlace(clear: true);
      } else {
        final next = index.clamp(0, _held.length - 1);
        _activeHeld = next;
        LiveLogStore.instance.rememberPlace(slot: _held[next].slot, clientId: _held[next].clientId);
      }
    });
  }

  void _leaveSessionScreen() {
    // Back leaves the dashboard. The sessions keep running, and each
    // workout place stays, so rejoining opens the same screen.
    LiveLogStore.instance.rememberPlace(clear: true);
    setState(() => _activeHeld = null);
  }

  @override
  void initState() {
    super.initState();
    final saved = LiveLogStore.instance;
    if (saved.openSlot != null) {
      final date = isoToday();
      final slot = saved.openSlot!;
      final auth = ref.read(trainerAuthProvider);
      final matches = ref.read(allBookingsProvider).where((b) => b.date == date && b.slot == slot);
      final trainerId = matches.isEmpty ? (auth ?? "") : matches.first.trainerId;
      final live = ref.read(liveSessionsProvider).where(
            (r) => r.isLive && r.date == date && r.slotMin == slot && (trainerId.isEmpty || r.trainerId == trainerId),
          );
      final run = live.isEmpty ? null : live.first;
      final coachId = run?.trainerId ?? trainerId;
      final logId = _liveLogSessionId(date: date, slot: slot, trainerId: coachId);
      if (run != null) LiveLogStore.instance.adoptSession(from: run.id, to: logId);
      final held = _HeldLiveSession(
        date: date,
        slot: slot,
        trainerId: coachId,
        logSessionId: logId,
        run: run,
      );
      if (saved.openClientId != null) {
        held.clientId = saved.openClientId;
        held.openedClientIds.add(saved.openClientId!);
      }
      _held.add(held);
      _activeHeld = 0;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshBalances());
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadFeeNotes());
  }

  void _refreshBalances() {
    if (!mounted) return;
    if (ref.read(trainerAuthProvider) != "owner") return;
    final ids = ref.read(trainerRosterProvider).map((c) => c.id).toList();
    ref.read(clientBalancesProvider.notifier).refresh(ids);
  }

  // Unmarked past sessions are no longer marked no-show here. The server
  // marks a session no-show and charges the no-show fee only once it is
  // still unmarked 48 hours after it started (auto-noshow-48h).

  Future<void> _saveCoachSession(String clientId, WorkoutLogEntry entry) async {
    final record = ref.read(trainerClientRecordsProvider)[clientId];
    final updatedLogs = [...?record?.workoutLogs.where((l) => l.id != entry.id), entry];
    await SupabaseService.appendWorkoutLog(clientId, entry);
    final roster = ref.read(trainerRosterProvider);
    final matches = roster.where((c) => c.id == clientId);
    final person = matches.isEmpty ? null : matches.first;
    flagSessionSwaps(
      entry: entry,
      clientName: person?.name ?? "A client",
    );
    ref
        .read(trainerClientRecordsProvider.notifier)
        .update(clientId, (r) => r.copyWith(workoutLogs: updatedLogs));
  }

  /// The swap lands on this client's copy. The shared library is left alone.
  Future<void> _adoptClientSwap(String clientId, ClientProgramCopy copy) async {
    await SupabaseService.updateClientWorkoutProgram(
      clientId,
      savedPrograms: copy.savedPrograms,
      programDays: copy.programDays,
    );
    ref.read(trainerClientRecordsProvider.notifier).update(
          clientId,
          (r) => r.copyWith(savedPrograms: copy.savedPrograms, programDays: copy.programDays),
        );
  }

  @override
  Widget build(BuildContext context) {
    final detailsReady = ref.watch(homeDetailsReadyProvider);
    final trainerAuth = ref.watch(trainerAuthProvider);
    final isOwner = trainerAuth == "owner";
    final closeHours = ref.watch(platformSettingsProvider).noShowCancelHours;
    final roster = ref.watch(trainerRosterProvider);
    final trainers = ref.watch(trainersProvider);
    final bookings = ref.watch(allBookingsProvider);
    final liveRuns = ref.watch(liveSessionsProvider);
    final clientRecords = ref.watch(trainerClientRecordsProvider);
    final paymentsToCollect = paymentsToCollectCount(balanceCents: ref.watch(clientBalancesProvider).values);
    ref.listen(trainerRosterProvider, (_, _) => _refreshBalances());
    ref.listen(trainerAuthProvider, (_, _) => _refreshBalances());

    final me = trainers.where((t) => t.id == trainerAuth);
    final myName = isOwner
        ? "Owner"
        : (me.isNotEmpty ? me.first.name : "Coach");

    // Program gaps: a coach sees only clients booked with them in the next
    // 7 days (bookings only, never a primary coach). The owner sees everyone.
    final programRoster = needsProgramRoster(
      roster: roster,
      bookings: bookings,
      isOwner: isOwner,
      coachId: trainerAuth,
    );

    final needsAttention = [
      ...computeNeedsAttention(programRoster, clientRecords),
      // Unlogged attendance and Coach Code rows follow the same 7-day rule
      // for a coach. The owner sees everyone.
      ...bookingAttentionForViewer(
        roster: roster,
        bookings: bookings,
        isOwner: isOwner,
        coachId: trainerAuth,
      ),
      ...programRefreshAttention(programRoster, clientRecords, forOwner: isOwner),
      ...quietClientAttention(
        nudges: ref.watch(dashboardExtrasProvider).nudges,
        records: clientRecords,
        rosterIds: roster.map((c) => c.id).toSet(),
        isOwner: isOwner,
        viewerId: isOwner ? null : trainerAuth,
        bookings: bookings,
      ),
    ];
    final grouped = <String, List<AttentionItem>>{};
    for (final n in needsAttention) {
      grouped.putIfAbsent(n.label, () => []).add(n);
    }

    final dayBookings =
        bookings
            .where(
              (b) =>
                  b.date == _viewDate &&
                  (isOwner || b.trainerId == trainerAuth),
            )
            .toList()
          ..sort((a, b) => a.slot.compareTo(b.slot));
    final byTime = <int, List<Booking>>{};
    for (final b in dayBookings) {
      byTime.putIfAbsent(b.slot, () => []).add(b);
    }
    final slots = byTime.keys.toList()..sort();

    Widget? liveSession;
    if (_activeHeld != null && _held.isNotEmpty) {
      final activeIndex = _activeHeld!.clamp(0, _held.length - 1);
      final authorName = isOwner ? kMarketplaceName : (me.isNotEmpty ? me.first.displayTitle : "Coach");
      final authorRole = isOwner ? "owner" : "coach";

      List<Booking> groupFor(_HeldLiveSession held) {
        final visible = bookings
            .where(
              (b) =>
                  b.date == held.date &&
                  b.slot == held.slot &&
                  (isOwner || b.trainerId == trainerAuth),
            )
            .toList();
        final mine = visible.where((b) => b.trainerId == held.trainerId).toList();
        return mine.isNotEmpty ? mine : visible;
      }

      void openLive(LiveSession run) {
        final index = _indexOfSession(run.date, run.slotMin, run.trainerId);
        if (index >= 0) {
          _showHeld(index);
          return;
        }
        _viewDate = run.date;
        final next = bookings
            .where((b) => b.date == run.date && b.slot == run.slotMin && b.trainerId == run.trainerId)
            .toList();
        unawaited(_beginRun(run.slotMin, next));
      }

      Widget pageFor(_HeldLiveSession held) {
      final slot = held.slot;
      final group = groupFor(held);
      final loggable = group.where((b) {
        final attendee = resolveAttendee(b.clientId, roster, trainers);
        return !attendee.isStaff && roster.any((c) => c.id == b.clientId);
      }).toList();
      if (held.clientId == null && loggable.length == 1) {
        held.clientId = loggable.first.clientId;
      }
      final activeClientId = held.clientId ?? (loggable.length == 1 ? loggable.first.clientId : null);

      // Leaving the screen is not ending the session. A coach steps out to
      // check the schedule or another client constantly; ending the run on
      // the way out meant the clock restarted from zero every time, the
      // dashboard offered "Start Session" again as though nothing had
      // happened, and Beep Your Coach switched off under the clients still
      // training. Eleven separate runs were recorded for one slot that way.
      void closeSession() => _leaveSessionScreen();

      // Ending it is its own, deliberate act — and it asks first, because
      // it takes Beep Your Coach away from everyone in the session.
      Future<void> endSession() async {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: AppColors.card,
            title: const Text("End this session?", style: TextStyle(fontSize: 15)),
            content: Text(
              kBeepYourCoachEnabled
                  ? "The clock stops and your clients can no longer beep you. You can start it again if you need to."
                  : "The clock stops. You can start it again if you need to.",
              style: const TextStyle(fontSize: 13),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text("Keep it running"),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text("End session", style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
        );
        if (confirmed != true) return;
        await _endHeld(held);
      }

      Widget sessionContent;
      if (loggable.isEmpty) {
        sessionContent = Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              BackBar(onBack: closeSession, title: "Start Session"),
              const SizedBox(height: 10),
              const HintBox(text: "No loggable clients in this session."),
            ],
          ),
        );
      } else if (activeClientId == null) {
        // More than one client in this slot — pick who to log for first.
        sessionContent = SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              BackBar(onBack: closeSession, title: "Session"),
              const SizedBox(height: 4),
              Row(
                children: [
                  Text(
                    fmtSlot(slot),
                    style: TextStyle(fontSize: 12, color: AppColors.mute),
                  ),
                  if (held.run != null) ...[
                    const SizedBox(width: 10),
                    SessionTimer(run: held.run!, onRanOut: () => _autoEndRun(held)),
                    const Spacer(),
                    TextButton(
                      onPressed: endSession,
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.danger,
                        minimumSize: const Size(44, 36),
                      ),
                      child: const Text("End session",
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              const SectionLabel("Choose a client"),
              ...loggable.map((b) {
                final attendee = resolveAttendee(b.clientId, roster, trainers);
                return AppCard(
                  onTapFrom: (card) {
                    _focusOrigin = MorphOrigin.capture(card);
                    LiveLogStore.instance.rememberPlace(clientId: b.clientId, slot: slot);
                    setState(() => held.clientId = b.clientId);
                  },
                  child: Row(
                    children: [
                      Avatar(src: attendee.photo, name: attendee.name, size: 36),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          attendee.name,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Icon(
                        LucideIcons.chevronRight,
                        size: 16,
                        color: AppColors.mute,
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        );
      } else {
        final record = clientRecords[activeClientId];
        final attendee = resolveAttendee(activeClientId, roster, trainers);
        sessionContent = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 0),
              child: Row(
                children: [
                  Expanded(
                    child: BackBar(
                      onBack: closeSession,
                      title: attendee.name,
                    ),
                  ),
                  // How long the session has been running, counted from when
                  // the coach actually started it rather than from when this
                  // screen was built — so moving between clients in a
                  // semi-private session doesn't look like a restart.
                  if (held.run != null) ...[
                    SessionTimer(run: held.run!, compact: true, onRanOut: () => _autoEndRun(held)),
                    const SizedBox(width: 6),
                    TextButton(
                      onPressed: endSession,
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.danger,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        minimumSize: const Size(44, 36),
                      ),
                      child: const Text("End",
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                    ),
                  ],
                ],
              ),
            ),
            // Semi-private: flip between everyone in the slot without
            // leaving the session. Previously the coach picked one client
            // once and had to back out to reach another, which is the wrong
            // shape for a session where all four are training at the same
            // time in front of them.
            if (loggable.length > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
                child: SizedBox(
                  height: 62,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: loggable.length,
                    separatorBuilder: (context, i) => const SizedBox(width: 8),
                    itemBuilder: (context, i) {
                      final b = loggable[i];
                      final person = resolveAttendee(b.clientId, roster, trainers);
                      final active = b.clientId == activeClientId;
                      return TapHighlight(
                        onTapFrom: active
                            ? null
                            : (chip) {
                                _focusOrigin = MorphOrigin.capture(chip, radius: BorderRadius.circular(10));
                                LiveLogStore.instance.rememberPlace(clientId: b.clientId, slot: slot);
                                setState(() => held.clientId = b.clientId);
                              },
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          width: 76,
                          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                          decoration: BoxDecoration(
                            color: active ? AppColors.gold : AppColors.card,
                            border: Border.all(color: active ? AppColors.gold : AppColors.line),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Avatar(src: person.photo, name: person.name, size: 26, active: active),
                              const SizedBox(height: 3),
                              Text(
                                person.name.split(" ").first,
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
                        ),
                      );
                    },
                  ),
                ),
              ),
            Expanded(
              child: MorphFrom(
                token: activeClientId,
                origin: _focusOrigin,
                child: record == null
                  ? const Padding(
                      padding: EdgeInsets.all(18),
                      child: HintBox(
                        text: "This client's record hasn't loaded yet.",
                      ),
                    )
                  : () {
                      // One logger per client the coach has opened in THIS session,
                      // kept alive in an IndexedStack. The sessions themselves
                      // sit in a second stack, so switching time pills does not
                      // throw this one away. The key does not include the run
                      // id: the server row arriving must not rebuild the logger.
                      // The day and exercise are also written per session, so a
                      // rebuild still opens the workout instead of the picker.
                      held.openedClientIds.add(activeClientId);
                      final ids = held.openedClientIds
                          .where((id) => clientRecords[id] != null)
                          .toList();
                      final seats = [
                        for (final b in loggable)
                          if (clientRecords[b.clientId] != null)
                            SessionBoxingSeat(
                              clientId: b.clientId,
                              firstName: resolveAttendee(b.clientId, roster, trainers).name.split(" ").first,
                              record: clientRecords[b.clientId]!,
                            ),
                      ];
                      return IndexedStack(
                        index: ids.indexOf(activeClientId).clamp(0, ids.length - 1),
                        children: [
                          for (final id in ids)
                            SessionLoggerView(
                              key: ValueKey("live|${held.placePrefix}$id"),
                              client: clientRecords[id]!,
                              loggedBy: "coach",
                              loggedByName: authorName,
                              sessionId: held.logSessionId,
                              sessionPlaceKey: _livePlaceKey(
                                date: held.date,
                                slot: held.slot,
                                trainerId: held.trainerId,
                                clientId: id,
                              ),
                              authorName: authorName,
                              authorRole: authorRole,
                              emptyProgramText:
                                  "This client doesn't have an active workout program yet.",
                              onSave: (entry) => _saveCoachSession(id, entry),
                              onSaveClientLog: _saveCoachSession,
                              onAdoptSwap: (copy) => _adoptClientSwap(id, copy),
                              offerBoxingTimer: held.date == isoToday(),
                              sessionSeats: seats,
                              autoOpenBoxingTimer: !held.boxingTimerUsed,
                              onBoxingTimerStarted: () {
                                if (held.boxingTimerUsed) return;
                                setState(() => held.boxingTimerUsed = true);
                              },
                            ),
                        ],
                      );
                    }(),
                ),
            ),
          ],
        );
      }

      // Beeps are overlaid on the session screen rather than pushed as a
      // route: the coach is mid-set with someone else, and an alert that
      // took over the screen would be worse than the problem it reports.
      final onClientList = activeClientId != null && loggable.length > 1;
      return LocalBackScope(
        isOpen: identical(held, _held[activeIndex]) && onClientList,
        onBack: () => setState(() => held.clientId = null),
        child: sessionContent,
      );
      }

      final activeHeld = _held[activeIndex];
      final activeCoach = activeHeld.trainerId.isNotEmpty
          ? activeHeld.trainerId
          : (trainerAuth ?? "");
      final activeLive = liveRuns.where((r) => r.isLive && r.trainerId == activeCoach).toList()
        ..sort((a, b) => a.date == b.date ? a.slotMin.compareTo(b.slotMin) : a.date.compareTo(b.date));
      final activeMatch = activeLive.where((r) => r.date == activeHeld.date && r.slotMin == activeHeld.slot);
      final sessionStack = LocalBackScope(
        isOpen: true,
        onBack: _leaveSessionScreen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // One header for every open session. Putting it inside each
            // page made the workout taller and shorter as the coach
            // switched, which moved the scroll position.
            if (activeLive.length >= 2)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
                child: _LiveSessionSwitcher(
                  runs: activeLive,
                  activeId: activeHeld.run?.id ?? (activeMatch.isEmpty ? null : activeMatch.first.id),
                  onSelect: (run, origin) {
                    _focusOrigin = origin;
                    openLive(run);
                  },
                ),
              ),
            Expanded(
              child: MorphFrom(
                token: activeHeld.logSessionId,
                origin: _focusOrigin,
                child: IndexedStack(
                index: activeIndex,
                sizing: StackFit.expand,
                children: [
                  for (final held in _held)
                    KeyedSubtree(
                      key: ValueKey("held|${held.logSessionId}"),
                      child: pageFor(held),
                    ),
                ],
              ),
                ),
            ),
          ],
        ),
      );
      liveSession = !kBeepYourCoachEnabled
          ? sessionStack
          : CoachBeepAlerts(
              trainerId: trainerAuth ?? "",
              child: sessionStack,
            );
    }

    void goMode(String mode) => ref.read(trainerModeProvider.notifier).go(mode);
    void openClient(String clientId) => ref.read(trainerModeProvider.notifier).openClient(clientId);

    // The dashboard is already filled when it appears. Sections do not
    // fade in one after another.
    Widget stag(Widget child) => child;

    final wide = portalIsWide(context);
    final dashboard = SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.all(wide ? 28 : 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          stag(Row(
            children: [
              Avatar(
                src: me.isNotEmpty ? me.first.photo : null,
                name: isOwner ? "Owner" : myName,
                size: 48,
                active: true,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Hi, ${isOwner ? "Owner" : myName.split(" ").first}",
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      dayLabel(isoToday()),
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.mute,
                      ),
                    ),
                  ],
                ),
              ),
              OutlinedButton(
                onPressed: gateLoginTap(() {
                  SupabaseService.signOut();
                  ref.read(trainerAuthProvider.notifier).signOut();
                }),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.mute,
                  side: BorderSide(color: AppColors.line),
                ),
                child: const Text("Sign out", style: TextStyle(fontSize: 12)),
              ),
            ],
          )),
          const TurnOnNotificationsBanner(),
          const SizedBox(height: 18),
          const LiveWorkoutsCard(),
          // Update announcement and Text opt-in live under Customize Platform → Extras.
          if (isOwner)
            stag(Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Row(
                children: [
                  _StatBox(
                    label: "Clients",
                    value: "${roster.length}",
                    onTap: () => goMode("clients"),
                  ),
                  const SizedBox(width: 10),
                  _StatBox(
                    label: "Trainers",
                    value: "${trainers.length}",
                    onTap: () => goMode("staff"),
                  ),
                  const SizedBox(width: 10),
                  _StatBox(
                    label: "Today",
                    value:
                        "${bookings.where((b) => b.date == isoToday() && (isOwner || b.trainerId == trainerAuth)).length}",
                    onTap: () => goMode("schedule"),
                  ),
                ],
              ),
            )),
          NeedsAttentionSection(
            userId: trainerAuth,
            count: detailsReady ? needsAttention.length : null,
            child: !detailsReady
                ? const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Skeleton(height: 14, width: 160),
                        SizedBox(height: 8),
                        Skeleton(height: 52),
                        SizedBox(height: 8),
                        Skeleton(height: 52),
                      ],
                    ),
                  )
                : needsAttention.isEmpty
                    ? const HintBox(text: "Nothing needs your attention right now ✓", bordered: false)
                    : KeyedSubtree(
                        key: const Key("needs-attention-groups"),
                        child: _AttentionColumns(
                          wide: wide,
                          children: [
                            for (final entry in grouped.entries)
                              AttentionGroupSection(
                                key: ValueKey(entry.key),
                                label: entry.key,
                                items: entry.value,
                                roster: roster,
                                onOpen: (item, client) {
                                  if (item.bookingId != null) {
                                    setState(() {
                                      _viewDate = item.date!;
                                      _calendarOpen = true;
                                    });
                                  } else {
                                    if (item.key == "coach-code-used") {
                                      ref.read(trainerRosterProvider.notifier).update(
                                            client.id,
                                            (info) => info.copyWith(coachCodeAlertSeen: true),
                                          );
                                      SupabaseService.markCoachCodeAlertSeen(client.id).catchError((Object _) {});
                                    }
                                    openClient(client.id);
                                  }
                                },
                              ),
                          ],
                        ),
                      ),
          ),
          TapHighlight(
            onTap: () => setState(() => _calendarOpen = !_calendarOpen),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
              margin: const EdgeInsets.only(top: 4),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: AppColors.line),
                  bottom: BorderSide(color: AppColors.line),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: dayLabel(_viewDate),
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (_viewDate == isoToday())
                            TextSpan(
                              text: " · Today",
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppColors.gold,
                              ),
                            ),
                        ],
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Icon(
                    _calendarOpen
                        ? LucideIcons.chevronUp
                        : LucideIcons.chevronDown,
                    size: 16,
                    color: AppColors.mute,
                  ),
                ],
              ),
            ),
          ),
          if (_calendarOpen)
            DateStrip(
              date: _viewDate,
              onSelect: (d) {
                setState(() => _viewDate = d);
                _loadFeeNotes();
              },
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: SectionLabel(isOwner ? "Sessions" : "Your sessions")),
              TextButton(
                onPressed: gateLoginTap(() => goMode("schedule")),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.gold,
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                ),
                child: const Text(
                  "Full schedule →",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (slots.isEmpty)
            const HintBox(text: "No sessions booked this day.", bordered: false)
          else
            ...slots.map((slot) {
              // A past day's sessions are for review only — logging a set
              // against a session that already happened (or never did)
              // isn't a real "start", so the button is disabled instead of
              // hidden (still visible for context, just not actionable).
              final today = isoToday();
              final group = byTime[slot]!;
              final now = DateTime.now();
              final nowMin = now.hour * 60 + now.minute;
              final someoneCheckedIn = group.any(bookingUnlocksSession);
              final coachId = group.isEmpty ? (trainerAuth ?? "") : group.first.trainerId;

              // A session this coach already has running — including one
              // left open on another device. Starting it again reuses the
              // same run rather than opening a second, so this is a rejoin.
              final alreadyLive = liveRuns.any(
                (r) => r.isLive && r.date == _viewDate && r.slotMin == slot && r.trainerId == coachId,
              );
              final mayStart = sessionMayStart(
                viewDate: _viewDate,
                today: today,
                nowMin: nowMin,
                slot: slot,
                someoneCheckedIn: someoneCheckedIn,
                alreadyLive: alreadyLive,
              );
              final hint = sessionStartHint(
                viewDate: _viewDate,
                today: today,
                nowMin: nowMin,
                slot: slot,
                someoneCheckedIn: someoneCheckedIn,
                alreadyLive: alreadyLive,
              );
              return Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            fmtSlot(slot),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: AppColors.gold,
                              letterSpacing: 1,
                            ),
                          ),
                        ),
                        Builder(
                          builder: (button) => ElevatedButton(
                          onPressed: mayStart
                              ? gateLoginTap(() {
                                  _sessionOrigin = MorphOrigin.capture(button, radius: BorderRadius.circular(7));
                                  _focusOrigin = null;
                                  _beginRun(slot, group);
                                })
                              : null,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.gold,
                            disabledBackgroundColor: AppColors.gold.withValues(alpha: 0.35),
                            foregroundColor: AppColors.onGold,
                            disabledForegroundColor: AppColors.onGold.withValues(alpha: 0.6),
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 5,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(7),
                            ),
                          ),
                          child: Text(
                            alreadyLive ? "● Live — rejoin" : "▶ Start Session",
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        ),
                      ],
                    ),
                    // A disabled button with no reason beside it reads as a
                    // broken button, so it says what it's waiting for.
                    if (hint != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          hint,
                          style: TextStyle(fontSize: 12, color: AppColors.mute),
                        ),
                      ),
                    const SizedBox(height: 8),
                    ...group.map((b) {
                      final attendee = resolveAttendee(
                        b.clientId,
                        roster,
                        trainers,
                      );
                      final rosterMatches = attendee.isStaff
                          ? const <ClientInfo>[]
                          : roster.where((c) => c.id == b.clientId).toList();
                      final rosterClient = rosterMatches.isNotEmpty
                          ? rosterMatches.first
                          : null;
                      final clickable =
                          !attendee.isStaff && rosterClient != null;
                      final rec = clickable ? clientRecords[b.clientId] : null;
                      final status = rec != null
                          ? computeClientStatus(rec, bookings: bookings.where((x) => x.clientId == b.clientId).toList())
                          : null;
                      final t = trainers.where((x) => x.id == b.trainerId);
                      final lateLocked = coachLateCancelLocked(
                        isOwner: isOwner,
                        booking: b,
                        closeHours: closeHours,
                      );
                      final afterStart = coachAfterStartLocked(isOwner: isOwner, booking: b);
                      return AppCard(
                        onTapFrom: mayStart
                            ? (card) {
                                _sessionOrigin = MorphOrigin.capture(card, radius: AppCard.radius);
                                _focusOrigin = null;
                                _beginRun(slot, group);
                              }
                            : null,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            TapHighlight(
                              onTapFrom: clickable
                                  ? (card) => armMorph(
                                        card,
                                        () => openClient(rosterClient.id),
                                        radius: AppCard.radius,
                                      )
                                  : null,
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 32,
                                    height: 32,
                                    child: Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        Avatar(src: attendee.photo, name: attendee.name, size: 32),
                                        if (status != null)
                                          Positioned(
                                            bottom: -1,
                                            right: -1,
                                            child: StatusDot(
                                              status: status,
                                              size: 9,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 4,
                                          crossAxisAlignment: WrapCrossAlignment.center,
                                          children: [
                                            Text(
                                              attendee.name,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            if (attendee.isStaff) const Tag(text: "Staff"),
                                            if (b.attendanceStatus != null)
                                              _AttendanceBadge(
                                                status: b.attendanceStatus!,
                                              ),
                                          ],
                                        ),
                                        Text(
                                          [
                                            if (!isBlankDiscipline(b.discipline)) disciplineLabel(b.discipline),
                                            if (isOwner && t.isNotEmpty)
                                              t.first.displayTitle,
                                          ].join(" · "),
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: AppColors.mute,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (!afterStart)
                                    TactilePress.button(
                                      child: TextButton(
                                        key: Key("edit-move-client-${b.id}"),
                                        onPressed: () => showClientMoveSheet(
                                          context,
                                          ref,
                                          booking: b,
                                          clientName: attendee.name,
                                        ),
                                        child: Text(
                                          "Edit / Move",
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w800,
                                            color: AppColors.gold,
                                          ),
                                        ),
                                      ),
                                    ),
                                  if (clickable)
                                    Icon(
                                      LucideIcons.chevronRight,
                                      size: 15,
                                      color: AppColors.mute,
                                    ),
                                ],
                              ),
                            ),
                            if (clickable) ...[
                              const SizedBox(height: 9),
                              AttendanceButtonRow(
                                selected: b.attendanceStatus,
                                disabled: coachLockedAttendanceKeys(
                                  isOwner: isOwner,
                                  booking: b,
                                  closeHours: closeHours,
                                ),
                                onTap: (opt) {
                                  final prev = b.attendanceStatus;
                                  final active = prev == opt.key;
                                  final next = active ? null : opt.key;
                                  ref
                                      .read(allBookingsProvider.notifier)
                                      .updateAttendance(b.id, next);
                                  final marked = SupabaseService.updateBookingAttendance(
                                    b.id,
                                    next,
                                  ).catchError((Object _) {
                                    ref
                                        .read(allBookingsProvider.notifier)
                                        .updateAttendance(b.id, prev);
                                    return null;
                                  });
                                  if (next == "early-cancel" || next == "late-cancel" || next == "no-show") {
                                    final coachName = t.isNotEmpty ? t.first.displayTitle : "Your coach";
                                    marked.then((fee) {
                                      // The amount the server actually took. The owner Late
                                      // Cancel is the late fee at any time. A coach Late
                                      // Cancel is that fee only more than the short
                                      // window before the start. After the start a coach
                                      // can check in or mark a no-show. A freeze is
                                      // decided on the server.
                                      _rememberFeeNote(b.id, next, attendee.name, fee);
                                      final cents = attendanceFeeCents(fee);
                                      final onBalance = fee?["balanceRecorded"] == true && fee?["processing"] != true;
                                      final coachBody = _feeNotes[b.id] ??
                                          coachFacingFeeNote(clientName: attendee.name, status: next, fee: fee) ??
                                          "Session updated.";
                                      if (onBalance) {
                                        notifyPush(
                                          profileId: b.trainerId,
                                          title: "Session updated",
                                          body: coachBody,
                                          data: notificationFields("session-updated", {
                                            "booking_id": b.id,
                                            "client_id": b.clientId,
                                            "date": b.date,
                                            "slot": "${b.slot}",
                                          }),
                                        );
                                        return;
                                      }
                                      notifyClientAndCoach(
                                        clientId: b.clientId,
                                        coachId: b.trainerId,
                                        clientTitle: next == "no-show" ? "No-show fee" : "Session updated",
                                        clientBody: attendanceMarkedNotice(
                                          coachName: coachName,
                                          status: next!,
                                          cents: cents,
                                          processing: fee?["processing"] == true,
                                          serverMessage: fee?["clientMessage"]?.toString(),
                                        ),
                                        coachTitle: "Session updated",
                                        coachBody: coachBody,
                                        clientData: notificationFields(next == "no-show" ? "no-show" : "session-updated", {
                                          "booking_id": b.id,
                                          "client_id": b.clientId,
                                          "date": b.date,
                                          "slot": "${b.slot}",
                                        }),
                                        coachData: notificationFields("session-updated", {
                                          "booking_id": b.id,
                                          "client_id": b.clientId,
                                          "date": b.date,
                                          "slot": "${b.slot}",
                                        }),
                                      );
                                    });
                                  }
                                  if (next == "checked-in" &&
                                      next != prev) {
                                    marked.then((fee) {
                                      _rememberFeeNote(b.id, next, attendee.name, fee);
                                    });
                                    final total = ref
                                        .read(allBookingsProvider)
                                        .where((x) =>
                                            x.clientId == b.clientId &&
                                            x.attendanceStatus ==
                                                "checked-in")
                                        .length;
                                    notifySessionMilestoneIfCrossed(
                                      toEmail: rosterClient.email ?? "",
                                      toName: rosterClient.name,
                                      totalCheckedIn: total,
                                      profileId: rosterClient.id,
                                    );
                                  }
                                },
                              ),
                              if (afterStart || lateLocked) ...[
                                const SizedBox(height: 8),
                                CoachFeeNoteBanner(
                                  text: afterStart
                                      ? coachAfterStartLockedMessage
                                      : coachLateCancelLockedMessage(closeHours: closeHours),
                                ),
                              ],
                              if (_feeNotes[b.id] != null) ...[
                                const SizedBox(height: 8),
                                CoachFeeNoteBanner(text: _feeNotes[b.id]!),
                              ],
                            ],
                          ],
                        ),
                      );
                    }),
                  ],
                ),
              );
            }),
          // Collecting payments is the owner's job only — coaches don't see it.
          // Hidden when nobody owes a balance and there is no declined
          // charge on file. Declined attempts are not stored separately,
          // so this count is the clients whose balance is below zero.
          if (isOwner && paymentsToCollect > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: TapHighlight(
                onTapFrom: (card) => armMorph(
                  card,
                  () => goMode("collect"),
                  radius: BorderRadius.circular(10),
                ),
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.card,
                    border: Border.all(color: const Color(0xFFA8632F)),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        LucideIcons.circleSlash,
                        size: 18,
                        color: AppColors.warning,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          paymentsToCollectLabel(paymentsToCollect),
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.txt,
                          ),
                        ),
                      ),
                      Icon(
                        LucideIcons.chevronRight,
                        size: 16,
                        color: AppColors.mute,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    if (liveSession == null) return dashboard;
    return FluidDetailSwitch(
      origin: _sessionOrigin,
      detail: liveSession,
      child: dashboard,
    );
  }
}

class _AttentionColumns extends StatelessWidget {
  const _AttentionColumns({required this.wide, required this.children});
  final bool wide;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (!wide || children.length < 2) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - 16) / 2;
        return Wrap(
          spacing: 16,
          runSpacing: 8,
          children: [for (final child in children) SizedBox(width: width, child: child)],
        );
      },
    );
  }
}

class _StatBox extends StatelessWidget {
  const _StatBox({
    required this.label,
    required this.value,
    required this.onTap,
  });
  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: TactilePress.card(
        child: TapHighlight(
        onTapFrom: (card) => armMorph(card, onTap, radius: BorderRadius.circular(10)),
        borderRadius: BorderRadius.circular(10),
        scaleOnPress: false,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.card,
            border: Border.all(color: AppColors.line),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            children: [
              RollingNumber.formatted(
                value,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppColors.gold,
                ),
              ),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.mute,
                  letterSpacing: 0.5,
                ),
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }
}

class _LiveSessionSwitcher extends StatelessWidget {
  const _LiveSessionSwitcher({
    required this.runs,
    required this.activeId,
    required this.onSelect,
  });

  final List<LiveSession> runs;
  final String? activeId;
  final void Function(LiveSession run, MorphOrigin? origin) onSelect;

  @override
  Widget build(BuildContext context) {
    if (runs.length < 2) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "LIVE SESSIONS",
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: AppColors.mute,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: runs.length,
              separatorBuilder: (context, index) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final run = runs[index];
                final on = run.id == activeId;
                return TapHighlight(
                  onTapFrom: on
                      ? null
                      : (chip) => onSelect(run, MorphOrigin.capture(chip, radius: BorderRadius.circular(8))),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: on ? AppColors.gold : AppColors.card,
                      border: Border.all(color: on ? AppColors.gold : AppColors.line),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      fmtSlot(run.slotMin),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: on ? AppColors.onGold : AppColors.mute,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

const _attendanceLabels = {
  "checked-in": "Checked In",
  "early-cancel": "Early Cancel",
  "late-cancel": "Late Cancel",
  "no-show": "No Show",
};

class _AttendanceBadge extends StatelessWidget {
  const _AttendanceBadge({required this.status});
  final String status;

  @override
  Widget build(BuildContext context) {
    final opt = kAttendanceOptions.firstWhere((o) => o.key == status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: opt.color),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        _attendanceLabels[status] ?? status,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          color: opt.color,
        ),
      ),
    );
  }
}
