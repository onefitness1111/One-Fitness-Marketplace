import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "package:shared_preferences/shared_preferences.dart";

import "package:onefitness/core/theme/text_scale.dart";
import "package:onefitness/core/widgets/animated_tab_icon.dart";
import "package:onefitness/core/widgets/app_buttons.dart";
import "package:onefitness/core/widgets/app_card.dart";
import "package:onefitness/core/widgets/centered_title_bar.dart";
import "package:onefitness/core/widgets/segmented_toggle.dart";
import "package:onefitness/data/models/client_plan.dart";
import "package:onefitness/data/models/membership_plan.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/supabase_bootstrap_provider.dart";
import "package:onefitness/data/models/tour_step.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/client/dashboard/sessions_remaining_badge.dart";
import "package:onefitness/features/client/shell/client_shell.dart";
import "package:onefitness/features/trainer/shell/trainer_shell.dart";
import "package:onefitness/features/trainer/shell/trainer_shell_state.dart";
import "package:onefitness/main.dart";

const _phone = Size(375, 812);
const _longPackage = MembershipPlan(
  id: "oneonone-36",
  name: "36 One-on-One Sessions",
  kind: PlanKind.package,
  maxSessions: 36,
  allowedTypes: ["one-on-one"],
  priceCents: 84000,
);
const _gymAccess = MembershipPlan(
  id: "enrich-gym",
  name: "Enrich Gym Access",
  kind: PlanKind.membership,
  maxSessions: 0,
  allowedTypes: ["gym-access"],
  priceCents: 4900,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> setPhone(WidgetTester tester, {double textScale = 2.0}) async {
    tester.view.physicalSize = _phone;
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  Widget clampedApp({required Widget home}) {
    return MaterialApp(
      builder: (context, child) => clampAppMediaQuery(context, child ?? const SizedBox.shrink()),
      home: home,
    );
  }

  void expectNoOverflow(WidgetTester tester) {
    expect(tester.takeException(), isNull);
  }

  testWidgets("app root clamps Dynamic Type to 1.35x, still above 1.0x", (tester) async {
    SharedPreferences.setMockInitialValues({});
    await setPhone(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          supabaseBootstrapProvider.overrideWith((ref) async {}),
        ],
        child: const OneFitnessApp(),
      ),
    );
    await tester.pumpAndSettle();

    final scaler = MediaQuery.textScalerOf(tester.element(find.text("Sign in")));
    final factor = scaler.scale(14) / 14;
    expect(factor, closeTo(kAppMaxTextScale, 0.001));
    expect(factor, greaterThan(1.0));
    expect(factor, lessThan(2.0));
    expectNoOverflow(tester);
  });

  testWidgets("client drawer header keeps a long name on a full-width row", (tester) async {
    await setPhone(tester);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(waiversProvider.notifier).setAll(const []);
    container.read(earnedBadgesProvider.notifier).setAll(const []);
    container.read(clientInfoProvider.notifier).update(
          (info) => info.copyWith(name: "David Kaplan", city: "Los Angeles"),
        );
    container.read(clientRecordProvider.notifier).update(
          (r) => r.copyWith(tourSeenDashboard: true, tourSeenDrawer: true),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: clampedApp(home: const ClientShell()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(LucideIcons.menu));
    await tester.pumpAndSettle();

    expect(find.text("David Kaplan"), findsOneWidget);
    expect(find.text("Los Angeles"), findsOneWidget);

    final nameBox = tester.getSize(find.text("David Kaplan"));
    final cityBox = tester.getSize(find.text("Los Angeles"));
    // Full drawer width minus padding and avatar — wide enough that the
    // name and city wrap on word boundaries, not into a narrow column.
    expect(nameBox.width, greaterThan(150));
    expect(cityBox.width, greaterThan(150));

    final nameParagraph = tester.renderObject<RenderParagraph>(find.text("David Kaplan"));
    expect(nameParagraph.didExceedMaxLines, isFalse);
    expect(find.text("Log Progress"), findsOneWidget);
    expect(find.text("Habit Tracker"), findsOneWidget);
    expect(find.text("Sign out"), findsOneWidget);
    expectNoOverflow(tester);
  });

  testWidgets("client bottom nav labels stay intact at large text", (tester) async {
    await setPhone(tester);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(waiversProvider.notifier).setAll(const []);
    container.read(earnedBadgesProvider.notifier).setAll(const []);
    container.read(clientRecordProvider.notifier).update(
          (r) => r.copyWith(tourSeenDashboard: true, tourSeenDrawer: true),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: clampedApp(home: const ClientShell()),
      ),
    );
    await tester.pumpAndSettle();

    for (final label in ["Dashboard", "Plans", "Booking", "Chat", "Access Hub"]) {
      final finder = find.descendant(
        of: find.byType(AnimatedTabIcon),
        matching: find.text(label),
      );
      expect(finder, findsOneWidget);
      final paragraph = tester.renderObject<RenderParagraph>(finder);
      expect(paragraph.didExceedMaxLines, isFalse, reason: "$label should not truncate");
    }
    expectNoOverflow(tester);
  });

  testWidgets("coach and owner bottom nav labels stay intact at large text", (tester) async {
    await setPhone(tester);

    Future<void> pumpStaff(String who) async {
      SharedPreferences.setMockInitialValues({});
      await StaffTour.markSeen(who, who == "owner" ? "owner-home" : "coach-home");
      await StaffTour.markSeen(who, who == "owner" ? "owner-menu" : "coach-menu");
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(trainerAuthProvider.notifier).signIn(who);
      container.read(trainerModeProvider.notifier).reset();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: clampedApp(home: const TrainerShell()),
        ),
      );
      await tester.pumpAndSettle();
    }

    final coachContainer = ProviderContainer();
    final coachId = coachContainer.read(trainersProvider).first.id;
    coachContainer.dispose();

    await pumpStaff(coachId);
    for (final label in ["Dashboard", "Clients", "Chat", "Schedule"]) {
      final finder = find.descendant(
        of: find.byType(AnimatedTabIcon),
        matching: find.text(label),
      );
      expect(finder, findsOneWidget);
      expect(tester.renderObject<RenderParagraph>(finder).didExceedMaxLines, isFalse);
    }
    expectNoOverflow(tester);

    await pumpStaff("owner");
    for (final label in ["Dashboard", "Clients", "Chat", "Schedule", "Staff"]) {
      final finder = find.descendant(
        of: find.byType(AnimatedTabIcon),
        matching: find.text(label),
      );
      expect(finder, findsOneWidget);
      expect(tester.renderObject<RenderParagraph>(finder).didExceedMaxLines, isFalse);
    }

    await tester.tap(find.byIcon(LucideIcons.menu));
    await tester.pumpAndSettle();
    expect(find.text("ONE Fitness"), findsOneWidget);
    expectNoOverflow(tester);
  });

  testWidgets("dashboard package card and secondary membership row wrap cleanly", (tester) async {
    await setPhone(tester);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(membershipPlansProvider.notifier).setAll(const [_longPackage, _gymAccess]);
    container.read(clientInfoProvider.notifier).update(
          (info) => info.copyWith(
            name: "David Kaplan",
            city: "Los Angeles",
            membershipPlanId: _longPackage.id,
            plans: const [
              ClientPlanEnrollment(planId: "oneonone-36", status: "active", startDate: "2026-06-01"),
              ClientPlanEnrollment(planId: "enrich-gym", status: "active", startDate: "2026-06-01"),
            ],
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: clampedApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: SessionsRemainingBadge(
                info: container.read(clientInfoProvider),
                bookings: const [],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text("36 One-on-One Sessions"), findsOneWidget);
    expect(find.text("PACKAGE"), findsOneWidget);
    expect(find.text("Enrich Gym Access"), findsOneWidget);
    expect(find.textContaining("this month"), findsOneWidget);

    final title = tester.renderObject<RenderParagraph>(find.text("36 One-on-One Sessions"));
    expect(title.didExceedMaxLines, isFalse);
    final secondary = tester.renderObject<RenderParagraph>(find.text("Enrich Gym Access"));
    expect(secondary.didExceedMaxLines, isFalse);

    // Large text stacks the badge under the title instead of squeezing both
    // onto one line.
    final titleBottom = tester.getBottomLeft(find.text("36 One-on-One Sessions")).dy;
    final badgeTop = tester.getTopLeft(find.text("PACKAGE")).dy;
    expect(badgeTop, greaterThanOrEqualTo(titleBottom - 1));

    final secondaryBottom = tester.getBottomLeft(find.text("Enrich Gym Access")).dy;
    final statusTop = tester.getTopLeft(find.textContaining("this month")).dy;
    expect(statusTop, greaterThanOrEqualTo(secondaryBottom - 1));
    expectNoOverflow(tester);
  });

  testWidgets("shared buttons, toggle, card, and title bar survive 1.35x on a narrow phone", (tester) async {
    await setPhone(tester, textScale: 1.35);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: PreferredSize(
            preferredSize: const Size.fromHeight(58),
            child: CenteredTitleBar(
              title: "Build Nutrition Program",
              leading: [
                IconButton(onPressed: () {}, icon: const Icon(Icons.menu)),
              ],
            ),
          ),
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                const AppCard(child: Text("Session remaining this month")),
                SegmentedToggle(
                  labels: const ["Workout", "Nutrition", "Habits"],
                  index: 0,
                  onChanged: (_) {},
                ),
                const SizedBox(height: 12),
                BtnGold(full: true, onPressed: () {}, child: const Text("Recurring Booking")),
                const SizedBox(height: 8),
                BtnGhost(full: true, onPressed: () {}, child: const Text("View membership details")),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text("Workout"), findsOneWidget);
    expect(find.text("Recurring Booking"), findsOneWidget);
    expectNoOverflow(tester);
  });
}
