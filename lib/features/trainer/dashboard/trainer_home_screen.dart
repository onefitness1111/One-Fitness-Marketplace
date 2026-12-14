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
import "../../../core/utils/gym_membership_notice.dart";
import "../clients/gym_membership_notice_screen.dart";
import "enrichfit_waiting_card.dart";
import "../../../core/motion/skeleton.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/booking.dart";
import "../../../data/models/live_session.dart";
import "../../../data/models/client_info.dart";
import "../../../data/models/workout_log.dart";
import "../../../data/providers/beep_providers.dart";
import "../../../data/providers/client_balances_provider.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/dashboard_extras.dart";
import "../../../data/providers/trainer_providers.dart";
import "../../client/booking/date_strip.dart";
import "../../shared/session_logger_view.dart";
import "../attendance_button_row.dart";
import "attention_group_section.dart";
import "needs_attention_section.dart";
import "live_workouts_card.dart";
import "../beep/coach_beep_alerts.dart";
import "../../../core/widgets/session_timer.dart";
import "../shell/trainer_shell_state.dart";
import "../../../core/utils/chat_channels.dart";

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
  int? _sessionSlot;
  String? _sessionClientId;

  /// Clients whose logger has been opened in this session; their drafts are
  /// kept alive while the coach flips between them.
  final Set<String> _openedClientIds = {};

  /// A boxing timer already opened in this visit. Switching clients does not
  /// pop a second clock on its own.
  bool _boxingTimerUsed = false;

  /// The row in `session_runs` this screen started, if any. Its existence
  /// is what switches Beep Your Coach on for the clients booked into this
  /// slot — before this, "Start Session" never left the device.
  LiveSession? _run;
  List<String> _runClientIds = const [];
  bool _startingRun = false;
  GymMembershipNoticeDraft? _gymDraft;

  Future<void> _closeGymDraft({required bool dismiss}) async {
    final pendingId = _gymDraft?.pendingId;
    setState(() => _gymDraft = null);
    if (dismiss && pendingId != null) {
      try {
        await SupabaseService.dismissGymPendingNotice(pendingId);
      } catch (_) {}
    }
  }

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

  /// Starting a session the coach is already running returns the existing
  /// row rather than a second one, so backing out of this screen and
  /// coming back doesn't split the beeps in two.
  Future<void> _beginRun(int slot, List<Booking> group) async {
    if (_startingRun) return;
    final trainerId = ref.read(trainerAuthProvider);
    final first = group.isEmpty ? null : group.first;
    final coachId = first?.trainerId ?? trainerId ?? "";
    final live = ref
        .read(liveSessionsProvider)
        .where((r) => r.isLive && r.trainerId == coachId);
    final rejoining = live.any((r) => r.date == _viewDate && r.slotMin == slot);
    if (startingAnotherLiveSessionIsBlocked(liveCount: live.length, alreadyLive: rejoining)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text(kLiveSessionCapMessage)),
      );
      return;
    }
    setState(() {
      _startingRun = true;
      if (_sessionSlot != slot) {
        _openedClientIds.clear();
        _boxingTimerUsed = false;
      }
      _sessionSlot = slot;
      _sessionClientId = null;
    });
    try {
      _runClientIds = [for (final b in group) b.clientId];
      if (ref.read(trainerAuthProvider) != "owner") {
        await Future.wait(_runClientIds.map((id) => ensureFullClientRecord(ref, id)));
      }
      if (!mounted) return;
      final run = await SupabaseService.startSessionRun(
        // The booking's coach, not the signed-in id: an owner's id is the
        // literal "owner", which is not a valid trainer_id.
        trainerId: first?.trainerId ?? trainerId ?? "",
        date: _viewDate,
        slotMin: slot,
        sessionType: first?.sessionType ?? "semi-private",
        durationMin: first?.durationMin ?? 60,
        location: first?.locationName,
      );
      if (!mounted) return;
      LiveLogStore.instance.rememberPlace(slot: slot);
      setState(() => _run = run);
      if (run != null) ref.read(liveSessionsProvider.notifier).apply(run);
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
      if (mounted) setState(() => _startingRun = false);
    }
  }

  /// The session ran its full length. Closes it off without asking — the
  /// hour is simply up, and the coach has not been presented with a
  /// decision to make.
  ///
  /// The screen stays open: the coach may still be saving the last sets,
  /// and yanking them out of the logging grid at the stroke of the hour
  /// would lose work. Only the clock and Beep Your Coach stop.
  Future<void> _autoEndRun() async {
    await _endRun();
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

  /// Ending the session is what turns Beep Your Coach off for everyone in
  /// it, so it happens whenever the coach leaves this screen.
  Future<void> _endRun() async {
    final run = _run;
    _run = null;
    if (run == null) return;
    // The clock and Beep Your Coach stop. The workout log stays open, so
    // the coach can still type sets. The "Live now" marker does not: no
    // day stays joinable after End or after the clock runs out.
    final clients = _runClientIds;
    _runClientIds = const [];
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
  }

  @override
  void initState() {
    super.initState();
    final saved = LiveLogStore.instance;
    if (saved.openSlot != null) {
      _sessionSlot = saved.openSlot;
      _sessionClientId = saved.openClientId;
      if (saved.openClientId != null) _openedClientIds.add(saved.openClientId!);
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
    final gymDraft = _gymDraft;
    if (gymDraft != null && isOwner) {
      return LocalBackScope(
        isOpen: true,
        onBack: () => _closeGymDraft(dismiss: false),
        child: GymMembershipNoticeScreen(
          draft: gymDraft,
          onClose: () => _closeGymDraft(dismiss: false),
          onSkip: () => _closeGymDraft(dismiss: true),
          onSend: (subject, body) async {
            await SupabaseService.sendGymMembershipNotice(
              clientId: gymDraft.clientId,
              kind: gymDraft.kind,
              startOn: gymDraft.startOn,
              endOn: gymDraft.endOn,
              resumeOn: gymDraft.resumeOn,
              pendingId: gymDraft.pendingId,
              manual: gymDraft.manual,
              subject: subject,
              text: body,
            );
          },
        ),
      );
    }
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

    if (_sessionSlot != null) {
      final slot = _sessionSlot!;
      final group = byTime[slot] ?? const <Booking>[];
      final loggable = group.where((b) {
        final attendee = resolveAttendee(b.clientId, roster, trainers);
        return !attendee.isStaff && roster.any((c) => c.id == b.clientId);
      }).toList();
      final activeClientId =
          _sessionClientId ??
          (loggable.length == 1 ? loggable.first.clientId : null);

      // Leaving the screen is not ending the session. A coach steps out to
      // check the schedule or another client constantly; ending the run on
      // the way out meant the clock restarted from zero every time, the
      // dashboard offered "Start Session" again as though nothing had
      // happened, and Beep Your Coach switched off under the clients still
      // training. Eleven separate runs were recorded for one slot that way.
      void closeSession() {
        LiveLogStore.instance.rememberPlace(clear: true);
        setState(() {
          _sessionSlot = null;
          _sessionClientId = null;
          _openedClientIds.clear();
          _boxingTimerUsed = false;
        });
      }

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
        await _endRun();
        if (mounted) closeSession();
      }

      final coachId = group.isNotEmpty
          ? group.first.trainerId
          : (_run?.trainerId ?? trainerAuth ?? "");
      final mineLive = liveRuns.where((r) => r.isLive && r.trainerId == coachId).toList()
        ..sort((a, b) => a.date == b.date ? a.slotMin.compareTo(b.slotMin) : a.date.compareTo(b.date));
      void openLive(LiveSession run) {
        if (run.date == _viewDate && run.slotMin == slot) return;
        _viewDate = run.date;
        final next = bookings
            .where((b) => b.date == run.date && b.slot == run.slotMin && b.trainerId == run.trainerId)
            .toList();
        unawaited(_beginRun(run.slotMin, next));
      }

      final switcher = _LiveSessionSwitcher(
        runs: mineLive,
        activeId: _run?.id,
        onSelect: openLive,
      );

      Widget sessionContent;
      if (loggable.isEmpty) {
        sessionContent = Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              switcher,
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
              switcher,
              BackBar(onBack: closeSession, title: "Session"),
              const SizedBox(height: 4),
              Row(
                children: [
                  Text(
                    fmtSlot(slot),
                    style: TextStyle(fontSize: 12, color: AppColors.mute),
                  ),
                  if (_run != null) ...[
                    const SizedBox(width: 10),
                    SessionTimer(run: _run!, onRanOut: _autoEndRun),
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
                  onTap: () {
                    LiveLogStore.instance.rememberPlace(clientId: b.clientId, slot: slot);
                    setState(() => _sessionClientId = b.clientId);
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
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
              child: switcher,
            ),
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
                  if (_run != null) ...[
                    SessionTimer(run: _run!, compact: true, onRanOut: _autoEndRun),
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
                        onTap: active
                            ? null
                            : () {
                                LiveLogStore.instance.rememberPlace(clientId: b.clientId, slot: slot);
                                setState(() => _sessionClientId = b.clientId);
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
              child: record == null
                  ? const Padding(
                      padding: EdgeInsets.all(18),
                      child: HintBox(
                        text: "This client's record hasn't loaded yet.",
                      ),
                    )
                  : () {
                      // One logger per client the coach has opened, all kept
                      // alive in an IndexedStack. Each has its own State (keyed
                      // by client, so sets typed for one never land on another),
                      // and flipping back to someone finds their exercise, scroll
                      // position, and draft exactly as they were left. The key
                      // does not include the run id: the run row arriving must
                      // not rebuild the logger and drop that place. A new open,
                      // after this screen is left, builds a new logger at
                      // exercise 1. The page is not read back from storage.
                      _openedClientIds.add(activeClientId);
                      final ids = _openedClientIds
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
                              key: ValueKey("live|$slot|$id"),
                              client: clientRecords[id]!,
                              loggedBy: "coach",
                              loggedByName: isOwner ? kMarketplaceName : (me.isNotEmpty ? me.first.displayTitle : "Coach"),
                              sessionId: _run?.id ?? "${_viewDate}|$slot|${group.isEmpty ? (trainerAuth ?? "") : group.first.trainerId}",
                              authorName: isOwner ? kMarketplaceName : (me.isNotEmpty ? me.first.displayTitle : "Coach"),
                              authorRole: isOwner ? "owner" : "coach",
                              emptyProgramText:
                                  "This client doesn't have an active workout program yet.",
                              onSave: (entry) => _saveCoachSession(id, entry),
                              onSaveClientLog: _saveCoachSession,
                              onAdoptSwap: (copy) => _adoptClientSwap(id, copy),
                              offerBoxingTimer: _viewDate == isoToday(),
                              sessionSeats: seats,
                              autoOpenBoxingTimer: !_boxingTimerUsed,
                              onBoxingTimerStarted: () {
                                if (_boxingTimerUsed) return;
                                setState(() => _boxingTimerUsed = true);
                              },
                            ),
                        ],
                      );
                    }(),
            ),
          ],
        );
      }

      // Beeps are overlaid on the session screen rather than pushed as a
      // route: the coach is mid-set with someone else, and an alert that
      // took over the screen would be worse than the problem it reports.
      final sessionPage = LocalBackScope(
        isOpen: true,
        onBack: closeSession,
        child: activeClientId != null && loggable.length > 1
            ? LocalBackScope(
                isOpen: true,
                onBack: () => setState(() => _sessionClientId = null),
                child: sessionContent,
              )
            : sessionContent,
      );
      if (!kBeepYourCoachEnabled) return sessionPage;
      return CoachBeepAlerts(
        trainerId: trainerAuth ?? "",
        child: sessionPage,
      );
    }

    void goMode(String mode) => ref.read(trainerModeProvider.notifier).go(mode);
    void openClient(String clientId) => ref.read(trainerModeProvider.notifier).openClient(clientId);

    // The dashboard is already filled when it appears. Sections do not
    // fade in one after another.
    Widget stag(Widget child) => child;

    final wide = portalIsWide(context);
    return SingleChildScrollView(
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
          if (isOwner)
            EnrichFitWaitingCard(
              onOpen: (notice) async {
                var gym = "";
                var cc = "";
                try {
                  final mail = await SupabaseService.loadGymMembershipMail();
                  gym = mail.gymEmail;
                  cc = mail.ccEmail;
                } catch (_) {}
                if (!mounted) return;
                setState(() {
                  _gymDraft = gymCancelDraft(
                    clientId: notice.clientId,
                    clientName: notice.clientName,
                    endsOn: notice.endsOn,
                    pendingId: notice.id,
                  ).withRecipients(gym, cc);
                });
              },
            ),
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
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Text(
                        dayLabel(_viewDate),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (_viewDate == isoToday())
                        Text(
                          " · Today",
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.gold,
                          ),
                        ),
                    ],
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
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              SectionLabel(isOwner ? "Sessions" : "Your sessions"),
              TextButton(
                onPressed: gateLoginTap(() => goMode("schedule")),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.gold,
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                ),
                child: const Text(
                  "Full schedule →",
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
                        ElevatedButton(
                          onPressed: mayStart ? gateLoginTap(() => _beginRun(slot, group)) : null,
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
                      return AppCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            TapHighlight(
                              onTap: clickable
                                  ? () => openClient(rosterClient.id)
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
                                        Row(
                                          children: [
                                            Text(
                                              attendee.name,
                                              style: const TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            if (attendee.isStaff) ...[
                                              const SizedBox(width: 6),
                                              const Tag(text: "Staff"),
                                            ],
                                            if (b.attendanceStatus != null) ...[
                                              const SizedBox(width: 6),
                                              _AttendanceBadge(
                                                status: b.attendanceStatus!,
                                              ),
                                            ],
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
                                      // The amount the server actually took. A late cancel before
                                      // the start follows the 12-hour / 4-hour clock ($0, $15,
                                      // or $25). From the start until 48 hours after it is $15,
                                      // then $0. A freeze is decided there.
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
                onTap: () => goMode("collect"),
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
      child: TapHighlight(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.card,
            border: Border.all(color: AppColors.line),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            children: [
              Text(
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
  final ValueChanged<LiveSession> onSelect;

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
                  onTap: on ? null : () => onSelect(run),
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
