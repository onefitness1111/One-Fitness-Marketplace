import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/widgets/swipe_to_delete.dart";
import "package:onefitness/features/client/plans/nutrition_tab.dart";

void main() {
  testWidgets("the trash button is not built while the row is at rest", (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SwipeToDelete(onDelete: _noop, child: SizedBox(width: 300, height: 64, child: Text("Veggie Egg Scramble"))),
      ),
    ));

    expect(find.byKey(const Key("swipe-delete-trash")), findsNothing);
    expect(find.byKey(const Key("swipe-action-clip")), findsNothing);
    expect(find.text("Veggie Egg Scramble"), findsOneWidget);
  });

  testWidgets("a short swipe snaps open and the trash button deletes", (tester) async {
    var deleted = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SwipeToDelete(
          onDelete: () => deleted += 1,
          child: const SizedBox(width: 300, height: 64, child: Text("Veggie Egg Scramble")),
        ),
      ),
    ));

    await tester.drag(find.text("Veggie Egg Scramble"), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(deleted, 0);
    expect(find.byKey(const Key("swipe-delete-trash")), findsOneWidget);

    await tester.tap(find.byKey(const Key("swipe-delete-trash")));
    await tester.pump();
    expect(deleted, 1);
  });

  testWidgets("a long swipe deletes without an extra tap", (tester) async {
    var deleted = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 300,
            child: SwipeToDelete(
              onDelete: () => deleted += 1,
              child: const Text("Oats"),
            ),
          ),
        ),
      ),
    ));

    await tester.drag(find.text("Oats"), const Offset(-250, 0));
    await tester.pumpAndSettle();
    expect(deleted, 1);
  });

  testWidgets("the trash action is clipped to the card and not the gap under it", (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: 300,
            child: SwipeToDelete(
              borderRadius: BorderRadius.circular(12),
              actionMargin: const EdgeInsets.only(bottom: 12),
              onDelete: _noop,
              child: Container(
                margin: const EdgeInsets.only(bottom: 12),
                height: 64,
                alignment: Alignment.centerLeft,
                decoration: BoxDecoration(
                  color: const Color(0xFF161617),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text("Oats"),
              ),
            ),
          ),
        ),
      ),
    ));

    expect(find.byKey(const Key("swipe-delete-trash")), findsNothing);

    await tester.drag(find.text("Oats"), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key("swipe-delete-trash")), findsOneWidget);
    final clip = tester.widget<ClipRRect>(find.byKey(const Key("swipe-action-clip")));
    expect(clip.borderRadius, BorderRadius.circular(12));
    expect(tester.getSize(find.byKey(const Key("swipe-action-clip"))), const Size(300, 64));
  });

  testWidgets("undo stays available for five seconds", (tester) async {
    var undone = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDeleteUndo(context, label: "Veggie Egg Scramble", onUndo: () => undone += 1),
            child: const Text("Delete"),
          ),
        ),
      ),
    ));
    await tester.tap(find.text("Delete"));
    await tester.pump();
    expect(find.text("Removed Veggie Egg Scramble"), findsOneWidget);
    expect(find.text("Undo"), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
    expect(find.text("Undo"), findsOneWidget);
    await tester.tap(find.text("Undo"));
    await tester.pump();
    expect(undone, 1);
  });

  testWidgets("swiping a meal off the client's plan removes it, and undo puts it back", (tester) async {
    tester.view.physicalSize = const Size(900, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(home: Scaffold(body: NutritionTab())),
    ));
    await tester.pump();

    await tester.tap(find.byKey(const Key("nutrition-segment-meals")));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key("meal-fold-meals-breakfast")));
    await tester.tap(find.byKey(const Key("meal-fold-meals-breakfast")));
    await tester.pumpAndSettle();
    expect(find.text("Eggs & Oatmeal"), findsOneWidget);

    await tester.ensureVisible(find.text("Eggs & Oatmeal"));
    await tester.drag(find.text("Eggs & Oatmeal"), const Offset(-800, 0));
    await tester.pumpAndSettle();
    expect(find.text("Eggs & Oatmeal"), findsNothing);
    expect(find.text("Undo"), findsOneWidget);

    await tester.tap(find.text("Undo"));
    await tester.pumpAndSettle();
    expect(find.text("Eggs & Oatmeal"), findsOneWidget);
  });
}

void _noop() {}
