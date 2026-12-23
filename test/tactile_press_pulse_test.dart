import "package:flutter/gestures.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/motion/motion.dart";
import "package:onefitness/core/motion/tactile_press.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/widgets/app_buttons.dart";
import "package:onefitness/core/widgets/segmented_toggle.dart";
import "package:onefitness/core/widgets/tap_highlight.dart";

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
  final haptics = <String>[];

  setUp(() {
    AppColors.apply(AppPalette.dark);
    resetMotionConfirmGuards();
    haptics.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == "HapticFeedback.vibrate") {
            haptics.add("${call.arguments}");
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    AppColors.apply(AppPalette.dark);
    resetMotionConfirmGuards();
  });

  testWidgets("a clean tap fires haptic and the visual confirm pulse", (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        TactilePress.button(
          child: const SizedBox(width: 88, height: 40, child: Text("Save")),
        ),
      ),
    );

    await tester.tap(find.text("Save"));
    await tester.pump();
    expect(haptics, isNotEmpty);
    expect(find.byKey(ConfirmPulseOverlay.overlayKey), findsOneWidget);
    final started = tester.widget<ConfirmPulseOverlay>(
      find.byType(ConfirmPulseOverlay),
    );
    expect(started.progress, lessThan(1));

    await tester.pumpAndSettle();
    expect(find.byKey(ConfirmPulseOverlay.overlayKey), findsNothing);
    expect(tester.hasRunningAnimations, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets("dragging past touch slop does not confirm", (tester) async {
    await tester.pumpWidget(
      _app(
        TactilePress.card(
          child: const SizedBox(width: 160, height: 56, child: Text("Card")),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.text("Card")),
    );
    await tester.pump();
    await gesture.moveBy(const Offset(kTouchSlop + 6, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(haptics, isEmpty);
    expect(find.byKey(ConfirmPulseOverlay.overlayKey), findsNothing);
  });

  testWidgets("cancelling a pointer does not confirm", (tester) async {
    await tester.pumpWidget(
      _app(
        TactilePress(
          child: const SizedBox(width: 120, height: 48, child: Text("Hold")),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.text("Hold")),
    );
    await tester.pump();
    await gesture.cancel();
    await tester.pump();
    expect(haptics, isEmpty);
    expect(find.byKey(ConfirmPulseOverlay.overlayKey), findsNothing);
  });

  testWidgets("haptic debounce keeps a nested tap to one pulse", (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        TactilePress.button(
          child: GestureDetector(
            onTap: () => motionHapticLight(),
            child: const SizedBox(width: 88, height: 40, child: Text("Book")),
          ),
        ),
      ),
    );

    await tester.tap(find.text("Book"));
    await tester.pump();
    expect(haptics, hasLength(1));
    await tester.pump(motionConfirmPulse);
  });

  test(
    "light haptic debounce drops a second tick inside the cooldown",
    () async {
      resetMotionConfirmGuards();
      motionHapticLight();
      motionHapticLight();
      motionHapticSelection();
      await Future<void>.delayed(Duration.zero);
      expect(haptics, hasLength(1));
    },
  );

  testWidgets("enabled false and confirmPulse false suppress the pulse", (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TactilePress(
              enabled: false,
              child: SizedBox(width: 88, height: 40, child: Text("Off")),
            ),
            TactilePress(
              confirmPulse: false,
              haptic: false,
              child: SizedBox(width: 88, height: 40, child: Text("Quiet")),
            ),
          ],
        ),
      ),
    );

    await tester.tap(find.text("Off"));
    await tester.pump();
    expect(find.byKey(ConfirmPulseOverlay.overlayKey), findsNothing);
    expect(haptics, isEmpty);

    await tester.tap(find.text("Quiet"));
    await tester.pump();
    expect(find.byKey(ConfirmPulseOverlay.overlayKey), findsNothing);
    expect(haptics, isEmpty);
  });

  testWidgets("Reduce Motion skips the visual pulse without errors", (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        TactilePress.button(
          child: const SizedBox(width: 88, height: 40, child: Text("Go")),
        ),
        reduceMotion: true,
      ),
    );

    await tester.tap(find.text("Go"));
    await tester.pump();
    expect(find.byKey(ConfirmPulseOverlay.overlayKey), findsNothing);
    expect(haptics, isNotEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets("shared primitives still tap and pulse cleanly", (tester) async {
    var taps = 0;
    var index = 0;
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, setState) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              BtnGold(onPressed: () => taps++, child: const Text("Book")),
              BtnGhost(onPressed: () => taps++, child: const Text("Later")),
              TapHighlight(
                onTap: () => taps++,
                borderRadius: BorderRadius.circular(8),
                child: const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text("Chip"),
                ),
              ),
              SizedBox(
                width: 280,
                child: SegmentedToggle(
                  labels: const ["One", "Two"],
                  index: index,
                  onChanged: (i) => setState(() => index = i),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.text("Book"));
    await tester.pump();
    expect(find.byKey(ConfirmPulseOverlay.overlayKey), findsWidgets);
    await tester.pump(motionConfirmPulse);

    await tester.tap(find.text("Later"));
    await tester.pump();
    await tester.pump(motionConfirmPulse);

    await tester.tap(find.text("Chip"));
    await tester.pump();
    await tester.pump(motionConfirmPulse);

    await tester.tap(find.text("Two"));
    await tester.pump();
    expect(index, 1);
    await tester.pump(motionConfirmPulse);
    await tester.pump(motionPillGlide);
    expect(taps, 3);
    expect(tester.takeException(), isNull);
  });

  testWidgets("a tap that leaves the tree disposes the pulse cleanly", (
    tester,
  ) async {
    var gone = false;
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, setState) {
            if (gone) return const Text("Next");
            return TactilePress.card(
              child: TapHighlight(
                onTap: () => setState(() => gone = true),
                child: const SizedBox(
                  width: 120,
                  height: 48,
                  child: Text("Open"),
                ),
              ),
            );
          },
        ),
      ),
    );

    await tester.tap(find.text("Open"));
    await tester.pump();
    expect(find.text("Next"), findsOneWidget);
    await tester.pump(motionConfirmPulse);
    expect(tester.takeException(), isNull);
  });
}
