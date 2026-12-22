import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/navigation/local_back_stack.dart";

/// Kept tabs stay mounted, so a workout left running on Dashboard must not
/// keep its back handler on the stack after the coach opens Chat.
void main() {
  testWidgets("only the visible IndexedStack child keeps its local back handler", (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    var index = 0;
    var workoutBacks = 0;
    var chatBacks = 0;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              return Scaffold(
                body: IndexedStack(
                  index: index,
                  children: [
                    LocalBackScope(
                      isOpen: true,
                      onBack: () => workoutBacks++,
                      child: const Text("Workout"),
                    ),
                    LocalBackScope(
                      isOpen: true,
                      onBack: () => chatBacks++,
                      child: const Text("Chat thread"),
                    ),
                  ],
                ),
                floatingActionButton: FloatingActionButton(
                  onPressed: () => setState(() => index = 1),
                  child: const Text("Chat"),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(container.read(localBackStackProvider), hasLength(1));
    container.read(localBackStackProvider.notifier).top!.call();
    expect(workoutBacks, 1);
    expect(chatBacks, 0);

    await tester.tap(find.text("Chat"));
    await tester.pump();
    await tester.pump();
    expect(find.text("Chat thread"), findsOneWidget);
    expect(container.read(localBackStackProvider), hasLength(1));
    container.read(localBackStackProvider.notifier).top!.call();
    expect(chatBacks, 1);
    expect(workoutBacks, 1);
  });

  testWidgets("an Offstage subtree drops its local back handler", (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    var hidden = false;
    var backs = 0;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              return Scaffold(
                body: Offstage(
                  offstage: hidden,
                  child: LocalBackScope(
                    isOpen: true,
                    onBack: () => backs++,
                    child: const Text("Workout"),
                  ),
                ),
                floatingActionButton: FloatingActionButton(
                  onPressed: () => setState(() => hidden = true),
                  child: const Text("Hide"),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(container.read(localBackStackProvider), hasLength(1));

    await tester.tap(find.text("Hide"));
    await tester.pump();
    await tester.pump();
    expect(container.read(localBackStackProvider), isEmpty);
    expect(backs, 0);
  });
}
