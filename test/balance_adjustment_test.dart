import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/core/payments/balance_adjustment.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/features/shared/balance_card.dart";

void main() {
  test("owes adds, credit subtracts, and credit can cross zero", () {
    // Owes $25, then add Owes $15, makes owes $40.
    final owesMore = previewBalanceAdjustment(
      currentCents: -2500,
      amountText: "15",
      owes: true,
    )!;
    expect(owesMore.deltaCents, -1500);
    expect(owesMore.nextCents, -4000);
    expect(newBalanceLabel(owesMore.nextCents), "New balance: owes \$40.00");

    // Then add Credit $10, makes owes $30.
    final partialCredit = previewBalanceAdjustment(
      currentCents: owesMore.nextCents,
      amountText: "10.00",
      owes: false,
    )!;
    expect(partialCredit.deltaCents, 1000);
    expect(partialCredit.nextCents, -3000);
    expect(
      newBalanceLabel(partialCredit.nextCents),
      "New balance: owes \$30.00",
    );

    // Owes $5, then add Credit $20, makes a $15 credit.
    final crosses = previewBalanceAdjustment(
      currentCents: -500,
      amountText: "20",
      owes: false,
    )!;
    expect(crosses.deltaCents, 2000);
    expect(crosses.nextCents, 1500);
    expect(newBalanceLabel(crosses.nextCents), "New balance: credit \$15.00");
    expect(currentBalanceLabel(-2500), "Currently owes \$25.00");
    expect(currentBalanceLabel(1000), "Current credit \$10.00");
  });

  test("the change is the typed amount, not a replacement total", () {
    final step = previewBalanceAdjustment(
      currentCents: -2500,
      amountText: "15.00",
      owes: true,
    )!;
    expect(step.deltaCents, -1500);
    expect(step.nextCents, -4000);
    expect(
      applyBalanceDelta(currentCents: -2500, deltaCents: step.deltaCents),
      -4000,
    );
    expect(signedAdjustmentCents(amountCents: 1500, owes: true), -1500);
    expect(signedAdjustmentCents(amountCents: 1000, owes: false), 1000);
  });

  test("credit on a credit grows, and owes on a credit can cross zero", () {
    final moreCredit = previewBalanceAdjustment(
      currentCents: 1000,
      amountText: "5",
      owes: false,
    )!;
    expect(moreCredit.nextCents, 1500);
    expect(
      newBalanceLabel(moreCredit.nextCents),
      "New balance: credit \$15.00",
    );

    final intoDebt = previewBalanceAdjustment(
      currentCents: 1000,
      amountText: "25",
      owes: true,
    )!;
    expect(intoDebt.deltaCents, -2500);
    expect(intoDebt.nextCents, -1500);
    expect(newBalanceLabel(intoDebt.nextCents), "New balance: owes \$15.00");

    final exact = previewBalanceAdjustment(
      currentCents: -2500,
      amountText: "25",
      owes: false,
    )!;
    expect(exact.nextCents, 0);
    expect(newBalanceLabel(0), "New balance: \$0.00");
    expect(currentBalanceLabel(0), "Current balance \$0.00");
  });

  test("the amount must be greater than zero", () {
    for (final raw in [
      "",
      " ",
      "0",
      "0.00",
      "0.0",
      "-5",
      "15.999",
      "\$15",
      "15,00",
      "abc",
    ]) {
      expect(parseAdjustmentAmountCents(raw), isNull, reason: raw);
      expect(
        previewBalanceAdjustment(
          currentCents: -2500,
          amountText: raw,
          owes: true,
        ),
        isNull,
        reason: raw,
      );
    }
    expect(parseAdjustmentAmountCents("0.01"), 1);
    expect(parseAdjustmentAmountCents("15.5"), 1550);
    expect(parseAdjustmentAmountCents("15."), 1500);
    expect(
      () => signedAdjustmentCents(amountCents: 0, owes: true),
      throwsArgumentError,
    );
  });

  test("a note is kept only when it has text", () {
    final withNote = previewBalanceAdjustment(
      currentCents: -2500,
      amountText: "15",
      owes: true,
      note: "  missed sessions  ",
    )!;
    expect(withNote.note, "missed sessions");
    expect(withNote.deltaCents, -1500);
    final blank = previewBalanceAdjustment(
      currentCents: -2500,
      amountText: "15",
      owes: true,
      note: "   ",
    )!;
    expect(blank.note, isNull);
  });

  testWidgets(
    "Edit opens Adjust balance with the current amount and an empty field",
    (tester) async {
      AppColors.apply(AppPalette.dark);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.current,
          home: const Scaffold(
            body: BalanceCard(
              clientId: "client-1",
              editable: true,
              canPay: false,
              initialCents: -2500,
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key("balance-edit")));
      await tester.pumpAndSettle();
      expect(find.text("Adjust balance"), findsOneWidget);
      expect(find.text("Edit balance"), findsNothing);
      expect(find.text("Currently owes \$25.00"), findsOneWidget);
      expect(
        find.text("A client who owes can't book until it is paid."),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const Key("adjust-balance-amount")))
            .controller!
            .text,
        isEmpty,
      );
    },
  );

  testWidgets("the preview follows the amount and the Owes or Credit choice", (
    tester,
  ) async {
    final handle = await _openDialog(tester, -2500);
    expect(find.text("Currently owes \$25.00"), findsOneWidget);
    expect(find.byKey(const Key("adjust-balance-preview")), findsNothing);

    await tester.enterText(
      find.byKey(const Key("adjust-balance-amount")),
      "15",
    );
    await tester.pump();
    expect(find.text("New balance: owes \$40.00"), findsOneWidget);
    expect(
      find.text("A client who owes can't book until it is paid."),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key("adjust-balance-credit")));
    await tester.pump();
    expect(find.text("New balance: owes \$10.00"), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key("adjust-balance-amount")),
      "30",
    );
    await tester.pump();
    expect(find.text("New balance: credit \$5.00"), findsOneWidget);
    expect(find.text("Credit is shown on their profile."), findsOneWidget);

    await tester.enterText(find.byKey(const Key("adjust-balance-amount")), "0");
    await tester.pump();
    expect(find.text("New balance: owes \$40.00"), findsNothing);
    expect(find.text("Enter an amount greater than zero."), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.byKey(const Key("adjust-balance-save")))
          .onPressed,
      isNull,
    );

    await tester.tap(find.byKey(const Key("adjust-balance-cancel")));
    await tester.pumpAndSettle();
    expect(await handle.future, isNull);
  });

  testWidgets(
    "owes five plus a twenty credit previews a fifteen credit, and Save sends the change",
    (tester) async {
      final handle = await _openDialog(tester, -500);
      expect(find.text("Currently owes \$5.00"), findsOneWidget);
      await tester.tap(find.byKey(const Key("adjust-balance-credit")));
      await tester.pump();
      await tester.enterText(
        find.byKey(const Key("adjust-balance-amount")),
        "20",
      );
      await tester.enterText(
        find.byKey(const Key("adjust-balance-note")),
        "makeup credit",
      );
      await tester.pump();
      expect(find.text("New balance: credit \$15.00"), findsOneWidget);
      expect(find.text("Credit is shown on their profile."), findsOneWidget);

      await tester.tap(find.byKey(const Key("adjust-balance-save")));
      await tester.pumpAndSettle();
      final saved = await handle.future;
      expect(saved, isNotNull);
      expect(saved!.deltaCents, 2000);
      expect(saved.nextCents, 1500);
      expect(saved.note, "makeup credit");
    },
  );

  testWidgets(
    "Save on an owing add sends the added amount, not the new total",
    (tester) async {
      final handle = await _openDialog(tester, -2500);
      await tester.enterText(
        find.byKey(const Key("adjust-balance-amount")),
        "15",
      );
      await tester.pump();
      expect(find.text("New balance: owes \$40.00"), findsOneWidget);
      await tester.tap(find.byKey(const Key("adjust-balance-save")));
      await tester.pumpAndSettle();
      final saved = await handle.future;
      expect(saved!.deltaCents, -1500);
      expect(saved.nextCents, -4000);
      expect(saved.note, isNull);
    },
  );

  testWidgets(
    "a current credit is labeled, and adding credit previews the new credit",
    (tester) async {
      final handle = await _openDialog(tester, 1000);
      expect(find.text("Current credit \$10.00"), findsOneWidget);
      expect(find.text("Credit is shown on their profile."), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key("adjust-balance-amount")),
        "5",
      );
      await tester.pump();
      expect(find.text("New balance: credit \$15.00"), findsOneWidget);
      await tester.tap(find.byKey(const Key("adjust-balance-cancel")));
      await tester.pumpAndSettle();
      expect(await handle.future, isNull);
    },
  );
}

class _DialogHandle {
  _DialogHandle(this.future);
  final Future<BalanceAdjustment?> future;
}

Future<_DialogHandle> _openDialog(WidgetTester tester, int currentCents) async {
  AppColors.apply(AppPalette.dark);
  final nav = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: nav,
      theme: AppTheme.current,
      home: const Scaffold(body: SizedBox.shrink()),
    ),
  );
  final future = showDialog<BalanceAdjustment>(
    context: nav.currentContext!,
    builder: (_) => AdjustBalanceDialog(currentCents: currentCents),
  );
  await tester.pumpAndSettle();
  return _DialogHandle(future);
}
