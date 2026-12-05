import "package:flutter/material.dart";

import "../../../core/boxing/boxing_rounds.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/boxing_program.dart";
import "../../../data/models/exercise_prescription.dart";

/// What "Save" on the boxing setup applies to the day already open.
class BoxingSetupResult {
  const BoxingSetupResult({required this.program, required this.items});

  final BoxingProgram program;
  final List<ExercisePrescription> items;
}

/// Total rounds, round length, and the break, set once for the day.
/// A saved template can fill this in. Saving does not create a new program.
Future<BoxingSetupResult?> showBoxingSetupSheet(
  BuildContext context, {
  required BoxingProgram? existing,
  required List<ExercisePrescription> items,
  required Future<List<BoxingTemplate>> Function() loadTemplates,
  required Future<String?> Function(BoxingTemplate template) saveTemplate,
  bool clocksUnset = false,
}) {
  return showModalBottomSheet<BoxingSetupResult>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.card,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: SizedBox(
        height: keyboardSheetHeight(ctx),
        child: _BoxingSetupBody(
          existing: existing,
          items: items,
          loadTemplates: loadTemplates,
          saveTemplate: saveTemplate,
          clocksUnset: clocksUnset,
        ),
      ),
    ),
  );
}

class _BoxingSetupBody extends StatefulWidget {
  const _BoxingSetupBody({
    required this.existing,
    required this.items,
    required this.loadTemplates,
    required this.saveTemplate,
    required this.clocksUnset,
  });

  final BoxingProgram? existing;
  final List<ExercisePrescription> items;
  final Future<List<BoxingTemplate>> Function() loadTemplates;
  final Future<String?> Function(BoxingTemplate template) saveTemplate;
  final bool clocksUnset;

  @override
  State<_BoxingSetupBody> createState() => _BoxingSetupBodyState();
}

class _BoxingSetupBodyState extends State<_BoxingSetupBody> {
  late final TextEditingController _rounds = TextEditingController(
    text: widget.existing == null ? "15" : "${widget.existing!.totalRounds}",
  );
  late final TextEditingController _roundLength = TextEditingController(
    text: widget.existing == null
        ? "3:00"
        : (widget.clocksUnset ? "" : formatBoxingClock(widget.existing!.roundSeconds)),
  );
  late final TextEditingController _breakLength = TextEditingController(
    text: widget.existing == null
        ? "1:00"
        : (widget.clocksUnset ? "" : formatBoxingClock(widget.existing!.breakSeconds)),
  );
  late final TextEditingController _templateName = TextEditingController();
  late List<ExercisePrescription> _items = [...widget.items];
  List<BoxingTemplate> _templates = const [];
  bool _loadingTemplates = true;
  String? _error;
  bool _savingTemplate = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await widget.loadTemplates();
      if (!mounted) return;
      setState(() {
        _templates = list;
        _loadingTemplates = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingTemplates = false);
    }
  }

  @override
  void dispose() {
    _rounds.dispose();
    _roundLength.dispose();
    _breakLength.dispose();
    _templateName.dispose();
    super.dispose();
  }

  BoxingProgram? _readProgram() {
    final total = int.tryParse(_rounds.text.trim());
    final round = parseBoxingClock(_roundLength.text);
    final rest = parseBoxingClock(_breakLength.text);
    if (total == null || total < 1) {
      setState(() => _error = "Enter the total rounds, like 15.");
      return null;
    }
    if (round == null || round < 1) {
      setState(() => _error = "Enter the round length, like 3:00.");
      return null;
    }
    if (rest == null) {
      setState(() => _error = "Enter the break after every round, like 1:00.");
      return null;
    }
    final over = roundsFitMessage(total: total, used: roundsUsed(_items));
    if (over != null) {
      setState(() => _error = over);
      return null;
    }
    setState(() => _error = null);
    return BoxingProgram(totalRounds: total, roundSeconds: round, breakSeconds: rest);
  }

  void _applyTemplate(BoxingTemplate template) {
    var n = 0;
    setState(() {
      _rounds.text = "${template.program.totalRounds}";
      _roundLength.text = formatBoxingClock(template.program.roundSeconds);
      _breakLength.text = formatBoxingClock(template.program.breakSeconds);
      _items = [
        for (final item in template.items) item.toPrescription("tpl-${template.id}-${n++}"),
      ];
      _error = null;
    });
  }

  Future<void> _saveTemplate() async {
    final program = _readProgram();
    if (program == null) return;
    final name = _templateName.text.trim();
    if (name.isEmpty) {
      setState(() => _error = "Name the template so you can find it later.");
      return;
    }
    final template = BoxingTemplate(
      id: "boxing-template-${DateTime.now().microsecondsSinceEpoch}",
      name: name,
      program: program,
      items: [
        for (final item in _items)
          if ((item.rounds ?? 0) > 0)
            BoxingTemplateItem(
              name: item.name,
              rounds: item.rounds ?? 1,
              exerciseId: item.exerciseId,
              drill: item.boxingDrill,
              group: item.group,
            ),
      ],
    );
    setState(() => _savingTemplate = true);
    final failure = await widget.saveTemplate(template);
    if (!mounted) return;
    setState(() {
      _savingTemplate = false;
      if (failure == null) {
        _templates = [..._templates.where((t) => t.id != template.id), template];
        _error = null;
      } else {
        _error = failure;
      }
    });
    if (failure == null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Saved "$name" for next time.')));
    }
  }

  void _saveDay() {
    final program = _readProgram();
    if (program == null) return;
    Navigator.of(context).pop(BoxingSetupResult(program: program, items: _items));
  }

  @override
  Widget build(BuildContext context) {
    final used = roundsUsed(_items);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionLabel("Boxing program"),
          const SizedBox(height: 4),
          Text(
            "Set once for the whole day. Every drill and gym exercise on this day shares the round length and the break.",
            style: TextStyle(fontSize: 13, color: AppColors.mute, height: 1.35),
          ),
          const SizedBox(height: 14),
          if (_loadingTemplates)
            Text("Loading saved programs…", style: TextStyle(fontSize: 12, color: AppColors.mute))
          else if (_templates.isNotEmpty) ...[
            Text("LOAD A SAVED PROGRAM", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            ..._templates.map((template) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: AppCard(
                    onTap: () => _applyTemplate(template),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(template.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                              Text(
                                "${template.program.totalRounds} rounds · ${formatBoxingClock(template.program.roundSeconds)} · break ${formatBoxingClock(template.program.breakSeconds)}",
                                style: TextStyle(fontSize: 12, color: AppColors.mute),
                              ),
                            ],
                          ),
                        ),
                        Text("Load", style: TextStyle(color: AppColors.gold, fontWeight: FontWeight.w800, fontSize: 12)),
                      ],
                    ),
                  ),
                )),
            const SizedBox(height: 8),
          ],
          FieldLabeled(
            label: "Total rounds",
            child: AppField(kind: FieldKind.integer, controller: _rounds, placeholder: "15", onChanged: (_) => setState(() => _error = null)),
          ),
          const SizedBox(height: 10),
          FieldLabeled(
            label: "Round length",
            child: AppField(kind: FieldKind.measure, controller: _roundLength, placeholder: "3:00", onChanged: (_) => setState(() => _error = null)),
          ),
          const SizedBox(height: 10),
          FieldLabeled(
            label: "Break after every round",
            child: AppField(kind: FieldKind.measure, controller: _breakLength, placeholder: "1:00", onChanged: (_) => setState(() => _error = null)),
          ),
          if (_items.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              "$used rounds assigned across ${_items.length} ${_items.length == 1 ? "item" : "items"}.",
              style: TextStyle(fontSize: 12, color: AppColors.mute),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: AppColors.danger, fontSize: 13, fontWeight: FontWeight.w700, height: 1.35)),
          ],
          const SizedBox(height: 16),
          BtnGold(full: true, onPressed: _saveDay, child: const Text("Save")),
          const SizedBox(height: 18),
          Text("SAVE FOR ANOTHER CLIENT", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          AppField(kind: FieldKind.name, controller: _templateName, placeholder: "Template name"),
          const SizedBox(height: 8),
          BtnGhost(
            full: true,
            onPressed: _savingTemplate ? null : _saveTemplate,
            child: Text(_savingTemplate ? "Saving…" : "Save as template"),
          ),
        ],
      ),
    );
  }
}
