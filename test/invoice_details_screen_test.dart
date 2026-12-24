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
      paymentMethodId: onFile ? "pm_visa" : null,
      paymentMethodBrand: onFile ? "Visa" : null,
      paymentMethodLast4: onFile ? "4242" : null,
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

  testWidgets("confirmation sheet shows invoice ID, amount due, and payment method", (tester) async {
    await pumpScreen(tester, role: "owner", invoice: failedInvoice());
    await tester.tap(find.byKey(const Key("invoice-retry-payment")));
    await tester.pumpAndSettle();
    expect(find.text("Confirm retry"), findsOneWidget);
    expect(find.text("Sample Client A"), findsWidgets);
    expect(find.text("in_failed"), findsWidgets);
    expect(find.text("\$99.00"), findsWidgets);
    expect(find.text("pm_visa"), findsWidgets);
    expect(find.text("Visa"), findsWidgets);
    expect(find.text("4242"), findsWidgets);
    expect(find.text("Visa •••• 4242"), findsWidgets);
  });

  testWidgets("a stale confirmation reloads details and asks to confirm again", (tester) async {
    var loads = 0;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.themeFor(ThemeMode.dark, Brightness.dark),
          home: Scaffold(
            body: InvoiceDetailsScreen(
              key: UniqueKey(),
              clientId: "client-1",
              role: "owner",
              onBack: () {},
              load: () async {
                loads += 1;
                return failedInvoice();
              },
              retry: () async => const InvoiceRetryResult(
                outcome: "confirmation_stale",
                message: "Confirm again",
                code: "confirmation_stale",
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("invoice-retry-payment")));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("invoice-retry-confirm")));
    await tester.pumpAndSettle();
    expect(find.textContaining("Confirm the refreshed invoice ID"), findsOneWidget);
    expect(loads, greaterThan(1));
  });

  testWidgets("no payment method hides Retry payment and shows a gold notice", (tester) async {
    await pumpScreen(tester, role: "owner", invoice: failedInvoice(onFile: false));
    expect(find.byKey(const Key("invoice-retry-payment")), findsNothing);
    expect(find.text("No payment method on file."), findsWidgets);
    final goldNotice = tester.widgetList<Text>(find.text("No payment method on file.")).where((text) => text.style?.color == AppColors.gold);
    expect(goldNotice, isNotEmpty);
  });

  testWidgets("a subscription card on file shows the method ID, Visa summary, and Retry payment", (tester) async {
    const invoice = InvoiceDetails(
      clientId: "client-1",
      clientName: "Sample Client A",
      invoiceId: "in_280",
      status: "open",
      amountDueCents: 28000,
      paid: false,
      attempted: true,
      retryEligible: true,
      paymentMethodOnFile: true,
      paymentMethodLabel: "Visa •••• 4242",
      paymentMethodId: "pm_visa_debit",
      paymentMethodBrand: "Visa",
      paymentMethodLast4: "4242",
      hostedInvoiceUrl: "https://invoice.stripe.com/i/test",
    );
    await pumpScreen(tester, role: "owner", invoice: invoice);
    expect(find.text("pm_visa_debit"), findsOneWidget);
    expect(find.text("Visa •••• 4242"), findsOneWidget);
    expect(find.text("No payment method on file."), findsNothing);
    expect(find.text("This invoice needs a new payment method before it can be retried."), findsNothing);
    expect(find.byKey(const Key("invoice-retry-payment")), findsOneWidget);

    await tester.tap(find.byKey(const Key("invoice-retry-payment")));
    await tester.pumpAndSettle();
    expect(find.text("pm_visa_debit"), findsWidgets);
    expect(find.text("Visa"), findsWidgets);
    expect(find.text("4242"), findsWidgets);
    expect(find.text("Visa •••• 4242"), findsWidgets);
    expect(find.text("Confirm retry"), findsOneWidget);
  });

  testWidgets("a permanent decline still asks for a new payment method in gold", (tester) async {
    await pumpScreen(
      tester,
      role: "owner",
      invoice: failedInvoice(
        retryEligible: false,
        onFile: true,
        blockMessage: "This invoice needs a new payment method before it can be retried.",
      ),
    );
    expect(find.byKey(const Key("invoice-retry-payment")), findsNothing);
    expect(find.text("This invoice needs a new payment method before it can be retried."), findsOneWidget);
    final notice = tester.widget<Text>(find.text("This invoice needs a new payment method before it can be retried."));
    expect(notice.style?.color, AppColors.gold);
    expect(notice.style?.color, isNot(AppColors.danger));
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
