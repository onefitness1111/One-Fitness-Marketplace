import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:supabase_flutter/supabase_flutter.dart";

import "../../../core/motion/pr_bus.dart";
import "../../../core/motion/pr_celebration.dart";
import "../../../core/motion/pr_logic.dart";
import "../../../core/motion/workout_complete_gate.dart";
import "../../../core/session/prompt_data.dart";
import "../../../core/motion/workout_complete_screen.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/utils/workout_logging.dart";
import "../../../data/models/client_record.dart";
import "../../../data/models/workout_log.dart";
import "../../../data/providers/client_providers.dart";
import "../log_progress/session_share_card.dart";

/// Client-only overlays: a live PR, then a finished-workout summary shown
/// once, immediately after that workout is logged. It is never replayed
/// when the app is opened later.
class ClientMoments extends ConsumerStatefulWidget {
  const ClientMoments({super.key});

  @override
  ConsumerState<ClientMoments> createState() => _ClientMomentsState();
}

class _ClientMomentsState extends ConsumerState<ClientMoments> with WidgetsBindingObserver {
  RealtimeChannel? _live;
  String? _completeId;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    PrBus.instance.flash.addListener(_onFlash);
    PromptData.ready.addListener(_onPromptReady);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _watchLive();
      unawaited(_baselineComplete());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    PrBus.instance.flash.removeListener(_onFlash);
    PromptData.ready.removeListener(_onPromptReady);
    final channel = _live;
    if (channel != null) {
      try {
        SupabaseService.client.removeChannel(channel);
      } catch (_) {}
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A finished workout is not replayed when the app comes back.
  }

  void _onFlash() {
    if (mounted) setState(() {});
  }

  bool get _foreground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  void _watchLive() {
    final id = ref.read(clientInfoProvider).id;
    if (id.isEmpty) return;
    try {
      _live = SupabaseService.client
          .channel("client_pr_$id")
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: "public",
            table: "live_set_logs",
            filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: "client_id", value: id),
            callback: (payload) {
              final row = payload.newRecord;
              if (row.isEmpty) return;
              final weight = (row["weight"] as num?)?.toDouble();
              final name = row["exercise_name"]?.toString() ?? "";
              final setNum = (row["set_num"] as num?)?.toInt() ?? 0;
              if (name.startsWith("__")) return;
              _offer(name, setNum, weight);
            },
          )
          .subscribe();
    } catch (_) {}
  }

  void _offer(String name, int setNum, double? weight) {
    final logs = ref.read(clientRecordProvider).workoutLogs;
    PrBus.instance.consider(
      exercise: name,
      setNum: setNum,
      weight: weight,
      previousBest: bestLoggedWeightNamed(logs, name),
      appInForeground: _foreground,
    );
    if (weightIsPersonalRecord(previousBest: bestLoggedWeightNamed(logs, name), weight: weight)) {
      final id = ref.read(clientInfoProvider).id;
      if (id.isNotEmpty) unawaited(SupabaseService.awardMeritBadge(id, "record_breaker"));
    }
  }

  bool _baselined = false;
  List<String> _seenIds = const [];

  void _onPromptReady() {
    if (PromptData.ready.value) unawaited(_baselineComplete());
  }

  List<LoggedWorkout> _logged(List<WorkoutLogEntry> logs) => [
    for (final log in logs)
      LoggedWorkout(
        id: log.id,
        loggedAt: log.loggedAt ?? log.date,
        didWork: _didWork(log),
      ),
  ];

  /// Remember every workout already on the record when the shell is ready.
  /// Nothing is shown. This is what stops a stale summary from replaying
  /// on launch.
  Future<void> _baselineComplete() async {
    if (_checking || _baselined) return;
    if (!PromptData.ready.value) return;
    final id = ref.read(clientInfoProvider).id;
    if (id.isEmpty) return;
    _checking = true;
    try {
      final stored = await SupabaseService.loadWorkoutCompleteSeen(id);
      final decision = baselineWorkoutComplete(
        logs: _logged(ref.read(clientRecordProvider).workoutLogs),
        storedSeen: stored,
      );
      _seenIds = decision.seen;
      _baselined = true;
      if (decision.seeded) {
        await SupabaseService.saveWorkoutCompleteSeen(id, decision.seen);
      }
    } catch (_) {
      _baselined = true;
    } finally {
      _checking = false;
    }
  }

  /// A workout just logged in this sitting may show its summary once.
  void _onLogsChanged(List<WorkoutLogEntry> logs) {
    if (!_baselined || _completeId != null) return;
    final decision = nextWorkoutComplete(
      logs: _logged(logs),
      storedSeen: _seenIds,
    );
    if (decision.showId == null) return;
    setState(() => _completeId = decision.showId);
  }

  Future<void> _done() async {
    final id = ref.read(clientInfoProvider).id;
    final shown = _completeId;
    setState(() => _completeId = null);
    if (id.isEmpty || shown == null) return;
    try {
      final stored = await SupabaseService.loadWorkoutCompleteSeen(id) ?? _seenIds;
      final next = {...stored, shown}.toList();
      _seenIds = next;
      await SupabaseService.saveWorkoutCompleteSeen(id, next);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<ClientRecord>(clientRecordProvider, (prev, next) {
      final prevLogs = prev == null
          ? const <WorkoutLogEntry>[]
          : prev.workoutLogs;
      if (!identical(prevLogs, next.workoutLogs))
        _onLogsChanged(next.workoutLogs);
    });
    final flash = PrBus.instance.flash.value;
    final completeId = _completeId;
    if (flash != null) {
      return PrCelebration(flash: flash, onDone: PrBus.instance.dismiss);
    }
    if (completeId != null) {
      final log = ref.watch(clientRecordProvider).workoutLogs.where((l) => l.id == completeId);
      final entry = log.isEmpty ? null : log.first;
      final stats = entry == null
          ? const WorkoutCompleteStats(volume: 0, sets: 0, prs: 0, exercises: 0, streak: 0)
          : WorkoutCompleteStats(
              volume: sessionVolume(entry).round(),
              sets: entry.exercises.fold<int>(0, (n, e) => n + e.sets.where((s) => (s.completedReps ?? 0) > 0 || (s.completedWeight ?? 0) > 0).length),
              prs: sessionPrs(entry, ref.watch(clientRecordProvider).workoutLogs.where((l) => l.id != entry.id).toList()).length,
              exercises: entry.exercises.where((e) => e.sets.any((s) => (s.completedReps ?? 0) > 0 || (s.completedWeight ?? 0) > 0)).length,
              streak: workoutStreakDays(ref.watch(clientRecordProvider).workoutLogs, entry.date),
            );
      return WorkoutCompleteScreen(
        stats: stats,
        onDone: () => unawaited(_done()),
        share: entry == null ? null : SessionShareButton(log: entry, padded: false),
      );
    }
    return const SizedBox.shrink();
  }
}

bool _didWork(WorkoutLogEntry log) {
  for (final exercise in log.exercises) {
    for (final set in exercise.sets) {
      if (set.completed || (set.completedReps ?? 0) > 0 || (set.completedWeight ?? 0) > 0) return true;
    }
  }
  return false;
}
