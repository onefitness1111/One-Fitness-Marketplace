import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/utils/sms_delivery.dart";
import "package:onefitness/core/utils/sms_outcome.dart";
import "package:onefitness/data/models/comm_message.dart";

void main() {
  test("sent, pending and not-chosen show nothing", () {
    expect(smsOutcomeNotice(null), isNull);
    expect(smsOutcomeNotice("pending"), isNull);
    expect(smsOutcomeNotice("sent 1"), isNull);
    expect(smsOutcomeNotice("skipped: sms not chosen"), isNull);
  });

  test("each skip reason reads plainly", () {
    expect(smsOutcomeNotice("skipped: replied STOP"), "Not texted: they replied STOP");
    expect(smsOutcomeNotice("skipped: no mobile number"), "Not texted: no mobile number on file");
    expect(smsOutcomeNotice("skipped: texting is off for this coach"), "Not texted: texting is off for your account");
    expect(smsOutcomeNotice("held: invites off"), contains("haven't agreed"));
    expect(smsOutcomeNotice("skipped: something new"), "Not texted: something new");
  });

  test("delivery labels are Sent, Delivered by text, or Not delivered", () {
    expect(smsDeliveryLabel("queued"), "Sent");
    expect(smsDeliveryLabel("accepted"), "Sent");
    expect(smsDeliveryLabel("sending"), "Sent");
    expect(smsDeliveryLabel("sent"), "Sent");
    expect(smsDeliveryLabel("delivered"), "Delivered by text");
    expect(smsDeliveryLabel("failed"), "Not delivered");
    expect(smsDeliveryLabel("undelivered"), "Not delivered");
    expect(smsDeliveryLabel("canceled"), "Not delivered");
    expect(smsDeliveryLabel("READ"), isNull);
    expect(smsDeliveryLabel(null), isNull);
    expect(smsDeliveryLabel(""), isNull);
  });

  test("only the latest 1:1 outgoing text shows delivery, and a skip note wins", () {
    final older = _msg("older", "trainer", "First text");
    final latest = _msg("latest", "trainer", "Second text");
    final client = _msg("client-1", "client", "Ok");
    final group = _msg("group-1", "trainer", "Everyone", groupName: "Morning");
    final thread = [older, client, group, latest];
    expect(latestOneToOneOutgoingId(thread), "latest");

    expect(
      coachSmsFootnote(message: older, latestOutgoingId: "latest", outcome: "sent 1", smsStatus: "delivered"),
      isNull,
    );
    expect(
      coachSmsFootnote(message: latest, latestOutgoingId: "latest", outcome: "sent 1", smsStatus: "delivered"),
      "Delivered by text",
    );
    expect(
      coachSmsFootnote(message: latest, latestOutgoingId: "latest", outcome: "sent 1", smsStatus: "failed"),
      "Not delivered",
    );
    expect(
      coachSmsFootnote(message: latest, latestOutgoingId: "latest", outcome: "skipped: replied STOP", smsStatus: "delivered"),
      "Not texted: they replied STOP",
    );
    expect(
      coachSmsFootnote(message: client, latestOutgoingId: "latest", outcome: "sent 1", smsStatus: "delivered"),
      isNull,
    );
    expect(
      coachSmsFootnote(message: group, latestOutgoingId: "latest", outcome: "sent 1", smsStatus: "delivered"),
      isNull,
    );
    expect(
      coachSmsFootnote(
        message: _msg("app", "trainer", "In the app", channel: "inapp"),
        latestOutgoingId: "app",
        outcome: "skipped: sms not chosen",
        smsStatus: "delivered",
      ),
      isNull,
    );
  });

  test("clients, squad chat, and staff chat do not grow a delivery line", () {
    for (final path in [
      "lib/features/client/chat/chat_screen.dart",
      "lib/features/client/squad/squad_chat_tab.dart",
      "lib/features/trainer/chat/team_chat_screen.dart",
    ]) {
      final src = File(path).readAsStringSync();
      expect(src.contains("Delivered by text"), isFalse, reason: path);
      expect(src.contains("smsDeliveryLabel"), isFalse, reason: path);
      expect(src.contains("coachSmsFootnote"), isFalse, reason: path);
    }
  });
}

CommMessage _msg(String id, String who, String text, {String? groupName, String channel = "inapp,sms"}) {
  return CommMessage(
    id: id,
    who: who,
    text: text,
    at: "3:04 PM",
    channel: channel,
    createdAt: DateTime(2026, 12, 14, 15, 4),
    groupName: groupName,
  );
}
