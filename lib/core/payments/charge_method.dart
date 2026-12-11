import "package:flutter/material.dart";

import "../theme/app_colors.dart";
import "../widgets/tap_highlight.dart";

/// What the owner sees while a bank debit is still with the bank.
const bankProcessingOwnerMessage = "Bank payment processing (usually 3 to 5 business days)";

/// Shown when the saved bank has no mandate that can be charged later.
const bankReconnectMessage =
    "This bank account can't be charged until the client reconnects it in the app.";

const noPaymentMethodLine = "No payment method on file";

const chargePaymentMethodTitle = "Charge payment method";

/// A saved card or US bank account the charge panel can offer.
class ChargeMethod {
  const ChargeMethod({
    required this.id,
    required this.type,
    required this.brand,
    required this.last4,
    this.isDefault = false,
    this.offSession = true,
    this.hasAddress = true,
    this.labelText,
  });

  final String id;

  /// "card" or "bank".
  final String type;
  final String brand;
  final String last4;
  final bool isDefault;

  /// False when a bank has no active off-session mandate.
  final bool offSession;
  final bool hasAddress;

  /// Server-built line. Empty when the app should build one itself.
  final String? labelText;

  bool get isBank => type == "bank";

  String label({required bool revealBankLast4}) {
    final given = labelText?.trim() ?? "";
    if (given.isNotEmpty) {
      if (isBank && !revealBankLast4) return "Bank account on file";
      return given;
    }
    return chargeMethodLabel(this, revealBankLast4: revealBankLast4);
  }

  factory ChargeMethod.fromJson(Map<String, dynamic> j) {
    final type = j["type"]?.toString() == "bank" ? "bank" : "card";
    return ChargeMethod(
      id: j["id"]?.toString() ?? "",
      type: type,
      brand: j["brand"]?.toString() ?? (type == "bank" ? "Bank account" : "Card"),
      last4: j["last4"]?.toString() ?? "",
      isDefault: j["isDefault"] == true,
      offSession: type == "bank" ? j["offSession"] == true : true,
      hasAddress: j["hasAddress"] != false,
      labelText: j["label"]?.toString(),
    );
  }
}

String cardBrandTitle(String brand) {
  switch (brand.toLowerCase()) {
    case "visa":
      return "Visa";
    case "mastercard":
      return "Mastercard";
    case "amex":
      return "American Express";
    case "discover":
      return "Discover";
    case "diners":
      return "Diners Club";
    case "jcb":
      return "JCB";
    case "unionpay":
      return "UnionPay";
    default:
      return brand.trim().isEmpty ? "Card" : brand;
  }
}

bool _fourDigits(String value) => RegExp(r"^\d{4}$").hasMatch(value);

String chargeMethodLabel(ChargeMethod method, {required bool revealBankLast4}) {
  if (method.isBank) {
    if (revealBankLast4 && _fourDigits(method.last4)) return "Bank account •••• ${method.last4}";
    return "Bank account on file";
  }
  final name = cardBrandTitle(method.brand);
  if (_fourDigits(method.last4)) return "$name •••• ${method.last4}";
  return name;
}

/// Customer's default, otherwise a card, otherwise a bank.
ChargeMethod? pickChargeMethod(List<ChargeMethod> methods) {
  final list = [for (final m in methods) if (m.type == "card" || m.type == "bank") m];
  for (final m in list) {
    if (m.isDefault) return m;
  }
  for (final m in list) {
    if (m.type == "card") return m;
  }
  for (final m in list) {
    if (m.type == "bank") return m;
  }
  return null;
}

List<ChargeMethod> chargeMethodsFromPreview(Map<String, dynamic>? preview) {
  if (preview == null) return const [];
  final raw = preview["methods"];
  if (raw is List) {
    return [
      for (final item in raw)
        if (item is Map) ChargeMethod.fromJson(Map<String, dynamic>.from(item)),
    ].where((m) => m.id.isNotEmpty).toList();
  }
  final card = preview["card"];
  if (preview["hasCard"] == true && card is Map) {
    return [
      ChargeMethod(
        id: "card",
        type: "card",
        brand: card["brand"]?.toString() ?? "Card",
        last4: card["last4"]?.toString() ?? "",
        isDefault: true,
        hasAddress: preview["needsAddress"] != true,
      ),
    ];
  }
  return const [];
}

/// processing is pending. It is not a decline and not a completed charge.
String interpretBankChargeStatus(String? status) {
  switch (status) {
    case "succeeded":
      return "paid";
    case "processing":
      return "pending";
    case "requires_action":
    case "requires_confirmation":
      return "reconnect";
    default:
      return "failed";
  }
}

String chargeConfirmSentence({required int cents, String? methodLabel}) {
  final money = "\$${(cents / 100).toStringAsFixed(2)}";
  if (methodLabel == null || methodLabel.isEmpty || methodLabel == noPaymentMethodLine) {
    return "Charge $money. No payment method on file.";
  }
  return "Charge $money on $methodLabel.";
}

String chargedSentence({
  required String feeLabel,
  required ChargeMethod? method,
  required bool revealBankLast4,
}) {
  if (method == null) return "Charged $feeLabel. The client was notified.";
  if (method.isBank) {
    if (revealBankLast4 && _fourDigits(method.last4)) {
      return "Charged $feeLabel on the bank account ending ${method.last4}. The client was notified.";
    }
    return "Charged $feeLabel on the bank account on file. The client was notified.";
  }
  final last4 = _fourDigits(method.last4) ? method.last4 : "";
  if (last4.isEmpty) return "Charged $feeLabel on the card on file. The client was notified.";
  return "Charged $feeLabel on the card ending $last4. The client was notified.";
}

/// Owner-facing line for a charge that just finished, or null when the
/// fee went on the balance instead.
String? chargeAttemptMessage(
  Map<String, dynamic> result, {
  required String feeLabel,
  required ChargeMethod? method,
  required bool revealBankLast4,
}) {
  final interpreted = interpretBankChargeStatus(result["status"]?.toString());
  if (result["processing"] == true || interpreted == "pending") return bankProcessingOwnerMessage;
  if (result["needsBankReconnect"] == true || interpreted == "reconnect") return bankReconnectMessage;
  if (result["charged"] == true) {
    return chargedSentence(feeLabel: feeLabel, method: method, revealBankLast4: revealBankLast4);
  }
  return null;
}

/// Saved methods on the charge panel. Tapping one selects it. It does not
/// charge. An empty list says there is nothing on file.
class ChargeMethodChoices extends StatelessWidget {
  const ChargeMethodChoices({
    super.key,
    required this.methods,
    required this.selectedId,
    required this.revealBankLast4,
    required this.onSelect,
  });

  final List<ChargeMethod> methods;
  final String? selectedId;
  final bool revealBankLast4;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    if (methods.isEmpty) {
      return Text(
        noPaymentMethodLine,
        key: const Key("charge-method-empty"),
        style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w700),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final method in methods)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TapHighlight(
              key: Key("charge-method-${method.id}"),
              selected: method.id == selectedId,
              onTap: () => onSelect(method.id),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: method.id == selectedId ? AppColors.gold : AppColors.card,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: method.id == selectedId ? AppColors.gold : AppColors.line),
                ),
                child: Text(
                  method.label(revealBankLast4: revealBankLast4),
                  style: TextStyle(
                    color: method.id == selectedId ? AppColors.onGold : AppColors.txt,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The line the owner reads after confirming a charge.
class ChargeStatusLine extends StatelessWidget {
  const ChargeStatusLine({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Text(message, style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w700));
  }
}
