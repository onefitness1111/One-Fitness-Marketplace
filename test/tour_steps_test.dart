import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";

import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/date_utils.dart";
import "package:onefitness/core/widgets/coachmark_overlay.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/tour_step.dart";

/// The walkthrough overlays, and the one way they go wrong.
///
/// Every step points at a widget by GlobalKey. When that widget isn't on
/// screen there is no hole in the scrim and no tooltip either — a tap-to-
/// advance black screen that still counts towards the total, so the numbers
/// jump. Reported as "2 and 3 are missing": Workout Plan and Nutrition Plan
/// had left the drawer for the Plans tab, and their steps stayed behind.
void main() {
  /// Renders [steps] over a column holding a target for each of [present].
  Future<void> pumpTour(
    WidgetTester tester, {
    required List<TourStep> steps,
    required Map<String, GlobalKey> keys,
    required Set<String> present,
    VoidCallback? onDone,
  }) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Column(
                children: [
                  for (final k in present)
                    SizedBox(key: keys[k], height: 40, width: 200, child: Text(k)),
                ],
              ),
              CoachmarkOverlay(
                steps: steps,
                keys: keys,
                onDone: onDone ?? () {},
              ),
            ],
          ),
        ),
      ),
    );
    // The overlay waits until the targets have stopped moving, then keeps
    // the spotlight glued to the button while it settles.
    await tester.pump();
    await tester.pumpAndSettle();
  }

  group("the drawer tour", () {
    test("names each step once", () {
      final keys = kDrawerTourSteps.map((s) => s.key).toList();
      expect(keys.toSet().length, keys.length, reason: "a duplicated step");
    });

    test("every step has a GlobalKey to spotlight", () {
      // The key map is built from the step list, so this is really a check
      // that nothing looks up a key by a name it typed out by hand.
      for (final s in kDrawerTourSteps) {
        expect(kDrawerTourKeys[s.key], isNotNull, reason: "${s.key} has no key");
      }
    });

    test("covers every menu button, in menu order", () {
      expect(kDrawerTourSteps.map((s) => s.key).toList(), [
        "drawer-progress",
        "drawer-habits",
        "drawer-history",
        "drawer-forms",
        "drawer-shop",
        "drawer-rewards",
        "drawer-challenges",
        "drawer-squad",
        "drawer-signatures",
        "drawer-support",
        "drawer-settings",
      ]);
    });

    test("the two steps that pointed at nothing are gone", () {
      // Workout Plan and Nutrition Plan live in the Plans bottom tab, not in
      // the drawer. If either is ever put back in the menu, its step can
      // come back with it.
      final keys = kDrawerTourSteps.map((s) => s.key);
      expect(keys, isNot(contains("drawer-plans")));
      expect(keys, isNot(contains("drawer-nutrition")));
    });

    testWidgets("counts off without a gap, start to finish", (tester) async {
      var done = false;
      await pumpTour(
        tester,
        steps: kDrawerTourSteps,
        keys: kDrawerTourKeys,
        present: kDrawerTourSteps.map((s) => s.key).toSet(),
        onDone: () => done = true,
      );

      final total = kDrawerTourSteps.length;
      for (var n = 1; n <= total; n++) {
        expect(find.text("$n of $total"), findsOneWidget, reason: "step $n");
        // The step's own title is on screen, so no step is a blank bubble.
        expect(find.text(kDrawerTourSteps[n - 1].title), findsOneWidget);
        await tester.tap(find.text(n == total ? "Got it" : "Next"));
        await tester.pump();
        await tester.pumpAndSettle();
      }
      expect(done, isTrue, reason: "the tour never finished");
    });
  });

  group("a step with nothing to point at", () {
    testWidgets("is left out, and the total says so", (tester) async {
      final keys = {for (final k in ["a", "gone", "b"]) k: GlobalKey()};
      await pumpTour(
        tester,
        steps: const [
          TourStep("a", "First", "..."),
          TourStep("gone", "Removed", "..."),
          TourStep("b", "Second", "..."),
        ],
        keys: keys,
        present: {"a", "b"},
      );

      expect(find.text("1 of 2"), findsOneWidget);
      expect(find.text("First"), findsOneWidget);

      await tester.tap(find.text("Next"));
      await tester.pump();
      await tester.pumpAndSettle();

      // Straight to the next real step — no black frame in between.
      expect(find.text("2 of 2"), findsOneWidget);
      expect(find.text("Second"), findsOneWidget);
      expect(find.text("Removed"), findsNothing);
    });

    testWidgets("a tour with no targets at all ends itself", (tester) async {
      // Otherwise an invisible overlay sits over the screen swallowing taps
      // for the rest of the session.
      var done = false;
      await pumpTour(
        tester,
        steps: const [TourStep("gone", "Removed", "...")],
        keys: {"gone": GlobalKey()},
        present: const {},
        onDone: () => done = true,
      );
      expect(done, isTrue);
    });
  });

  group("the dashboard tour", () {
    test("every step has a GlobalKey to spotlight", () {
      for (final s in kDashboardTourSteps) {
        expect(kDashboardTourKeys[s.key], isNotNull, reason: "${s.key} has no key");
      }
    });

    test("names each step once", () {
      final keys = kDashboardTourSteps.map((s) => s.key).toList();
      expect(keys.toSet().length, keys.length);
    });

    test("the last tab is Access Hub, and Plans mentions nutrition", () {
      final plans = kDashboardTourSteps.firstWhere((s) => s.key == "dash-nav-plans");
      final hub = kDashboardTourSteps.last;
      expect(plans.desc.toLowerCase(), contains("nutrition"));
      expect(hub.title, "Access Hub");
      expect(hub.title, isNot("Membership Hub"));
    });
  });

  testWidgets("how-to words follow the theme, including light mode", (tester) async {
    AppColors.apply(AppPalette.light);
    addTearDown(() => AppColors.apply(AppPalette.dark));
    final keys = {"a": GlobalKey()};
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              SizedBox(key: keys["a"], height: 40, width: 80, child: const Text("Target")),
              CoachmarkOverlay(
                steps: const [TourStep("a", "Menu", "Opens the rest of the app.")],
                keys: keys,
                onDone: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    final title = tester.widget<Text>(find.text("Menu"));
    expect(title.style?.color, AppColors.txt);
    expect(title.textAlign, TextAlign.center);
    expect(kCoachmarkRing, const Color(0xFFD9D9D9));
  });

  test("coach and owner tours each have a button to point at", () {
    for (final s in [...kCoachHomeTourSteps, ...kCoachMenuTourSteps, ...kOwnerHomeTourSteps, ...kOwnerMenuTourSteps]) {
      expect(kStaffTourKeys[s.key], isNotNull, reason: s.key);
    }
    expect(kOwnerHomeTourSteps.map((s) => s.title), contains("Staff"));
    expect(kOwnerMenuTourSteps.map((s) => s.title), containsAll(["Reports", "Staff", "Collect Payments", "More", "Customize Platform", "Waivers & Contracts", "Workout templates", "Email templates"]));
    expect(kCoachMenuTourSteps.map((s) => s.title), containsAll(["Workout templates", "Reports"]));
    expect(kCoachHomeTourSteps.map((s) => s.title), contains("Schedule"));
  });

  testWidgets("the how-to card stays lined up with its button", (tester) async {
    final keys = {"menu": GlobalKey()};
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(
                left: 24,
                top: 80,
                child: SizedBox(key: keys["menu"], width: 44, height: 44, child: const Text("MenuBtn")),
              ),
              CoachmarkOverlay(
                steps: const [TourStep("menu", "Menu", "Opens the rest of the app.")],
                keys: keys,
                onDone: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();

    final target = tester.getRect(find.byKey(keys["menu"]!));
    final card = tester.getRect(find.text("Menu"));
    expect(card.top, greaterThan(target.bottom - 1), reason: "the card sits with the button, not somewhere else");
    expect(card.left, greaterThanOrEqualTo(0));
    expect(card.right, lessThanOrEqualTo(tester.view.physicalSize.width / tester.view.devicePixelRatio));
    expect(find.text("1 of 1"), findsOneWidget);
  });

  testWidgets("a scaled target is measured after the transform, not before", (tester) async {
    final keys = {"row": GlobalKey()};
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Transform.scale(
                alignment: Alignment.topLeft,
                scale: 0.9,
                child: SizedBox(key: keys["row"], width: 200, height: 48, child: const Text("DrawerRow")),
              ),
              CoachmarkOverlay(
                steps: const [TourStep("row", "Log Progress", "Log your weight.")],
                keys: keys,
                onDone: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    final box = keys["row"]!.currentContext!.findRenderObject()! as RenderBox;
    final visual = measureCoachmarkTarget(keys["row"]);
    expect(visual, isNotNull);
    expect(visual!.width, closeTo(box.size.width * 0.9, 1.5));
    expect(find.text("Log Progress"), findsOneWidget);
  });

  testWidgets("Skip finishes once, and a rebuild does not start the same tour over", (tester) async {
    var done = 0;
    final keys = {"a": GlobalKey()};
    final hostKey = GlobalKey<_TourHostState>();
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    Widget app() => MaterialApp(
          home: _TourHost(
            key: hostKey,
            keys: keys,
            onDone: () => done++,
          ),
        );
    await tester.pumpWidget(app());
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text("Skip"), findsOneWidget);
    await tester.tap(find.text("Skip"));
    await tester.pumpAndSettle();
    expect(done, 1);
    expect(find.text("Skip"), findsNothing);

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(done, 1, reason: "a host that already finished must not open the tour again");
    expect(find.text("Skip"), findsNothing);
  });

  testWidgets("a target that is not on screen is skipped instead of pointing at empty space", (tester) async {
    final keys = {for (final k in ["gone-away", "here"]) k: GlobalKey()};
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(
                left: 0,
                top: 4000,
                child: SizedBox(key: keys["gone-away"], width: 80, height: 40, child: const Text("Off")),
              ),
              Positioned(
                left: 16,
                top: 80,
                child: SizedBox(key: keys["here"], width: 80, height: 40, child: const Text("On")),
              ),
              CoachmarkOverlay(
                steps: const [
                  TourStep("gone-away", "Hidden", "Should not stay on screen."),
                  TourStep("here", "Visible", "This is the real button."),
                ],
                keys: keys,
                onDone: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text("Visible"), findsOneWidget);
    expect(find.text("Hidden"), findsNothing);
  });

  test("finishing or skipping a staff tour stays remembered for that person", () async {
    SharedPreferences.setMockInitialValues({});
    expect(await StaffTour.seen("coach-7", "coach-home"), isFalse);
    await StaffTour.markSeen("coach-7", "coach-home");
    expect(await StaffTour.seen("coach-7", "coach-home"), isTrue);
    expect(await StaffTour.seen("coach-7", "coach-menu"), isFalse);
    expect(await StaffTour.seen("coach-8", "coach-home"), isFalse);
  });

  test("a client how-to stays finished after Skip or Got it", () async {
    SharedPreferences.setMockInitialValues({});
    await ClientTour.markSeen("demo-alex", dashboard: true);
    final flags = await ClientTour.read("demo-alex");
    expect(flags.dashboard, isTrue);
    expect(flags.drawer, isFalse);
    await ClientTour.markSeen("demo-alex", drawer: true);
    expect((await ClientTour.read("demo-alex")).drawer, isTrue);
  });

  test("a home refresh cannot turn a finished how-to back on", () {
    const onScreen = ClientRecord(id: "c1", tourSeenDashboard: true, tourSeenDrawer: true);
    const staleHome = ClientRecord(id: "c1");
    final merged = onScreen.mergeHomeFrom(staleHome);
    expect(merged.tourSeenDashboard, isTrue);
    expect(merged.tourSeenDrawer, isTrue);
  });

  test("a stored invite time reads as a date", () {
    expect(friendlyStamp("2026-07-27T15:45:00"), contains("Jul 27"));
    expect(friendlyStamp("Jul 27, 3:45 PM"), "Jul 27, 3:45 PM");
  });
}

class _TourHost extends StatefulWidget {
  const _TourHost({super.key, required this.keys, required this.onDone});
  final Map<String, GlobalKey> keys;
  final VoidCallback onDone;

  @override
  State<_TourHost> createState() => _TourHostState();
}

class _TourHostState extends State<_TourHost> {
  bool _finished = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          SizedBox(key: widget.keys["a"], height: 40, width: 80, child: const Text("Target")),
          if (!_finished)
            CoachmarkOverlay(
              steps: const [TourStep("a", "Menu", "Opens the rest of the app.")],
              keys: widget.keys,
              onDone: () {
                widget.onDone();
                setState(() => _finished = true);
              },
            ),
        ],
      ),
    );
  }
}
