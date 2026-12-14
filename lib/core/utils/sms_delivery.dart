import "../../data/models/comm_message.dart";
import "chat_channels.dart";
import "sms_outcome.dart";

/// One chat_auto_reply_sms row the sender is allowed to see: why a text
/// was skipped, and how far the carrier got if it went out.
class ChatSmsRow {
  const ChatSmsRow({this.outcome, this.smsStatus});

  final String? outcome;
  final String? smsStatus;
}

/// Words under the coach's latest outgoing text. Null for a status this
/// screen does not show, including a read receipt.
String? smsDeliveryLabel(String? status) {
  switch ((status ?? "").trim().toLowerCase()) {
    case "accepted":
    case "queued":
    case "sending":
    case "sent":
      return "Sent";
    case "delivered":
      return "Delivered by text";
    case "undelivered":
    case "failed":
    case "canceled":
    case "cancelled":
      return "Not delivered";
    default:
      return null;
  }
}

/// The coach's latest 1:1 message that has already been saved. Group copies
/// and a bubble still marked sending are skipped, so the delivery line sits
/// under the latest real outgoing message only.
String? latestOneToOneOutgoingId(List<CommMessage> thread, {Set<String> pendingIds = const {}}) {
  String? id;
  for (final message in thread) {
    if (message.who != "trainer") continue;
    if (pendingIds.contains(message.id)) continue;
    if ((message.groupName ?? "").trim().isNotEmpty) continue;
    id = message.id;
  }
  return id;
}

/// The line under a coach bubble. A "Not texted" note is unchanged and
/// wins. Delivery words show only on the latest 1:1 message that was
/// actually chosen to go out as a text.
String? coachSmsFootnote({
  required CommMessage message,
  required String? latestOutgoingId,
  String? outcome,
  String? smsStatus,
}) {
  if (message.who != "trainer") return null;
  final skipped = smsOutcomeNotice(outcome);
  if (skipped != null) return skipped;
  if ((message.groupName ?? "").trim().isNotEmpty) return null;
  if (message.id != latestOutgoingId) return null;
  if (message.channel == null || !decodeChannels(message.channel!).contains(ChatChannel.sms)) return null;
  return smsDeliveryLabel(smsStatus);
}
