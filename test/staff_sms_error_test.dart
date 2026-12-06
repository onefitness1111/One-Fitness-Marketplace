import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:onefitness/features/trainer/chat/team_chat_screen.dart";

void main() {
  test("the SMS chip shows the reason after the in-app message is saved", () {
    final src = File(
      "lib/features/trainer/chat/team_chat_screen.dart",
    ).readAsStringSync();
    final saved = src.indexOf("sendStaffMessage(");
    final sms = src.indexOf("SupabaseService.sendSms(");
    final shown = src.indexOf("staffTextSendError(e)", sms);
    expect(saved, greaterThan(0));
    expect(sms, greaterThan(saved));
    expect(shown, greaterThan(sms));
  });

  test(
    "a failed staff text names the reason and keeps the in-app message's wording",
    () {
      expect(
        staffTextSendError(
          Exception(
            "That phone number can't receive texts. Check that it's a real mobile number.",
          ),
        ),
        "Text didn't send: That phone number can't receive texts. Check that it's a real mobile number.",
      );
    },
  );

  test("a blank failure still says the text didn't send", () {
    expect(staffTextSendError(Exception("  ")), "Text didn't send.");
  });
}
