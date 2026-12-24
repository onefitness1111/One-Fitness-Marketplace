import "package:flutter/material.dart";
import "../theme/app_colors.dart";
import "app_text_field.dart";
import "sync_controller_text.dart";

/// Mirrors FormPrimitives.jsx `MiniField` — a small labeled input used in
/// compact grids (calorie budget boxes, squad payment minimums).
///
/// These boxes are nearly always numeric — sets, reps, calories, macros,
/// dollar minimums — so [kind] defaults to [FieldKind.decimal] and they
/// raise a number pad. The few that take a unit along with the number
/// ("30s", "1 mi") pass [FieldKind.measure] instead, which keeps letters
/// available.
class MiniField extends StatefulWidget {
  const MiniField({
    super.key,
    required this.label,
    required this.value,
    required this.onChange,
    this.ph,
    this.kind = FieldKind.decimal,
    this.attention = false,
  });

  final String label;
  final String value;
  final ValueChanged<String> onChange;
  final String? ph;
  final FieldKind kind;

  /// Gold edge when a template left this box blank and it still needs a value.
  final bool attention;

  @override
  State<MiniField> createState() => _MiniFieldState();
}

class _MiniFieldState extends State<MiniField> {
  late final SyncedTextController _text;

  @override
  void initState() {
    super.initState();
    _text = SyncedTextController(widget.value);
  }

  @override
  void didUpdateWidget(covariant MiniField oldWidget) {
    super.didUpdateWidget(oldWidget);
    _text.sync(widget.value);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          style: TextStyle(
            fontSize: 10,
            color: widget.attention ? AppColors.gold : AppColors.mute,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 3),
        TextField(
          controller: _text.controller,
          focusNode: _text.focusNode,
          onChanged: widget.onChange,
          keyboardType: keyboardForKind(widget.kind),
          textCapitalization: capitalizationForKind(widget.kind),
          autocorrect: autocorrectForKind(widget.kind),
          enableSuggestions: autocorrectForKind(widget.kind),
          inputFormatters: formattersForKind(widget.kind),
          // A number pad has no return key on iOS, so tapping outside is
          // the way out of it. On keyboards that do show an action key,
          // Next walks the compact grid the same way Tab would.
          onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
          textInputAction: TextInputAction.next,
          style: TextStyle(color: AppColors.txt, fontSize: 13),
          decoration: InputDecoration(
            hintText: widget.ph,
            hintStyle: TextStyle(color: AppColors.mute),
            filled: true,
            fillColor: AppColors.bg,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: widget.attention ? AppColors.gold : AppColors.line, width: widget.attention ? 1.4 : 1),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: widget.attention ? AppColors.gold : AppColors.line, width: widget.attention ? 1.4 : 1),
            ),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: AppColors.gold)),
          ),
        ),
      ],
    );
  }
}
