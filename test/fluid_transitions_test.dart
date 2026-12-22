import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/motion/crisp_entrance.dart";
import "package:onefitness/core/motion/fluid_detail.dart";
import "package:onefitness/core/motion/fluid_hero.dart";
import "package:onefitness/core/motion/fluid_page_route.dart";
import "package:onefitness/core/motion/fluid_sheet.dart";
import "package:onefitness/core/motion/morph_origin.dart";
import "package:onefitness/core/motion/motion.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/widgets/app_card.dart";

Widget _app(Widget child, {bool reduceMotion = false}) {
  return MaterialApp(
    theme: AppTheme.current,
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: Scaffold(body: child),
    ),
  );
}

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));
  tearDown(() => AppColors.apply(AppPalette.dark));

  test("PR 2 crisp tokens sit on the PR 211 luxury baseline", () {
    expect(motionCrispCurve, motionLuxuryCurve);
    expect(motionCrisp, motionLuxury);
    expect(motionCrisp, const Duration(milliseconds: 320));
    expect(motionCrispReveal, 14.0);
    expect(motionCrispStaggerCap, const Duration(milliseconds: 144));
  });

  test("PR 209, PR 210, and PR 211 timings stay exported", () {
    expect(motionPress, const Duration(milliseconds: 150));
    expect(motionEnter, const Duration(milliseconds: 220));
    expect(motionExpand, const Duration(milliseconds: 280));
    expect(motionMorph, const Duration(milliseconds: 260));
    expect(motionMenu, const Duration(milliseconds: 240));
    expect(motionPillGlide, const Duration(milliseconds: 360));
    expect(motionButtonMorph, const Duration(milliseconds: 260));
    expect(motionSkeletonHandoff, const Duration(milliseconds: 360));
    expect(programBuildExpected, const Duration(minutes: 2));
    expect(motionLuxuryCurve, const Cubic(0.22, 1.0, 0.36, 1.0));
    expect(motionLuxury, const Duration(milliseconds: 320));
    expect(motionLuxuryFast, const Duration(milliseconds: 220));
  });

  test("fluid hero tags stay unique across sections, ids, and scopes", () {
    final tags = [
      fluidHeroTag("client-coach-slot", "coach-1", scope: "2026-12-22|9"),
      fluidHeroTag("client-coach-slot", "coach-1", scope: "2026-12-22|10"),
      fluidHeroTag("staff-roster-client", "client-1"),
      fluidHeroTag("staff-client-profile", "client-1"),
      fluidHeroTag("owner-coach-roster", "coach-1"),
      fluidHeroTag("studio-location", "loc-1"),
      fluidHeroTag("client-workout-day", "day-1"),
      fluidHeroTag("client-shop-product", "sku-1"),
    ];
    expect(fluidHeroTagsAreUnique(tags), isTrue);
    expect(
      fluidHeroTagsAreUnique([
        fluidHeroTag("client-coach-slot", "coach-1", scope: "a"),
        fluidHeroTag("client-coach-slot", "coach-1", scope: "a"),
      ]),
      isFalse,
    );
  });

  testWidgets("CrispEntrance slides content up and stays tappable", (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      _app(
        CrispEntrance(
          child: TextButton(
            onPressed: () => taps++,
            child: const Text("Open plan"),
          ),
        ),
      ),
    );

    await tester.tap(find.text("Open plan"));
    expect(taps, 1);

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byType(CrispEntrance), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.text("Open plan"), findsOneWidget);
  });

  testWidgets("CrispEntranceList caps stagger and reveals every block", (tester) async {
    await tester.pumpWidget(
      _app(
        CrispEntranceList(
          children: const [
            Text("Client"),
            Text("Coach"),
            Text("Owner"),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text("Client"), findsOneWidget);
    expect(find.text("Coach"), findsOneWidget);
    expect(find.text("Owner"), findsOneWidget);
  });

  testWidgets("CrispEntrance is instant when Reduce Motion is on", (tester) async {
    await tester.pumpWidget(
      _app(
        const CrispEntrance(child: Text("Ready")),
        reduceMotion: true,
      ),
    );
    expect(find.text("Ready"), findsOneWidget);
    final opacity = tester.widgetList<Opacity>(find.byType(Opacity));
    expect(opacity.where((o) => o.opacity < 1), isEmpty);
  });

  testWidgets("FluidHero skips the flight widget under Reduce Motion", (tester) async {
    await tester.pumpWidget(
      _app(
        FluidHero(
          tag: fluidHeroTag("client-coach-slot", "c1", scope: "slot-a"),
          child: const Text("Coach"),
        ),
        reduceMotion: true,
      ),
    );
    expect(find.byType(Hero), findsNothing);
    expect(find.text("Coach"), findsOneWidget);
  });

  testWidgets("duplicate nested cards keep unique hero tags", (tester) async {
    await tester.pumpWidget(
      _app(
        Column(
          children: [
            FluidHero(
              tag: fluidHeroTag("client-coach-slot", "coach-1", scope: "9"),
              child: const Text("Coach 9am"),
            ),
            FluidHero(
              tag: fluidHeroTag("client-coach-slot", "coach-1", scope: "10"),
              child: const Text("Coach 10am"),
            ),
          ],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(Hero), findsNWidgets(2));
  });

  testWidgets("pushFluid opens a detail route and pops back safely", (tester) async {
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => AppCard(
            onTapFrom: (card) => pushFluid<void>(
              card,
              (_) => const Scaffold(body: Center(child: Text("Coach profile"))),
            ),
            child: const Text("Meet the Coach"),
          ),
        ),
      ),
    );

    await tester.tap(find.text("Meet the Coach"));
    await tester.pumpAndSettle();
    expect(find.text("Coach profile"), findsOneWidget);

    Navigator.of(tester.element(find.text("Coach profile"))).pop();
    await tester.pumpAndSettle();
    expect(find.text("Meet the Coach"), findsOneWidget);
    expect(find.text("Coach profile"), findsNothing);
  });

  testWidgets("pushFluid is instant under Reduce Motion", (tester) async {
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => pushFluid<void>(
              context,
              (_) => const Scaffold(body: Text("Detail")),
            ),
            child: const Text("Open"),
          ),
        ),
        reduceMotion: true,
      ),
    );
    await tester.tap(find.text("Open"));
    await tester.pump();
    await tester.pump();
    expect(find.text("Detail"), findsOneWidget);
  });

  testWidgets("showFluidSheet opens from a card and dismisses", (tester) async {
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => AppCard(
            onTapFrom: (card) => showFluidSheet<void>(
              context: card,
              builder: (_) => const Padding(
                padding: EdgeInsets.all(18),
                child: Text("Session detail"),
              ),
            ),
            child: const Text("Session card"),
          ),
        ),
      ),
    );

    await tester.tap(find.text("Session card"));
    await tester.pumpAndSettle();
    expect(find.text("Session detail"), findsOneWidget);

    Navigator.of(tester.element(find.text("Session detail"))).pop();
    await tester.pumpAndSettle();
    expect(find.text("Session card"), findsOneWidget);
  });

  testWidgets("FluidDetailSwitch expands a client, coach, and owner card", (tester) async {
    for (final role in ["Client", "Coach", "Owner"]) {
      var open = false;
      MorphOrigin? origin;
      await tester.pumpWidget(
        _app(
          StatefulBuilder(
            builder: (context, setState) {
              return FluidDetailSwitch(
                origin: origin,
                token: open ? role : null,
                detail: open
                    ? CrispEntrance(child: Center(child: Text("$role detail")))
                    : null,
                child: Center(
                  child: AppCard(
                    onTapFrom: (card) => setState(() {
                      origin = MorphOrigin.capture(card, radius: AppCard.radius);
                      open = true;
                    }),
                    child: Text("$role card"),
                  ),
                ),
              );
            },
          ),
        ),
      );

      await tester.tap(find.text("$role card"));
      await tester.pumpAndSettle();
      expect(find.text("$role detail"), findsOneWidget);
    }
  });

  testWidgets("FluidDetailSwitch shows detail immediately under Reduce Motion", (tester) async {
    var open = false;
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, setState) => FluidDetailSwitch(
            detail: open ? const Text("Owner detail") : null,
            child: TextButton(
              onPressed: () => setState(() => open = true),
              child: const Text("Owner card"),
            ),
          ),
        ),
        reduceMotion: true,
      ),
    );

    await tester.tap(find.text("Owner card"));
    await tester.pump();
    expect(find.text("Owner detail"), findsOneWidget);
  });

  testWidgets("matching hero tags on a kept list and detail do not throw", (tester) async {
    var open = false;
    MorphOrigin? origin;
    final tag = fluidHeroTag("staff-roster-client", "client-1");
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, setState) => FluidDetailSwitch(
            origin: origin,
            detail: open
                ? FluidHero(tag: tag, child: const Text("Client detail"))
                : null,
            child: AppCard(
              onTapFrom: (card) => setState(() {
                origin = MorphOrigin.capture(card);
                open = true;
              }),
              child: FluidHero(tag: tag, child: const Text("Client card")),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text("Client card"));
    await tester.pumpAndSettle();
    expect(find.text("Client detail"), findsOneWidget);

    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => pushFluid<void>(
              context,
              (_) => const Scaffold(body: Text("Next route")),
            ),
            child: const Text("Push"),
          ),
        ),
      ),
    );
    await tester.tap(find.text("Push"));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text("Next route"), findsOneWidget);
  });
}
