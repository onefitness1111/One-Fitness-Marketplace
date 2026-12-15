import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/booking_utils.dart";
import "package:onefitness/core/utils/coach_fee_note.dart";
import "package:onefitness/data/models/booking.dart";
import "package:onefitness/features/trainer/attendance_button_row.dart";

Booking _booking() => const Booking(
  id: "b1",
  clientId: "c1",
  trainerId: "t1",
  date: "2026-06-15",
  slot: 17 * 60,
  sessionType: "semi-private",
  discipline: "personal-training",
);

void main() {
  final start = DateTime(2026, 6, 15, 17);
  final after = start.add(const Duration(minutes: 20));
  final booking = _booking();

  test("after the start a coach keeps check-in and no-show only", () {
    expect(bookingHasStarted(booking, after), isTrue);
    expect(
      coachLockedAttendanceKeys(isOwner: false, booking: booking, now: after),
      {"early-cancel", "late-cancel"},
    );
    expect(
      coachLockedAttendanceKeys(isOwner: true, booking: booking, now: after),
      isEmpty,
    );
    expect(
      coachAfterStartLockedMessage,
      "Only Check-in and No Show are available after the session starts. Ask the owner.",
    );
    expect(coachAfterStartLockedMessage.toLowerCase(), isNot(contains("automatic")));
    expect(coachAfterStartLockedMessage.toLowerCase(), isNot(contains("generated")));
    expect(coachAfterStartLockedMessage, isNot(contains("AI")));
  });

  testWidgets("check-in and no-show still tap after the start, and the note is gold", (tester) async {
    AppColors.apply(AppPalette.dark);
    final taps = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              AttendanceButtonRow(
                disabled: coachLockedAttendanceKeys(isOwner: false, booking: booking, now: after),
                onTap: (opt) => taps.add(opt.key),
              ),
              const CoachFeeNoteBanner(text: coachAfterStartLockedMessage),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.text("Late Cancel"));
    await tester.tap(find.text("Early Cancel"));
    await tester.tap(find.text("Checked In"));
    await tester.tap(find.text("No Show"));
    await tester.pump();
    expect(taps, ["checked-in", "no-show"]);

    final note = tester.widget<Container>(find.byKey(const Key("coach-fee-note")));
    final border = (note.decoration! as BoxDecoration).border! as Border;
    expect(border.top.color, AppColors.gold);
    expect(border.top.color, isNot(AppColors.danger));
  });
}
