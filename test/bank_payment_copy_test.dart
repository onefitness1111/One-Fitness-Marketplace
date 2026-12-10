import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/payments/bank_payment_copy.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/membership_rollover.dart";
import "package:onefitness/data/models/client_plan.dart";

void main() {
  test("a bank payment is not described as received", () {
    final sentence = bankPaymentClientSentence(membership: false);
    expect(sentence, "Bank payment processing, your package is active");
    expect(bankPaymentClientSentence(membership: true), "Bank payment processing, your membership is active");

    final shown = [
      sentence,
      clientPurchaseSnack(bankProcessing: true, membership: false),
      clientPurchaseFollowUp(bankProcessing: true, membership: false, activated: false, planName: "8 Semi-Private Package"),
      staffPurchaseSnack(bankProcessing: true, planName: "8 Semi-Private Package", clientName: "Natalia"),
      staffClientNoticeTitle(bankProcessing: true),
      staffClientNoticeBody(bankProcessing: true, membership: false, planName: "8 Semi-Private Package"),
      staffClientEmailSubject(bankProcessing: true, planName: "8 Semi-Private Package"),
      renewalConfirmedSentence(bankProcessing: true, amount: "\$360.00"),
    ];
    for (final text in shown) {
      expect(text.toLowerCase(), isNot(contains("payment received")));
      expect(text, isNot(contains("AI")));
      expect(text.toLowerCase(), isNot(contains("generated")));
    }

    expect(
      clientPurchaseSnack(bankProcessing: false, membership: false),
      "Payment received — activating your plan…",
    );
    expect(
      clientPurchaseFollowUp(bankProcessing: false, membership: false, activated: true, planName: "8 Semi-Private Package"),
      "8 Semi-Private Package is active.",
    );
    expect(renewalConfirmedSentence(bankProcessing: false, amount: "\$360.00"), contains("charged to the card"));
  });

  test("an edited session count survives a round trip while the bank payment is pending", () {
    final original = ClientPlanEnrollment(
      planId: "pkg",
      status: "active",
      startDate: "2026-12-10",
      paymentIntentId: "pi_bank",
      bankPaymentStatus: "processing",
      maxSessionsOverride: 3,
    );
    final edited = withPlanAllowance(
      [original],
      planId: "pkg",
      today: "2026-12-10",
      touchSessions: true,
      maxSessionsOverride: 5,
      maxSessionsOverrideMonth: null,
    );
    expect(edited.single.paymentIntentId, "pi_bank");
    expect(edited.single.bankPaymentStatus, "processing");
    expect(edited.single.maxSessionsOverride, 5);
    final again = edited.single.toJson();
    expect(again["paymentIntentId"], "pi_bank");
    expect(again["bankPaymentStatus"], "processing");
    expect(again["maxSessionsOverride"], 5);
  });

  test("the profile note names a package that is not the main plan", () {
    const slot = ClientPlanEnrollment(
      planId: "mem",
      status: "active",
      startDate: "2026-01-01",
      bankPaymentStatus: "processing",
    );
    const pack = ClientPlanEnrollment(
      planId: "pkg",
      status: "active",
      startDate: "2026-12-10",
      bankPaymentStatus: "processing",
    );
    const settled = ClientPlanEnrollment(planId: "old", status: "active", startDate: "2026-01-01");
    expect(
      bankProcessingNoteLabels([slot, pack, settled], {"mem": "Monthly", "pkg": "8 Semi-Private Package"}, slotPlanId: "mem"),
      ["Bank payment processing", "Bank payment processing · 8 Semi-Private Package"],
    );
  });

  testWidgets("the note uses the gold edge", (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: BankPaymentProcessingNote(text: "Bank payment processing")),
    ));
    expect(find.text("Bank payment processing"), findsOneWidget);
    final box = tester.widget<Container>(find.descendant(
      of: find.byType(BankPaymentProcessingNote),
      matching: find.byType(Container),
    ));
    final decoration = box.decoration! as BoxDecoration;
    expect((decoration.border! as Border).top.color, AppColors.gold);
    expect((decoration.color), AppColors.bg);
  });
}
