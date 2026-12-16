import "package:flutter/material.dart";

import "../../data/models/client_plan.dart";
import "../theme/app_colors.dart";

/// What the client is told while a bank debit is still with the bank.
/// A card payment keeps the "Payment received" wording.
String bankPaymentClientSentence({required bool membership}) =>
    "Bank payment processing, your ${membership ? "membership" : "package"} is active";

String clientPurchaseSnack({
  required bool bankProcessing,
  required bool membership,
  String? receipt,
}) {
  if (bankProcessing) return bankPaymentClientSentence(membership: membership);
  return receipt ?? "Payment received — activating your plan…";
}

String clientPurchaseFollowUp({
  required bool bankProcessing,
  required bool membership,
  required bool activated,
  required String planName,
}) {
  if (activated) return "$planName is active.";
  if (bankProcessing) {
    return "${bankPaymentClientSentence(membership: membership)}. It will show on your profile in a moment.";
  }
  return "Payment received. Your plan will appear in a moment — pull down or reopen this page if it doesn't.";
}

String staffPurchaseSnack({
  required bool bankProcessing,
  required String planName,
  required String clientName,
  String? receipt,
}) {
  if (bankProcessing) return "Bank payment processing, $planName is active for $clientName.";
  return receipt ?? "Payment received — $planName is being activated for $clientName.";
}

String staffClientNoticeTitle({required bool bankProcessing}) =>
    bankProcessing ? "Bank payment processing" : "Payment received";

String staffClientNoticeBody({
  required bool bankProcessing,
  required bool membership,
  required String planName,
  String? receipt,
}) {
  if (bankProcessing) return bankPaymentClientSentence(membership: membership);
  return receipt ?? "Your card was charged for $planName.";
}

String staffClientEmailSubject({required bool bankProcessing, required String planName}) =>
    bankProcessing ? "Bank payment processing — $planName" : "Payment received — $planName";

String renewalConfirmedSentence({required bool bankProcessing, required String amount}) {
  if (bankProcessing) return bankPaymentClientSentence(membership: false);
  return "Renewal confirmed. $amount was charged to the card on file, plus any card fee shown on the payment screen.";
}

/// Staff purchase screen. Shown in the accent color. It does not block payment.
String staffProcessingPurchaseNotice(String planName) {
  final name = planName.trim().isEmpty ? "this plan" : planName.trim();
  return "Heads up: a bank payment for $name is still processing. You can still buy it again. That purchase is its own membership.";
}

/// Client purchase screen. Shown in the accent color. It does not block payment.
String clientProcessingPurchaseNotice(String planName) {
  final name = planName.trim().isEmpty ? "this plan" : planName.trim();
  return "You have a bank payment for $name still processing. Buying again adds a separate membership.";
}

bool planBankPaymentProcessing(List<ClientPlanEnrollment> plans, String planId) {
  for (final entry in plans) {
    if (entry.planId == planId && entry.status == "active" && entry.bankPaymentStatus == "processing") {
      return true;
    }
  }
  return false;
}

/// Short notes for the owner and coach client profile. The slot plan's
/// card already shows the plan name, so that note stays the short line.
List<String> bankProcessingNoteLabels(
  List<ClientPlanEnrollment> plans,
  Map<String, String> planNames, {
  String? slotPlanId,
}) {
  final labels = <String>[];
  for (final entry in plans) {
    if (entry.status != "active" || entry.bankPaymentStatus != "processing") continue;
    final name = planNames[entry.planId]?.trim() ?? "";
    if (name.isEmpty || entry.planId == slotPlanId) {
      labels.add("Bank payment processing");
    } else {
      labels.add("Bank payment processing · $name");
    }
  }
  return labels;
}

/// Small note on the membership card. Black, gray, and white, with a gold edge.
class BankPaymentProcessingNote extends StatelessWidget {
  const BankPaymentProcessingNote({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.gold),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: AppColors.txt,
          fontSize: 12.5,
          height: 1.35,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
