import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/payments/balance_booking_charge.dart";

void main() {
  test("only the owner can collect a balance while booking", () {
    expect(
      staffMayCollectBalanceOnBooking(isOwner: true, chargeFeesAllowed: true),
      isTrue,
    );
    expect(
      staffMayCollectBalanceOnBooking(isOwner: true, chargeFeesAllowed: false),
      isFalse,
    );
    expect(
      staffMayCollectBalanceOnBooking(isOwner: false, chargeFeesAllowed: true),
      isFalse,
    );
    expect(
      staffMayCollectBalanceOnBooking(isOwner: false, chargeFeesAllowed: false),
      isFalse,
    );
  });

  test("coach copy names no card, bank, or contact detail", () {
    final body = staffBalanceDialogBody(
      warning: "This client has an outstanding balance of \$25.00.",
      canCharge: false,
    );
    expect(body, contains("outstanding balance of \$25.00"));
    expect(body, contains("one session while this is unpaid"));
    expect(body.toLowerCase(), isNot(contains("bank")));
    expect(body.toLowerCase(), isNot(contains("card")));
    expect(body, isNot(contains("@")));
    expect(RegExp(r"\bAI\b").hasMatch(body), isFalse);
    expect(
      RegExp(r"\bautomatic\b", caseSensitive: false).hasMatch(body),
      isFalse,
    );
    expect(
      RegExp(r"\bgenerated\b", caseSensitive: false).hasMatch(body),
      isFalse,
    );
  });

  test(
    "owner copy says the charge can use a card or a bank, without digits",
    () {
      final body = staffBalanceDialogBody(
        warning: "This client has an outstanding balance of \$25.00.",
        canCharge: true,
      );
      expect(body, contains("card or bank on file"));
      expect(body, contains("while a bank payment is still processing"));
      expect(body, isNot(contains("@")));
      expect(body, isNot(contains("6789")));
      expect(body.toLowerCase(), isNot(contains("automatic")));
    },
  );

  test(
    "a completed card or bank charge books, and a processing bank books",
    () {
      final card = interpretBalanceCollection({
        "ok": true,
        "paid": true,
        "processing": false,
        "message": "Charged \$25.00 to the card on file.",
      });
      expect(card.book, isTrue);
      expect(card.notice, "Charged \$25.00 to the card on file.");

      final bank = interpretBalanceCollection({
        "ok": true,
        "paid": true,
        "processing": false,
        "message": "Charged \$25.00 to the bank account on file.",
      });
      expect(bank.book, isTrue);
      expect(bank.notice, "Charged \$25.00 to the bank account on file.");

      final processing = interpretBalanceCollection({
        "ok": true,
        "pending": true,
        "processing": true,
        "paid": false,
        "error": "Bank payment processing, usually 3 to 5 business days",
        "message": "Bank account •••• 6789 client@gym.com",
      });
      expect(processing.book, isTrue);
      expect(processing.error, isNull);
      expect(processing.notice, balanceBankProcessingNotice);
      expect(processing.notice, isNot(contains("6789")));
      expect(processing.notice, isNot(contains("@")));
    },
  );

  test(
    "a decline or a missing method does not book, and the words stay accurate",
    () {
      final declined = interpretBalanceCollectionFailure(
        Exception("The charge didn't go through. The balance is unchanged."),
      );
      expect(declined.book, isFalse);
      expect(declined.error, declinedBookingMessage);
      expect(declined.error, isNot(contains("No card")));

      final leaked = interpretBalanceCollectionFailure(
        "client@gym.com card ending 4242 was declined",
      );
      expect(leaked.book, isFalse);
      expect(leaked.error, declinedBookingMessage);
      expect(leaked.error, isNot(contains("@")));
      expect(leaked.error, isNot(contains("4242")));

      final none = interpretBalanceCollection({
        "ok": false,
        "error": "No card or bank on file.",
      });
      expect(none.book, isFalse);
      expect(none.error, noPaymentMethodBookingMessage);
      expect(none.error, isNot(contains("No card on file")));

      final owner = interpretBalanceCollectionFailure(
        Exception("Only the owner can collect a balance."),
      );
      expect(owner.book, isFalse);
      expect(owner.error, ownerOnlyBookingMessage);

      final cleared = interpretBalanceCollectionFailure(
        "This client doesn't owe a balance.",
      );
      expect(cleared.book, isTrue);
      expect(cleared.notice, isNull);
    },
  );

  test("a charge notice never repeats bank digits or an email", () {
    expect(
      safeChargedOnFileNotice(
        "Charged \$25.00 to the bank account ending 6789.",
      ),
      isNull,
    );
    expect(
      safeChargedOnFileNotice(
        "Charged \$25.00 to the card on file. client@gym.com",
      ),
      isNull,
    );
    expect(
      safeChargedOnFileNotice("Charged \$25.00 to the card on file."),
      "Charged \$25.00 to the card on file.",
    );
  });

  test("booking uses collect-balance once and does not charge fee rows", () {
    final service = File("lib/core/supabase/supabase_service.dart")
        .readAsStringSync();
    final start = service.indexOf(
      "Future<BookingChargeOutcome> chargeBalanceForBooking",
    );
    final end = service.indexOf("Clears the negative balance", start);
    expect(start, greaterThan(0));
    expect(end, greaterThan(start));
    final method = service.substring(start, end);
    expect(method, contains("collectClientBalance"));
    expect(method, isNot(contains("chargeClient")));
    expect(method, isNot(contains("loadUnpaidFeeCharges")));
    expect(method, isNot(contains("chargeOutstandingOnFile")));

    final warning =
        File("lib/features/trainer/schedule/balance_booking_warning.dart")
            .readAsStringSync()
            .split("\n")
            .where((line) => !line.trimLeft().startsWith("//"))
            .join("\n");
    expect(warning, contains("chargeBalanceForBooking"));
    expect(warning, contains("staffMayCollectBalanceOnBooking"));
    expect(warning, contains("CoachPermission.chargeFees"));
    expect(warning, isNot(contains("chargeOutstandingOnFile")));
    expect(warning, isNot(contains("primary_trainer_id")));
  });
}
