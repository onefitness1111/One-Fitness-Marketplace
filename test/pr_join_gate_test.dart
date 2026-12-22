import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/data/models/challenge.dart";
import "package:onefitness/features/client/challenges/pr_join_gate.dart";

Challenge _lockedPr() => const Challenge(
      id: "ch-pr-locked",
      name: "Deadlift PR",
      template: "pr",
      metric: "Deadlift",
      exerciseName: "Deadlift",
      startDate: "2026-01-01",
      endDate: "2026-01-30",
    );

Challenge _openPr() => const Challenge(
      id: "ch-pr-open",
      name: "Open PR",
      template: "pr",
      metric: "Best lift (lbs)",
      startDate: "2026-01-01",
      endDate: "2026-01-30",
    );

void main() {
  testWidgets("locked PR join cannot confirm until the client agrees", (tester) async {
    PrJoinChoice? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              result = await confirmPrJoin(context, _lockedPr());
            },
            child: const Text("Join"),
          ),
        ),
      ),
    ));
    await tester.tap(find.text("Join"));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key("pr-join-gate")), findsOneWidget);
    expect(find.byKey(const Key("pr-join-locked-exercise")), findsOneWidget);
    expect(find.text("Deadlift"), findsWidgets);
    final confirm = tester.widget<ElevatedButton>(find.byKey(const Key("pr-join-confirm")));
    expect(confirm.onPressed, isNull);

    await tester.tap(find.byKey(const Key("pr-join-agree-checkbox")));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("pr-join-confirm")));
    await tester.pumpAndSettle();
    expect(result?.exercise, "Deadlift");
  });

  testWidgets("open PR join cannot confirm until one lift is chosen", (tester) async {
    PrJoinChoice? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              result = await confirmPrJoin(context, _openPr());
            },
            child: const Text("Join"),
          ),
        ),
      ),
    ));
    await tester.tap(find.text("Join"));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key("pr-join-choose-title")), findsOneWidget);
    expect(find.text("Choose your lift for this PR challenge"), findsOneWidget);
    final confirm = tester.widget<ElevatedButton>(find.byKey(const Key("pr-join-confirm")));
    expect(confirm.onPressed, isNull);

    await tester.enterText(find.byKey(const Key("pr-join-lift-field")), "Bench Press");
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("pr-join-confirm")));
    await tester.pumpAndSettle();
    expect(result?.exercise, "Bench Press");
  });
}
