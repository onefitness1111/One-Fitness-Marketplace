import "package:flutter/material.dart";

import "../../../core/widgets/widgets.dart";
import "round_drill_name.dart";

/// A drill name with a live "Heavy bag  9 / 13" counter.
///
/// Past the ideal length the line turns to a warning. The name is still saved.
class DrillNameField extends StatefulWidget {
  const DrillNameField({
    super.key,
    required this.value,
    required this.onChanged,
    this.label = "Drill name",
    this.placeholder = "Heavy bag",
  });

  final String value;
  final ValueChanged<String> onChanged;
  final String label;
  final String placeholder;

  @override
  State<DrillNameField> createState() => _DrillNameFieldState();
}

class _DrillNameFieldState extends State<DrillNameField> {
  late final SyncedTextController _text;

  @override
  void initState() {
    super.initState();
    _text = SyncedTextController(widget.value);
  }

  @override
  void didUpdateWidget(DrillNameField oldWidget) {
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
        FieldLabeled(
          label: widget.label,
          child: AppField(
            kind: FieldKind.name,
            controller: _text.controller,
            focusNode: _text.focusNode,
            placeholder: widget.placeholder,
            onChanged: widget.onChanged,
          ),
        ),
        DrillNameCounter(text: _text.controller.text),
      ],
    );
  }
}
