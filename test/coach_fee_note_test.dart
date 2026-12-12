import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/coach_fee_note.dart";

void main() {
  test("coach copy uses the first name and never an email or a number", () {
    expect(coachFeeFirstName("Alex Morgan"), "Alex");
    expect(coachFeeFirstName("sam@example.com"), "This client");
    expect(coachFeeFirstName("555-0100"), "This client");
    expect(coachFeeFirstName("  "), "This client");

    final added = coachFacingFeeNote(
      clientName: "Alex Morgan",
      status: "no-show",
      fee: {"feeCents": 2500, "kind": "noshow", "charged": false},
    );
    expect(added, "A \$25.00 no-show fee was added for Alex.");
    expect(added, isNot(contains("Morgan")));
    expect(added, isNot(contains("@")));

    expect(
      coachFacingFeeNote(
        clientName: "Alex Morgan",
        status: "late-cancel",
        fee: {"feeCents": 1500, "kind": "late"},
      ),
      "A \$15.00 late cancellation fee was added for Alex. The session is back on their plan.",
    );
    expect(
      coachFacingFeeNote(
        clientName: "Alex Morgan",
        status: "late-cancel",
        fee: {"feeCents": 2500, "kind": "close", "processing": true, "charged": true},
      ),
      contains("short-notice fee is processing from the bank"),
    );
    expect(
      coachFacingFeeNote(
        clientName: "Alex Morgan",
        status: "no-show",
        fee: {"feeCents": 2500, "kind": "noshow", "balanceRecorded": true, "charged": false},
      ),
      "A \$25.00 no-show fee was added to the balance for Alex because the charge didn't go through.",
    );
    expect(
      coachFacingFeeNote(
        clientName: "Alex Morgan",
        status: "early-cancel",
        fee: {"feeCents": 0, "kind": "free"},
      ),
      "No fee for Alex. The session is back on their plan.",
    );
    expect(
      coachFacingFeeNote(
        clientName: "Alex Morgan",
        status: "checked-in",
        fee: {"waived": true, "reason": "waived", "feeCents": 0},
      ),
      "Alex checked in. The pending fee was waived.",
    );
    expect(
      coachFacingFeeNote(
        clientName: "Alex Morgan",
        status: "no-show",
        fee: {"failed": true},
      ),
      "The fee for Alex didn't go through.",
    );
    expect(
      coachFacingFeeNote(
        clientName: "Alex Morgan",
        status: "no-show",
        fee: {"coachNote": "A \$25.00 no-show fee was added for Alex.", "failed": true},
      ),
      "A \$25.00 no-show fee was added for Alex.",
    );
    expect(
      coachFacingFeeNote(
        clientName: "Alex Morgan",
        status: "no-show",
        fee: {"coachNote": "Email alex@example.com was charged"},
      ),
      isNot(contains("@")),
    );
    expect(coachFacingFeeNote(clientName: "Alex Morgan", status: "no-show", fee: null), isNull);
  });

  testWidgets("the note sits on the black surface with a gold edge", (tester) async {
    const sentence = "A \$25.00 no-show fee was added for Alex.";
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: CoachFeeNoteBanner(text: sentence))));
    expect(find.text(sentence), findsOneWidget);
    final box = tester.widget<Container>(find.byKey(const Key("coach-fee-note")));
    final decoration = box.decoration! as BoxDecoration;
    expect(decoration.color, AppColors.bg);
    final border = decoration.border! as Border;
    expect(border.top.color, AppColors.gold);
    final text = tester.widget<Text>(find.text(sentence));
    expect(text.style?.color, AppColors.txt);
  });
}
