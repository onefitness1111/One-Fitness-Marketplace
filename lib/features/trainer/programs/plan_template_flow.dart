import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../../core/programs/plan_template.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/ai_visibility.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/program_day.dart";
import "../../../data/models/saved_program.dart";
import "../../../data/providers/client_providers.dart";
import "../../../data/providers/trainer_providers.dart";

int _stamp = 0;

String _freshId(String prefix) => "$prefix-${DateTime.now().microsecondsSinceEpoch}-${_stamp++}";

String _coachName(WidgetRef ref) {
  final auth = ref.read(trainerAuthProvider);
  if (auth == "owner") return "Owner";
  final me = ref.read(trainersProvider).where((trainer) => trainer.id == auth);
  return me.isEmpty ? "Coach" : me.first.displayTitle;
}

/// Loads the signed-in coach's templates, or every template when the viewer
/// is the owner. Returns a message when the load fails.
Future<String?> refreshPlanTemplates(WidgetRef ref) async {
  try {
    final rows = await SupabaseService.loadPlanTemplates();
    ref.read(planTemplatesProvider.notifier).setAll(rows);
    return null;
  } catch (error) {
    return SupabaseService.planTemplateStoreMessage(error);
  }
}

String shownTemplateText(String text, {required bool isOwner, String empty = "Template"}) {
  final clean = ownerOnlyAiText(text, isOwner: isOwner);
  if (clean.trim().isEmpty) return empty;
  return clean;
}

/// Asks for a title and an optional note, then stores a structure-only copy
/// of [days]. The client's program is not changed.
Future<void> saveProgramDaysAsTemplate({
  required BuildContext context,
  required WidgetRef ref,
  required List<ProgramDay> days,
}) async {
  if (days.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text("Add the days first, then save them as a template.")),
    );
    return;
  }
  final result = await showDialog<({String name, String note})>(
    context: context,
    builder: (ctx) => const _NameNoteDialog(
      title: "Save as template",
      help: kTemplateSaveHelp,
      namePlaceholder: "Template title",
      notePlaceholder: "Note, optional. Lower back pain beginner",
      confirmLabel: "Save template",
    ),
  );
  if (result == null || !context.mounted) return;
  final coachId = SupabaseService.currentUser?.id;
  if (coachId == null || coachId.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text("Sign in again before saving a template.")),
    );
    return;
  }
  final template = captureProgramAsTemplate(
    program: SavedProgram(id: "source", name: result.name, programDays: days),
    name: result.name,
    note: result.note,
    coachId: coachId,
    coachName: _coachName(ref),
    id: _freshId("template"),
    createdAt: DateTime.now().toUtc().toIso8601String(),
    newId: () => _freshId("day"),
  );
  try {
    await SupabaseService.insertPlanTemplate(template);
  } catch (error) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(SupabaseService.planTemplateStoreMessage(error))),
    );
    return;
  }
  ref.read(planTemplatesProvider.notifier).upsert(template);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text('Saved "${template.name}". Times and rest were left blank.')),
  );
}

/// Picks any saved template. Null when they dismiss the sheet.
Future<PlanTemplate?> pickPlanTemplate({
  required BuildContext context,
  required WidgetRef ref,
}) async {
  final failure = await refreshPlanTemplates(ref);
  if (!context.mounted) return null;
  final templates = ref.read(planTemplatesProvider);
  return showModalBottomSheet<PlanTemplate>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.card,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(ctx).height * 0.6,
          child: _TemplatePicker(templates: templates, failure: failure),
        ),
      ),
    ),
  );
}

String _pickerLine(PlanTemplate template) {
  final days = "${template.days.length} day${template.days.length == 1 ? "" : "s"}";
  final who = templateCoachCredit(template.coachName);
  return [
    days,
    "times and rest blank",
    if (who.isNotEmpty) "by $who",
  ].join(" · ");
}

class _TemplatePicker extends StatelessWidget {
  const _TemplatePicker({required this.templates, required this.failure});

  final List<PlanTemplate> templates;
  final String? failure;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        const SectionLabel("Start from template"),
        const SizedBox(height: 6),
        Text(kTemplateUseHelp, style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.4)),
        const SizedBox(height: 12),
        if (failure != null)
          Text(failure!, style: TextStyle(color: AppColors.errorText, fontSize: 12, height: 1.4))
        else if (templates.isEmpty)
          const HintBox(text: "No templates yet. Open a client's program and choose Save as template.")
        else
          for (final template in templates)
            AppCard(
              onTap: () => Navigator.of(context).pop(template),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(template.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                  if (template.note != null && template.note!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(template.note!, style: TextStyle(fontSize: 12, color: AppColors.mute)),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      _pickerLine(template),
                      style: TextStyle(fontSize: 11, color: AppColors.mute),
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}

class _NameNoteDialog extends StatefulWidget {
  const _NameNoteDialog({
    required this.title,
    required this.help,
    required this.namePlaceholder,
    required this.notePlaceholder,
    required this.confirmLabel,
    this.initialName = "",
    this.initialNote = "",
  });

  final String title;
  final String help;
  final String namePlaceholder;
  final String notePlaceholder;
  final String confirmLabel;
  final String initialName;
  final String initialNote;

  @override
  State<_NameNoteDialog> createState() => _NameNoteDialogState();
}

class _NameNoteDialogState extends State<_NameNoteDialog> {
  late final TextEditingController _name = TextEditingController(text: widget.initialName);
  late final TextEditingController _note = TextEditingController(text: widget.initialNote);
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _note.dispose();
    super.dispose();
  }

  void _submit() {
    final error = templateNameError(_name.text);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop((name: _name.text.trim(), note: _note.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.card,
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.help, style: TextStyle(fontSize: 13, color: AppColors.mute, height: 1.4)),
          const SizedBox(height: 12),
          AppField(kind: FieldKind.name, controller: _name, placeholder: widget.namePlaceholder),
          const SizedBox(height: 8),
          AppField(kind: FieldKind.text, controller: _note, placeholder: widget.notePlaceholder),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, style: TextStyle(color: AppColors.errorText, fontSize: 12)),
            ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text("Cancel")),
        TextButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}

/// Rename dialog used by the template list. Returns the new title and note.
Future<({String name, String note})?> renameTemplateDialog({
  required BuildContext context,
  required String name,
  required String note,
}) {
  return showDialog<({String name, String note})>(
    context: context,
    builder: (ctx) => _NameNoteDialog(
      title: "Rename template",
      help: "The title is required. The note is optional. The days and blocks stay as they are.",
      namePlaceholder: "Template title",
      notePlaceholder: "Note, optional",
      confirmLabel: "Save",
      initialName: name,
      initialNote: note,
    ),
  );
}
