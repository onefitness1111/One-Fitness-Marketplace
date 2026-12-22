import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "../../../data/models/booking.dart";

/// Mirrors ClientShell.jsx's local `screen` state — which of the
/// bottom-nav/drawer destinations is currently showing.
///
/// The web app runs in a browser (real back/forward history for free); this
/// app has no Navigator route per screen (every destination is just this
/// one string), so hardware back has nothing to pop and would otherwise
/// exit the app. `_history` tracks the path taken to get here so
/// [goBack] can unwind it — see ClientShell's PopScope.
class ClientScreenNotifier extends Notifier<String> {
  final List<String> _history = [];

  @override
  String build() => "dashboard";

  /// True while there's somewhere to go back to. The shell lets the system
  /// back exit the app only when this is false.
  bool get canGoBack => _history.isNotEmpty;

  void go(String screen) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (screen == state) return;
    // A plain stack, like a browser: every page visited is pushed in order
    // and back pops one at a time — Dashboard → Plans → Booking → Chat
    // unwinds Chat → Booking → Plans → Dashboard. Dashboard is a page like
    // any other here, not a reset point. Capped so a long session can't
    // grow it without bound.
    _history.add(state);
    if (_history.length > 50) _history.removeAt(0);
    state = screen;
  }

  void goBack() {
    FocusManager.instance.primaryFocus?.unfocus();
    state = _history.isNotEmpty ? _history.removeLast() : "dashboard";
  }

  /// A fresh client session starts on Dashboard with no trail behind it.
  void reset() {
    _history.clear();
    state = "dashboard";
  }

  /// Opens [screen] with nothing behind it. Used when the website is
  /// refreshed on /profile, so Back does not return to an empty history.
  void openFresh(String screen) {
    FocusManager.instance.primaryFocus?.unfocus();
    _history.clear();
    state = screen;
  }
}

final clientScreenProvider = NotifierProvider<ClientScreenNotifier, String>(
  ClientScreenNotifier.new,
);

/// Set right before navigating to the "forms" screen from a dashboard
/// onboarding-step tap, so IntakeAreaScreen knows which assessment to open
/// immediately instead of showing its default list. Cleared as soon as it's
/// read, so a later visit via the drawer (not through the dashboard) shows
/// the plain list again.
class PendingIntakeFormKeyNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? key) => state = key;
}

final pendingIntakeFormKeyProvider =
    NotifierProvider<PendingIntakeFormKeyNotifier, String?>(
      PendingIntakeFormKeyNotifier.new,
    );

/// Set right before navigating to the "day" screen from a Workout Calendar
/// tap on a date that has a dot — DayDetailScreen reads and shows this date.
class PendingDayDetailDateNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? date) => state = date;
}

final pendingDayDetailDateProvider =
    NotifierProvider<PendingDayDetailDateNotifier, String?>(
      PendingDayDetailDateNotifier.new,
    );

/// Set right before navigating to the "booking" screen from anywhere other
/// than the plain bottom-bar tab — a calendar tap on an empty future date
/// (initialDate only) or a "Reschedule" tap (both fields, keyed off the
/// booking being moved). Mirrors ClientShell.jsx's local `bookingTarget`.
class BookingTarget {
  const BookingTarget({this.initialDate, this.reschedule});
  final String? initialDate;
  final Booking? reschedule;
}

class PendingBookingTargetNotifier extends Notifier<BookingTarget?> {
  @override
  BookingTarget? build() => null;

  void set(BookingTarget? target) => state = target;
}

final pendingBookingTargetProvider =
    NotifierProvider<PendingBookingTargetNotifier, BookingTarget?>(
      PendingBookingTargetNotifier.new,
    );

/// True once the client has tapped "Book my free session" and until that
/// session is actually booked (or they back out of it).
///
/// Lives here rather than in BookingScreen's own state because the free
/// session usually needs a waiver signed first, and signing can take the
/// client off the Booking screen entirely — saving the waiver brings them
/// straight back to Booking, and without this they'd land on the ordinary
/// booking page with their free-session choice forgotten.
class FreeAssessmentIntentNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool value) => state = value;
}

/// A session the client was trying to book when they chose "View Memberships &
/// Packages" instead of paying for a single session. After a purchase they are
/// returned to Booking and this session is booked for them automatically.
class PendingSingleResume {
  const PendingSingleResume({
    required this.trainerId,
    required this.date,
    required this.slot,
    required this.sessionType,
    required this.discipline,
  });
  final String trainerId;
  final String date;
  final int slot;
  final String sessionType;
  final String discipline;
}

class PendingSingleResumeNotifier extends Notifier<PendingSingleResume?> {
  @override
  PendingSingleResume? build() => null;

  void set(PendingSingleResume? value) => state = value;
}

final pendingSingleResumeProvider =
    NotifierProvider<PendingSingleResumeNotifier, PendingSingleResume?>(PendingSingleResumeNotifier.new);

final freeAssessmentIntentProvider =
    NotifierProvider<FreeAssessmentIntentNotifier, bool>(
      FreeAssessmentIntentNotifier.new,
    );

/// Challenge the invite pop-up asked the Challenges screen to open.
class PendingChallengeIdNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? id) => state = id;
}

final pendingChallengeIdProvider =
    NotifierProvider<PendingChallengeIdNotifier, String?>(PendingChallengeIdNotifier.new);
