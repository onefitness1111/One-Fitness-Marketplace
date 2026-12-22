import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";

import "../../../core/navigation/local_back_stack.dart";
import "../../../core/programs/plan_template.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/providers/trainer_providers.dart";
import "plan_template_flow.dart";

/// Shared structure templates. Every coach sees every one. Only the coach
/// who saved a template, or the owner, can rename or delete it.
class PlanTemplatePage extends ConsumerStatefulWidget {
  const PlanTemplatePage({super.key});

  @override
  ConsumerState<PlanTemplatePage> createState() => _PlanTemplatePageState();
}

class _PlanTemplatePageState extends ConsumerState<PlanTemplatePage> {
  String? _openId;
  String? _error;
  bool _loading = true;
  MorphOrigin? _origin;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final failure = await refreshPlanTemplates(ref);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = failure;
    });
  }

  PlanTemplate? get _open {
    final id = _openId;
    if (id == null) return null;
    final matches = ref.watch(planTemplatesProvider).where((template) => template.id == id);
    return matches.isEmpty ? null : matches.first;
  }

  Future<void> _rename(PlanTemplate template) async {
    final result = await renameTemplateDialog(
      context: context,
      name: template.name,
      note: template.note ?? "",
    );
    if (result == null) return;
    try {
      await SupabaseService.renamePlanTemplate(id: template.id, name: result.name, note: result.note);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = SupabaseService.planTemplateStoreMessage(error));
      return;
    }
    final note = result.note.trim();
    ref.read(planTemplatesProvider.notifier).upsert(
          template.copyWith(name: result.name.trim(), setNote: true, note: note.isEmpty ? null : note),
        );
  }

  Future<void> _delete(PlanTemplate template) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: Text('Delete "${template.name}"?'),
        content: const Text("Programs already given to clients keep their own copy. This only removes the template."),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("Cancel")),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text("Delete")),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await SupabaseService.deletePlanTemplate(template.id);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = SupabaseService.planTemplateStoreMessage(error));
      return;
    }
    ref.read(planTemplatesProvider.notifier).remove(template.id);
    if (mounted) setState(() => _openId = null);
  }

  @override
  Widget build(BuildContext context) {
    final open = _open;
    final isOwner = ref.watch(trainerAuthProvider) == "owner";
    final viewerId = SupabaseService.currentUser?.id;
    Widget? detail;
    if (open != null) {
      final canManage = canManagePlanTemplate(
        templateCoachId: open.coachId,
        viewerId: viewerId,
        isOwner: isOwner,
      );
      detail = LocalBackScope(
        isOpen: true,
        onBack: () => setState(() {
          _openId = null;
          _origin = null;
        }),
        child: CrispEntrance(
          child: _Detail(
          template: open,
          isOwner: isOwner,
          canManage: canManage,
          onBack: () => setState(() {
            _openId = null;
            _origin = null;
          }),
          onRename: canManage ? () => _rename(open) : null,
          onDelete: canManage ? () => _delete(open) : null,
        ),
        ),
      );
    }

    final templates = ref.watch(planTemplatesProvider);
    final list = ListView(
      padding: const EdgeInsets.all(18),
      children: [
        const SectionLabel("Workout templates"),
        const SizedBox(height: 4),
        Text(kTemplateListHelp, style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.4)),
        const SizedBox(height: 14),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(_error!, style: TextStyle(color: AppColors.errorText, fontSize: 12, height: 1.4)),
          ),
        if (_loading)
          Text("Loading templates…", style: TextStyle(fontSize: 12, color: AppColors.mute))
        else if (templates.isEmpty && _error == null)
          const HintBox(text: "No templates yet. Open a client's program and choose Save as template.")
        else
          for (final template in templates)
            AppCard(
              onTapFrom: (card) => setState(() {
                _origin = MorphOrigin.capture(card, radius: AppCard.radius);
                _openId = template.id;
              }),
              child: Row(
                children: [
                  Icon(LucideIcons.clipboardList, size: 16, color: AppColors.gold),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          shownTemplateText(template.name, isOwner: isOwner),
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _subtitle(template, isOwner: isOwner),
                          style: TextStyle(fontSize: 11, color: AppColors.mute),
                        ),
                      ],
                    ),
                  ),
                  Icon(LucideIcons.chevronRight, size: 16, color: AppColors.mute),
                ],
              ),
            ),
      ],
    );
    return FluidDetailSwitch(
      origin: _origin,
      token: _openId,
      detail: detail,
      child: list,
    );
  }

  String _subtitle(PlanTemplate template, {required bool isOwner}) {
    final days = "${template.days.length} day${template.days.length == 1 ? "" : "s"}";
    final note = template.note == null ? "" : shownTemplateText(template.note!, isOwner: isOwner, empty: "");
    final credit = templateCoachCredit(template.coachName);
    final who = credit.isEmpty ? "" : shownTemplateText(credit, isOwner: isOwner, empty: "");
    return [
      days,
      "times and rest blank",
      if (note.isNotEmpty) note,
      if (who.isNotEmpty) "by $who",
    ].join(" · ");
  }
}

class _Detail extends StatelessWidget {
  const _Detail({
    required this.template,
    required this.isOwner,
    required this.canManage,
    required this.onBack,
    required this.onRename,
    required this.onDelete,
  });

  final PlanTemplate template;
  final bool isOwner;
  final bool canManage;
  final VoidCallback onBack;
  final VoidCallback? onRename;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final note = template.note == null ? "" : shownTemplateText(template.note!, isOwner: isOwner, empty: "");
    final credit = templateCoachCredit(template.coachName);
    final savedBy = credit.isEmpty ? "" : shownTemplateText(credit, isOwner: isOwner, empty: credit);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
          child: BackBar(onBack: onBack, title: shownTemplateText(template.name, isOwner: isOwner)),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              Text(
                "This is the structure only. Using it with a client makes a separate copy, and editing that copy does not change this template.",
                style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.4),
              ),
              if (note.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(note, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              ],
              if (savedBy.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  "Saved by $savedBy",
                  style: TextStyle(fontSize: 12, color: AppColors.mute),
                ),
              ],
              const SizedBox(height: 14),
              for (var i = 0; i < template.days.length; i++)
                AppCard(
                  child: Text(
                    _describeDay(template.days[i], i),
                    style: const TextStyle(fontSize: 13, height: 1.45),
                  ),
                ),
              const SizedBox(height: 8),
              if (canManage && onRename != null && onDelete != null) ...[
                BtnGold(full: true, onPressed: onRename, child: const Text("Rename")),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: onDelete,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.errorText,
                    side: BorderSide(color: AppColors.line),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: const Text("Delete template"),
                ),
              ] else
                Text(
                  "Only the coach who saved this, or the owner, can rename or delete it.",
                  style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.4),
                ),
            ],
          ),
        ),
      ],
    );
  }

  String _describeDay(Map<String, dynamic> day, int index) {
    final title = (day["title"]?.toString() ?? "").trim();
    final lines = <String>["Day ${index + 1}${title.isEmpty ? "" : " · $title"}"];
    final exercises = day["exercises"];
    if (exercises is List && exercises.isNotEmpty) {
      for (final raw in exercises) {
        if (raw is! Map) continue;
        final name = (raw["name"]?.toString() ?? "").trim();
        final bits = <String>[name.isEmpty ? "Exercise" : name];
        final sets = raw["sets"];
        final reps = raw["reps"];
        final rounds = raw["rounds"];
        if (sets != null) bits.add("$sets sets");
        if (reps is num && reps != 0) bits.add("$reps reps");
        if (rounds != null) bits.add("$rounds rounds");
        lines.add(bits.join(" · "));
      }
    } else {
      lines.add("No exercises on this day.");
    }
    final boxing = day["boxing"];
    if (boxing is Map && boxing.isNotEmpty) {
      final total = boxing["totalRounds"];
      lines.add(total == null ? "Boxing blocks" : "Boxing · $total rounds");
      lines.add("Round length and rest are blank.");
      final blocks = boxing["blocks"];
      if (blocks is List) {
        for (final block in blocks) {
          if (block is! Map) continue;
          final drill = (block["drillName"]?.toString() ?? block["name"]?.toString() ?? "").trim();
          final rounds = block["rounds"];
          final label = drill.isEmpty ? "Block" : drill;
          lines.add(rounds == null ? label : "$label · $rounds rounds");
        }
      }
    }
    return lines.join("\n");
  }
}
