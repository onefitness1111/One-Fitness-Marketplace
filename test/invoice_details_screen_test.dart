import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/data/models/invoice_details.dart";
import "package:onefitness/features/trainer/clients/invoice_details_screen.dart";

InvoiceDetails failedInvoice({
  bool retryEligible = true,
  String status = "open",
  bool paid = false,
  bool onFile = true,
  String? blockMessage,
}) =>
    InvoiceDetails(
      clientId: "client-1",
      clientName: "Sample Client A",
      invoiceId: "in_failed",
      status: status,
      amountDueCents: 9900,
      paid: paid,
      attempted: true,
      retryEligible: retryEligible,
      paymentMethodOnFile: onFile,
      paymentMethodLabel: onFile ? "Visa •••• 4242" : "No payment method on file.",
      hostedInvoiceUrl: "https://invoice.stripe.com/i/test",
      blockMessage: blockMessage,
    );

Future<void> pumpScreen(
  WidgetTester tester, {
  required String role,
  required InvoiceDetails invoice,
  Future<InvoiceRetryResult> Function()? retry,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: AppTheme.themeFor(ThemeMode.dark, Brightness.dark),
        home: Scaffold(
          body: InvoiceDetailsScreen(
            key: UniqueKey(),
            clientId: invoice.clientId,
            role: role,
            onBack: () {},
            load: () async => invoice,
            retry: retry,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets("owner sees Retry payment on a failed open invoice", (tester) async {
    await pumpScreen(tester, role: "owner", invoice: failedInvoice());
    expect(find.text("Invoice details"), findsOneWidget);
    expect(find.text("Sample Client A"), findsOneWidget);
    expect(find.text("\$99.00"), findsWidgets);
    expect(find.byKey(const Key("invoice-retry-payment")), findsOneWidget);
  });

  testWidgets("admin sees Retry payment on a failed open invoice", (tester) async {
    await pumpScreen(tester, role: "admin", invoice: failedInvoice());
    expect(find.byKey(const Key("invoice-retry-payment")), findsOneWidget);
  });

  testWidgets("coach does not see Retry payment", (tester) async {
    await pumpScreen(tester, role: "coach", invoice: failedInvoice());
    expect(find.byKey(const Key("invoice-retry-payment")), findsNothing);
  });

  testWidgets("paid, voided, and skipped invoices hide Retry payment", (tester) async {
    await pumpScreen(tester, role: "owner", invoice: failedInvoice(status: "paid", paid: true, retryEligible: false, blockMessage: "This invoice is already paid."));
    expect(find.byKey(const Key("invoice-retry-payment")), findsNothing);
    expect(find.text("This invoice is already paid."), findsOneWidget);

    await pumpScreen(tester, role: "owner", invoice: failedInvoice(status: "void", retryEligible: false, blockMessage: "This invoice was voided."));
    expect(find.byKey(const Key("invoice-retry-payment")), findsNothing);

    await pumpScreen(tester, role: "owner", invoice: failedInvoice(retryEligible: false, blockMessage: "This invoice was intentionally skipped."));
    expect(find.byKey(const Key("invoice-retry-payment")), findsNothing);
    expect(find.text("This invoice was intentionally skipped."), findsOneWidget);
  });

  testWidgets("confirmation sheet shows client, exact balance, and saved method", (tester) async {
    await pumpScreen(tester, role: "owner", invoice: failedInvoice());
    await tester.tap(find.byKey(const Key("invoice-retry-payment")));
    await tester.pumpAndSettle();
    expect(find.text("Confirm retry"), findsOneWidget);
    expect(find.text("Sample Client A"), findsWidgets);
    expect(find.text("\$99.00"), findsWidgets);
    expect(find.text("Visa •••• 4242"), findsWidgets);
  });

  testWidgets("confirmation sheet notices when no payment method is on file", (tester) async {
    await pumpScreen(tester, role: "owner", invoice: failedInvoice(onFile: false));
    await tester.tap(find.byKey(const Key("invoice-retry-payment")));
    await tester.pumpAndSettle();
    expect(find.text("No payment method on file."), findsWidgets);
  });

  testWidgets("retry stays locked while a request is in flight", (tester) async {
    var started = 0;
    await pumpScreen(
      tester,
      role: "owner",
      invoice: failedInvoice(),
      retry: () async {
        started += 1;
        await Future<void>.delayed(const Duration(milliseconds: 80));
        return const InvoiceRetryResult(outcome: "succeeded", message: "Succeeded");
      },
    );
    await tester.tap(find.byKey(const Key("invoice-retry-payment")));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("invoice-retry-confirm")));
    await tester.pump();
    expect(find.text("Retrying…"), findsOneWidget);
    final button = tester.widget<ElevatedButton>(find.descendant(
      of: find.byKey(const Key("invoice-retry-payment")),
      matching: find.byType(ElevatedButton),
    ));
    expect(button.onPressed, isNull);
    await tester.tap(find.byKey(const Key("invoice-retry-payment")));
    await tester.pumpAndSettle();
    expect(started, 1);
  });

  testWidgets("shows Succeeded, Declined, Processing, and Needs customer action in gold", (tester) async {
    Future<void> showOutcome(InvoiceRetryResult result) async {
      await pumpScreen(
        tester,
        role: "owner",
        invoice: failedInvoice(),
        retry: () async => result,
      );
      await tester.tap(find.byKey(const Key("invoice-retry-payment")));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key("invoice-retry-confirm")));
      await tester.pumpAndSettle();
    }

    await showOutcome(const InvoiceRetryResult(outcome: "succeeded", message: "Succeeded"));
    expect(find.textContaining("Succeeded"), findsWidgets);

    await showOutcome(const InvoiceRetryResult(outcome: "declined", message: "Declined", declineReason: "Your card was declined."));
    expect(find.textContaining("Declined. Your card was declined."), findsOneWidget);

    await showOutcome(const InvoiceRetryResult(outcome: "processing", message: "Processing"));
    expect(find.textContaining("Processing"), findsWidgets);

    await showOutcome(const InvoiceRetryResult(
      outcome: "needs_customer_action",
      message: "Needs customer action",
      hostedInvoiceUrl: "https://invoice.stripe.com/i/test",
    ));
    expect(find.textContaining("Needs customer action"), findsWidgets);
    expect(find.byKey(const Key("invoice-hosted-url")), findsOneWidget);

    final notice = tester.widget<Text>(find.descendant(
      of: find.byKey(const Key("invoice-retry-outcome")),
      matching: find.byType(Text),
    ));
    expect(notice.style?.color, AppColors.gold);
    expect(notice.style?.color, isNot(AppColors.danger));
  });
}
