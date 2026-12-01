import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/utils/late_fee_notice.dart";

void main() {
  test("the attendance notice uses the amount the server took", () {
    expect(attendanceFeeCents(null), 0);
    expect(attendanceFeeCents({"charged": true, "feeCents": 2500, "kind": "noshow"}), 2500);
    expect(attendanceFeeCents({"charged": true, "feeCents": 1500, "kind": "late"}), 1500);
    // Coach late-cancel before the start can be the short-notice fee or free.
    expect(attendanceFeeCents({"charged": true, "feeCents": 2500, "kind": "close"}), 2500);
    expect(attendanceFeeCents({"charged": false, "feeCents": 0, "kind": "free"}), 0);
    // After 48 hours, frozen, or the exempt client: no amount.
    expect(attendanceFeeCents({"charged": false, "feeCents": 0, "kind": "past", "skipped": true, "reason": "after-48h"}), 0);
    expect(attendanceFeeCents({"charged": false, "feeCents": 0, "kind": "skipped", "skipped": true, "reason": "exempt"}), 0);
    expect(attendanceFeeCents({"charged": false, "feeCents": 2500, "skipped": true}), 0);
  });

  test("a no-show with no fee never says a fee was charged", () {
    final notice = attendanceMarkedNotice(coachName: "Coach Chris", status: "no-show", cents: 0);
    expect(notice, isNot(contains("\$")));
    expect(notice, contains("used"));
    expect(
      attendanceMarkedNotice(coachName: "Coach Chris", status: "no-show", cents: 2500),
      contains("\$25.00"),
    );
    // The notice uses the server amount. A coach late-cancel is not always $15:
    // 12+ hours ahead is free, 4–12 hours is $15, under 4 hours is $25.
    expect(
      attendanceMarkedNotice(coachName: "Coach Chris", status: "late-cancel", cents: 0),
      allOf(isNot(contains("\$")), contains("back on your plan")),
    );
    expect(
      attendanceMarkedNotice(coachName: "Coach Chris", status: "late-cancel", cents: 1500),
      allOf(contains("\$15.00"), contains("back on your plan")),
    );
    expect(
      attendanceMarkedNotice(coachName: "Coach Chris", status: "late-cancel", cents: 2500),
      allOf(contains("\$25.00"), contains("back on your plan")),
    );
  });

  test("the coach dashboard no longer marks unmarked past sessions no-show", () {
    final home = File("lib/features/trainer/dashboard/trainer_home_screen.dart").readAsStringSync();
    final service = File("lib/core/supabase/supabase_service.dart").readAsStringSync();
    expect(home.contains("_sweepStaleAttendance"), isFalse);
    expect(home.contains("markBookingsNoShow"), isFalse);
    expect(service.contains("markBookingsNoShow"), isFalse);
  });

  test("coach notices don't work out the fee on the phone", () {
    for (final path in [
      "lib/features/trainer/dashboard/trainer_home_screen.dart",
      "lib/features/trainer/schedule/session_detail_sheet.dart",
    ]) {
      final src = File(path).readAsStringSync();
      expect(src.contains("attendanceFeeCents(fee)"), isTrue, reason: path);
      expect(src.contains("cancelFeeCentsFor("), isFalse, reason: path);
    }
  });
}
