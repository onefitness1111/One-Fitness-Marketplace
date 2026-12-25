import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/motion/fluid_action_button.dart";
import "package:onefitness/core/motion/motion.dart";
import "package:onefitness/core/motion/swipe_to_confirm_slider.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/widgets/app_buttons.dart";

Widget _app(Widget child, {bool reduceMotion = false, bool accessible = false}) {
  return MaterialApp(
    theme: AppTheme.current,
    home: MediaQuery(
      data: MediaQueryData(
        disableAnimations: reduceMotion,
        accessibleNavigation: accessible,
      ),
      child: Scaffold(
        body: Center(
          child: SizedBox(width: 280, child: child),
        ),
      ),
    ),
  );
}

Future<void> _dragSlider(WidgetTester tester, double fraction) async {
  final slider = find.byKey(const Key("swipe-to-confirm"));
  final rect = tester.getRect(slider);
  await tester.timedDrag(
    slider,
    Offset(rect.width * fraction, 0),
    const Duration(milliseconds: 280),
  );
}

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));
  tearDown(() => AppColors.apply(AppPalette.dark));

  test("PR 3 timings sit on the existing motion kit", () {
    expect(motionFluidButton, const Duration(milliseconds: 380));
    expect(motionSwipeSnap, const Duration(milliseconds: 360));
    expect(swipeConfirmThreshold, 0.82);
    expect(motionLuxuryCurve, const Cubic(0.22, 1.0, 0.36, 1.0));
    expect(motionButtonMorph, const Duration(milliseconds: 380));
    expect(motionCrisp, const Duration(milliseconds: 440));
  });

  testWidgets("FluidActionButton morphs idle to loading to success then settles", (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      _app(
        FluidActionButton(
          full: true,
          onPressed: () async {
            calls++;
            await Future<void>.delayed(const Duration(milliseconds: 40));
          },
          child: const Text("Save"),
        ),
      ),
    );

    expect(find.byType(BtnGold), findsOneWidget);
    expect(find.text("Save"), findsOneWidget);

    await tester.tap(find.text("Save"));
    await tester.pump();
    expect(calls, 1);
    await tester.pump(const Duration(milliseconds: 120));
    expect(
      find.byKey(const Key("fluid-action-spinner")).evaluate().isNotEmpty ||
          find.byKey(const Key("fluid-action-button")).evaluate().isNotEmpty,
      isTrue,
    );

    await tester.pump(const Duration(milliseconds: 40));
    await tester.pump(motionFluidButton);
    expect(find.byKey(const Key("fluid-action-success")), findsOneWidget);

    await tester.pump(motionFluidSuccessHold);
    await tester.pump(motionFluidButton);
    await tester.pump(motionFluidButton);
    await tester.pump();
    expect(find.text("Save"), findsOneWidget);
  });

  testWidgets("FluidActionButton error returns to idle in gold, never red", (tester) async {
    await tester.pumpWidget(
      _app(
        FluidActionButton(
          full: true,
          onPressed: () async {
            throw Exception("nope");
          },
          child: const Text("Save"),
        ),
      ),
    );

    await tester.tap(find.text("Save"));
    await tester.pump();
    await tester.pump(motionFluidButton);
    await tester.pump();

    expect(find.text("Save"), findsOneWidget);
    expect(find.byType(BtnGold), findsNothing);
    final warning = tester.widget<OutlinedButton>(find.byType(OutlinedButton));
    final side = warning.style?.side?.resolve({});
    expect(side?.color, AppColors.gold);
    expect(side?.color, isNot(AppColors.danger));
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets("FluidActionButton jumps states instantly under Reduce Motion", (tester) async {
    await tester.pumpWidget(
      _app(
        FluidActionButton(
          full: true,
          onPressed: () async {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          },
          child: const Text("Save"),
        ),
        reduceMotion: true,
      ),
    );

    await tester.tap(find.text("Save"));
    await tester.pump();
    expect(find.byKey(const Key("fluid-action-spinner")), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump();
    expect(
      find.byKey(const Key("fluid-action-success")).evaluate().isNotEmpty ||
          find.text("Save").evaluate().isNotEmpty,
      isTrue,
    );

    await tester.pump();
    await tester.pump();
    expect(find.text("Save"), findsOneWidget);
  });

  testWidgets("SwipeToConfirmSlider snaps back after a partial drag", (tester) async {
    var confirmed = 0;
    await tester.pumpWidget(
      _app(
        SwipeToConfirmSlider(
          label: "Confirm booking",
          onConfirmed: () => confirmed++,
        ),
      ),
    );

    expect(find.text("Confirm booking"), findsOneWidget);
    await _dragSlider(tester, 0.4);
    await tester.pump();
    await tester.pump(motionSwipeSnap);
    await tester.pump();

    expect(confirmed, 0);
    expect(find.byKey(const Key("swipe-to-confirm")), findsOneWidget);
    final thumb = tester.getRect(find.byKey(const Key("swipe-to-confirm-thumb")));
    final track = tester.getRect(find.byKey(const Key("swipe-to-confirm")));
    expect(thumb.left, lessThan(track.left + 12));
    expect(tester.getSize(find.byKey(const Key("swipe-to-confirm-fill"))).width, 0);
    final label = tester.getRect(find.byKey(const Key("swipe-to-confirm-label")));
    expect(label.left, greaterThanOrEqualTo(thumb.right - 0.5));
  });

  testWidgets("SwipeToConfirmSlider confirms past the threshold and morphs through success", (tester) async {
    var confirmed = 0;
    await tester.pumpWidget(
      _app(
        SwipeToConfirmSlider(
          label: "Pay now",
          successLabel: "Paid",
          onConfirmed: () async {
            confirmed++;
            await Future<void>.delayed(const Duration(milliseconds: 30));
          },
        ),
      ),
    );

    await _dragSlider(tester, 0.92);
    await tester.pump();
    await tester.pump();
    expect(confirmed, 1);
    await tester.pump(motionFluidButton);
    expect(
      find.byKey(const Key("swipe-to-confirm-spinner")).evaluate().isNotEmpty ||
          find.byKey(const Key("swipe-to-confirm-success")).evaluate().isNotEmpty,
      isTrue,
    );

    await tester.pump(const Duration(milliseconds: 30));
    await tester.pump(motionFluidButton);
    expect(find.byKey(const Key("swipe-to-confirm-success")), findsOneWidget);

    await tester.pump(motionFluidSuccessHold);
    await tester.pump(motionFluidButton);
    await tester.pump();
    expect(find.text("Pay now"), findsOneWidget);
    expect(find.byKey(const Key("swipe-to-confirm")), findsOneWidget);
  });

  testWidgets("SwipeToConfirmSlider ignores drags when disabled", (tester) async {
    var confirmed = 0;
    await tester.pumpWidget(
      _app(
        SwipeToConfirmSlider(
          label: "Charge",
          enabled: false,
          onConfirmed: () => confirmed++,
        ),
      ),
    );

    await _dragSlider(tester, 0.95);
    await tester.pump();
    await tester.pump(motionSwipeSnap);
    expect(confirmed, 0);
    expect(find.byKey(const Key("swipe-to-confirm")), findsOneWidget);
  });

  testWidgets("SwipeToConfirmSlider uses tap-to-confirm under Reduce Motion", (tester) async {
    var confirmed = 0;
    await tester.pumpWidget(
      _app(
        SwipeToConfirmSlider(
          label: "Subscribe",
          onConfirmed: () => confirmed++,
        ),
        reduceMotion: true,
      ),
    );

    expect(find.byKey(const Key("swipe-to-confirm-tap")), findsOneWidget);
    expect(find.byKey(const Key("swipe-to-confirm")), findsNothing);
    await tester.tap(find.text("Subscribe"));
    await tester.pump();
    expect(confirmed, 1);
  });

  testWidgets("SwipeToConfirmSlider uses tap-to-confirm for screen readers", (tester) async {
    var confirmed = 0;
    await tester.pumpWidget(
      _app(
        SwipeToConfirmSlider(
          label: "Buy now",
          onConfirmed: () => confirmed++,
        ),
        accessible: true,
      ),
    );

    await tester.tap(find.text("Buy now"));
    await tester.pump();
    expect(confirmed, 1);
  });
}
