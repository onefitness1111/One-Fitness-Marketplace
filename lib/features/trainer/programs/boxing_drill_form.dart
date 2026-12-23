import "package:flutter/material.dart";

import "../../../core/boxing/boxing_drills.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/exercise_def.dart";
import "../boxing/round_drill_name.dart";

/// Title and description only. Stored the same way as a custom gym exercise.
class BoxingDrillForm extends StatefulWidget {
  const BoxingDrillForm({
    super.key,
    this.initial,
    required this.onSave,
    this.onCancel,
    this.onDelete,
  });

  final ExerciseDef? initial;
  final Future<void> Function(ExerciseDef drill) onSave;
  final VoidCallback? onCancel;
  final Future<void> Function()? onDelete;

  @override
  State<BoxingDrillForm> createState() => _BoxingDrillFormState();
}

class _BoxingDrillFormState extends State<BoxingDrillForm> {
  late final TextEditingController _title = TextEditingController(text: widget.initial?.name ?? "");
  late final TextEditingController _description = TextEditingController(text: widget.initial?.description ?? "");
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = "Add a title.");
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final drill = newBoxingDrill(
      id: widget.initial?.id,
      title: title,
      description: _description.text,
    );
    try {
      await widget.onSave(drill);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = "Couldn't save — check your connection and try again.";
      });
      return;
    }
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.onCancel != null)
            BackBar(onBack: widget.onCancel!, title: widget.initial == null ? "Create boxing drill" : "Edit boxing drill"),
          if (widget.onCancel == null)
            Text(
              widget.initial == null ? "Create boxing drill" : "Edit boxing drill",
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
          const SizedBox(height: 12),
          FieldLabeled(
            label: "Title",
            child: AppField(kind: FieldKind.name, controller: _title, onChanged: (_) => setState(() => _error = null)),
          ),
          DrillNameCounter(text: _title.text),
          const SizedBox(height: 10),
          FieldLabeled(
            label: "Description",
            child: AppField(kind: FieldKind.text, controller: _description, maxLines: 3, placeholder: "What happens in the round"),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: AppColors.danger, fontWeight: FontWeight.w700)),
          ],
          const SizedBox(height: 16),
          BtnGold(full: true, onPressed: _saving ? null : _save, child: Text(_saving ? "Saving…" : "Save")),
          if (widget.onDelete != null) ...[
            const SizedBox(height: 8),
            BtnGhost(full: true, onPressed: _saving ? null : () => widget.onDelete!(), child: const Text("Delete")),
          ],
        ],
      ),
    );
  }
}
