import "package:flutter/material.dart";
import "../../../core/payments/charge_method.dart";
import "../../../core/payments/client_charge.dart";
import "../../../core/payments/outstanding_balance.dart";
import "../../../core/payments/payment_sheet_service.dart";
import "../../../data/providers/platform_settings_provider.dart";
import "../../../data/providers/trainer_providers.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/widgets/widgets.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

/// Charges a fee on the payment method Stripe already has. The owner sees
/// the last four digits of a card or a bank account. A coach sees a card's
/// last four, and that a bank account is on file, not its digits.
/// Nothing is charged until Review, then Charge.
class ChargeClientSection extends ConsumerStatefulWidget {
  const ChargeClientSection({super.key, required this.clientId, required this.onClose});

  final String clientId;
  final VoidCallback onClose;

  @override
  ConsumerState<ChargeClientSection> createState() => _ChargeClientSectionState();
}

class _ChargeClientSectionState extends ConsumerState<ChargeClientSection> {
  String _kind = "late";
  bool _busy = false;
  bool _confirming = false;
  String? _error;
  String? _done;
  String? _ledgerId;
  String? _selectedId;
  Map<String, dynamic>? _preview;

  @override
  void initState() {
    super.initState();
    _load();
  }

  bool get _revealBank => ref.read(trainerAuthProvider) == "owner";

  Future<void> _load() async {
    try {
      final preview = await SupabaseService.chargeClient(clientId: widget.clientId, action: "preview");
      if (!mounted) return;
      final methods = chargeMethodsFromPreview(preview);
      final serverId = preview["selectedMethodId"]?.toString();
      final still = methods.any((method) => method.id == _selectedId);
      final picked = (serverId != null && methods.any((method) => method.id == serverId))
          ? serverId
          : pickChargeMethod(methods)?.id;
      setState(() {
        _preview = preview;
        if (!still) _selectedId = picked;
      });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't look up the payment method.");
    }
  }

  ChargeMethod? _selected(List<ChargeMethod> methods) {
    for (final method in methods) {
      if (method.id == _selectedId) return method;
    }
    return pickChargeMethod(methods);
  }

  Future<void> _charge({bool savedCard = false}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final methods = chargeMethodsFromPreview(_preview);
    final selected = _selected(methods);
    final sendId = !savedCard && selected != null && selected.id != "card";
    try {
      final result = await SupabaseService.chargeClient(
        clientId: widget.clientId,
        action: "charge",
        kind: _kind,
        ledgerId: _ledgerId,
        paymentMethodId: sendId ? selected.id : null,
      );
      if (!mounted) return;
      final message = chargeAttemptMessage(
        result,
        feeLabel: feeLabelFor(_kind),
        method: selected,
        revealBankLast4: _revealBank,
      );
      if (message == bankProcessingOwnerMessage) {
        setState(() {
          _done = message;
          _ledgerId = null;
        });
        return;
      }
      if (message == bankReconnectMessage || result["needsBankReconnect"] == true) {
        setState(() => _error = bankReconnectMessage);
        return;
      }
      if (result["charged"] == true && message != null) {
        setState(() {
          _done = message;
          _ledgerId = null;
        });
        return;
      }
      if (result["balanceRecorded"] == true) {
        final cents = (result["balanceCents"] as num?)?.toInt();
        final shown = cents == null ? formatSignedMoney(-feeCentsFor(_kind)) : formatSignedMoney(cents);
        setState(() {
          _ledgerId = result["ledgerId"]?.toString();
          _done = "Recorded as a balance of $shown. The client was notified. Adding a card is optional.";
        });
        return;
      }
      if (result["error"] != null) {
        setState(() => _error = result["error"].toString());
      }
    } catch (e) {
      final text = e.toString();
      setState(() => _error = text.toLowerCase().contains("reconnect") ? bankReconnectMessage : "The charge didn't go through.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addCard() async {
    final business = ref.read(platformSettingsProvider).businessName;
    final saved = await PaymentSheetService.saveCardForCharge(
      clientId: widget.clientId,
      businessName: business,
    );
    if (!mounted) return;
    if (!saved.ok) {
      setState(() => _error = saved.cancelled ? null : (saved.error ?? "Couldn't save that card."));
      return;
    }
    await _charge(savedCard: true);
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final methods = chargeMethodsFromPreview(preview);
    final selected = _selected(methods);
    final reveal = ref.watch(trainerAuthProvider) == "owner";
    final methodLabel = preview == null
        ? "Looking up payment methods…"
        : (selected?.label(revealBankLast4: reveal) ?? noPaymentMethodLine);
    final lateShown = (_preview?["lateCents"] as num?)?.toInt() ?? lateFeeCents;
    final closeShown = (_preview?["closeCents"] as num?)?.toInt() ?? shortNoticeFeeCents;
    final cents = _kind == "late" ? lateShown : closeShown;
    final lateLabel = "Late cancellation — \$${(lateShown / 100).toStringAsFixed(2)}";
    final closeLabel = "Short notice or no-show — \$${(closeShown / 100).toStringAsFixed(2)}";
    final bankNeedsReconnect = selected != null && selected.isBank && !selected.offSession;
    if (_done != null) {
      return Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ChargeStatusLine(message: _done!),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: AppColors.txt, fontSize: 13)),
            ],
            if (_ledgerId != null) ...[
              const SizedBox(height: 12),
              BtnGold(onPressed: _busy ? null : _addCard, child: Text(_busy ? "Charging…" : "Add a card and charge")),
            ],
            const SizedBox(height: 12),
            BtnGhost(onPressed: widget.onClose, child: Text(_ledgerId == null ? "Back" : "Skip")),
          ],
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        Text(chargePaymentMethodTitle, style: TextStyle(color: AppColors.txt, fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        if (preview == null)
          Text(methodLabel, style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w700))
        else
          ChargeMethodChoices(
            methods: methods,
            selectedId: selected?.id,
            revealBankLast4: reveal,
            onSelect: (id) => setState(() => _selectedId = id),
          ),
        const SizedBox(height: 12),
        _FeeChoice(label: lateLabel, selected: _kind == "late", onTap: () => setState(() => _kind = "late")),
        _FeeChoice(label: closeLabel, selected: _kind != "late", onTap: () => setState(() => _kind = "close")),
        if (bankNeedsReconnect) ...[
          const SizedBox(height: 8),
          const ChargeStatusLine(message: bankReconnectMessage),
        ],
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, style: TextStyle(color: AppColors.txt, fontSize: 13)),
        ],
        const SizedBox(height: 12),
        if (!_confirming)
          BtnGold(
            onPressed: preview == null || bankNeedsReconnect ? null : () => setState(() => _confirming = true),
            child: const Text("Review"),
          )
        else ...[
          Text(
            chargeConfirmSentence(cents: cents, methodLabel: methodLabel),
            style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          SwipeToConfirmSlider(
            label: "Charge",
            successLabel: "Charged",
            enabled: !_busy,
            busy: _busy,
            onConfirmed: _busy ? null : () => _charge(),
          ),
          const SizedBox(height: 8),
          BtnGhost(onPressed: () => setState(() => _confirming = false), child: const Text("Back")),
        ],
      ],
    );
  }
}

class _FeeChoice extends StatelessWidget {
  const _FeeChoice({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TapHighlight(
        selected: selected,
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: selected ? AppColors.gold : AppColors.card,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: selected ? AppColors.gold : AppColors.line),
          ),
          child: Text(label, style: TextStyle(color: selected ? AppColors.onGold : AppColors.txt, fontWeight: FontWeight.w700)),
        ),
      ),
    );
  }
}
