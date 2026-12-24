import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../core/payments/balance_adjustment.dart";
import "../../core/payments/balance_breakdown.dart";
import "../../core/payments/outstanding_balance.dart";
import "../../core/payments/payment_sheet_service.dart";
import "../../core/supabase/supabase_service.dart";
import "../../core/theme/app_colors.dart";
import "../../core/widgets/widgets.dart";
import "../../data/providers/platform_settings_provider.dart";
import "balance_breakdown_sheet.dart";

/// A client's account balance. Negative = they owe the gym (an uncollected
/// late-cancel / no-show fee), positive = credit.
///
/// [editable] (owner): shows an Edit button that adds to the balance.
/// Otherwise (the client's own profile): shows a Pay balance button while they
/// owe, which opens the card sheet and lifts the booking block once paid.
class BalanceCard extends ConsumerStatefulWidget {
  const BalanceCard({
    super.key,
    required this.clientId,
    this.editable = false,
    this.canPay = true,
    this.canCollect = false,
    this.initialCents,
    this.previewBreakdown,
  });

  final String clientId;
  final bool editable;

  /// The client's own profile. A coach looking at the amount cannot pay it.
  final bool canPay;

  /// Owner only. Charges the amount already owed to the card or bank on file.
  final bool canCollect;

  /// When set, the card skips the network load. Used by widget tests.
  final int? initialCents;

  /// When set, tapping the amount shows these rows instead of loading.
  final BalanceBreakdown? previewBreakdown;

  @override
  ConsumerState<BalanceCard> createState() => _BalanceCardState();
}

class _BalanceCardState extends ConsumerState<BalanceCard> {
  int? _cents;
  bool _busy = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialCents != null) {
      _cents = widget.initialCents;
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final c = await SupabaseService.loadBalanceCents(widget.clientId);
      if (mounted) setState(() => _cents = c);
    } catch (_) {}
  }

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _pay() async {
    setState(() => _busy = true);
    final result = await PaymentSheetService.payBalance(
      businessName: ref.read(platformSettingsProvider).businessName,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (result.bankProcessing) {
      _toast(result.receipt ?? "Bank payment processing, usually 3 to 5 business days");
      await _load();
    } else if (result.error != null) {
      _toast(result.error!);
    } else if (!result.cancelled) {
      _toast("Payment received. You can book again.");
      await _load();
    }
  }

  Future<void> _collect() async {
    final cents = _cents;
    if (cents == null || cents >= 0 || _busy) return;
    final owed = "\$${(-cents / 100).toStringAsFixed(2)}";
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Collect balance"),
        content: Text("Charge $owed to the card or bank already on file?"),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("Cancel")),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text("Charge")),
        ],
      ),
    );
    if (go != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final result = await SupabaseService.collectClientBalance(widget.clientId);
      if (!mounted) return;
      if (result["processing"] == true || result["pending"] == true) {
        _toast(result["message"]?.toString() ?? "Bank payment processing, usually 3 to 5 business days");
      } else if (result["error"] != null) {
        _toast(result["error"].toString());
      } else if (result["paid"] == true) {
        final fresh = (result["balanceCents"] as num?)?.toInt();
        if (fresh != null) {
          setState(() => _cents = fresh);
        } else {
          await _load();
        }
        _toast(result["message"]?.toString() ?? "Charged $owed.");
      }
    } catch (e) {
      final text = e.toString().replaceFirst("Exception: ", "");
      if (mounted) _toast(text.contains("@") ? "The charge didn't go through." : text);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _waive() async {
    try {
      final v = await SupabaseService.waiveClientBalance(widget.clientId);
      if (mounted) setState(() => _cents = v);
    } catch (_) {
      _toast("Couldn't waive the balance — try again.");
    }
  }

  Future<void> _edit() async {
    if (_saving || _cents == null) return;
    final current = _cents!;
    final saved = await showDialog<BalanceAdjustment>(
      context: context,
      builder: (ctx) => AdjustBalanceDialog(currentCents: current),
    );
    if (saved == null || !mounted) return;
    setState(() => _saving = true);
    try {
      // The dialog's next total stays on screen. Only the change is sent,
      // and the database adds it to the row it has locked.
      final v = await SupabaseService.adjustClientBalance(
        widget.clientId,
        deltaCents: saved.deltaCents,
        note: saved.note,
      );
      if (mounted) setState(() => _cents = v);
    } catch (_) {
      if (mounted) _toast("Couldn't change the balance — try again.");
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openBreakdown() async {
    final current = _cents ?? 0;
    await showBalanceBreakdownSheet(
      context,
      title: "Balance breakdown",
      load: () async {
        if (widget.previewBreakdown != null) return widget.previewBreakdown!;
        final rows = await SupabaseService.loadBalanceBreakdown(
          widget.clientId,
        );
        return composeBalanceBreakdown(items: rows, balanceCents: current);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final cents = _cents;
    final owes = (cents ?? 0) < 0;
    final color = cents == null || cents == 0
        ? AppColors.mute
        : (owes ? AppColors.danger : AppColors.grn);
    final label = cents == null ? "…" : formatSignedMoney(cents);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
          children: [
            Expanded(
              child: InkWell(
                key: const Key("account-balance"),
                onTap: cents == null ? null : _openBreakdown,
                borderRadius: BorderRadius.circular(8),
                child: Row(
                  children: [
                    Icon(LucideIcons.wallet, size: 17, color: AppColors.gold),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            "ACCOUNT BALANCE",
                            style: TextStyle(
                              fontSize: 10,
                              color: AppColors.mute,
                              letterSpacing: 1,
                            ),
                          ),
                          cents == null
                              ? Text(
                                  label,
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: color,
                                  ),
                                )
                              : RollingNumber.formatted(
                                  label,
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: color,
                                  ),
                                ),
                          if (owes && !widget.editable)
                            Text(
                              "Pay this to book sessions again.",
                              style: TextStyle(
                                fontSize: 11.5,
                                color: AppColors.mute,
                              ),
                            )
                          else
                            Text(
                              "Tap to see what this is made of.",
                              style: TextStyle(
                                fontSize: 11.5,
                                color: AppColors.mute,
                              ),
                            ),
                        ],
                      ),
                    ),
                    Icon(
                      LucideIcons.chevronRight,
                      size: 16,
                      color: AppColors.mute,
                    ),
                    const SizedBox(width: 4),
                  ],
                ),
              ),
            ),
            if (widget.editable) ...[
              if (owes)
                TextButton(onPressed: _waive, child: const Text("Waive")),
              TextButton(
                key: const Key("balance-edit"),
                onPressed: cents == null || _saving ? null : _edit,
                child: const Text("Edit"),
              ),
            ],
          ],
            ),
            if (!widget.editable && owes && widget.canPay) ...[
              const SizedBox(height: 10),
              SwipeToConfirmSlider(
                label: "Pay now",
                successLabel: "Paid",
                enabled: !_busy,
                busy: _busy,
                onConfirmed: _busy ? null : _pay,
              ),
            ],
            if (owes && widget.canCollect) ...[
              const SizedBox(height: 8),
              TextButton(
                key: const Key("collect-balance"),
                onPressed: _busy ? null : _collect,
                child: const Text("Collect balance"),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Owner dialog. Adds the typed amount to the balance already on the account.
///
/// The preview is only for the person looking at the screen. Save sends the
/// change, and the database adds that change to the stored balance.
class AdjustBalanceDialog extends StatefulWidget {
  const AdjustBalanceDialog({super.key, required this.currentCents});

  /// Stored balance in cents. Negative means the client owes.
  final int currentCents;

  @override
  State<AdjustBalanceDialog> createState() => _AdjustBalanceDialogState();
}

class _AdjustBalanceDialogState extends State<AdjustBalanceDialog> {
  late final TextEditingController _amount;
  late final TextEditingController _note;
  late bool _owes;

  @override
  void initState() {
    super.initState();
    _amount = TextEditingController();
    _note = TextEditingController();
    _owes = widget.currentCents < 0;
    _amount.addListener(_onAmount);
  }

  void _onAmount() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _amount.removeListener(_onAmount);
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  BalanceAdjustment? get _preview => previewBalanceAdjustment(
    currentCents: widget.currentCents,
    amountText: _amount.text,
    owes: _owes,
    note: _note.text,
  );

  void _save() {
    final next = _preview;
    if (next == null) return;
    Navigator.pop(context, next);
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final shown = preview?.nextCents ?? widget.currentCents;
    final stillOwes = shown < 0;
    return AlertDialog(
      backgroundColor: AppColors.card,
      title: Text(
        "Adjust balance",
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w800,
          color: AppColors.txt,
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              currentBalanceLabel(widget.currentCents),
              key: const Key("adjust-balance-current"),
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: AppColors.txt,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _modeChip(label: "Owes", selected: _owes, owes: true),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _modeChip(
                    label: "Credit",
                    selected: !_owes,
                    owes: false,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key("adjust-balance-amount"),
              controller: _amount,
              textInputAction: TextInputAction.next,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r"[0-9.]")),
              ],
              style: TextStyle(color: AppColors.txt),
              decoration: InputDecoration(
                prefixText: "\$ ",
                prefixStyle: TextStyle(color: AppColors.txt),
                labelText: "Amount",
                labelStyle: TextStyle(color: AppColors.mute),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key("adjust-balance-note"),
              controller: _note,
              maxLength: 200,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) {
                if (preview == null) return;
                _save();
              },
              style: TextStyle(color: AppColors.txt),
              decoration: InputDecoration(
                labelText: "Note (optional)",
                labelStyle: TextStyle(color: AppColors.mute),
                counterText: "",
              ),
            ),
            const SizedBox(height: 8),
            if (preview != null)
              Text(
                newBalanceLabel(preview.nextCents),
                key: const Key("adjust-balance-preview"),
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: preview.nextCents < 0
                      ? AppColors.danger
                      : preview.nextCents > 0
                      ? AppColors.gold
                      : AppColors.txt,
                ),
              )
            else if (_amount.text.trim().isNotEmpty)
              Text(
                "Enter an amount greater than zero.",
                key: const Key("adjust-balance-amount-error"),
                style: TextStyle(fontSize: 11.5, color: AppColors.mute),
              ),
            if (preview != null || _amount.text.trim().isNotEmpty)
              const SizedBox(height: 8),
            Text(
              stillOwes
                  ? "A client who owes can't book until it is paid."
                  : "Credit is shown on their profile.",
              style: TextStyle(fontSize: 11.5, color: AppColors.mute),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key("adjust-balance-cancel"),
          onPressed: () => Navigator.pop(context),
          child: Text("Cancel", style: TextStyle(color: AppColors.mute)),
        ),
        TextButton(
          key: const Key("adjust-balance-save"),
          onPressed: preview == null ? null : _save,
          child: Text(
            "Save",
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: preview == null ? AppColors.mute : AppColors.gold,
            ),
          ),
        ),
      ],
    );
  }

  Widget _modeChip({
    required String label,
    required bool selected,
    required bool owes,
  }) {
    return ChoiceChip(
      key: Key(owes ? "adjust-balance-owes" : "adjust-balance-credit"),
      label: Text(
        label,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: selected ? AppColors.onGold : AppColors.txt,
        ),
      ),
      selected: selected,
      showCheckmark: false,
      selectedColor: AppColors.gold,
      backgroundColor: AppColors.bg,
      side: BorderSide(color: selected ? AppColors.gold : AppColors.line),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      onSelected: (_) => setState(() => _owes = owes),
    );
  }
}
