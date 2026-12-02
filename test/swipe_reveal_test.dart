import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/widgets/swipe_reveal.dart";

void main() {
  testWidgets("Exchange is not built while the card is at rest", (tester) async {
    await tester.pumpWidget(_host());

    expect(find.text("Exchange"), findsNothing);
    expect(find.byIcon(Icons.swap_vert), findsNothing);
    expect(find.byKey(const Key("swipe-action-clip")), findsNothing);
  });

  testWidgets("a swipe clips Exchange to the card, not the gap under it", (tester) async {
    await tester.pumpWidget(_host());

    final gesture = await tester.startGesture(tester.getCenter(find.text("Bench Press")));
    await gesture.moveBy(const Offset(-80, 0));
    await tester.pump();

    expect(find.text("Exchange"), findsOneWidget);
    final clip = tester.widget<ClipRRect>(find.byKey(const Key("swipe-action-clip")));
    expect(clip.borderRadius, BorderRadius.circular(10));
    // The card is 88 tall. The 12px margin under it must not be part of the panel.
    expect(tester.getSize(find.byKey(const Key("swipe-action-clip"))), const Size(320, 88));

    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.text("Exchange"), findsOneWidget);
  });

  testWidgets("swiping left reveals Exchange and tapping it runs the action", (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 320,
              height: 88,
              child: SwipeReveal(
                onExchange: () => taps++,
                child: const ColoredBox(color: Color(0xFFFFFFFF), child: SizedBox.expand(child: Text("Bench Press"))),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.drag(find.text("Bench Press"), const Offset(-140, 0));
    await tester.pumpAndSettle();
    expect(find.text("Exchange"), findsOneWidget);
    await tester.tap(find.text("Exchange"));
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets("a disabled row does not offer Exchange", (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: SwipeReveal(enabled: false, onExchange: _noop, child: Text("Row")),
      ),
    );
    expect(find.text("Exchange"), findsNothing);
    expect(find.text("Row"), findsOneWidget);
  });
}

Widget _host() {
  return MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: 320,
          child: SwipeReveal(
            borderRadius: BorderRadius.circular(10),
            actionMargin: const EdgeInsets.only(bottom: 12),
            onExchange: _noop,
            child: Container(
              margin: const EdgeInsets.only(bottom: 12),
              height: 88,
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                color: const Color(0xFF161617),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Text("Bench Press"),
            ),
          ),
        ),
      ),
    ),
  );
}

void _noop() {}
