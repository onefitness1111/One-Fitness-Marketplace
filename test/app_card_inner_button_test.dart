import "package:flutter/gestures.dart" show kTouchSlop;
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/widgets/app_buttons.dart";
import "package:onefitness/core/widgets/app_card.dart";
import "package:onefitness/core/widgets/tap_highlight.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/trainer/staff/coaches_overview_screen.dart";

/// A real finger stays down long enough for a frame to paint. That frame
/// used to rebuild a tappable card and drop the button inside it, so the
/// card's own tap was the only one left.
void main() {
  const nudge = Offset(5, 3);

  Future<void> hold(
    WidgetTester tester,
    Finder target, {
    Offset delta = Offset.zero,
  }) async {
    expect(delta.distance, lessThan(kTouchSlop));
    final gesture = await tester.startGesture(tester.getCenter(target));
    await tester.pump();
    if (delta != Offset.zero) {
      await gesture.moveBy(delta);
      await tester.pump();
    }
    await gesture.up();
    await tester.pump();
  }

  testWidgets("a button inside a tappable card keeps a held press", (
    tester,
  ) async {
    var open = false;
    var edits = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) => AppCard(
                onTap: () => setState(() => open = !open),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text("Coach row"),
                    if (open) ...[
                      const SizedBox(height: 12),
                      BtnGhost(
                        onPressed: () => edits++,
                        child: const Text("Save changes"),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text("Coach row"));
    await tester.pump();
    expect(open, isTrue);

    final button = find.text("Save changes");
    final gesture = await tester.startGesture(tester.getCenter(button));
    await tester.pump();
    expect(
      tester.widget<TapWash>(find.byType(TapWash)).color,
      AppColors.pressOverlay,
    );
    await gesture.up();
    await tester.pump();
    expect(edits, 1);
    expect(open, isTrue);
    expect(tester.widget<TapWash>(find.byType(TapWash)).color.a, 0);

    await hold(tester, button, delta: nudge);
    expect(edits, 2);
    expect(open, isTrue);

    await tester.tap(button);
    await tester.pump();
    expect(edits, 3);
    expect(open, isTrue);

    await hold(tester, find.text("Coach row"));
    expect(open, isFalse);
    expect(edits, 3);

    await tester.tap(find.text("Coach row"));
    await tester.pump();
    expect(open, isTrue);
    expect(find.text("Save changes"), findsOneWidget);
  });

  testWidgets(
    "a held press on Edit profile, availability & pay opens the editor",
    (tester) async {
      final original = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains("overflowed by")) return;
        original?.call(details);
      };
      addTearDown(() => FlutterError.onError = original);

      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(trainerAuthProvider.notifier).signIn("owner");
      container.read(trainersProvider.notifier).setAll(const [
        Trainer(
          id: "will",
          name: "William Hart",
          coachName: "Coach Will",
          email: "will@onefitness.test",
          phone: "555-0199",
        ),
      ]);

      final opened = <String>[];
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: CoachesOverviewScreen(
                onEditTrainer: (trainer) => opened.add(trainer.id),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key("staff-coach-name-will")),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const Key("staff-coach-name-will")));
      await tester.pumpAndSettle();

      final edit = find.text("Edit profile, availability & pay");
      await tester.scrollUntilVisible(
        edit,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key("staff-edit-will")), findsOneWidget);

      await hold(tester, edit, delta: nudge);
      expect(opened, ["will"]);
      expect(edit, findsOneWidget);

      await tester.tap(find.byKey(const Key("staff-coach-name-will")));
      await tester.pump();
      expect(edit, findsNothing);
      expect(opened, ["will"]);
    },
  );
}
