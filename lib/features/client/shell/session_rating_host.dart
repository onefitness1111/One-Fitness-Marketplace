import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../core/coach/review_prompt.dart";
import "../../../core/motion/client_foreground.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../data/models/booking.dart";
import "../../../data/providers/client_providers.dart";
import "session_rating_card.dart";

typedef ReviewStateLoader = Future<({Set<String> reviewed, List<ReviewDeferral> deferred})> Function();
typedef ReviewSubmitter = Future<void> Function({
  required String bookingId,
  required String trainerId,
  required int stars,
  String? body,
});
typedef ReviewDeferrer = Future<void> Function(String bookingId, String trainerId);
typedef ReviewConsideredLoader = Future<Set<String>?> Function();
typedef ReviewConsideredSaver = Future<void> Function(Set<String> ids);

/// Asks once after a booked session's end time has passed — including the
/// next open if that end happened while the app was closed. A logged
/// workout (or dismissing Workout complete) does not trigger it, and a
/// session already reviewed or dismissed with Not today is never asked
/// again. The first open after this update records already-ended sessions
/// and skips them, so older past sessions are not prompted. Coaches and
/// the owner never mount this.
class SessionRatingHost extends ConsumerStatefulWidget {
  const SessionRatingHost({
    super.key,
    @visibleForTesting this.loadState,
    @visibleForTesting this.submitReview,
    @visibleForTesting this.deferReview,
    @visibleForTesting this.now,
    @visibleForTesting this.currentClientId,
    @visibleForTesting this.recheck,
    @visibleForTesting this.loadConsidered,
    @visibleForTesting this.saveConsidered,
  });

  final ReviewStateLoader? loadState;
  final ReviewSubmitter? submitReview;
  final ReviewDeferrer? deferReview;
  final DateTime Function()? now;
  final String? currentClientId;

  /// Test hook: notify after jumping [now] so the host rechecks without a
  /// wall-clock timer.
  final Listenable? recheck;

  final ReviewConsideredLoader? loadConsidered;
  final ReviewConsideredSaver? saveConsidered;

  @override
  ConsumerState<SessionRatingHost> createState() => _SessionRatingHostState();
}

class _SessionRatingHostState extends ConsumerState<SessionRatingHost> with WidgetsBindingObserver {
  CheckedInSession? _ask;
  bool _busy = false;
  bool _baselined = false;
  final Set<String> _alreadyFinished = {};
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ClientForeground.blockers.addListener(_onBlock);
    widget.recheck?.addListener(_onRecheck);
    // First open after the update seeds already-ended sessions without
    // asking. Later opens may ask once for a session that ended while
    // the app was closed, then remember it.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_sync().whenComplete(_schedule)),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.recheck?.removeListener(_onRecheck);
    WidgetsBinding.instance.removeObserver(this);
    ClientForeground.blockers.removeListener(_onBlock);
    super.dispose();
  }

  void _onRecheck() => unawaited(_maybeAsk());

  void _schedule() {
    _timer?.cancel();
    // Injectable test clocks jump in discrete steps; tests notify [recheck].
    if (widget.now != null || _ask != null || !mounted) return;
    final now = DateTime.now();
    Duration? wait;
    for (final session in _checkedInOf(ref.read(clientBookingsProvider))) {
      final d = timeUntilSessionEnd(session, now: now);
      if (d == null || d <= Duration.zero) continue;
      if (wait == null || d < wait) wait = d;
    }
    if (wait == null) return;
    _timer = Timer(wait, () {
      unawaited(_maybeAsk().whenComplete(_schedule));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A session that ended while the app was in the background can be
    // asked on this resume, once. Repeated resumes do not re-ask.
    if (state == AppLifecycleState.resumed) unawaited(_sync());
  }

  void _onBlock() {
    // Dismissing Workout complete must not raise the review card.
    if (mounted) setState(() {});
  }

  String? _resolvedClientId() {
    if (widget.currentClientId != null) return widget.currentClientId;
    try {
      return SupabaseService.currentUser?.id;
    } catch (_) {
      return null;
    }
  }

  String _checkedInSignature(List<Booking> bookings) {
    final items = [
      for (final b in bookings)
        if (b.status != "cancelled" && b.attendanceStatus == "checked-in")
          "${b.id}:${b.clientId}:${b.trainerId}:${b.date}:${b.slot}:${b.durationMin}",
    ]..sort();
    return items.join("|");
  }

  List<CheckedInSession> _checkedInOf(List<Booking> bookings) => [
    for (final booking in bookings)
      CheckedInSession(
        bookingId: booking.id,
        trainerId: booking.trainerId,
        date: booking.date,
        slot: booking.slot,
        durationMin: booking.durationMin,
        clientId: booking.clientId,
        attendanceStatus: booking.attendanceStatus,
        cancelled: booking.status == "cancelled",
      ),
  ];

  Future<Set<String>?> _loadConsidered(String clientId) async {
    final loader = widget.loadConsidered;
    if (loader != null) return loader();
    try {
      return await SupabaseService.loadReviewPromptConsidered(clientId);
    } catch (_) {
      return null;
    }
  }

  Future<void> _persistConsidered(String clientId, Set<String> ids) async {
    final saver = widget.saveConsidered;
    if (saver != null) {
      await saver(ids);
      return;
    }
    try {
      await SupabaseService.saveReviewPromptConsidered(clientId, ids);
    } catch (_) {}
  }

  Future<void> _sync() async {
    if (_busy || _ask != null) return;
    final clientId = _resolvedClientId();
    if (clientId == null || clientId.isEmpty) return;
    _busy = true;
    try {
      final bookings = ref.read(clientBookingsProvider);
      final loader = widget.loadState ?? SupabaseService.loadReviewState;
      final state = await loader();
      // After the first seed in this process, never treat this as an
      // unseeded first open — that would swallow a session that just ended.
      final stored = _baselined ? _alreadyFinished : await _loadConsidered(clientId);
      final decision = reviewPromptOnOpen(
        checkedIn: _checkedInOf(bookings),
        reviewedBookingIds: state.reviewed,
        deferrals: state.deferred,
        storedConsidered: stored,
        currentClientId: clientId,
        now: widget.now?.call(),
      );
      _alreadyFinished
        ..clear()
        ..addAll(decision.considered);
      if (decision.askId != null) _alreadyFinished.add(decision.askId!);
      await _persistConsidered(clientId, _alreadyFinished);
      _baselined = true;
      if (!mounted || decision.askId == null) return;
      final match = bookings.where((b) => b.id == decision.askId);
      if (match.isEmpty) return;
      final booking = match.first;
      setState(() {
        _ask = CheckedInSession(
          bookingId: booking.id,
          trainerId: booking.trainerId,
          date: booking.date,
          slot: booking.slot,
          durationMin: booking.durationMin,
          clientId: booking.clientId,
          attendanceStatus: booking.attendanceStatus,
          cancelled: booking.status == "cancelled",
        );
      });
    } catch (_) {
      _baselined = true;
    } finally {
      _busy = false;
    }
  }

  Future<void> _maybeAsk() async {
    if (!_baselined) return;
    await _sync();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<List<Booking>>(clientBookingsProvider, (prev, next) {
      if (_checkedInSignature(prev ?? const []) != _checkedInSignature(next)) {
        unawaited(_maybeAsk());
      }
    });
    final ask = _ask;
    if (ask == null || ClientForeground.blockers.value > 0) return const SizedBox.shrink();
    final coach = ref.watch(trainersProvider).where((t) => t.id == ask.trainerId);
    final name = coach.isEmpty ? "your coach" : coach.first.displayTitle;
    return SessionRatingCard(
      coachName: name,
      onSubmit: (stars, text) async {
        final submit = widget.submitReview ?? SupabaseService.submitCoachReview;
        await submit(
          bookingId: ask.bookingId,
          trainerId: ask.trainerId,
          stars: stars,
          body: text,
        );
        if (!mounted) return;
        setState(() => _ask = null);
      },
      onNotToday: () async {
        final defer = widget.deferReview ?? SupabaseService.deferReview;
        await defer(ask.bookingId, ask.trainerId);
        if (!mounted) return;
        setState(() => _ask = null);
      },
    );
  }
}
