import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/calendar/calendar_sync_ui.dart";
import "../../../core/chat/unread_chat.dart";
import "../../../core/legal/sms_opt_in_prompt.dart";
import "../../../core/updates/app_announcement.dart";
import "../../../core/updates/app_announcement_notice.dart";
import "../../../core/navigation/back_swipe.dart";
import "../../../core/navigation/local_back_stack.dart";
import "../../../core/notifications/notification_handoff.dart";
import "../../../core/notifications/notification_navigation.dart";
import "../../../core/notifications/push_service.dart";
import "../../../core/notifications/ios_preview_tip.dart";
import "../../../core/session/login_prompts.dart";
import "../../../core/session/prompt_data.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/updates/app_update.dart";
import "../../../core/theme/text_scale.dart";
import "../../../core/web/portal_layout.dart";
import "../../../core/web/portal_sidebar.dart";
import "../../../core/utils/booking_utils.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/utils/membership_utils.dart";
import "../../../core/utils/merge_token_utils.dart" show outstandingWaivers;
import "../../../core/widgets/widgets.dart";
import "../../../data/models/booking.dart";
import "../../../data/models/client_info.dart";
import "../../../data/models/earned_badge.dart";
import "../../../data/models/merit_badge_def.dart";
import "../../../data/models/tour_step.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/dashboard_load.dart";
import "../../../data/providers/platform_settings_provider.dart";
import "../../../data/providers/supabase_bootstrap_provider.dart";
import "../../../data/providers/trainer_providers.dart" show waiversProvider, waiverEquivalentsProvider;
import "../badges/badge_gallery_screen.dart";
import "../beep/client_live_session_layer.dart";
import "client_moments.dart";
import "session_rating_host.dart";
import "../booking/advanced_booking_screen.dart";
import "../booking/booking_screen.dart";
import "../booking/day_detail_screen.dart";
import "../challenges/challenge_invite_host.dart";
import "../challenges/challenges_screen.dart";
import "../chat/chat_screen.dart";
import "../sms/sms_opt_in_prompt.dart";
import "../dashboard/client_dashboard_screen.dart";
import "../drawer_screens/habit_tracker_screen.dart";
import "../drawer_screens/history_screen.dart";
import "../drawer_screens/membership_hub_screen.dart";
import "../drawer_screens/profile_settings_screen.dart";
import "../drawer_screens/signatures_screen.dart";
import "../intake/intake_area_screen.dart";
import "../log_progress/log_progress_screen.dart";
import "../plans/nutrition_tab.dart";
import "../plans/plans_screen.dart";
import "../rewards/rewards_screen.dart";
import "../shop/shop_screen.dart";
import "../squad/squad_dashboard_screen.dart";
import "client_shell_state.dart";

class _NavItem {
  const _NavItem(this.key, this.label, this.icon);
  final String key;
  final String label;
  final IconData icon;
}

const _bottomItems = [
  _NavItem("dashboard", "Dashboard", LucideIcons.layoutDashboard),
  _NavItem("plans", "Plans", LucideIcons.clipboardList),
  _NavItem("booking", "Booking", LucideIcons.calendar),
  _NavItem("chat", "Chat", LucideIcons.messageSquare),
  _NavItem("memberships", "Access Hub", LucideIcons.creditCard),
];

const _drawerItems = [
  _NavItem("progress", "Log Progress", LucideIcons.barChart2),
  // Workout Plan and Nutrition Plan are not listed here: both already live
  // in the Plans bottom tab, and a second route to the same screens made
  // the menu longer without adding anything. The "nutrition" screen key is
  // kept below so existing deep links still resolve.
  _NavItem("habits", "Habit Tracker", LucideIcons.flame),
  _NavItem("history", "History", LucideIcons.history),
  _NavItem("forms", "Assessments", LucideIcons.fileText),
  _NavItem("shop", "Shop", LucideIcons.shoppingBag),
  _NavItem("rewards", "Rewards", LucideIcons.gift),
  // Merit Badges is not a menu row: it opens from Profile Settings only (U5).
  _NavItem("challenges", "Challenges", LucideIcons.trophy),
  _NavItem("squad", "My Squad", LucideIcons.users2),
  _NavItem("signatures", "Signatures", LucideIcons.fileSignature),
  _NavItem("support", "Support", LucideIcons.phone),
  _NavItem("settings", "Profile Settings", LucideIcons.settings2),
];

/// Old screen keys that now open another one. "advancedBooking" was the
/// same flow as Recurring Booking under a second name (U9); an old deep
/// link or stale state still lands on the one Recurring Booking screen.
const kClientScreenAliases = {
  "advancedBooking": "recurringBooking",
};

const _titles = {
  "dashboard": "Dashboard",
  "plans": "Plans",
  "booking": "Booking",
  "day": "Booking",
  "recurringBooking": "Recurring Booking",
  "chat": "Chat",
  "memberships": "Access Hub",
  "nutrition": "Nutrition Plan",
  "progress": "Log Progress",
  "habits": "Habit Tracker",
  "challenges": "Challenges",
  "shop": "Shop",
  "rewards": "Rewards",
  "badges": "Merit Badges",
  "forms": "Assessments",
  "history": "History",
  "signatures": "Signatures",
  "support": "Support",
  "squad": "My Squad",
  "settings": "Profile Settings",
};

/// Mirrors ClientShell.jsx: fixed top bar + hamburger drawer + fixed bottom
/// nav wrapping a screen-keyed content area. Uses Scaffold's own drawer /
/// bottomNavigationBar slots (rather than a hand-rolled Stack overlay) so
/// sizing/safe-area/z-order are all handled by the framework.
class ClientShell extends ConsumerStatefulWidget {
  const ClientShell({super.key});

  @override
  ConsumerState<ClientShell> createState() => _ClientShellState();
}

class _ClientShellState extends ConsumerState<ClientShell> {
  OverlayEntry? _dashboardTourEntry;
  StreamSubscription<void>? _smsPromptOpens;
  StreamSubscription<AppAnnouncement?>? _announcementOpens;
  bool _smsSheetOpen = false;
  bool _announcementSheetOpen = false;
  // Closes the drawer directly (bypassing Navigator.pop) so it doesn't get
  // swallowed by the PopScope below, which intercepts pop attempts whenever
  // canPop is false to run its own back-history logic instead.
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  // The single source of truth for "what does back mean right now" — used
  // by the top-bar back button, the swipe gesture, and system back/OS
  // edge-swipe alike, so all three always agree. Order matters: an open
  // drawer wins, then any open local sub-view (a form, a detail drilled
  // into — see local_back_stack.dart), then — only once neither applies
  // — the shell's own screen history.
  void _handleBack() {
    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
      DrawerMotion.closing();
      _scaffoldKey.currentState!.closeDrawer();
      return;
    }
    final local = ref.read(localBackStackProvider.notifier).top;
    if (local != null) {
      local();
      return;
    }
    // Then the page history itself — always the page before this one,
    // whether that was a bottom tab, a menu page or Dashboard.
    final nav = ref.read(clientScreenProvider.notifier);
    if (nav.canGoBack) {
      nav.goBack();
      return;
    }
    // Nothing to go back to and not on Dashboard — a page opened cold (a
    // push notification, a deep link, a reset history). Back goes home
    // rather than doing nothing at all.
    if (ref.read(clientScreenProvider) != "dashboard") nav.go("dashboard");
  }

  @override
  void initState() {
    super.initState();
    PromptData.ready.addListener(_onPromptDataReady);
    // Each time the client area opens (a sign-in), start on Dashboard with
    // an empty history — the previous session's trail must not resurface.
    _smsPromptOpens = SmsOptInPromptBus.opens.listen((_) {
      _openSmsPromptFromPush();
    });
    _announcementOpens = AppAnnouncementBus.opens.listen((announcement) {
      if (!AppAnnouncementBus.pendingFromPush) return;
      final held = AppAnnouncementBus.takePending() ?? announcement;
      _openAnnouncementNotice(fromPush: true, announcement: held);
    });
    Future.microtask(() {
      if (!mounted) return;
      ref.read(clientScreenProvider.notifier).reset();
      if (SmsOptInPromptBus.takePending()) _openSmsPromptFromPush();
      unawaited(_restoreLocalTourSeen());
      // After the dashboard reset, and after this frame, so a cold-start
      // tap has a navigator to land on.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        NotificationHandoff.markNavigatorReady(
          role: "client",
          apply: (target) => applyClientNotification(ref, target),
        );
        if (AppAnnouncementBus.pendingFromPush) {
          _openAnnouncementNotice(
            fromPush: true,
            announcement: AppAnnouncementBus.takePending(),
          );
        } else {
          unawaited(_openAnnouncementNotice());
        }
      });
    });
  }

  void _prewarmAdjacentTabs(String screen) {
    if (_prewarmed || screen != "dashboard") return;
    _prewarmed = true;
    // Microtask, not an idle timer: the dashboard frame has already been
    // scheduled, and widget tests cannot flush Priority.idle tasks.
    Future<void>(() {
      if (!mounted) return;
      for (final tab in clientTabsToPrewarm()) {
        unawaited(ensureClientSections(ref, tab));
      }
    });
  }

  Future<void> _restoreLocalTourSeen() async {
    final id = ref.read(clientInfoProvider).id;
    final flags = await ClientTour.read(id);
    if (!mounted) return;
    if (flags.dashboard || flags.drawer) {
      ref.read(clientRecordProvider.notifier).update(
            (r) => r.copyWith(
              tourSeenDashboard: r.tourSeenDashboard || flags.dashboard,
              tourSeenDrawer: r.tourSeenDrawer || flags.drawer,
            ),
          );
    }
    setState(() => _localTourChecked = true);
  }

  void _onPromptDataReady() {
    if (mounted) setState(() {});
  }

  /// A tapped push opens the opt-in sheet. "Not now" on the card does not
  /// block this, because the person just asked to see it. Opted-out
  /// clients and clients who already agreed still skip it.
  Future<void> _openSmsPromptFromPush() async {
    if (!mounted || _smsSheetOpen) return;
    _smsSheetOpen = true;
    try {
      var gate = ref.read(smsOptInPromptProvider);
      if (!gate.ready) {
        await ref.read(smsOptInPromptProvider.notifier).refresh();
        if (!mounted) return;
        gate = ref.read(smsOptInPromptProvider);
      }
      final info = ref.read(clientInfoProvider);
      final show = showSmsOptInPrompt(
        smsOptIn: info.smsOptIn,
        smsOptedOut: gate.optedOut,
        hiddenUntil: gate.hiddenUntil,
        now: DateTime.now(),
        openedFromPush: true,
      );
      if (!show) return;
      if (ref.read(clientScreenProvider) != "dashboard") {
        ref.read(clientScreenProvider.notifier).go("dashboard");
      }
      await showSmsOptInPromptSheet(context, ref);
    } finally {
      _smsSheetOpen = false;
    }
  }

  /// Clients see the latest owner update notice until they tap Skip or
  /// Update now. Staff never land in this shell. A tapped push still opens
  /// the notice, even if this announcement was skipped earlier.
  Future<void> _openAnnouncementNotice({
    bool fromPush = false,
    AppAnnouncement? announcement,
  }) async {
    if (!mounted || _announcementSheetOpen) return;
    _announcementSheetOpen = true;
    try {
      Map<String, dynamic>? config;
      try {
        config = await SupabaseService.loadAppConfig();
      } catch (_) {}
      var notice = announcement;
      if (fromPush) {
        notice ??= AppAnnouncement.fromConfig(config);
        notice ??= AppAnnouncement.fromPush(const {}, config: config);
      } else {
        notice = AppAnnouncement.fromConfig(config);
        if (notice != null && await AppAnnouncementStore().isSkipped(notice.id)) {
          return;
        }
      }
      if (notice == null || !mounted) return;
      if (notice.message.trim().isEmpty) {
        notice = AppAnnouncement(
          id: notice.id,
          message: AppUpdateConfig.fallbackMessage,
          url: notice.url,
        );
      }
      await showAppAnnouncementNotice(context, announcement: notice);
    } finally {
      _announcementSheetOpen = false;
    }
  }

  // Screens that own their own horizontal swipe (a SwipeableTabView between
  // sub-tabs) — the shell's swipe-to-go-back gesture would otherwise fire
  // on the exact same rightward drag a user makes to flip back a tab,
  // navigating the whole screen away instead of just changing tabs.
  static const _swipeOwnedByScreen = {"plans", "progress", "photos", "measurements"};

  /// The tour is a full-screen, tap-absorbing overlay. It used to re-arm
  /// every single time the client landed back on Dashboard, so coming back
  /// from a page instantly re-covered the screen and the next tap went to
  /// the tour instead of the button the client aimed at — indistinguishable
  /// from "the buttons stopped working". It now gets one chance per app
  /// session, on top of the stored tourSeen flag.
  bool _dashboardTourArmed = true;

  /// Local how-to flags load asynchronously. The record flags still decide
  /// the first frame; a finished local flag then takes the tour down.
  bool _localTourChecked = true;
  OverlayEntry? _wideDrawerTourEntry;
  bool _prewarmed = false;

  /// Set when "Sign now" leaves the dashboard for the waiver. Signing used
  /// to drop the client on Booking, and the button tour waited until they
  /// found their own way back. Finishing the signature comes home first.
  bool _openTourAfterWaiver = false;

  /// "Sign your waiver" — asked once per app session, on Dashboard, while a
  /// required waiver is unsigned (a brand-new client always has one). They
  /// can skip it; booking still asks again before the first session.
  bool _waiverPromptArmed = true;
  bool _waiverPromptOpen = false;

  /// The waiver "Sign now" asked for, handed to the Signatures screen so it
  /// opens that document rather than its list. Cleared when the client
  /// navigates anywhere else, so it can't reopen on a later visit.
  String? _waiverToOpen;

  /// True while the prompt is still due this session — keeps the tour from
  /// opening underneath it in the very frame it's about to appear.
  bool get _waiverPromptPending {
    if (!PromptData.ready.value) return false;
    if (!PromptData.signaturesKnown) return false;
    if (!_waiverPromptArmed) return false;
    if (!ref.read(platformSettingsProvider).requireWaiverAtSignup) return false;
    final info = ref.read(clientInfoProvider);
    if (info.isStaff) return false;
    return outstandingWaivers(
      allDocs: ref.read(waiversProvider),
      signatures: ref.read(clientRecordProvider).signatures,
      clientPlanIds: info.heldPlanIds,
      equivalents: ref.read(waiverEquivalentsProvider),
    ).isNotEmpty;
  }

  Future<void> _maybePromptWaiver(String screen, void Function(String) go) async {
    if (!PromptData.ready.value) return;
    if (!PromptData.signaturesKnown) return;
    if (!_waiverPromptArmed || _waiverPromptOpen || screen != "dashboard") return;
    if (!ref.read(platformSettingsProvider).requireWaiverAtSignup) return;
    final info = ref.read(clientInfoProvider);
    if (info.isStaff) return;
    final outstanding = outstandingWaivers(
      allDocs: ref.read(waiversProvider),
      signatures: ref.read(clientRecordProvider).signatures,
      clientPlanIds: info.heldPlanIds,
      equivalents: ref.read(waiverEquivalentsProvider),
    );
    if (outstanding.isEmpty) return;
    _waiverPromptArmed = false;
    _waiverPromptOpen = true;
    final names = outstanding.map((d) => d.title).join(", ");
    final signNow = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: Row(
          children: [
            Icon(LucideIcons.fileSignature, size: 18, color: AppColors.gold),
            SizedBox(width: 8),
            Expanded(child: Text("Sign your waiver", style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
          ],
        ),
        content: Text(
          "Before your first session, please read and sign: $names.\n\nIt only takes a minute, and you'll need it to book.",
          style: const TextStyle(fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            style: TextButton.styleFrom(foregroundColor: AppColors.mute),
            child: const Text("Skip for now"),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppColors.gold),
            child: const Text("Sign now", style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (!mounted) return;
    _waiverPromptOpen = false;
    if (signNow == true) {
      // Straight into the document itself. Sending them to the Signatures
      // list meant finding the waiver they had just said yes to, which is
      // a step nobody asked for. The first outstanding one is the one the
      // prompt named first. When they finish, [go] brings them home so the
      // button tour can start — it does not leave them on Booking.
      _openTourAfterWaiver = true;
      _waiverToOpen = outstanding.first.id;
      go("signatures");
    } else {
      // Rebuild so the Dashboard tour, held back while this was open, runs.
      setState(() {});
    }
  }

  bool _dashboardTourAlreadySeen(bool tourSeenDashboard) {
    final id = ref.read(clientInfoProvider).id;
    return tourSeenDashboard || ClientTour.cached(id).dashboard;
  }

  bool _drawerTourAlreadySeen() {
    final record = ref.read(clientRecordProvider);
    final id = ref.read(clientInfoProvider).id;
    return record.tourSeenDrawer || ClientTour.cached(id).drawer;
  }

  void _syncDashboardTour(String screen, bool tourSeenDashboard) {
    final shouldShow = screen == "dashboard" &&
        PromptData.ready.value &&
        _localTourChecked &&
        !_dashboardTourAlreadySeen(tourSeenDashboard) &&
        _dashboardTourArmed &&
        !_waiverPromptOpen &&
        !_waiverPromptPending;
    if (shouldShow && _dashboardTourEntry == null) {
      final entry = OverlayEntry(
        builder: (ctx) => CoachmarkOverlay(
          steps: kDashboardTourSteps,
          keys: kDashboardTourKeys,
          onDone: _finishDashboardTour,
        ),
      );
      _dashboardTourEntry = entry;
      Overlay.of(context, rootOverlay: true).insert(entry);
    } else if (!shouldShow && _dashboardTourEntry != null) {
      // Navigated away mid-tour — it's had its turn, so it won't jump back
      // in front of the client when they return.
      _dashboardTourArmed = false;
      _dashboardTourEntry!.remove();
      _dashboardTourEntry = null;
    }
    _syncWideDrawerTour(screen);
  }

  void _syncWideDrawerTour(String screen) {
    if (!portalIsWide(context)) return;
    if (screen != "dashboard" || !_localTourChecked || !PromptData.ready.value) return;
    if (_dashboardTourEntry != null || !_dashboardTourAlreadySeen(ref.read(clientRecordProvider).tourSeenDashboard)) return;
    if (_drawerTourAlreadySeen() || _wideDrawerTourEntry != null) return;
    final entry = OverlayEntry(
      builder: (ctx) => CoachmarkOverlay(
        steps: kDrawerTourSteps,
        keys: kDrawerTourKeys,
        initialKey: TourMemory.clientDrawerKey,
        onPause: (key) => TourMemory.clientDrawerKey = key,
        onDone: _finishWideDrawerTour,
      ),
    );
    _wideDrawerTourEntry = entry;
    Overlay.of(context, rootOverlay: true).insert(entry);
  }

  void _finishWideDrawerTour() {
    TourMemory.clientDrawerKey = null;
    _wideDrawerTourEntry?.remove();
    _wideDrawerTourEntry = null;
    final id = ref.read(clientInfoProvider).id;
    ref.read(clientRecordProvider.notifier).update((r) => r.copyWith(tourSeenDrawer: true));
    unawaited(ClientTour.markSeen(id, drawer: true));
    SupabaseService.updateClientTourSeen(id, drawer: true).catchError((Object _) {});
  }

  Future<void> _runFirstTap(void Function(String) go) async {
    await LoginPrompts.whenDashboardReady();
    await PromptData.whenReady();
    if (!mounted) return;
    await runLoginPromptSequence(
      // iOS: right after they allow notifications, a one-time lock-screen
      // previews tip.
      requestNotifications: () => requestPushThenIosTip(context, PushService.registerForCurrentUser),
      waiverNeeded: () {
        if (!ref.read(platformSettingsProvider).requireWaiverAtSignup) return false;
        if (!PromptData.signaturesKnown) return false;
        final person = ref.read(clientInfoProvider);
        if (person.isStaff) return false;
        return outstandingWaivers(
          allDocs: ref.read(waiversProvider),
          signatures: ref.read(clientRecordProvider).signatures,
          clientPlanIds: person.heldPlanIds,
          equivalents: ref.read(waiverEquivalentsProvider),
        ).isNotEmpty;
      },
      showWaiver: () => _maybePromptWaiver("dashboard", go),
    );
    if (!mounted) return;
    setState(() {});
    _syncDashboardTour(ref.read(clientScreenProvider), ref.read(clientRecordProvider).tourSeenDashboard);
  }

  void _finishDashboardTour() {
    _dashboardTourArmed = false;
    _dashboardTourEntry?.remove();
    _dashboardTourEntry = null;
    final id = ref.read(clientInfoProvider).id;
    ref
        .read(clientRecordProvider.notifier)
        .update((r) => r.copyWith(tourSeenDashboard: true));
    unawaited(ClientTour.markSeen(id, dashboard: true));
    SupabaseService.updateClientTourSeen(
      id,
      dashboard: true,
    ).catchError((Object _) {});
  }

  @override
  void dispose() {
    if (NotificationHandoff.role == "client") NotificationHandoff.unarm();
    PromptData.ready.removeListener(_onPromptDataReady);
    _smsPromptOpens?.cancel();
    _announcementOpens?.cancel();
    _dashboardTourEntry?.remove();
    _wideDrawerTourEntry?.remove();
    super.dispose();
  }

  final Set<String> _shownBadgeIds = {};
  bool _celebrationQueued = false;

  void _queueBadgeCelebration(String clientId, List<EarnedBadge> earned) {
    if (_celebrationQueued) return;
    final pending = earned.where((b) => b.clientId == clientId && b.awaitingCelebration && meritBadgeByKey(b.badgeKey) != null && !_shownBadgeIds.contains(b.id));
    if (pending.isEmpty) return;
    _celebrationQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await _celebrateBadges(clientId, earned);
      } finally {
        _celebrationQueued = false;
      }
    });
  }

  Future<void> _celebrateBadges(String clientId, List<EarnedBadge> earned) async {
    final unseen = earned.where((b) => b.clientId == clientId && b.awaitingCelebration && meritBadgeByKey(b.badgeKey) != null && !_shownBadgeIds.contains(b.id)).toList();
    if (unseen.isEmpty) return;
    for (final b in unseen) {
      _shownBadgeIds.add(b.id);
    }
    if (!mounted) return;
    for (final b in unseen) {
      if (!mounted) return;
      await BadgeEarnedModal.show(context, badgeKey: b.badgeKey);
    }
    try {
      await SupabaseService.markMeritBadgesSeen(unseen.map((b) => b.id).toList());
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final rawScreen = ref.watch(clientScreenProvider);
    final screen = kClientScreenAliases[rawScreen] ?? rawScreen;
    final info = ref.watch(clientInfoProvider);
    final client = ref.watch(clientRecordProvider);
    final bookings = ref.watch(clientBookingsProvider);
    final earnedBadges = ref.watch(earnedBadgesProvider);
    // Waiver docs arrive after the dashboard. Watching them lets the prompt
    // run on the frame they land, instead of only on the empty first frame.
    ref.watch(waiversProvider);
    _queueBadgeCelebration(info.id, earnedBadges);
    final plan = ref
        .watch(membershipPlansProvider.notifier)
        .byId(info.membershipPlanId);
    final pendingBooking = ref.watch(pendingBookingTargetProvider);
    final pendingDay = ref.watch(pendingDayDetailDateProvider);
    void go(String key) {
      // A waiver asked for by "Sign now" is for that one trip to Signatures
      // only. Without this it would reopen every later visit, so a client
      // who already signed it couldn't reach their own list of signatures.
      if (key != "signatures") _waiverToOpen = null;
      ref.read(clientScreenProvider.notifier).go(kClientScreenAliases[key] ?? key);
      if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
        DrawerMotion.closing();
        _scaffoldKey.currentState?.closeDrawer();
      }
    }

    void goTab(String key) {
      MorphFlights.markTabSwitch();
      go(key);
    }

    if (LoginPrompts.armed && screen == "dashboard") {
      LoginPrompts.attach(() => _runFirstTap(go));
    }
    unawaited(ensureClientSections(ref, screen));

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // After a fresh login the first tap asks for notifications, then the
      // waiver. Until that tap, neither the waiver nor the tour covers the
      // dashboard. A scroll does not count as that tap.
      _prewarmAdjacentTabs(screen);
      if (LoginPrompts.armed || LoginPrompts.holding) return;
      if (!PromptData.ready.value) return;
      // The waiver question comes first; the tour waits until it's answered.
      _maybePromptWaiver(screen, go);
      _syncDashboardTour(screen, client.tourSeenDashboard);
    });

    // Plain nav into Booking (bottom bar / menu) — no stale target left over
    // from a previous calendar-pick or reschedule.
    void goBooking() {
      ref.read(pendingBookingTargetProvider.notifier).set(null);
      go("booking");
    }

    void goBookingTab() {
      MorphFlights.markTabSwitch();
      goBooking();
    }

    void startReschedule(Booking b) {
      ref
          .read(pendingBookingTargetProvider.notifier)
          .set(BookingTarget(initialDate: b.date, reschedule: b));
      go("booking");
    }

    // Tapping a calendar date — mirrors the dot shown on WorkoutCalendar
    // (calendarDayStatus is the shared source of truth for both, so the dot
    // and the tap behavior never disagree): a date WITH a dot (checked-in,
    // unmarked past booking, or upcoming booking) opens the day-detail
    // screen. A date with NO dot — including one whose only booking was a
    // no-show/early-cancel/late-cancel — goes to the booking flow if it's
    // today or later, or does nothing at all if it's already in the past.
    void pickCalendarDate(String date) {
      final status = calendarDayStatus(client, info, bookings, date);
      if (status != null) {
        ref.read(pendingDayDetailDateProvider.notifier).set(date);
        go("day");
      } else if (date.compareTo(isoToday()) >= 0) {
        ref
            .read(pendingBookingTargetProvider.notifier)
            .set(BookingTarget(initialDate: date));
        go("booking");
      }
    }

    // Watched, not read: opening or closing a sub-view has to re-evaluate
    // whether back exits the app, and whether the top bar shows an arrow.
    final hasLocalBack = ref.watch(localBackStackProvider).isNotEmpty;
    final canGoBack = ref.watch(clientScreenProvider.notifier).canGoBack;
    final showBack = screen != "dashboard" || canGoBack || hasLocalBack;
    final wide = portalIsWide(context);

    return PopScope(
      // Exit the app only from Dashboard, with nothing open and nothing
      // behind it. Everywhere else back stays inside the app.
      canPop: screen == "dashboard" && !canGoBack && !hasLocalBack,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleBack();
      },
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: AppColors.bg,
        drawer: wide ? null : _ClientDrawer(info: info, screen: screen, onGo: go),
        body: PortalBody(
          wide: wide,
          sidebar: PortalSidebar(
            itemKey: (id) => kDashboardTourKeys["dash-nav-$id"] ?? kDrawerTourKeys["drawer-$id"],
            entries: [
              for (final item in _bottomItems)
                PortalNavEntry(
                  item.key,
                  item.label,
                  item.icon,
                  showUnread: item.key == "chat" && ref.watch(unreadChatKeysProvider.select((keys) => keys.isNotEmpty)),
                ),
              for (final item in _drawerItems) PortalNavEntry(item.key, item.label, item.icon),
            ],
            selected: screen,
            onSelect: (key) {
              const kept = {"dashboard", "plans", "booking", "chat", "memberships"};
              if (key == "booking") {
                goBookingTab();
              } else if (kept.contains(key)) {
                goTab(key);
              } else {
                go(key);
              }
            },
            footer: PortalSignOutButton(
              onTap: () {
                SupabaseService.signOut();
                ref.read(clientSignedInProvider.notifier).signOut();
              },
            ),
          ),
          child: BackSwipeListener(
          onBack: _handleBack,
          ignored: () => _swipeOwnedByScreen.contains(ref.read(clientScreenProvider)),
          child: ChallengeInviteHost(
            onOpenChallenge: (id) {
              ref.read(pendingChallengeIdProvider.notifier).set(id);
              go("challenges");
            },
            child: Stack(
            children: [
              SafeArea(
                bottom: false,
                child: Column(
                  children: [
                    // Top bar
                    Container(
                      decoration: BoxDecoration(
                        color: AppColors.bg,
                        border: Border(
                          bottom: BorderSide(color: AppColors.line),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        child: CenteredTitleBar(
                          title: _titles[screen] ?? "",
                          leading: [
                            // Both of these used to be 22x22 hit areas sitting
                            // 6px apart — roughly 3.5mm on a real phone, with
                            // a 1mm gap between two different actions. Taps
                            // landed on nothing, or opened the drawer when
                            // back was meant, which read as "back is broken".
                            // A widget test never catches it (it taps the
                            // exact centre), so they're now full 44px targets
                            // with real space between them.
                            if (!wide)
                            Builder(
                              key: kDashboardTourKeys["dash-hamburger"],
                              builder: (context) => IconButton(
                                onPressed: gateLoginTap(() {
                                  FocusManager.instance.primaryFocus?.unfocus();
                                  DrawerMotion.opening();
                                  Scaffold.of(context).openDrawer();
                                }),
                                icon: Icon(
                                  LucideIcons.menu,
                                  size: 22,
                                  color: AppColors.txt,
                                ),
                                padding: EdgeInsets.zero,
                                visualDensity: VisualDensity.standard,
                                constraints: const BoxConstraints(
                                  minWidth: 44,
                                  minHeight: 44,
                                ),
                              ),
                            ),
                            if (showBack) ...[
                              const SizedBox(width: 8),
                              IconButton(
                                onPressed: gateLoginTap(_handleBack),
                                tooltip: "Back",
                                icon: Icon(
                                  LucideIcons.chevronLeft,
                                  size: 24,
                                  color: AppColors.txt,
                                ),
                                padding: EdgeInsets.zero,
                                visualDensity: VisualDensity.standard,
                                constraints: const BoxConstraints(
                                  minWidth: 44,
                                  minHeight: 44,
                                ),
                              ),
                            ],
                          ],
                          trailing: [
                            if (screen == "chat") ...[
                              IconButton(
                                onPressed: gateLoginTap(() => showChatInfoSheet(context)),
                                icon: Icon(
                                  LucideIcons.info,
                                  size: 20,
                                  color: AppColors.mute,
                                ),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 44,
                                  minHeight: 44,
                                ),
                              ),
                              const SizedBox(width: 4),
                            ],
                            TapHighlight(
                              onTap: () => go("settings"),
                              borderRadius: BorderRadius.circular(20),
                              child: (info.photo != null && info.photo!.isNotEmpty)
                                  ? Avatar(
                                      src: info.photo,
                                      name: info.name,
                                      size: 40,
                                      active: true,
                                    )
                                  : Container(
                                      width: 40,
                                      height: 40,
                                      padding: const EdgeInsets.all(7),
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        border: Border.all(color: AppColors.gold, width: 1.5),
                                        color: AppColors.gold.withValues(alpha: 0.15),
                                      ),
                                      child: Image.asset("assets/images/logo.png", fit: BoxFit.contain),
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // Content
                    Expanded(
                      child: KeptTabStack(
                        mode: screen,
                        tabIds: const ["dashboard", "plans", "booking", "chat", "memberships"],
                        tabBuilder: (id) => switch (id) {
                        "dashboard" => ClientDashboardScreen(
                          client: client,
                          info: info,
                          plan: plan,
                          bookings: bookings,
                          onGoBooking: goBooking,
                          onLogWorkout: () => go("plans"),
                          onPickDate: pickCalendarDate,
                          onGoHabits: () => go("habits"),
                          earnedBadges: earnedBadges,
                          onGoHistory: () => go("history"),
                          onGoMemberships: () => go("memberships"),
                          onGoToForm: (formKey) {
                            ref
                                .read(pendingIntakeFormKeyProvider.notifier)
                                .set(formKey);
                            go("forms");
                          },
                        ),
                        "chat" => const ChatScreen(),
                        "plans" => const PlansScreen(),
                        "booking" => BookingScreen(
                          onGoMemberships: () => go("memberships"),
                          onGoSignatures: () => go("signatures"),
                          initialDate: pendingBooking?.initialDate,
                          initialReschedule: pendingBooking?.reschedule,
                        ),
                        "memberships" => MembershipHubScreen(
                          onPurchased: () {
                            if (ref.read(pendingSingleResumeProvider) != null) goBooking();
                          },
                        ),
                        _ => const SizedBox.expand(),
                        },
                        other: const {"dashboard", "plans", "booking", "chat", "memberships"}.contains(screen)
                            ? const SizedBox.expand()
                            : AnimatedScreenSwitcher(
                        screenKey: screen,
                        child: switch (screen) {
                        "day" => DayDetailScreen(
                          date: pendingDay ?? isoToday(),
                          onBack: () => go("dashboard"),
                          onReschedule: startReschedule,
                          onGoPlans: () => go("plans"),
                        ),
                        // The one Recurring Booking flow (U9). The widget
                        // keeps its old class name; every label says
                        // Recurring Booking.
                        "recurringBooking" => AdvancedBookingScreen(
                          onDone: () => go("booking"),
                          onGoSignatures: () => go("signatures"),
                        ),
                        "nutrition" => const NutritionTab(),
                        "habits" => const HabitTrackerScreen(),
                        "history" => const HistoryScreen(),
                        "signatures" => SignaturesScreen(
                          onGoBooking: () {
                            if (_openTourAfterWaiver) {
                              _openTourAfterWaiver = false;
                              go("dashboard");
                              return;
                            }
                            goBooking();
                          },
                          openDocId: _waiverToOpen,
                          onOpened: () => _waiverToOpen = null,
                        ),
                        "support" => const SupportScreen(),
                        "shop" => const ShopScreen(),
                        "challenges" => const ChallengesScreen(),
                        // No "See all Merit Badges" link here: the gallery
                        // opens from Profile Settings only (U5).
                        "rewards" => RewardsScreen(clientId: info.id),
                        "badges" => BadgeGalleryScreen(clientId: info.id),
                        "settings" => ProfileSettingsScreen(
                          onReschedule: startReschedule,
                          onOpenHistory: () => go("history"),
                        ),
                        "squad" => const SquadDashboardScreen(),
                        "forms" => IntakeAreaScreen(
                          profileId: info.id,
                          client: client,
                          who: "client",
                          onSaved: (key, record) => ref
                              .read(clientRecordProvider.notifier)
                              .update(
                                (r) => r.copyWith(
                                  intake: {...r.intake, key: record},
                                ),
                              ),
                        ),
                        "progress" ||
                        "photos" ||
                        "measurements" => const LogProgressScreen(),
                        _ => PlaceholderScreen(
                          title: _titles[screen] ?? screen,
                        ),
                      },
                      ),
                      ),
                    ),
                  ],
                ),
              ),
              // Recurring Booking — pinned above the bottom bar, Booking tab only.
              // Scaffold already sizes `body` to exclude bottomNavigationBar, so
              // bottom: 8 here lands just above it, no extra offset needed.
              // Hidden without a plan for the same reason the booking steps
              // are: the Booking tab shows a "get a plan" panel instead, and
              // a button that leads to its own "you need a membership"
              // refusal would undercut that.
              // Also hidden whenever something is open on top of the booking
              // list — signing a waiver, confirming a pick, cancelling —
              // where it belongs to a screen the client has stepped past.
              if (screen == "booking" &&
                  ref.watch(localBackStackProvider).isEmpty &&
                  (heldAccessPlans(info, ref.watch(membershipPlansProvider)).isNotEmpty || info.isStaff))
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 8,
                  child: BtnGold(
                    full: true,
                    onPressed: () {
                      ref.read(pendingBookingTargetProvider.notifier).set(null);
                      go("recurringBooking");
                    },
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          LucideIcons.calendar,
                          size: 15,
                          color: AppColors.onGold,
                        ),
                        SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            "Recurring Booking",
                            maxLines: 2,
                            textAlign: TextAlign.center,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              // Session started window + pinned Beep Your Coach bar.
              ClientLiveSessionLayer(
                screen: screen,
                onOpenChat: () => go("chat"),
                onOpenWorkout: () => go("plans"),
              ),
              const SessionRatingHost(),
              const ClientMoments(),
              const DeviceCalendarSyncHost(),
            ],
          ),
          ),
        ),
        ),
        bottomNavigationBar: wide ? null : DecoratedBox(
          decoration: BoxDecoration(
            color: AppColors.bottomBarBg,
            border: Border(top: BorderSide(color: AppColors.line)),
          ),
          child: SafeArea(
            top: false,
            child: SizedBox(
              height: isLargeText(context) ? 76 : 68,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                children: _bottomItems.map((item) {
                  final on = screen == item.key;
                  return Expanded(
                    key: kDashboardTourKeys["dash-nav-${item.key}"],
                    child: TapHighlight(
                      onTap: item.key == "booking"
                          ? goBookingTab
                          : () => goTab(item.key),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 9, bottom: 11),
                        child: AnimatedTabIcon(
                          icon: item.icon,
                          label: item.label,
                          selected: on,
                          showDot: item.key == "chat" && ref.watch(unreadChatKeysProvider.select((keys) => keys.isNotEmpty)),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ClientDrawer extends ConsumerStatefulWidget {
  const _ClientDrawer({
    required this.info,
    required this.screen,
    required this.onGo,
  });

  final ClientInfo info;
  final String screen;
  final void Function(String) onGo;

  @override
  ConsumerState<_ClientDrawer> createState() => _ClientDrawerState();
}

class _ClientDrawerState extends ConsumerState<_ClientDrawer> {
  OverlayEntry? _tourEntry;

  @override
  void initState() {
    super.initState();
    // Mirrors ClientShell.jsx's `drawer && !client.tourSeen?.drawer` — the
    // Drawer route only exists while open, so (unlike the dashboard tour)
    // this only ever gets one chance to show per open: inserted here on
    // mount, removed in dispose() whichever way the Drawer closes (Skip/
    // Got it, swipe-to-dismiss, tapping outside, or the back button).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!PromptData.ready.value) return;
      unawaited(_maybeShowTour());
    });
  }

  Future<void> _maybeShowTour() async {
    final id = widget.info.id;
    await ClientTour.read(id);
    if (!mounted) return;
    if (ref.read(clientRecordProvider).tourSeenDrawer || ClientTour.cached(id).drawer) return;
    _showTour();
  }

  void _showTour() {
    if (_tourEntry != null) return;
    final entry = OverlayEntry(
      builder: (ctx) => CoachmarkOverlay(
        steps: kDrawerTourSteps,
        keys: kDrawerTourKeys,
        // Closing the menu early used to start the tour over at step 1 the
        // next time it opened. Pick up the step they were on instead.
        initialKey: TourMemory.clientDrawerKey,
        onPause: (key) => TourMemory.clientDrawerKey = key,
        onDone: _finishTour,
      ),
    );
    _tourEntry = entry;
    Overlay.of(context, rootOverlay: true).insert(entry);
  }

  void _finishTour() {
    TourMemory.clientDrawerKey = null;
    _tourEntry?.remove();
    _tourEntry = null;
    ref
        .read(clientRecordProvider.notifier)
        .update((r) => r.copyWith(tourSeenDrawer: true));
    unawaited(ClientTour.markSeen(widget.info.id, drawer: true));
    SupabaseService.updateClientTourSeen(
      widget.info.id,
      drawer: true,
    ).catchError((Object _) {});
  }

  @override
  void dispose() {
    _tourEntry?.remove();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final screen = widget.screen;
    final onGo = widget.onGo;
    return Drawer(
      backgroundColor: AppColors.drawerBg,
      width: 270,
      child: DrawerFromButton(
        child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Image.asset("assets/images/logo.png", height: 24),
                  const Spacer(),
                  // Light/dark here as well as in Profile Settings: the full
                  // picker is the right home for the setting, but nobody
                  // walks to Settings mid-workout to dim a screen.
                  const ThemeModeToggleButton(),
                  IconButton(
                    onPressed: gateLoginTap(() {
                      DrawerMotion.closing();
                      Scaffold.of(context).closeDrawer();
                    }),
                    tooltip: "Close menu",
                    icon: Icon(
                      LucideIcons.x,
                      size: 20,
                      color: AppColors.mute,
                    ),
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.standard,
                    constraints: const BoxConstraints(
                      minWidth: 44,
                      minHeight: 44,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Avatar(
                    src: info.photo,
                    name: info.name,
                    size: 40,
                    active: true,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          info.name,
                          maxLines: 2,
                          softWrap: true,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                          ),
                        ),
                        Text(
                          info.city ?? "",
                          maxLines: 2,
                          softWrap: true,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.mute,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              Padding(
                padding: EdgeInsets.only(top: 16, bottom: 12),
                child: Divider(color: AppColors.line, height: 1),
              ),
              Expanded(
                // A plain scroll view, not a lazy list, so every row exists
                // when the tour opens — including the ones below the fold on
                // a short phone. The tour then scrolls each row into view.
                child: SingleChildScrollView(
                  padding: EdgeInsets.zero,
                  child: Column(
                  children: _drawerItems.map((item) {
                    final on = screen == item.key;
                    return TapHighlight(
                      key: kDrawerTourKeys["drawer-${item.key}"],
                      onTap: () => onGo(item.key),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 13,
                        ),
                        decoration: BoxDecoration(
                          color: on
                              ? AppColors.gold
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              item.icon,
                              size: 18,
                              color: on ? AppColors.onGold : AppColors.mute,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                item.label,
                                maxLines: 2,
                                softWrap: true,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: on ? AppColors.onGold : AppColors.txt,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                  ),
                ),
              ),
              Divider(color: AppColors.line, height: 1),
              TapHighlight(
                onTap: () {
                  SupabaseService.signOut();
                  ref.read(clientSignedInProvider.notifier).signOut();
                },
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 11),
                  child: Row(
                    children: [
                      Icon(
                        LucideIcons.lock,
                        size: 16,
                        color: AppColors.errorText,
                      ),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          "Sign out",
                          maxLines: 2,
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.errorText,
                          ),
                        ),
                      ),
                    ],
                  ),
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
