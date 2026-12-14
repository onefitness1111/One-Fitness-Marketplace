import "dart:typed_data";

import "package:flutter/material.dart";

import "../../../core/nutrition/plate_weight.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/widgets/widgets.dart";

/// The plate photo, with an optional total weight, before it is sent.
///
/// Dismissing the sheet cancels. Estimating with the weight left blank
/// sends the photo alone.
class PlatePhotoSheet extends StatefulWidget {
  const PlatePhotoSheet({super.key, required this.bytes});

  final Uint8List bytes;

  @override
  State<PlatePhotoSheet> createState() => _PlatePhotoSheetState();
}

class _PlatePhotoSheetState extends State<PlatePhotoSheet> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  var _unit = plateWeightDefaultUnit;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _amount.text.trim();
    if (text.isNotEmpty && parsePlateWeight(text, _unit) == null) {
      setState(() => _error = plateWeightInvalidMessage);
      return;
    }
    Navigator.pop(context, platePhotoSubmissionFrom(text, _unit, note: _note.text));
  }

  TextStyle _menuStyle(BuildContext context) {
    final inherited = DefaultTextStyle.of(context).style;
    return TextStyle(
      color: AppColors.txt,
      fontSize: 14,
      fontWeight: FontWeight.w700,
      fontFamily: inherited.fontFamily ?? "Roboto",
      height: 1.2,
    );
  }

  @override
  Widget build(BuildContext context) {
    final menu = _menuStyle(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionLabel("Plate photo"),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: AppColors.bg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.line),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(9),
                  child: Image.memory(
                    widget.bytes,
                    height: 150,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const SizedBox(height: 150),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                platePhotoVisibilityHint,
                key: const Key("plate-photo-hint"),
                style: TextStyle(fontSize: 12.5, height: 1.35, color: AppColors.mute),
              ),
              const SizedBox(height: 14),
              Text(
                plateNoteLabel,
                key: const Key("plate-note-label"),
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.txt),
              ),
              const SizedBox(height: 4),
              Text(
                plateNoteHint,
                key: const Key("plate-note-hint"),
                style: TextStyle(fontSize: 12.5, height: 1.35, color: AppColors.mute),
              ),
              const SizedBox(height: 8),
              AppField(
                key: const Key("plate-note"),
                controller: _note,
                minLines: 3,
                maxLines: 4,
                maxLength: plateNoteMaxChars,
              ),
              const SizedBox(height: 14),
              Text(
                "Total weight",
                key: const Key("plate-weight-label"),
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.txt),
              ),
              const SizedBox(height: 4),
              Text(
                plateWeightOptionalHint,
                style: TextStyle(fontSize: 12.5, height: 1.35, color: AppColors.mute),
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: AppField(
                      key: const Key("plate-weight-amount"),
                      controller: _amount,
                      kind: FieldKind.decimal,
                      placeholder: "Weight",
                      onChanged: (_) {
                        if (_error != null) setState(() => _error = null);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 84,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: AppColors.bg,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppColors.line),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            key: const Key("plate-weight-unit"),
                            value: _unit,
                            isExpanded: true,
                            dropdownColor: AppColors.card,
                            style: menu,
                            items: [
                              for (final unit in plateWeightUnits)
                                DropdownMenuItem(value: unit, child: Text(unit, style: menu)),
                            ],
                            onChanged: (value) => setState(() => _unit = value ?? _unit),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: TextStyle(fontSize: 12.5, height: 1.35, color: AppColors.errorText)),
              ],
              const SizedBox(height: 14),
              BtnGold(
                key: const Key("plate-estimate"),
                full: true,
                onPressed: _submit,
                child: const Text("Estimate plate"),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
