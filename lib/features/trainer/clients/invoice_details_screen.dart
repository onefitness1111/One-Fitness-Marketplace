import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../core/payments/invoice_retry.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/invoice_details.dart";
import "../../../data/providers/trainer_providers.dart";

/// Owner/admin invoice details for a failed Stripe invoice.
///
/// Retry payment is shown only for the owner or an admin, and only when
/// Stripe still has that invoice open and unpaid after a failed attempt.
class InvoiceDetailsScreen extends ConsumerStatefulWidget {
  const InvoiceDetailsScreen({
    super.key,
    required this.clientId,
    required this.onBack,
    this.invoiceId,
    this.role,
    this.load,
    this.retry,
  });

  final String clientId;
  final VoidCallback onBack;
  final String? invoiceId;

  /// When set, skips reading the signed-in staff role. Used by widget tests.
  final String? role;

  final Future<InvoiceDetails> Function()? load;
  final Future<InvoiceRetryResult> Function()? retry;

  @override
  ConsumerState<InvoiceDetailsScreen> createState() => _InvoiceDetailsScreenState();
}

class _InvoiceDetailsScreenState extends ConsumerState<InvoiceDetailsScreen> {
  InvoiceDetails? _invoice;
  InvoiceRetryResult? _result;
  String? _error;
  bool _loading = true;
  bool _retrying = false;

  String get _role => widget.role ?? ref.read(trainerAuthProvider) ?? "";

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final details = widget.load != null
          ? await widget.load!()
          : await SupabaseService.loadInvoiceDetails(
              clientId: widget.clientId,
              invoiceId: widget.invoiceId,
            );
      if (!mounted) return;
      setState(() {
        _invoice = details;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst("Exception: ", "");
      });
    }
  }

  Future<void> _confirmAndRetry() async {
    final invoice = _invoice;
    if (invoice == null || _retrying) return;
    if (!showRetryPaymentButton(role: _role, invoice: invoice)) return;

    final confirmed = await showKeyboardSheet<bool>(
      context,
      builder: (ctx) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text("Retry payment", style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.txt)),
            const SizedBox(height: 12),
            _ConfirmRow(label: "Client", value: invoice.clientName),
            _ConfirmRow(label: "Invoice ID", value: invoice.invoiceId),
            _ConfirmRow(label: "Amount due", value: invoice.amountDueLabel),
            _ConfirmRow(label: "Payment method ID", value: invoice.paymentMethodId ?? "No payment method on file."),
            _ConfirmRow(label: "Card brand", value: invoice.paymentMethodBrand ?? "—"),
            _ConfirmRow(label: "Last 4", value: invoice.paymentMethodLast4 ?? "—"),
            _ConfirmRow(label: "Saved payment method", value: invoice.savedPaymentMethodLabel),
            if (!invoice.paymentMethodOnFile) ...[
              const SizedBox(height: 8),
              const _GoldNotice(text: "No payment method on file."),
            ],
            const SizedBox(height: 16),
            BtnGold(
              key: const Key("invoice-retry-confirm"),
              full: true,
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text("Confirm retry"),
            ),
            const SizedBox(height: 8),
            BtnGhost(
              full: true,
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text("Cancel"),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    await _runRetry();
  }

  Future<void> _runRetry() async {
    if (_retrying) return;
    setState(() {
      _retrying = true;
      _error = null;
    });
    try {
      final result = widget.retry != null
          ? await widget.retry!()
          : await SupabaseService.retryInvoicePayment(
              clientId: widget.clientId,
              invoiceId: _invoice?.invoiceId ?? widget.invoiceId,
              confirmedInvoiceId: _invoice?.invoiceId ?? widget.invoiceId ?? "",
              confirmedAmountDueCents: _invoice?.amountDueCents ?? 0,
              confirmedPaymentMethodId: _invoice?.paymentMethodId ?? "",
            );
      if (!mounted) return;
      if (result.confirmationStale) {
        setState(() {
          _retrying = false;
          _result = result;
          if (result.refreshed != null) _invoice = result.refreshed;
          _error = invoiceRetryOutcomeBody(result);
        });
        await _load();
        return;
      }
      setState(() {
        _result = result;
        _retrying = false;
      });
      if (result.outcome == "succeeded" && _invoice != null) {
        final paid = _invoice!;
        _invoice = InvoiceDetails(
          clientId: paid.clientId,
          clientName: paid.clientName,
          invoiceId: paid.invoiceId,
          status: "paid",
          amountDueCents: 0,
          paid: true,
          attempted: paid.attempted,
          hostedInvoiceUrl: paid.hostedInvoiceUrl,
          paymentMethodLabel: paid.paymentMethodLabel,
          paymentMethodOnFile: paid.paymentMethodOnFile,
          paymentMethodId: paid.paymentMethodId,
          paymentMethodBrand: paid.paymentMethodBrand,
          paymentMethodLast4: paid.paymentMethodLast4,
          paymentIntentStatus: "succeeded",
          retryEligible: false,
          blockCode: "invoice_paid",
          blockMessage: "This invoice is already paid.",
          membershipPaused: paid.membershipPaused,
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _retrying = false;
        _error = e.toString().replaceFirst("Exception: ", "");
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final invoice = _invoice;
    final canRetry = invoice != null && showRetryPaymentButton(role: _role, invoice: invoice);
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
      children: [
        BackBar(onBack: widget.onBack, title: "Invoice details"),
        const SizedBox(height: 12),
        if (_loading) const Padding(padding: EdgeInsets.symmetric(vertical: 32), child: Center(child: CircularProgressIndicator())),
        if (_error != null) _GoldNotice(text: _error!),
        if (!_loading && invoice != null) ...[
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(invoice.clientName, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.txt)),
                const SizedBox(height: 8),
                _DetailLine(label: "Invoice", value: invoice.invoiceId),
                _DetailLine(label: "Status", value: invoice.paid ? "Paid" : invoice.status),
                _DetailLine(label: "Balance due", value: invoice.amountDueLabel),
                _DetailLine(label: "Payment method ID", value: invoice.paymentMethodId ?? "—"),
                _DetailLine(label: "Saved payment method", value: invoice.savedPaymentMethodLabel),
              ],
            ),
          ),
          if (invoice.blockMessage != null && !invoice.retryEligible)
            _GoldNotice(text: invoice.blockMessage!),
          if (!invoice.paymentMethodOnFile)
            const _GoldNotice(text: "No payment method on file."),
          if (_result != null) ...[
            const SizedBox(height: 8),
            _GoldNotice(
              key: const Key("invoice-retry-outcome"),
              text: invoiceRetryOutcomeBody(_result!),
            ),
            if (_result!.outcome == "needs_customer_action" && (_result!.hostedInvoiceUrl ?? invoice.hostedInvoiceUrl) != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _result!.hostedInvoiceUrl ?? invoice.hostedInvoiceUrl!,
                  key: const Key("invoice-hosted-url"),
                  style: TextStyle(fontSize: 12, color: AppColors.gold),
                ),
              ),
          ],
          if (canRetry) ...[
            const SizedBox(height: 12),
            BtnGold(
              key: const Key("invoice-retry-payment"),
              full: true,
              onPressed: _retrying ? null : _confirmAndRetry,
              child: Text(_retrying ? "Retrying…" : "Retry payment"),
            ),
          ],
        ],
      ],
    );
  }
}

class _DetailLine extends StatelessWidget {
  const _DetailLine({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 140, child: Text(label, style: TextStyle(fontSize: 12, color: AppColors.mute))),
          Expanded(child: Text(value, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.txt))),
        ],
      ),
    );
  }
}

class _ConfirmRow extends StatelessWidget {
  const _ConfirmRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 11, color: AppColors.mute)),
          Text(value, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.txt)),
        ],
      ),
    );
  }
}

/// Warnings and retry outcomes use gold, never red.
class _GoldNotice extends StatelessWidget {
  const _GoldNotice({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.gold.withValues(alpha: 0.12),
        border: Border.all(color: AppColors.gold),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(text, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.gold, height: 1.4)),
    );
  }
}
