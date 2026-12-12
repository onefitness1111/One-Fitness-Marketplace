import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/features/trainer/schedule/zero_sessions_warning.dart";

void main() {
  testWidgets("Cancel stops the booking and Book anyway continues", (tester) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox.shrink())));
    final context = tester.element(find.byType(Scaffold));
    final pending = showDialog<bool>(
      context: context,
      builder: (ctx) => const ZeroSessionsDialog(
        warning: "This client has 0 sessions left on 20 One-on-One. Book anyway?",
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text("No sessions left"), findsOneWidget);
    expect(find.text("Cancel"), findsOneWidget);
    expect(find.text("Book anyway"), findsOneWidget);
    await tester.tap(find.text("Cancel"));
    await tester.pumpAndSettle();
    expect(await pending, isFalse);

    final again = showDialog<bool>(
      context: context,
      builder: (ctx) => const ZeroSessionsDialog(
        warning: "This client has 0 sessions left on 20 One-on-One. Book anyway?",
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text("Book anyway"));
    await tester.pumpAndSettle();
    expect(await again, isTrue);
  });
}
