import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/motion/motion.dart";
import "package:onefitness/core/motion/rolling_number.dart";
import "package:onefitness/core/motion/smooth_collapse.dart";
import "package:onefitness/core/motion/tactile_press.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/widgets/app_buttons.dart";
import "package:onefitness/core/widgets/app_card.dart";

Widget _app(Widget child, {bool reduceMotion = false}) {
  return MaterialApp(
    theme: AppTheme.current,
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: Scaffold(body: Center(child: child)),
    ),
  );
}

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));
  tearDown(() => AppColors.apply(AppPalette.dark));

  test("luxury and athletic tokens keep the approved curves and timings", () {
    expect(motionLuxuryCurve, const Cubic(0.22, 1.0, 0.36, 1.0));
    expect(motionLuxury, const Duration(milliseconds: 380));
    expect(motionLuxuryFast, const Duration(milliseconds: 360));
    expect(motionAthleticCurve, motionLuxuryCurve);
    expect(motionAthletic, const Duration(milliseconds: 420));
    expect(motionTactilePress, const Duration(milliseconds: 140));
    expect(motionTactileRelease, const Duration(milliseconds: 280));
    expect(motionPressScaleButton, 0.95);
    expect(motionPressScaleCard, 0.97);
    expect(motionConfirmPulse, const Duration(milliseconds: 280));
    expect(motionHapticDebounce, const Duration(milliseconds: 50));
  });

  test("PR 209 and PR 210 timings stay exported from the motion kit", () {
    expect(motionPress, const Duration(milliseconds: 140));
    expect(motionEnter, const Duration(milliseconds: 420));
    expect(motionExpand, const Duration(milliseconds: 440));
    expect(motionMorph, const Duration(milliseconds: 440));
    expect(motionMenu, const Duration(milliseconds: 440));
    expect(motionPillGlide, const Duration(milliseconds: 360));
    expect(motionButtonMorph, const Duration(milliseconds: 380));
    expect(motionSkeletonHandoff, const Duration(milliseconds: 400));
    expect(programBuildExpected, const Duration(minutes: 2));
  });

  test("rolling number formats thousands, money, and suffixes", () {
    expect(formatRollingNumber(2500, groupThousands: true), "2,500");
    expect(
      formatRollingNumber(12.5, fractionDigits: 2, prefix: "\$"),
      "\$12.50",
    );
    expect(formatRollingNumber(18, suffix: " kcal"), "18 kcal");
  });

  testWidgets("reduceMotionOf follows MediaQuery.disableAnimations", (
    tester,
  ) async {
    late bool reduced;
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) {
            reduced = reduceMotionOf(context);
            return const SizedBox.shrink();
          },
        ),
        reduceMotion: true,
      ),
    );
    expect(reduced, isTrue);
  });

  testWidgets("haptic helpers still confirm under Reduce Motion", (
    tester,
  ) async {
    resetMotionConfirmGuards();
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) {
            motionHapticSelection(context);
            motionHapticLight(context);
            return const Text("haptics");
          },
        ),
        reduceMotion: true,
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets("TactilePress scales a button down and releases with no bounce", (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        TactilePress.button(
          child: const SizedBox(width: 80, height: 40, child: Text("Save")),
        ),
      ),
    );

    final rest = tester.getSize(find.text("Save"));
    final gesture = await tester.startGesture(
      tester.getCenter(find.text("Save")),
    );
    await tester.pump();
    await tester.pump(motionTactilePress);
    final pressed = tester.widget<AnimatedScale>(find.byType(AnimatedScale));
    expect(pressed.scale, motionPressScaleButton);
    expect(pressed.duration, motionTactilePress);
    expect(pressed.curve, motionLuxuryCurve);

    await gesture.up();
    await tester.pump();
    await tester.pump(motionTactileRelease);
    final released = tester.widget<AnimatedScale>(find.byType(AnimatedScale));
    expect(released.scale, 1.0);
    expect(released.duration, motionTactileRelease);
    expect(tester.getSize(find.text("Save")), rest);
    await tester.pump(motionConfirmPulse);
  });

  testWidgets(
    "TactilePress uses the card scale and skips motion when reduced",
    (tester) async {
      await tester.pumpWidget(
        _app(
          TactilePress.card(
            child: const SizedBox(width: 120, height: 48, child: Text("Card")),
          ),
          reduceMotion: true,
        ),
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.text("Card")),
      );
      await tester.pump();
      final pressed = tester.widget<AnimatedScale>(find.byType(AnimatedScale));
      expect(pressed.scale, 1.0);
      expect(pressed.duration, Duration.zero);
      await gesture.up();
      await tester.pump();
    },
  );

  testWidgets("shared gold button and tappable card use TactilePress", (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      _app(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            BtnGold(onPressed: () => taps++, child: const Text("Book")),
            AppCard(onTap: () => taps++, child: const Text("Session")),
          ],
        ),
      ),
    );

    expect(find.byType(TactilePress), findsNWidgets(2));
    await tester.tap(find.text("Book"));
    await tester.tap(find.text("Session"));
    expect(taps, 2);
    await tester.pump(motionConfirmPulse);
  });

  testWidgets("RollingNumber rolls to the new value and settles on the label", (
    tester,
  ) async {
    var value = 12;
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, setState) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RollingNumber(
                value: value,
                suffix: " kcal",
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              TextButton(
                onPressed: () => setState(() => value = 18),
                child: const Text("Add"),
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.text("12 kcal"), findsOneWidget);
    await tester.tap(find.text("Add"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byType(RollingNumber), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.text("18 kcal"), findsOneWidget);
  });

  testWidgets("RollingNumber jumps instantly when Reduce Motion is on", (
    tester,
  ) async {
    var value = 4;
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, setState) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RollingNumber(value: value),
              TextButton(
                onPressed: () => setState(() => value = 9),
                child: const Text("Bump"),
              ),
            ],
          ),
        ),
        reduceMotion: true,
      ),
    );

    await tester.tap(find.text("Bump"));
    await tester.pump();
    expect(find.text("9"), findsOneWidget);
  });

  testWidgets("SmoothListColumn glides remaining rows after a removal", (
    tester,
  ) async {
    var items = ["Eggs", "Oats", "Milk"];
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, setState) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SmoothListColumn(
                children: [
                  for (final item in items)
                    SmoothListEntry(
                      id: item,
                      child: SizedBox(height: 32, child: Text(item)),
                    ),
                ],
              ),
              TextButton(
                onPressed: () => setState(() => items = ["Eggs", "Milk"]),
                child: const Text("Remove oats"),
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.text("Oats"), findsOneWidget);
    final oatsTop = tester.getTopLeft(find.text("Oats")).dy;
    final milkTop = tester.getTopLeft(find.text("Milk")).dy;
    expect(milkTop, greaterThan(oatsTop));

    await tester.tap(find.text("Remove oats"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text("Oats"), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.text("Oats"), findsNothing);
    expect(find.text("Eggs"), findsOneWidget);
    expect(find.text("Milk"), findsOneWidget);
    expect(tester.getTopLeft(find.text("Milk")).dy, lessThan(milkTop));
  });

  testWidgets(
    "SmoothListColumn and SmoothCollapse skip animation under Reduce Motion",
    (tester) async {
      var items = ["A", "B"];
      var open = true;
      await tester.pumpWidget(
        _app(
          StatefulBuilder(
            builder: (context, setState) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SmoothCollapse(visible: open, child: const Text("Panel")),
                SmoothListColumn(
                  children: [
                    for (final item in items)
                      SmoothListEntry(id: item, child: Text(item)),
                  ],
                ),
                TextButton(
                  onPressed: () => setState(() {
                    open = false;
                    items = ["A"];
                  }),
                  child: const Text("Collapse"),
                ),
              ],
            ),
          ),
          reduceMotion: true,
        ),
      );

      await tester.tap(find.text("Collapse"));
      await tester.pump();
      expect(find.text("Panel"), findsNothing);
      expect(find.text("B"), findsNothing);
      expect(find.text("A"), findsOneWidget);
    },
  );
}
