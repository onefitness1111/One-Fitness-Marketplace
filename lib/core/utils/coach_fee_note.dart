import "package:flutter/material.dart";

import "../theme/app_colors.dart";
import "notification_triggers.dart";

/// First name for a coach-facing fee sentence. A blank, an email, or a
/// string of digits becomes "This client".
String coachFeeFirstName(String name) {
  final first = firstNameFrom(name);
  if (first.isEmpty || first.contains("@") || RegExp(r"\d").hasMatch(first)) {
    return "This client";
  }
  return first;
}

/// What the coach sees after a fee is added, skipped, waived, or fails.
/// Uses [clientName]'s first word only. Ignores a server sentence that
/// contains an email address.
String? coachFacingFeeNote({
  required String clientName,
  required String? status,
  Map<String, dynamic>? fee,
}) {
  if (fee == null) return null;
  final server = fee["coachNote"]?.toString().trim() ?? "";
  if (server.isNotEmpty && !server.contains("@")) return server;
  final failed = fee["failed"] == true || fee["error"] != null;
  final mark = status ?? "";
  final cares = failed ||
      mark == "no-show" ||
      mark == "late-cancel" ||
      mark == "early-cancel" ||
      mark == "checked-in" ||
      mark == "attended";
  if (!cares) return null;
  return coachFeeNote(clientName: clientName, status: mark, fee: fee, failed: failed);
}

/// Local sentence when the server did not send one.
String coachFeeNote({
  required String clientName,
  required String status,
  Map<String, dynamic>? fee,
  bool failed = false,
}) {
  final who = coachFeeFirstName(clientName);
  if (failed || fee == null) {
    return "The fee for $who didn't go through.";
  }
  final reason = fee["reason"]?.toString() ?? "";
  final kind = fee["kind"]?.toString() ?? "";
  final cents = (fee["feeCents"] as num?)?.toInt() ?? (fee["cents"] as num?)?.toInt() ?? 0;
  final amount = "\$${(cents / 100).toStringAsFixed(2)}";
  if (fee["waived"] == true || reason == "waived") {
    if (status == "early-cancel") {
      return "No fee for $who. The session is back on their plan.";
    }
    return "$who checked in. The pending fee was waived.";
  }
  if (status == "early-cancel" || kind == "free") {
    return "No fee for $who. The session is back on their plan.";
  }
  if (cents <= 0 || fee["skipped"] == true) {
    if (reason == "before-fee-effective") {
      return "No fee for $who. This mark is before fees go live.";
    }
    if (reason == "after-48h") {
      return "No fee for $who. The 48-hour window has passed.";
    }
    return "No fee for $who.";
  }
  final processing = fee["processing"] == true || fee["disposition"] == "processing";
  final onBalance = fee["balanceRecorded"] == true || fee["disposition"] == "balance";
  final charged = fee["charged"] == true && !processing;
  final name = switch (kind) {
    "noshow" => "no-show fee",
    "close" => "short-notice fee",
    "late" => "late cancellation fee",
    _ => status == "no-show" ? "no-show fee" : "late cancellation fee",
  };
  final back = (status == "no-show" || kind == "noshow") ? "" : " The session is back on their plan.";
  if (processing) {
    return "A $amount $name is processing from the bank for $who.$back";
  }
  if (onBalance) {
    return "A $amount $name was added to the balance for $who because the charge didn't go through.$back";
  }
  if (charged) {
    return "A $amount $name was charged for $who.$back";
  }
  if (status == "no-show" || kind == "noshow") {
    return "A $amount no-show fee was added for $who.";
  }
  return "A $amount $name was added for $who.$back";
}

/// Short note under an attendance mark. Black, gray, and white, with the
/// gold accent as the edge.
class CoachFeeNoteBanner extends StatelessWidget {
  const CoachFeeNoteBanner({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key("coach-fee-note"),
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
