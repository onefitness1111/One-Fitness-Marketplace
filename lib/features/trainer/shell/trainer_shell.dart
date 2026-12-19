import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/calendar/calendar_sync_ui.dart";
import "../../../core/chat/unread_chat.dart";
import "../../../core/chat/unread_dot.dart";
import "../../../core/live_log/live_log_store.dart";
import "../../../core/motion/morph_clip.dart";
import "../../../core/motion/motion.dart";
import "../../../core/navigation/back_swipe.dart";
import "../../../core/navigation/local_back_stack.dart";
import "../../../core/notifications/notification_handoff.dart";
import "../../../core/notifications/notification_navigation.dart";
import "../../../core/notifications/push_service.dart";
import "../../../core/session/login_prompts.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/web/portal_layout.dart";
import "../../../core/web/portal_sidebar.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/tour_step.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/supabase_bootstrap_provider.dart";
import "../../../data/providers/trainer_providers.dart";
import "../challenges/coach_challenges_screen.dart";
import "../chat/coach_chat_screen.dart";
import "../clients/clients_screen.dart";
import "../dashboard/self_book_screen.dart";
import "../dashboard/trainer_home_screen.dart";
import "../exercises/equipment_library_screen.dart";
import "../exercises/exercises_screen.dart";
import "../memberships/manage_memberships_screen.dart";
import "../memberships/manage_products_screen.dart";
import "../memberships/manage_waivers_screen.dart";
import "../programs/plan_template_page.dart";
import "../programs/program_library_page.dart";
import "../payments/collect_payments_screen.dart";
import "../../../data/providers/coach_permissions_provider.dart";
import "../reports/reports_hub_screen.dart";
import "../requests/requests_screen.dart";
import "../schedule/calendar_sync_page.dart";
import "../schedule/schedule_screen.dart";
import "../schedule/waitlist_screen.dart";
import "../settings/customize_platform_screen.dart";
import "../settings/email_templates_screen.dart";
import "../staff/my_pay_screen.dart";
import "../staff/my_profile_screen.dart";
import "../staff/staff_screen.dart";
import "trainer_shell_state.dart";

class _NavItem {
  const _NavItem(this.key, this.label, this.icon);
  final String key;
  final String label;
  final IconData icon;
}

const _bottomItemsBase = [
  _NavItem("dashboard", "Dashboard", LucideIcons.dumbbell),
  _NavItem("clients", "Clients", LucideIcons.users),
  _NavItem("chat", "Chat", LucideIcons.messageSquare),
  _NavItem("schedule", "Schedule", LucideIcons.calendar),
];
const _staffBottomItem = _NavItem("staff", "Staff", LucideIcons.user);

List<PortalNavEntry> _trainerWideNav({
  required bool isOwner,
  bool canSeePay = true,
  required List<_NavItem> bottom,
  required int newCoachCount,
}) {
  final entries = <PortalNavEntry>[
    for (final item in bottom)
      PortalNavEntry(
        item.key,
        item.key == "staff" ? staffNavLabel(newCoachCount) : item.label,
        item.icon,
      ),
  ];
  void add(String id, String label, IconData icon) {
    if (entries.any((entry) => entry.id == id)) return;
    entries.add(PortalNavEntry(id, label, icon));
  }

  add("requests", "Requests", LucideIcons.clipboardList);
  add("waitlist", "Waitlist", LucideIcons.clock);
  add("exercises", "Exercises", LucideIcons.dumbbell);
  add("equipment", "Equipment Library", LucideIcons.wrench);
  add("challenges", "Challenges", LucideIcons.trophy);
  add("planTemplates", "Workout templates", LucideIcons.clipboardList);
  if (isOwner) {
    add("builderWorkout", "Build Workout Program", LucideIcons.clipboardList);
    add("builderNutrition", "Build Nutrition Program", LucideIcons.apple);
    add("memberships", "Access Hub", LucideIcons.clipboardList);
    add("products", "Products", LucideIcons.package);
    // Collect Payments is always here, not only when the Dashboard tile
    // shows up because money is owed (U2).
    add("collect", "Collect Payments", LucideIcons.wallet);
    add("reports", "Reports", LucideIcons.clipboardCheck);
    add("platformSettings", "Customize Platform", LucideIcons.slidersHorizontal);
    add("emailTemplates", "Email templates", LucideIcons.mail);
    add("waivers", "Waivers & Contracts", LucideIcons.fileSignature);
  } else {
    // Badge progress lives on My Profile only (U8), so there is no
    // separate Merit Badges entry.
    add("myprofile", "My Profile", LucideIcons.user);
    // Every coach gets reports of their own sessions. My Pay is the owner's
    // "See own revenue" switch for that coach.
    add("reports", "Reports", LucideIcons.clipboardCheck);
    if (canSeePay) add("mypay", "My Pay", LucideIcons.clipboardCheck);
    add("calendarsync", "Calendar Sync", LucideIcons.calendar);
  }
  add("support", "Support", LucideIcons.phone);
  return entries;
}

/// The one Staff page (U7) carries the count of coaches the owner hasn't
/// opened yet, the way the old Coaches entry did.
String staffNavLabel(int newCoachCount) => newCoachCount > 0 ? "Staff ($newCoachCount new)" : "Staff";

/// Screen keys that were folded into another page. A stale mode, a test or
/// an old deep link that still names one lands on the page that replaced it.
const kTrainerModeAliases = {
  // U7: Coaches and the Staff tab are one page now.
  "coaches": "staff",
  // U8: badge progress is on the coach's own profile.
  "coachbadges": "myprofile",
};

const _titles = {
  "dashboard": "Dashboard",
  "clients": "Clients",
  "schedule": "Schedule",
  "requests": "Requests",
  "chat": "Chat",
  "staff": "Staff",
  "selfbook": "Book Session",
  "challenges": "Challenges",
  "myprofile": "My Profile",
  "calendarsync": "Calendar Sync",
  "products": "Products",
  "reports": "Reports",
  "collect": "Collect Payments",
  "waitlist": "Waitlist",
  "memberships": "Access Hub",
  "waivers": "Waivers & Contracts",
  "platformSettings": "Customize Platform",
  "emailTemplates": "Email templates",
  "mypay": "My Pay",
  "exercises": "Exercises",
  "equipment": "Equipment Library",
  "builderWorkout": "Build Workout Program",
  "builderNutrition": "Build Nutrition Program",
  "planTemplates": "Workout templates",
  "support": "Support",
};

/// Mirrors App.jsx's trainer-side chrome: top bar (hamburger + title),
/// permission-gated hamburger drawer, and a bottom nav (Staff tab only for
/// the owner). Each `trainerMode` destination routes to its own screen.
/// "selfbook" has no drawer/bottom-nav entry of its own; the dashboard's
/// "Book session · Lead by example" strip that opened it has been removed,
/// so it's currently unreachable (kept so it can be brought back).
class TrainerShell extends ConsumerStatefulWidget {
  const TrainerShell({super.key});

  @override
  ConsumerState<TrainerShell> createState() => _TrainerShellState();
}

class _TrainerShellState extends ConsumerState<TrainerShell> {
  OverlayEntry? _homeTourEntry;
  OverlayEntry? _wideMenuTourEntry;
  bool _homeTourArmed = true;
  bool _homeTourChecking = false;
  bool _wideMenuTourChecking = false;

  // Closes the drawer directly (bypassing Navigator.pop) so it doesn't get
  // swallowed by the PopScope below, which intercepts pop attempts whenever
  // canPop is false to run its own back-history logic instead.
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  // The single source of truth for "what does back mean right now" —
  // used by the top-bar back button, the swipe gesture, and system back/
  // OS edge-swipe alike, so all three always agree. Order matters: an
  // open drawer wins, then any open local sub-view (a form, a detail
  // drilled into — see local_back_stack.dart), then — only once neither
  // applies — the shell's own mode history.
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
    // Back retraces the screens actually visited, one at a time, for bottom
    // tabs and drawer screens alike.
    final nav = ref.read(trainerModeProvider.notifier);
    if (nav.canGoBack) {
      nav.goBack();
      return;
    }
    // Nothing left to retrace and not on Dashboard — back goes home rather
    // than doing nothing. On Dashboard the PopScope lets it exit the app.
    if (ref.read(trainerModeProvider) != "dashboard") nav.go("dashboard");
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final auth = ref.read(trainerAuthProvider);
      if (auth == null) return;
      NotificationHandoff.markNavigatorReady(
        role: auth == "owner" ? "owner" : "coach",
        apply: (target) => applyStaffNotification(ref, target),
      );
    });
  }

  @override
  void dispose() {
    final armed = NotificationHandoff.role;
    if (armed == "coach" || armed == "owner") NotificationHandoff.unarm();
    _homeTourEntry?.remove();
    _wideMenuTourEntry?.remove();
    super.dispose();
  }

  Future<void> _runFirstTap() async {
    await LoginPrompts.whenDashboardReady();
    if (!mounted) return;
    await runLoginPromptSequence(
      requestNotifications: PushService.registerForCurrentUser,
      waiverNeeded: () => false,
      showWaiver: () async {},
    );
    if (mounted) setState(() {});
  }

  void _syncHomeTour(String mode, bool isOwner, String? staffId) {
    if (LoginPrompts.armed || LoginPrompts.holding) return;
    if (staffId == null || mode != "dashboard") {
      if (mode != "dashboard" && _homeTourEntry != null) {
        _homeTourArmed = false;
        _homeTourEntry!.remove();
        _homeTourEntry = null;
      }
      if (mode != "dashboard" && _wideMenuTourEntry != null) {
        _wideMenuTourEntry!.remove();
        _wideMenuTourEntry = null;
      }
      return;
    }
    if (_homeTourEntry != null || _homeTourChecking) return;
    if (!_homeTourArmed) {
      if (portalIsWide(context)) unawaited(_syncWideMenuTour(isOwner, staffId));
      return;
    }
    _homeTourChecking = true;
    final which = isOwner ? "owner-home" : "coach-home";
    StaffTour.seen(staffId, which).then((already) {
      _homeTourChecking = false;
      if (!mounted || !_homeTourArmed || _homeTourEntry != null) return;
      if (already) {
        _homeTourArmed = false;
        if (portalIsWide(context)) unawaited(_syncWideMenuTour(isOwner, staffId));
        return;
      }
      if (ref.read(trainerModeProvider) != "dashboard") return;
      final entry = OverlayEntry(
        builder: (ctx) => CoachmarkOverlay(
          steps: isOwner ? kOwnerHomeTourSteps : kCoachHomeTourSteps,
          keys: kStaffTourKeys,
          onDone: () => _finishHomeTour(staffId, which),
        ),
      );
      _homeTourEntry = entry;
      Overlay.of(context, rootOverlay: true).insert(entry);
    });
  }

  void _finishHomeTour(String staffId, String which) {
    _homeTourArmed = false;
    _homeTourEntry?.remove();
    _homeTourEntry = null;
    unawaited(StaffTour.markSeen(staffId, which));
    if (mounted && portalIsWide(context)) {
      _syncWideMenuTour(ref.read(trainerAuthProvider) == "owner", staffId);
    }
  }

  Future<void> _syncWideMenuTour(bool isOwner, String staffId) async {
    if (!mounted || _homeTourEntry != null || _wideMenuTourEntry != null || _wideMenuTourChecking) return;
    if (ref.read(trainerModeProvider) != "dashboard") return;
    _wideMenuTourChecking = true;
    final which = isOwner ? "owner-menu" : "coach-menu";
    final already = await StaffTour.seen(staffId, which);
    _wideMenuTourChecking = false;
    if (already) return;
    if (!mounted || _wideMenuTourEntry != null || _homeTourEntry != null) return;
    if (isOwner) ownerMenuTourOpenMore.value = true;
    final entry = OverlayEntry(
      builder: (ctx) => CoachmarkOverlay(
        steps: isOwner ? kOwnerMenuTourSteps : kCoachMenuTourSteps,
        keys: kStaffTourKeys,
        initialKey: TourMemory.staffDrawerKey,
        onPause: (key) => TourMemory.staffDrawerKey = key,
        onDone: () {
          TourMemory.staffDrawerKey = null;
          ownerMenuTourOpenMore.value = false;
          _wideMenuTourEntry?.remove();
          _wideMenuTourEntry = null;
          unawaited(StaffTour.markSeen(staffId, which));
        },
      ),
    );
    _wideMenuTourEntry = entry;
    Overlay.of(context, rootOverlay: true).insert(entry);
  }

  @override
  Widget build(BuildContext context) {
    final rawMode = ref.watch(trainerModeProvider);
    final mode = kTrainerModeAliases[rawMode] ?? rawMode;
    final trainerAuth = ref.watch(trainerAuthProvider);
    final isOwner = trainerAuth == "owner";
    final canSeePay = ref.watch(coachCanProvider(CoachPermission.seeOwnRevenue));
    if (mode == "staff" || mode == "mypay" || mode == "reports") {
      unawaited(ensureTrainerPay(ref));
    }

    void go(String key) {
      ref.read(trainerModeProvider.notifier).go(kTrainerModeAliases[key] ?? key);
      if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
        DrawerMotion.closing();
        _scaffoldKey.currentState?.closeDrawer();
      }
      unawaited(ensureStaffSections(ref, key));
    }

    if (!isOwner && LoginPrompts.armed && mode == "dashboard") {
      LoginPrompts.attach(_runFirstTap);
    }
    unawaited(ensureStaffSections(ref, mode));
    final openClient = ref.watch(selectedClientIdProvider);
    if (mode == "clients" && openClient != null && openClient.isNotEmpty) {
      unawaited(ensureFullClientRecord(ref, openClient));
    }

    final bottomItems = [
      ..._bottomItemsBase,
      if (isOwner) _staffBottomItem,
    ];

    final canGoBack = ref.read(trainerModeProvider.notifier).canGoBack;
    // Watched, not read: a sub-view opening or closing must re-evaluate
    // whether system back should exit the app.
    final hasLocalBack = ref.watch(localBackStackProvider).isNotEmpty;

    // A page other than Dashboard always has somewhere to go back to — home
    // at worst — so back only exits the app from Dashboard itself.
    final showBack = mode != "dashboard" || canGoBack || hasLocalBack;
    final wide = portalIsWide(context);
    final newCoachCount = ref.watch(trainersProvider).where((t) => !t.reviewedByOwner).length;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncHomeTour(mode, isOwner, trainerAuth);
    });

    return PopScope(
      canPop: mode == "dashboard" && !canGoBack && !hasLocalBack,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleBack();
      },
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: AppColors.bg,
        drawer: wide ? null : _TrainerDrawer(mode: mode, isOwner: isOwner, canSeePay: canSeePay, onGo: go),
        body: PortalBody(
          wide: wide,
          sidebar: PortalSidebar(
            itemKey: (id) => kStaffTourKeys["staff-nav-$id"] ?? kStaffTourKeys["staff-drawer-$id"],
            entries: [
              for (final entry in _trainerWideNav(isOwner: isOwner, canSeePay: canSeePay, bottom: bottomItems, newCoachCount: newCoachCount))
                PortalNavEntry(
                  entry.id,
                  entry.label,
                  entry.icon,
                  showUnread: entry.id == "chat" && ref.watch(unreadChatKeysProvider).isNotEmpty,
                ),
            ],
            selected: mode,
            onSelect: go,
            footer: PortalSignOutButton(
              onTap: () {
                SupabaseService.signOut();
                ref.read(trainerAuthProvider.notifier).signOut();
              },
            ),
          ),
          child: BackSwipeListener(
          onBack: _handleBack,
          child: SafeArea(
            bottom: false,
            child: Column(
              // Full width. A centered column gives the body a minimum
              // width of zero, and the page below then collapses.
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const DeviceCalendarSyncHost(),
                Container(
                  decoration: BoxDecoration(
                    color: AppColors.bg,
                    border: Border(bottom: BorderSide(color: AppColors.line)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 8,
                    ),
                    child: CenteredTitleBar(
                      title: _titles[mode] ?? "",
                      leading: [
                        // Both of these used to be 22x22 hit areas sitting
                        // 6px apart — roughly 3.5mm on a real phone, with a
                        // 1mm gap between two different actions. Taps landed
                        // on nothing, or opened the drawer when back was
                        // meant, which read as "back is broken". Same fix as
                        // ClientShell's top bar.
                        if (!wide)
                        Builder(
                          key: kStaffTourKeys["staff-hamburger"],
                          builder: (context) => IconButton(
                            onPressed: gateLoginTap(() {
                              FocusManager.instance.primaryFocus?.unfocus();
                              DrawerMotion.opening();
                              Scaffold.of(context).openDrawer();
                            }),
                            icon: Icon(
                              LucideIcons.menu,
                              size: 22,
                              color: AppColors.gold,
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
                              color: AppColors.gold,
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
                    ),
                  ),
                ),
                Expanded(
                  child: _KeptTabs(
                    mode: mode,
                    isOwner: isOwner,
                    other: AnimatedScreenSwitcher(
                      screenKey: mode,
                      child: switch (mode) {
                      "waitlist" => const WaitlistScreen(),
                      "requests" => const RequestsScreen(),
                      "exercises" => const ExercisesScreen(),
                      "equipment" => const EquipmentLibraryScreen(),
                      "builderWorkout" => const ProgramLibraryPage(kind: LibraryKind.workout),
                      "builderNutrition" => const ProgramLibraryPage(kind: LibraryKind.nutrition),
                      "planTemplates" => const PlanTemplatePage(),
                      // Owner-only. The one Staff page (U7) is also where
                      // the coach approval code is generated, so a stale
                      // mode must never put it in front of a coach.
                      "staff" when isOwner => const StaffScreen(),
                      "myprofile" => const MyProfileScreen(),
                      // A coach gets the sessions they run; the owner gets
                      // the sessions they run themselves (U13).
                      "calendarsync" => const CalendarSyncPage(),
                      // Hidden unless the owner turned on "See own revenue".
                      "mypay" when canSeePay => const MyPayScreen(),
                      // The owner's reports, or a coach's reports scoped to
                      // their own sessions and clients.
                      "reports" => ReportsHubScreen(
                        initialReportKey: ref.read(trainerModeProvider.notifier).pendingReportKey,
                      ),
                      "collect" when isOwner => const CollectPaymentsScreen(),
                      "memberships" when isOwner => const ManageMembershipsScreen(),
                      "products" when isOwner => const ManageProductsScreen(),
                      "waivers" when isOwner => const ManageWaiversScreen(),
                      "platformSettings" when isOwner => const CustomizePlatformScreen(),
                      "emailTemplates" when isOwner => const EmailTemplatesPage(),
                      "challenges" => const CoachChallengesScreen(),
                      "selfbook" => const SelfBookScreen(),
                      "support" => const SupportScreen(),
                      _ => PlaceholderScreen(title: _titles[mode] ?? mode),
                    },
                    ),
                  ),
                ),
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
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 68,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                    children: bottomItems.map((item) {
                      final on = mode == item.key;
                      return Expanded(
                        key: kStaffTourKeys["staff-nav-${item.key}"],
                        child: TapHighlight(
                          onTap: () => go(item.key),
                          child: Padding(
                            padding: const EdgeInsets.only(top: 9, bottom: 11),
                            child: AnimatedTabIcon(
                              icon: item.icon,
                              label: item.label,
                              showDot: item.key == "chat" && ref.watch(unreadChatKeysProvider).isNotEmpty,
                              selected: on,
                              size: 20,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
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

/// Bottom tabs stay mounted, so a live session is still there when the
/// coach comes back from Chat or Schedule. Drawer screens sit on top.
class _KeptTabs extends StatefulWidget {
  const _KeptTabs({required this.mode, required this.isOwner, required this.other});
  final String mode;
  final bool isOwner;
  final Widget other;

  @override
  State<_KeptTabs> createState() => _KeptTabsState();
}

class _KeptTabsState extends State<_KeptTabs> with SingleTickerProviderStateMixin {
  final Map<String, GlobalKey> _tabKeys = {};
  late final AnimationController _morph = AnimationController(vsync: this, duration: motionMorph, value: 1);
  String? _fromMode;
  String? _toMode;
  MorphOrigin? _origin;
  bool _shrinking = false;
  int _generation = 0;

  GlobalKey _tabKey(String id) => _tabKeys.putIfAbsent(id, GlobalKey.new);

  @override
  void dispose() {
    _morph.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _KeptTabs old) {
    super.didUpdateWidget(old);
    if (old.mode == widget.mode) return;
    LiveLogStore.instance.flush();
    final kept = _keptIds(old.isOwner);
    final bothKept = kept.contains(old.mode) && kept.contains(widget.mode);
    if (!bothKept) {
      MorphFlights.handoff(old.mode);
      _endMorph();
      return;
    }
    final reduce = MediaQuery.disableAnimationsOf(context);
    final armed = reduce ? null : MorphFlights.takeArmed();
    final back = reduce ? null : MorphFlights.matchReturn(from: old.mode, to: widget.mode);
    if (armed != null) {
      MorphFlights.forget(old.mode);
      MorphFlights.remember(widget.mode, armed, from: old.mode);
      _play(from: old.mode, to: widget.mode, origin: armed, shrinking: false);
      return;
    }
    if (back != null) {
      MorphFlights.forget(old.mode);
      _play(from: old.mode, to: widget.mode, origin: back, shrinking: true);
      return;
    }
    MorphFlights.forget(old.mode);
    _endMorph();
  }

  Set<String> _keptIds(bool isOwner) => {
        "dashboard",
        "clients",
        "chat",
        "schedule",
        if (isOwner) "staff",
      };

  void _play({
    required String from,
    required String to,
    required MorphOrigin origin,
    required bool shrinking,
  }) {
    final generation = ++_generation;
    setState(() {
      _fromMode = from;
      _toMode = to;
      _origin = origin;
      _shrinking = shrinking;
    });
    _morph.forward(from: 0).whenComplete(() {
      if (!mounted || generation != _generation) return;
      setState(_endMorph);
    });
  }

  void _endMorph() {
    _fromMode = null;
    _toMode = null;
    _origin = null;
    _shrinking = false;
  }

  @override
  Widget build(BuildContext context) {
    final tabs = <String, Widget>{
      "dashboard": const TrainerHomeScreen(),
      "clients": const ClientsScreen(),
      "chat": const CoachChatScreen(),
      "schedule": const ScheduleScreen(),
      if (widget.isOwner) "staff": const StaffScreen(),
    };
    final keys = tabs.keys.toList();
    final moving = _origin == null ? null : (_shrinking ? _fromMode : _toMode);
    final underneath = _origin == null ? null : (_shrinking ? _toMode : _fromMode);
    final shown = underneath ?? widget.mode;
    final index = keys.indexOf(shown);
    final onTab = keys.contains(widget.mode);
    // Hidden tabs are Offstage, which reports a size of zero. A loose
    // stack shrinks to that, so the drawer page (Positioned.fill) becomes
    // a zero-width strip: the title stays up and the page under it is
    // just the black background. Expand so menu pages fill the body.
    //
    // A card that opens another kept tab lifts that tab out of the stack
    // for one expansion, then drops it back on the same global key so its
    // state is not rebuilt. A bottom-bar tap never arms a flight, so those
    // switches stay an instant index change.
    return AnimatedBuilder(
      animation: _morph,
      builder: (context, _) {
        final curved = Curves.easeOutCubic.transform(_morph.value);
        return Stack(
          fit: StackFit.expand,
          children: [
            Offstage(
              offstage: !onTab && moving == null,
              child: IndexedStack(
                index: index < 0 ? 0 : index,
                sizing: StackFit.expand,
                children: [
                  for (final k in keys)
                    if (k == moving)
                      const SizedBox.expand()
                    else
                      KeyedSubtree(key: _tabKey(k), child: tabs[k]!),
                ],
              ),
            ),
            if (!onTab && moving == null) Positioned.fill(child: widget.other),
            if (moving != null && _origin != null && tabs.containsKey(moving))
              Positioned.fill(
                child: MorphingClip(
                  t: _shrinking ? 1 - curved : curved,
                  origin: _origin!,
                  background: AppColors.bg,
                  child: KeyedSubtree(key: _tabKey(moving), child: tabs[moving]!),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _DrawerEntry {
  const _DrawerEntry(this.icon, this.label, this.key, this.visible);
  final IconData icon;
  final String label;
  final String key;
  final bool visible;
}

class _TrainerDrawer extends ConsumerWidget {
  const _TrainerDrawer({
    required this.mode,
    required this.isOwner,
    this.canSeePay = true,
    required this.onGo,
  });

  final String mode;
  final bool isOwner;
  final bool canSeePay;
  final void Function(String) onGo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final newCoachCount = ref
        .watch(trainersProvider)
        .where((t) => !t.reviewedByOwner)
        .length;
    // Owner hamburger. More starts collapsed and holds the four rows that
    // used to sit on their own: Staff (the coaches list — the phone build
    // still labels this "Coaches"), Reports, Customize Platform, and
    // Waivers & Contracts. Collect Payments and Support stay out. Sign out
    // is pinned under the list, not inside More. The coach menu is a
    // separate list (My Profile, their own Reports, Calendar Sync) and is
    // not grouped.
    final ownerBeforeMore = <_DrawerEntry>[
      _DrawerEntry(LucideIcons.dumbbell, "Dashboard", "dashboard", true),
      _DrawerEntry(LucideIcons.clipboardList, "Requests", "requests", true),
      _DrawerEntry(
        LucideIcons.clipboardList,
        "Build Workout Program",
        "builderWorkout",
        true,
      ),
      const _DrawerEntry(LucideIcons.clipboardList, "Workout templates", "planTemplates", true),
      _DrawerEntry(
        LucideIcons.apple,
        "Build Nutrition Program",
        "builderNutrition",
        true,
      ),
      _DrawerEntry(LucideIcons.dumbbell, "Exercises", "exercises", true),
      _DrawerEntry(LucideIcons.wrench, "Equipment Library", "equipment", true),
      _DrawerEntry(LucideIcons.trophy, "Challenges", "challenges", true),
      _DrawerEntry(LucideIcons.clock, "Waitlist", "waitlist", true),
      _DrawerEntry(
        LucideIcons.clipboardList,
        "Access Hub",
        "memberships",
        true,
      ),
      _DrawerEntry(LucideIcons.package, "Products", "products", true),
      const _DrawerEntry(LucideIcons.wallet, "Collect Payments", "collect", true),
    ];
    final ownerMore = <_DrawerEntry>[
      _DrawerEntry(
        LucideIcons.users,
        staffNavLabel(newCoachCount),
        "staff",
        true,
      ),
      _DrawerEntry(LucideIcons.clipboardCheck, "Reports", "reports", true),
      const _DrawerEntry(LucideIcons.slidersHorizontal, "Customize Platform", "platformSettings", true),
      const _DrawerEntry(LucideIcons.mail, "Email templates", "emailTemplates", true),
      const _DrawerEntry(LucideIcons.fileSignature, "Waivers & Contracts", "waivers", true),
    ];
    const ownerAfterMore = <_DrawerEntry>[
      _DrawerEntry(LucideIcons.phone, "Support", "support", true),
    ];
    final coachEntries = <_DrawerEntry>[
      _DrawerEntry(LucideIcons.dumbbell, "Dashboard", "dashboard", true),
      _DrawerEntry(LucideIcons.clipboardList, "Requests", "requests", true),
      _DrawerEntry(LucideIcons.clock, "Waitlist", "waitlist", true),
      _DrawerEntry(LucideIcons.dumbbell, "Exercises", "exercises", true),
      const _DrawerEntry(LucideIcons.clipboardList, "Workout templates", "planTemplates", true),
      _DrawerEntry(LucideIcons.wrench, "Equipment Library", "equipment", true),
      _DrawerEntry(LucideIcons.trophy, "Challenges", "challenges", true),
      _DrawerEntry(LucideIcons.user, "My Profile", "myprofile", true),
      _DrawerEntry(LucideIcons.clipboardCheck, "Reports", "reports", true),
      _DrawerEntry(LucideIcons.clipboardCheck, "My Pay", "mypay", canSeePay),
      _DrawerEntry(LucideIcons.calendar, "Calendar Sync", "calendarsync", true),
      _DrawerEntry(LucideIcons.phone, "Support", "support", true),
    ];

    return Drawer(
      backgroundColor: AppColors.card,
      width: 288,
      child: DrawerFromButton(
        child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: AppColors.line)),
                ),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Row(
                    children: [
                      Icon(
                        LucideIcons.dumbbell,
                        size: 18,
                        color: AppColors.gold,
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          "ONE Fitness",
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 17,
                          ),
                        ),
                      ),
                      // Light/dark here as well as in My Profile: the full
                      // picker is the right home for the setting, but nobody
                      // walks to Profile mid-session to dim a screen.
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
                ),
              ),
            ),
            _MenuTourHost(isOwner: isOwner),
            Expanded(
              // Rows are built up front so the tour can walk the menu.
              // Items inside More are built only while it is open.
              child: SingleChildScrollView(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    if (isOwner) ...[
                      for (final e in ownerBeforeMore)
                        _DrawerRow(
                          entry: e,
                          selected: mode == e.key,
                          showUnread: false,
                          onTap: () => onGo(e.key),
                        ),
                      _OwnerMoreGroup(
                        mode: mode,
                        entries: ownerMore,
                        onGo: onGo,
                      ),
                      for (final e in ownerAfterMore)
                        _DrawerRow(
                          entry: e,
                          selected: mode == e.key,
                          showUnread: false,
                          onTap: () => onGo(e.key),
                        ),
                    ] else
                      for (final e in coachEntries)
                        _DrawerRow(
                          entry: e,
                          selected: mode == e.key,
                          showUnread: e.key == "chat" && ref.watch(unreadChatKeysProvider).isNotEmpty,
                          onTap: () => onGo(e.key),
                        ),
                  ],
                ),
              ),
            ),
            TapHighlight(
              onTap: () {
                SupabaseService.signOut();
                ref.read(trainerAuthProvider.notifier).signOut();
              },
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 20, vertical: 15),
                child: Row(
                  children: [
                    Icon(
                      LucideIcons.lock,
                      size: 17,
                      color: AppColors.errorText,
                    ),
                    SizedBox(width: 14),
                    Text(
                      "Sign out",
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.errorText,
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
    );
  }
}

/// One hamburger row. Same padding, gold icon, and divider as the rest of
/// the owner and coach menus.
class _DrawerRow extends StatelessWidget {
  const _DrawerRow({
    required this.entry,
    required this.selected,
    required this.showUnread,
    required this.onTap,
    this.trailing,
  });

  final _DrawerEntry entry;
  final bool selected;
  final bool showUnread;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return TapHighlight(
      key: kStaffTourKeys["staff-drawer-${entry.key}"],
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
        decoration: BoxDecoration(
          color: selected ? AppColors.gold : Colors.transparent,
          border: Border(bottom: BorderSide(color: AppColors.line)),
        ),
        child: Row(
          children: [
            Icon(entry.icon, size: 17, color: selected ? AppColors.onGold : AppColors.gold),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                entry.label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: selected ? AppColors.onGold : AppColors.txt,
                ),
              ),
            ),
            if (showUnread) ...[
              const SizedBox(width: 8),
              const UnreadDot(),
            ],
            if (trailing != null) ...[
              const SizedBox(width: 8),
              trailing!,
            ],
          ],
        ),
      ),
    );
  }
}

/// Owner-only group. Starts closed. A second tap closes it again.
class _OwnerMoreGroup extends StatefulWidget {
  const _OwnerMoreGroup({
    required this.mode,
    required this.entries,
    required this.onGo,
  });

  final String mode;
  final List<_DrawerEntry> entries;
  final void Function(String) onGo;

  @override
  State<_OwnerMoreGroup> createState() => _OwnerMoreGroupState();
}

class _OwnerMoreGroupState extends State<_OwnerMoreGroup> {
  bool _open = false;

  @override
  void initState() {
    super.initState();
    _open = ownerMenuTourOpenMore.value;
    ownerMenuTourOpenMore.addListener(_onTourMore);
  }

  void _onTourMore() {
    if (!mounted) return;
    if (ownerMenuTourOpenMore.value && !_open) setState(() => _open = true);
  }

  @override
  void dispose() {
    ownerMenuTourOpenMore.removeListener(_onTourMore);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _DrawerRow(
          entry: const _DrawerEntry(
            LucideIcons.ellipsis,
            "More",
            "more",
            true,
          ),
          selected: false,
          showUnread: false,
          onTap: () => setState(() => _open = !_open),
          trailing: AnimatedRotation(
            turns: _open ? 0.25 : 0,
            duration: const Duration(milliseconds: 150),
            child: Icon(LucideIcons.chevronRight, size: 16, color: AppColors.mute),
          ),
        ),
        if (_open)
          for (final e in widget.entries)
            _DrawerRow(
              entry: e,
              selected: widget.mode == e.key,
              showUnread: false,
              onTap: () => widget.onGo(e.key),
            ),
      ],
    );
  }
}

/// Starts the coach or owner menu tour the first time the menu opens, and
/// remembers the step if the menu is closed before Skip or Got it.
class _MenuTourHost extends ConsumerStatefulWidget {
  const _MenuTourHost({required this.isOwner});
  final bool isOwner;

  @override
  ConsumerState<_MenuTourHost> createState() => _MenuTourHostState();
}

class _MenuTourHostState extends ConsumerState<_MenuTourHost> {
  OverlayEntry? _entry;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShow());
  }

  Future<void> _maybeShow() async {
    final id = ref.read(trainerAuthProvider);
    if (!mounted || id == null) return;
    final which = widget.isOwner ? "owner-menu" : "coach-menu";
    if (await StaffTour.seen(id, which)) return;
    if (!mounted || _entry != null) return;
    if (widget.isOwner) {
      ownerMenuTourOpenMore.value = true;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    final entry = OverlayEntry(
      builder: (ctx) => CoachmarkOverlay(
        steps: widget.isOwner ? kOwnerMenuTourSteps : kCoachMenuTourSteps,
        keys: kStaffTourKeys,
        initialKey: TourMemory.staffDrawerKey,
        onPause: (key) => TourMemory.staffDrawerKey = key,
        onDone: () {
          TourMemory.staffDrawerKey = null;
          ownerMenuTourOpenMore.value = false;
          _entry?.remove();
          _entry = null;
          unawaited(StaffTour.markSeen(id, which));
        },
      ),
    );
    _entry = entry;
    Overlay.of(context, rootOverlay: true).insert(entry);
  }

  @override
  void dispose() {
    _entry?.remove();
    if (widget.isOwner) ownerMenuTourOpenMore.value = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
