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
  late final TextEditingController _controller = TextEditingController(text: widget.value);

  @override
  void didUpdateWidget(DrillNameField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.value,
        selection: TextSelection.collapsed(offset: widget.value.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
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
            controller: _controller,
            placeholder: widget.placeholder,
            onChanged: widget.onChanged,
          ),
        ),
        DrillNameCounter(text: _controller.text),
      ],
    );
  }
}
