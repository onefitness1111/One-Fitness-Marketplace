import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/booking_utils.dart";
import "package:onefitness/core/utils/coach_fee_note.dart";
import "package:onefitness/data/models/booking.dart";
import "package:onefitness/features/trainer/attendance_button_row.dart";

void main() {
  final start = DateTime(2026, 6, 15, 17);

  Booking bookingAt(DateTime when) => Booking(
    id: "b1",
    clientId: "c1",
    trainerId: "t1",
    date: "2026-06-15",
    slot: 17 * 60,
    sessionType: "semi-private",
    discipline: "personal-training",
  );

  test("owner can mark Late Cancel inside 4 hours; a coach cannot", () {
    final inside = start.subtract(const Duration(hours: 3));
    expect(bookingAt(inside).date, "2026-06-15");
    expect(
      coachLateCancelLocked(isOwner: true, booking: bookingAt(inside), now: inside, closeHours: 4),
      isFalse,
    );
    expect(
      coachLateCancelLocked(isOwner: false, booking: bookingAt(inside), now: inside, closeHours: 4),
      isTrue,
    );
    expect(
      coachLateCancelLockedMessage(closeHours: 4),
      "Late Cancel isn't available within 4 hours of the session. Ask the owner.",
    );
    expect(coachLateCancelLockedMessage(closeHours: 4), isNot(contains("AI")));
    expect(coachLateCancelLockedMessage(closeHours: 4).toLowerCase(), isNot(contains("automatic")));
    expect(coachLateCancelLockedMessage(closeHours: 4).toLowerCase(), isNot(contains("generated")));
  });

  test("a coach can mark Late Cancel more than 4 hours ahead, not after the start", () {
    final ahead = start.subtract(const Duration(hours: 5));
    final after = start.add(const Duration(hours: 1));
    expect(
      coachLateCancelLocked(isOwner: false, booking: bookingAt(ahead), now: ahead, closeHours: 4),
      isFalse,
    );
    expect(
      coachLockedAttendanceKeys(isOwner: false, booking: bookingAt(after), now: after),
      {"early-cancel", "late-cancel"},
    );
    expect(
      coachLockedAttendanceKeys(isOwner: true, booking: bookingAt(after), now: after),
      isEmpty,
    );
    final edge = start.subtract(const Duration(hours: 4));
    expect(
      coachLateCancelLocked(isOwner: false, booking: bookingAt(edge), now: edge, closeHours: 4),
      isTrue,
    );
  });

  testWidgets("a locked Late Cancel stays gray, ignores a tap, and the note uses gold", (tester) async {
    AppColors.apply(AppPalette.dark);
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              AttendanceButtonRow(
                disabled: const {"late-cancel"},
                onTap: (_) => taps += 1,
              ),
              CoachFeeNoteBanner(text: coachLateCancelLockedMessage(closeHours: 4)),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.text("Late Cancel"));
    await tester.pump();
    expect(taps, 0);

    await tester.tap(find.text("Checked In"));
    await tester.pump();
    expect(taps, 1);

    final box = tester.widget<Container>(find.byKey(AttendanceButtonRow.keyFor("late-cancel")));
    final decoration = box.decoration! as BoxDecoration;
    final border = decoration.border! as Border;
    expect(border.top.color, AppColors.line);
    expect(border.top.color, isNot(AppColors.danger));

    final note = tester.widget<Container>(find.byKey(const Key("coach-fee-note")));
    final noteBorder = (note.decoration! as BoxDecoration).border! as Border;
    expect(noteBorder.top.color, AppColors.gold);
    expect(noteBorder.top.color, isNot(AppColors.danger));
    expect(find.text(coachLateCancelLockedMessage(closeHours: 4)), findsOneWidget);
  });
}
