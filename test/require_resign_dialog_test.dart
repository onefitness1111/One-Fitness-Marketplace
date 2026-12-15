import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/features/trainer/memberships/manage_waivers_screen.dart";

void main() {
  group("shouldAskToResign", () {
    test("asks only when the wording changed and someone has signed", () {
      expect(
        shouldAskToResign(previousBody: "old", nextBody: "new", signedCount: 2),
        isTrue,
      );
      expect(
        shouldAskToResign(previousBody: "same", nextBody: "same", signedCount: 2),
        isFalse,
      );
      expect(
        shouldAskToResign(previousBody: "old", nextBody: "new", signedCount: 0),
        isFalse,
      );
    });
  });

  testWidgets("Require everyone to sign again offers keep or require", (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox.shrink())));
    final context = tester.element(find.byType(Scaffold));
    final pending = showDialog<WaiverResignChoice>(
      context: context,
      builder: (ctx) => const RequireResignDialog(signedCount: 4),
    );
    await tester.pumpAndSettle();

    expect(find.text("Require everyone to sign again?"), findsOneWidget);
    expect(find.textContaining("4 people have already signed"), findsOneWidget);
    expect(find.text("Require new signatures"), findsOneWidget);
    expect(find.text("Keep existing signatures"), findsOneWidget);
    expect(find.text("Cancel"), findsOneWidget);

    final body = tester.widget<Text>(find.textContaining("4 people have"));
    expect(body.style?.color, AppColors.gold);
    expect(body.style?.color, isNot(AppColors.danger));
    expect(body.style?.color, isNot(AppColors.errorText));

    await tester.tap(find.text("Keep existing signatures"));
    await tester.pumpAndSettle();
    expect(await pending, WaiverResignChoice.keepExisting);

    final again = showDialog<WaiverResignChoice>(
      context: context,
      builder: (ctx) => const RequireResignDialog(signedCount: 1),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining("1 person has already signed"), findsOneWidget);
    await tester.tap(find.text("Require new signatures"));
    await tester.pumpAndSettle();
    expect(await again, WaiverResignChoice.requireNew);

    final cancelled = showDialog<WaiverResignChoice>(
      context: context,
      builder: (ctx) => const RequireResignDialog(signedCount: 1),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text("Cancel"));
    await tester.pumpAndSettle();
    expect(await cancelled, isNull);
  });
}
