import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/utils/late_fee_notice.dart";

void main() {
  test("the attendance notice uses the amount the server took", () {
    expect(attendanceFeeCents(null), 0);
    expect(attendanceFeeCents({"charged": true, "feeCents": 2500, "kind": "noshow"}), 2500);
    expect(attendanceFeeCents({"charged": true, "feeCents": 1500, "kind": "late"}), 1500);
    // A client short-notice cancel can still come back as the close amount.
    // A new coach or owner Late Cancel is quoted as the late fee instead.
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
    // The notice prints the amount the server quoted. A new coach or owner
    // Late Cancel is the late fee whenever it is marked. A quote saved
    // earlier can still be a different amount, and this text shows that.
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

  test("a coach Late Cancel is the late fee, and a client cancel keeps its windows", () {
    final sql = File("supabase/migrations/20261215010000_staff_late_cancel_is_late_fee.sql").readAsStringSync();
    final quote = sql.split("create or replace function public.attendance_fee_quote(").last;
    expect(quote.contains("session_fee_clock"), isFalse);
    expect(quote.contains("'kind', 'late'"), isTrue);
    expect(quote.contains("'kind', 'noshow'"), isTrue);
    expect(sql.contains("revoke all on function public.attendance_fee_quote"), isTrue);
    expect(sql.contains("create or replace function public.cancel_fee_for"), isFalse);
    expect(sql.contains("create or replace function public.session_fee_clock"), isFalse);

    final settings = File("lib/features/trainer/settings/customize_platform_screen.dart").readAsStringSync();
    expect(settings, contains("The owner charges this whenever they mark Late Cancel"));
    expect(settings, contains("A coach cannot mark Late Cancel inside this window before the session starts"));
    expect(settings, contains("A client cancelling their own session inside this many hours pays the fee below"));
  });
}
