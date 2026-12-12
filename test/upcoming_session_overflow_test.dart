import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "package:shared_preferences/shared_preferences.dart";

import "package:onefitness/core/session/login_prompts.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/booking_utils.dart";
import "package:onefitness/core/utils/date_utils.dart";
import "package:onefitness/core/utils/session_places.dart";
import "package:onefitness/data/mock/mock_data.dart";
import "package:onefitness/data/models/booking.dart";
import "package:onefitness/data/models/client_plan.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/platform_settings_provider.dart";
import "package:onefitness/features/client/booking/booking_screen.dart";
import "package:onefitness/features/client/booking/date_strip.dart";
import "package:onefitness/features/client/booking/upcoming_session_card.dart";

/// An opened upcoming-session card used to paint outside its grid cell.
///
/// The upcoming grid was 4 columns with a fixed 108px row. That fits a
/// collapsed card (date, time, coach, stacked actions) and nothing more.
/// Tapping the soonest card — inside the fee window, so it also shows the
/// discipline, the fee note, and Late Cancel — overflowed the cell and
/// covered "View all", the session-type row, and the calendar.
void main() {
  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
    LoginPrompts.reset();
  });

  tearDown(LoginPrompts.reset);

  testWidgets("an opened fee-window card no longer covers the booking screen", (
    tester,
  ) async {
    await _pumpBooking(tester, blockRescheduleInWindow: false);

    expect(
      _errors(tester),
      isEmpty,
      reason: "the collapsed booking screen overflowed",
    );
    expect(find.text("YOUR UPCOMING SESSIONS"), findsOneWidget);
    expect(find.text("View all 5 upcoming sessions"), findsOneWidget);
    expect(
      find.text("Change type"),
      findsOneWidget,
      reason: "screen shows ${_visibleText()}",
    );
    expect(find.text("Change discipline"), findsOneWidget);
    expect(find.text("Semi-Private Coaching"), findsOneWidget);
    expect(find.text("Personal Training"), findsOneWidget);

    // Still four across, still the same height until one is opened.
    final collapsedTops = [for (var i = 0; i < 4; i++) _cardRect(i).top];
    for (final top in collapsedTops) {
      expect((top - collapsedTops.first).abs(), lessThan(1));
    }
    final collapsedWidth = _cardRect(0).width;
    for (var i = 1; i < 4; i++) {
      expect(_cardRect(i).width, closeTo(collapsedWidth, 1));
      expect(_cardRect(i).left - _cardRect(i - 1).right, closeTo(6, 1));
    }
    final collapsedHeight = _cardRect(0).height;
    for (var i = 1; i < 4; i++) {
      expect(_cardRect(i).height, closeTo(collapsedHeight, 2));
    }
    _expectAbove(
      _cardRect(0),
      _rectOf("View all 5 upcoming sessions"),
      "collapsed card over View all",
    );

    await tester.tap(find.text("Coach Will"));
    await tester.pumpAndSettle();

    expect(_errors(tester), isEmpty, reason: "opening the card overflowed");
    expect(find.text("Boxing"), findsOneWidget);
    expect(find.textContaining("Within 4 hrs"), findsOneWidget);
    expect(find.textContaining("\$25 fee if you cancel"), findsOneWidget);
    expect(find.textContaining("The session comes back."), findsOneWidget);
    expect(find.textContaining("Rescheduling is blocked"), findsNothing);
    expect(find.text("Late Cancel"), findsOneWidget);
    expect(find.text("Reschedule"), findsNWidgets(4));
    expect(find.text("Cancel"), findsNWidgets(3));
    expect(_borderColor(tester, 0), const Color(0xFFA8632F));
    expect(_borderColor(tester, 1), isNot(const Color(0xFFA8632F)));

    final opened = _cardRect(0);
    expect(
      opened.height,
      greaterThan(collapsedHeight + 40),
      reason:
          "the opened card must grow instead of painting outside a 108px cell",
    );
    // The other three stay compact tiles. A taller fixed row would stretch
    // them into empty boxes under the coach name.
    expect(_cardRect(1).height, closeTo(collapsedHeight, 2));
    expect((_cardRect(1).top - opened.top).abs(), lessThan(1));
    expect(opened.width, closeTo(collapsedWidth, 1));

    final note = _rectOf(find.textContaining("Within 4 hrs"));
    final lateCancel = _rectOf("Late Cancel");
    final reschedule = _rectOf(_inCard(0, "Reschedule"));
    for (final piece in [note, lateCancel, reschedule]) {
      expect(piece.left, greaterThanOrEqualTo(opened.left - 0.5));
      expect(piece.right, lessThanOrEqualTo(opened.right + 0.5));
      expect(piece.top, greaterThanOrEqualTo(opened.top - 0.5));
      expect(piece.bottom, lessThanOrEqualTo(opened.bottom + 0.5));
    }

    final viewAll = _rectOf("View all 5 upcoming sessions");
    _expectAbove(opened, viewAll, "opened card over View all");
    _expectAbove(viewAll, _typeRowTop(), "View all over the session type row");
    _expectAbove(
      _typeRowBottom(),
      tester.getRect(find.byType(DateStrip)),
      "session type row over the calendar",
    );

    // What used to be covered has to take a tap, not just sit underneath.
    await tester.tap(find.text("View all 5 upcoming sessions"));
    await tester.pumpAndSettle();
    expect(_errors(tester), isEmpty);
    expect(find.text("Show fewer"), findsOneWidget);
    expect(find.byType(UpcomingSessionCard), findsNWidgets(5));
    expect(_cardRect(4).top, greaterThanOrEqualTo(_cardRect(0).bottom - 0.5));
    _expectAbove(
      _cardRect(0),
      _rectOf("Show fewer"),
      "opened card over Show fewer",
    );

    final laterDay = await _tapLaterDay(tester);
    expect(_errors(tester), isEmpty);
    expect(find.text(dayLabel(laterDay)), findsOneWidget);
    expect(find.text("Today"), findsNothing);
    expect(find.textContaining("Within 4 hrs"), findsOneWidget);

    await tester.tap(find.text("Coach Will"));
    await tester.pumpAndSettle();
    expect(_errors(tester), isEmpty);
    expect(find.textContaining("Within 4 hrs"), findsNothing);
    expect(find.text("Boxing"), findsNothing);
    expect(find.text("Late Cancel"), findsOneWidget);
    expect(_cardRect(0).height, closeTo(collapsedHeight, 2));
    expect(_borderColor(tester, 0), const Color(0xFFA8632F));
    _expectAbove(
      _cardRect(0),
      _rectOf("Show fewer"),
      "closed card over Show fewer",
    );

    await tester.tap(find.text("Coach Will"));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text("Change type"));
    await tester.tap(find.text("Change type"));
    await tester.pumpAndSettle();
    expect(_errors(tester), isEmpty);
    // SectionLabel uppercases the heading.
    expect(find.textContaining("WHAT KIND OF SESSION?"), findsOneWidget);
  });

  testWidgets(
    "opening a card still shows Late Cancel when reschedule is blocked",
    (tester) async {
      await _pumpBooking(tester, blockRescheduleInWindow: true);

      await tester.tap(find.text("Coach Will"));
      await tester.pumpAndSettle();

      expect(_errors(tester), isEmpty, reason: "opening the card overflowed");
      expect(find.text("Late Cancel"), findsOneWidget);
      expect(find.text("Reschedule"), findsNWidgets(3));
      expect(
        find.textContaining("Rescheduling is blocked this close."),
        findsOneWidget,
      );
      expect(find.textContaining("\$25 fee if you cancel"), findsOneWidget);
      expect(_borderColor(tester, 0), const Color(0xFFA8632F));
      expect(_cardRect(0).height, greaterThan(_cardRect(1).height + 40));
      _expectAbove(
        _cardRect(0),
        _rectOf("View all 5 upcoming sessions"),
        "opened card over View all",
      );

      final note = _rectOf(find.textContaining("Rescheduling is blocked"));
      expect(note.bottom, lessThanOrEqualTo(_cardRect(0).bottom + 0.5));
      expect(note.right, lessThanOrEqualTo(_cardRect(0).right + 0.5));

      await tester.tap(find.text("Late Cancel"));
      await tester.pumpAndSettle();
      expect(find.text("CANCEL SESSION"), findsOneWidget);
      expect(find.text("Short-notice cancellation"), findsOneWidget);
      expect(find.textContaining("\$25.00"), findsOneWidget);
      // The confirmation row can overflow sideways on a 390-wide test
      // surface. That screen is not this bug; a vertical overflow is.
      final afterCancel = _errors(tester);
      expect(
        afterCancel.where(
          (error) => error.toString().contains("on the bottom"),
        ),
        isEmpty,
        reason: "opening the card overflowed: $afterCancel",
      );
    },
  );
}

/// Phone width, tall enough that the booking page lays out without scrolling.
const _phone = Size(390, 2400);

Future<void> _pumpBooking(
  WidgetTester tester, {
  required bool blockRescheduleInWindow,
}) async {
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final start = DateTime.now().add(const Duration(minutes: 90));
  final bookings = <Booking>[
    Booking(
      id: "soon",
      clientId: MockData.clientInfo.id,
      trainerId: "will",
      date: isoDate(start),
      slot: start.hour * 60 + start.minute,
      sessionType: "semi-private",
      discipline: "boxing",
    ),
    for (var i = 0; i < 4; i++)
      Booking(
        id: "later-$i",
        clientId: MockData.clientInfo.id,
        trainerId: "chris",
        date: addDaysIso(isoToday(), 2 + i),
        slot: 17 * 60,
        sessionType: "semi-private",
        discipline: "personal-training",
      ),
  ];

  final container = ProviderContainer(
    overrides: [
      // Distances ask the device for a location. This test is about layout.
      placeDistancesProvider.overrideWith((ref) => const {}),
    ],
  );
  addTearDown(container.dispose);
  container.read(clientBookingsProvider.notifier).setAll(bookings);
  // The screenshot's type row has "Change type", which only shows when the
  // client can book more than one session type. The demo membership is
  // semi-private only, so hold the one-on-one package as well.
  container
      .read(clientInfoProvider.notifier)
      .update(
        (client) => client.copyWith(
          plans: [
            ...client.plans,
            const ClientPlanEnrollment(
              planId: "oneonone-package",
              status: "active",
              startDate: "2026-06-01",
            ),
          ],
        ),
      );
  container.read(trainersProvider.notifier).setAll([
    ...MockData.trainers,
    const Trainer(id: "will", name: "Will", coachName: "Coach Will"),
    const Trainer(id: "chris", name: "Chris", coachName: "Coach Chris"),
  ]);
  container
      .read(platformSettingsProvider.notifier)
      .update(
        (s) => s.copyWith(
          blockRescheduleInWindow: blockRescheduleInWindow,
          noShowCancelHours: 4,
          noShowFeeCents: 2500,
          lateCancellationHours: 12,
          lateCancellationFeeCents: 1500,
          offeredSessionTypes: const ["semi-private", "one-on-one"],
          offeredDisciplines: const ["personal-training", "boxing"],
        ),
      );

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: BookingScreen(onGoMemberships: () {}, onGoSignatures: () {}),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _inCard(int index, String text) => find.descendant(
  of: find.byType(UpcomingSessionCard).at(index),
  matching: find.text(text),
);

Rect _cardRect(int index) {
  final element = find.byType(UpcomingSessionCard).evaluate().elementAt(index);
  final box = element.renderObject! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

Rect _rectOf(Object finderOrText) {
  final finder = finderOrText is Finder
      ? finderOrText
      : find.text(finderOrText as String);
  return _testerRect(finder);
}

// Widget tests don't hand the tester to helpers. The rect helpers below
// read the live element tree, which only exists during a test.
Rect _testerRect(Finder finder) {
  final element = finder.evaluate().first;
  final box = element.renderObject! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

Color _borderColor(WidgetTester tester, int index) {
  final container = find.descendant(
    of: find.byType(UpcomingSessionCard).at(index),
    matching: find.byWidgetPredicate((widget) {
      if (widget is! Container) return false;
      final decoration = widget.decoration;
      return decoration is BoxDecoration && decoration.border is Border;
    }),
  );
  final box =
      tester.widget<Container>(container.first).decoration! as BoxDecoration;
  return (box.border! as Border).top.color;
}

Rect _typeRowTop() {
  final tops = [
    _rectOf("Semi-Private Coaching"),
    _rectOf("Personal Training"),
    _rectOf("Change type"),
    _rectOf("Change discipline"),
  ];
  tops.sort((a, b) => a.top.compareTo(b.top));
  return tops.first;
}

Rect _typeRowBottom() {
  final bottoms = [
    _rectOf("Semi-Private Coaching"),
    _rectOf("Personal Training"),
    _rectOf("Change type"),
    _rectOf("Change discipline"),
  ];
  bottoms.sort((a, b) => a.bottom.compareTo(b.bottom));
  return bottoms.last;
}

void _expectAbove(Rect above, Rect below, String what) {
  expect(
    above.bottom,
    lessThanOrEqualTo(below.top + 0.5),
    reason: "$what (bottom ${above.bottom}, next top ${below.top})",
  );
}

List<Object> _errors(WidgetTester tester) {
  final errors = <Object>[];
  Object? next = tester.takeException();
  while (next != null) {
    errors.add(next);
    next = tester.takeException();
  }
  return errors;
}

String _visibleText() => find
    .byType(Text)
    .evaluate()
    .map((element) => (element.widget as Text).data)
    .whereType<String>()
    .join(" | ");

/// Taps the next day on the strip. On Saturday that day is next week, so
/// the strip pages forward first. Returns that day's ISO date.
Future<String> _tapLaterDay(WidgetTester tester) async {
  final today = isoToday();
  final tomorrow = addDaysIso(today, 1);
  if (startOfWeek(tomorrow) != startOfWeek(today)) {
    await tester.tap(
      find.descendant(
        of: find.byType(DateStrip),
        matching: find.byIcon(LucideIcons.chevronRight),
      ),
    );
    await tester.pumpAndSettle();
  }
  final day = "${DateTime.parse(tomorrow).day}";
  await tester.tap(
    find.descendant(of: find.byType(DateStrip), matching: find.text(day)),
  );
  await tester.pumpAndSettle();
  return tomorrow;
}
