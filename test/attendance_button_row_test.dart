import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";

import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/date_utils.dart";
import "package:onefitness/core/widgets/app_card.dart";
import "package:onefitness/data/models/booking.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/trainer/attendance_button_row.dart";
import "package:onefitness/features/trainer/dashboard/trainer_home_screen.dart";
import "package:onefitness/features/trainer/schedule/session_detail_sheet.dart";

/// The four attendance buttons on a session card used to wrap. On a 390pt
/// phone, No Show dropped onto a second line. They have to share one row
/// from 360pt up, with the whole label still visible.
void main() {
  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
  });

  for (final width in const [360.0, 390.0]) {
    final points = width.toInt();

    testWidgets(
      "dashboard session card keeps all 4 attendance buttons on one row at ${points}pt",
      (tester) async {
        await _pumpDashboard(tester, width: width);
        _expectOneRow(tester, width);
      },
    );

    testWidgets(
      "session detail keeps all 4 attendance buttons on one row at ${points}pt",
      (tester) async {
        await _pumpSessionDetail(tester, width: width);
        _expectOneRow(tester, width);
      },
    );
  }

  testWidgets(
    "a checked-in session keeps the selected outline on the same row",
    (tester) async {
      await _pumpDashboard(tester, width: 390, attendance: "checked-in");
      _expectOneRow(tester, 390);

      final selected = _decoration(tester, "checked-in");
      final selectedBorder = selected.border! as Border;
      expect(selectedBorder.top.color, AppColors.grn);
      expect(selected.color, AppColors.grn.withValues(alpha: 0.13));

      final idle = _decoration(tester, "no-show");
      final idleBorder = idle.border! as Border;
      expect(idleBorder.top.color, AppColors.line);
      expect(idle.color, Colors.transparent);
    },
  );
}

const _labels = ["Checked In", "Early Cancel", "Late Cancel", "No Show"];
const _keys = ["checked-in", "early-cancel", "late-cancel", "no-show"];

Booking _booking({String? attendance}) => Booking(
  id: "b1",
  clientId: "c1",
  trainerId: "t1",
  date: isoToday(),
  slot: 17 * 60,
  sessionType: "one-on-one",
  discipline: "personal-training",
  attendanceStatus: attendance,
);

ProviderContainer _seed({String? attendance}) {
  final container = ProviderContainer();
  container.read(trainerAuthProvider.notifier).signIn("t1");
  container.read(trainersProvider.notifier).setAll(const [
    Trainer(id: "t1", name: "Chris Hale", coachName: "Coach Chris"),
  ]);
  container.read(trainerRosterProvider.notifier).setAll(const [
    ClientInfo(id: "c1", name: "Jessica Sanmarti"),
  ]);
  container.read(trainerClientRecordsProvider.notifier).setAll(const {});
  container.read(allBookingsProvider.notifier).setAll([
    _booking(attendance: attendance),
  ]);
  return container;
}

Future<void> _setWidth(WidgetTester tester, double width) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 900);
  addTearDown(tester.view.reset);
}

Future<void> _pumpDashboard(
  WidgetTester tester, {
  required double width,
  String? attendance,
}) async {
  final container = _seed(attendance: attendance);
  addTearDown(container.dispose);
  await _setWidth(tester, width);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: TrainerHomeScreen())),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _pumpSessionDetail(
  WidgetTester tester, {
  required double width,
}) async {
  final container = _seed();
  addTearDown(container.dispose);
  await _setWidth(tester, width);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) => Center(
              child: TextButton(
                onPressed: () => showSessionDetailSheet(
                  context,
                  ref,
                  trainerId: "t1",
                  date: isoToday(),
                  slot: 17 * 60,
                  onOpenClient: (_) {},
                ),
                child: const Text("Open session"),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text("Open session"));
  await tester.pumpAndSettle();
}

void _expectOneRow(WidgetTester tester, double width) {
  final errors = <Object>[];
  while (true) {
    final error = tester.takeException();
    if (error == null) break;
    final details = error is FlutterError
        ? error.diagnostics.map((node) => node.toString()).join("\n")
        : error.toString();
    // The button row is the piece under test. Other dashboard rows can
    // overflow in this test font, which draws every glyph a full em wide.
    if (details.contains("attendance_button_row.dart")) errors.add(error);
  }
  expect(errors, isEmpty);

  expect(find.byType(AttendanceButtonRow), findsOneWidget);
  expect(
    find.descendant(
      of: find.byType(AttendanceButtonRow),
      matching: find.byType(Wrap),
    ),
    findsNothing,
  );
  expect(
    find.descendant(
      of: find.byType(AttendanceButtonRow),
      matching: find.byType(Scrollable),
    ),
    findsNothing,
  );

  final card = find.ancestor(
    of: find.byType(AttendanceButtonRow),
    matching: find.byType(AppCard),
  );
  expect(card, findsOneWidget);
  final cardRect = tester.getRect(card);
  expect(cardRect.left, greaterThanOrEqualTo(-0.5));
  expect(cardRect.right, lessThanOrEqualTo(width + 0.5));

  final rects = [
    for (final key in _keys)
      tester.getRect(find.byKey(AttendanceButtonRow.keyFor(key))),
  ];
  expect(rects, hasLength(4));
  for (var i = 0; i < rects.length; i++) {
    final rect = rects[i];
    expect(
      rect.top,
      closeTo(rects.first.top, 0.5),
      reason: "${_labels[i]} left the row",
    );
    expect(rect.height, greaterThanOrEqualTo(AttendanceButtonRow.height));
    expect(rect.width, closeTo(rects.first.width, 0.5));
    expect(rect.left, greaterThanOrEqualTo(cardRect.left - 0.5));
    expect(rect.right, lessThanOrEqualTo(cardRect.right + 0.5));
    if (i > 0) {
      expect(rect.left, greaterThan(rects[i - 1].right - 0.1));
    }

    final label = find.descendant(
      of: find.byKey(AttendanceButtonRow.keyFor(_keys[i])),
      matching: find.text(_labels[i]),
    );
    expect(label, findsOneWidget);
    final text = tester.widget<Text>(label);
    expect(text.maxLines, 1);
    expect(text.softWrap, isFalse);
    expect(text.overflow, isNot(TextOverflow.ellipsis));
    expect(text.overflow, isNot(TextOverflow.clip));
    expect(text.overflow, isNot(TextOverflow.fade));

    final painted = tester.getRect(label);
    expect(painted.width, greaterThan(0));
    expect(painted.left, greaterThanOrEqualTo(rect.left - 0.5));
    expect(painted.right, lessThanOrEqualTo(rect.right + 0.5));
    expect(painted.top, greaterThanOrEqualTo(rect.top - 0.5));
    expect(painted.bottom, lessThanOrEqualTo(rect.bottom + 0.5));
    expect(painted.center.dy, closeTo(rect.center.dy, 1));
  }
}

BoxDecoration _decoration(WidgetTester tester, String status) {
  final box = tester.widget<Container>(
    find.byKey(AttendanceButtonRow.keyFor(status)),
  );
  return box.decoration! as BoxDecoration;
}
