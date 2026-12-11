import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/payments/charge_method.dart";
import "package:onefitness/core/theme/app_colors.dart";

void main() {
  final visa = ChargeMethod(id: "pm_card", type: "card", brand: "visa", last4: "4242");
  final bank = ChargeMethod(id: "pm_bank", type: "bank", brand: "Chase", last4: "1234", offSession: true);

  test("the default method wins, then a card, then a bank", () {
    expect(pickChargeMethod(const <ChargeMethod>[]), isNull);
    expect(pickChargeMethod([bank])?.id, "pm_bank");
    expect(pickChargeMethod([bank, visa])?.id, "pm_card");
    expect(
      pickChargeMethod([
        ChargeMethod(id: "pm_bank", type: "bank", brand: "Bank account", last4: "1234", isDefault: true, offSession: true),
        visa,
      ])?.id,
      "pm_bank",
    );
    expect(
      pickChargeMethod([
        ChargeMethod(id: "pm_card", type: "card", brand: "visa", last4: "4242", isDefault: true),
        bank,
      ])?.id,
      "pm_card",
    );
  });

  test("labels are a bank account or a card brand, and a coach does not see bank digits", () {
    expect(bank.label(revealBankLast4: true), "Bank account •••• 1234");
    expect(bank.label(revealBankLast4: false), "Bank account on file");
    expect(bank.label(revealBankLast4: false).contains("1234"), isFalse);
    expect(visa.label(revealBankLast4: false), "Visa •••• 4242");
    expect(chargeConfirmSentence(cents: 1500, methodLabel: "Bank account •••• 1234"), "Charge \$15.00 on Bank account •••• 1234.");
    expect(chargeConfirmSentence(cents: 2500, methodLabel: null), "Charge \$25.00. No payment method on file.");
    for (final text in [
      bank.label(revealBankLast4: true),
      visa.label(revealBankLast4: true),
      bankProcessingOwnerMessage,
      bankReconnectMessage,
      noPaymentMethodLine,
      chargePaymentMethodTitle,
    ]) {
      expect(text.contains("AI"), isFalse);
      expect(text.toLowerCase().contains("generated"), isFalse);
    }
  });

  test("processing is pending, including when the installed app also sees charged", () {
    expect(interpretBankChargeStatus("processing"), "pending");
    expect(interpretBankChargeStatus("succeeded"), "paid");
    expect(interpretBankChargeStatus("requires_action"), "reconnect");
    expect(interpretBankChargeStatus("requires_payment_method"), "failed");
    final pending = chargeAttemptMessage(
      {"charged": true, "processing": true, "status": "processing"},
      feeLabel: "Late cancellation",
      method: bank,
      revealBankLast4: true,
    );
    expect(pending, "Bank payment processing (usually 3 to 5 business days)");
    expect(pending, isNot(contains("didn't")));
    expect(pending, isNot(contains("card ending")));
    final paid = chargeAttemptMessage(
      {"charged": true, "processing": false, "status": "succeeded"},
      feeLabel: "Late cancellation",
      method: bank,
      revealBankLast4: true,
    );
    expect(paid, "Charged Late cancellation on the bank account ending 1234. The client was notified.");
    final hidden = chargeAttemptMessage(
      {"charged": true, "status": "succeeded"},
      feeLabel: "Late cancellation",
      method: bank,
      revealBankLast4: false,
    );
    expect(hidden, contains("bank account on file"));
    expect(hidden!.contains("1234"), isFalse);
  });

  testWidgets("the owner can choose a bank or a card, and a coach does not see the bank's last 4", (tester) async {
    AppColors.apply(AppPalette.dark);
    String? selected = pickChargeMethod([
      ChargeMethod(id: "pm_bank", type: "bank", brand: "Bank account", last4: "1234", isDefault: true, offSession: true),
      visa,
    ])?.id;
    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(
        builder: (context, setState) => Scaffold(
          body: ChargeMethodChoices(
            methods: [
              ChargeMethod(id: "pm_bank", type: "bank", brand: "Bank account", last4: "1234", isDefault: true, offSession: true),
              visa,
            ],
            selectedId: selected,
            revealBankLast4: true,
            onSelect: (id) => setState(() => selected = id),
          ),
        ),
      ),
    ));
    expect(find.text("Bank account •••• 1234"), findsOneWidget);
    expect(find.text("Visa •••• 4242"), findsOneWidget);
    expect(selected, "pm_bank");
    await tester.tap(find.text("Visa •••• 4242"));
    await tester.pump();
    expect(selected, "pm_card");

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ChargeMethodChoices(
          methods: [bank],
          selectedId: bank.id,
          revealBankLast4: false,
          onSelect: (_) {},
        ),
      ),
    ));
    expect(find.text("Bank account on file"), findsOneWidget);
    expect(find.textContaining("1234"), findsNothing);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ChargeMethodChoices(
          methods: const <ChargeMethod>[],
          selectedId: null,
          revealBankLast4: true,
          onSelect: _noop,
        ),
      ),
    ));
    expect(find.text("No payment method on file"), findsOneWidget);

    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: ChargeStatusLine(message: bankProcessingOwnerMessage)),
    ));
    expect(find.text("Bank payment processing (usually 3 to 5 business days)"), findsOneWidget);
  });
}

void _noop(String _) {}
