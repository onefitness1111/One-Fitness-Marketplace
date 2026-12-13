import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/features/trainer/schedule/balance_booking_warning.dart";

void main() {
  Future<void> open(
    WidgetTester tester, {
    bool bookAnyway = true,
    String? note,
    Future<BookingChargeOutcome> Function()? onCharge,
    bool canCharge = true,
  }) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<bool>(
                context: context,
                builder: (ctx) => StaffBalanceDialog(
                  warning: "This client has an outstanding balance of \$25.00.",
                  bookAnywayEnabled: bookAnyway,
                  blockedNote: note,
                  canCharge: canCharge,
                  onCharge:
                      onCharge ??
                      () async => const BookingChargeOutcome.booked(),
                ),
              ),
              child: const Text("open"),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text("open"));
    await tester.pumpAndSettle();
  }

  testWidgets("the three choices stack in order and the first two match", (
    tester,
  ) async {
    await open(tester);
    final charge = tester.getTopLeft(find.text("Charge balance & book"));
    final anyway = tester.getTopLeft(find.text("Book session anyway"));
    final cancel = tester.getTopLeft(find.text("Cancel"));
    expect(charge.dy, lessThan(anyway.dy));
    expect(anyway.dy, lessThan(cancel.dy));

    final filled = tester.getSize(find.byType(ElevatedButton));
    final outlined = tester.getSize(find.byType(OutlinedButton));
    expect(filled.height, outlined.height);
    expect(filled.width, outlined.width);
    expect(filled.height, 48);

    final style = tester
        .widget<ElevatedButton>(find.byType(ElevatedButton))
        .style!;
    expect(style.backgroundColor?.resolve({}), Colors.white);
    expect(style.foregroundColor?.resolve({}), Colors.black);
    expect(find.textContaining("card or bank on file"), findsOneWidget);
    expect(find.textContaining("AI"), findsNothing);
    expect(find.textContaining("automatic"), findsNothing);
    expect(find.textContaining("generated"), findsNothing);
  });

  testWidgets("cancel closes without booking", (tester) async {
    await open(tester);
    await tester.tap(find.text("Cancel"));
    await tester.pumpAndSettle();
    expect(find.text("Outstanding balance"), findsNothing);
  });

  testWidgets("book anyway is off once the coach has used the grace booking", (
    tester,
  ) async {
    await open(
      tester,
      bookAnyway: false,
      note: "You already added them to one session while this is unpaid.",
    );
    final button = tester.widget<OutlinedButton>(find.byType(OutlinedButton));
    expect(button.onPressed, isNull);
    expect(
      find.text("You already added them to one session while this is unpaid."),
      findsOneWidget,
    );
    expect(find.text("Charge balance & book"), findsOneWidget);
    expect(find.text("Cancel"), findsOneWidget);
  });

  testWidgets("a declined charge stays on the dialog and books nothing", (
    tester,
  ) async {
    await open(
      tester,
      onCharge: () async =>
          const BookingChargeOutcome.blocked(declinedBookingMessage),
    );
    await tester.tap(find.text("Charge balance & book"));
    await tester.pump();
    await tester.pump();
    expect(find.text(declinedBookingMessage), findsOneWidget);
    expect(find.text("No card on file"), findsNothing);
    expect(
      find.text("No card or bank on file. Nothing was booked."),
      findsNothing,
    );
    expect(find.text("Book session anyway"), findsOneWidget);
    final anyway = tester.widget<OutlinedButton>(find.byType(OutlinedButton));
    expect(anyway.onPressed, isNotNull);
    expect(find.text("Outstanding balance"), findsOneWidget);
    expect(find.textContaining("4242"), findsNothing);
    expect(find.textContaining("@"), findsNothing);
  });

  testWidgets("no card or bank is said only when that is the charge result", (
    tester,
  ) async {
    await open(
      tester,
      onCharge: () async =>
          const BookingChargeOutcome.blocked(noPaymentMethodBookingMessage),
    );
    await tester.tap(find.text("Charge balance & book"));
    await tester.pump();
    await tester.pump();
    expect(find.text(noPaymentMethodBookingMessage), findsOneWidget);
    expect(find.text("Book session anyway"), findsOneWidget);
    expect(find.textContaining("6789"), findsNothing);
  });

  testWidgets("a successful charge closes so the session can be booked", (
    tester,
  ) async {
    await open(
      tester,
      onCharge: () async => const BookingChargeOutcome.booked(
        notice: "Charged \$25.00 to the card on file.",
      ),
    );
    await tester.tap(find.text("Charge balance & book"));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text("Outstanding balance"), findsNothing);
    expect(find.text("Charged \$25.00 to the card on file."), findsOneWidget);
  });

  testWidgets("a bank payment that is still processing books the session", (
    tester,
  ) async {
    await open(
      tester,
      onCharge: () async => const BookingChargeOutcome.booked(
        notice: balanceBankProcessingNotice,
      ),
    );
    await tester.tap(find.text("Charge balance & book"));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text("Outstanding balance"), findsNothing);
    expect(find.text(balanceBankProcessingNotice), findsOneWidget);
    expect(find.textContaining("declined"), findsNothing);
    expect(find.textContaining("6789"), findsNothing);
  });

  testWidgets(
    "a second tap while the charge is running does not charge again",
    (tester) async {
      var calls = 0;
      await open(
        tester,
        onCharge: () async {
          calls += 1;
          await Future<void>.delayed(const Duration(milliseconds: 40));
          return const BookingChargeOutcome.blocked(declinedBookingMessage);
        },
      );
      await tester.tap(find.byKey(const Key("charge-balance-book")));
      await tester.tap(find.byKey(const Key("charge-balance-book")));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(calls, 1);
      expect(find.text(declinedBookingMessage), findsOneWidget);
    },
  );

  testWidgets("a thrown decline stays on the dialog and hides the email", (
    tester,
  ) async {
    await open(
      tester,
      onCharge: () async =>
          throw Exception("client@gym.com card ending 4242 was declined"),
    );
    await tester.tap(find.text("Charge balance & book"));
    await tester.pump();
    await tester.pump();
    expect(find.text(declinedBookingMessage), findsOneWidget);
    expect(find.textContaining("@"), findsNothing);
    expect(find.textContaining("4242"), findsNothing);
    expect(find.text("Book session anyway"), findsOneWidget);
    expect(find.text("Outstanding balance"), findsOneWidget);
  });

  testWidgets("a coach does not see the charge button or a bank", (
    tester,
  ) async {
    await open(tester, canCharge: false);
    expect(find.text("Charge balance & book"), findsNothing);
    expect(find.text("Book session anyway"), findsOneWidget);
    expect(find.textContaining("bank"), findsNothing);
    expect(find.textContaining("card"), findsNothing);
    expect(find.textContaining("@"), findsNothing);
    expect(
      find.textContaining(
        "You can add them to one session while this is unpaid.",
      ),
      findsOneWidget,
    );
  });
}
