import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/widgets/swipe_to_delete.dart";
import "package:onefitness/features/client/plans/nutrition_tab.dart";

void main() {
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
