import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:lucide_flutter/lucide_flutter.dart";

import "../../../core/boxing/boxing_blocks.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/boxing_program.dart";
import "drill_name_field.dart";

/// Keys the tests tap. [id] is "total", or "block-0-rounds", "block-0-work",
/// "block-0-rest".
Key boxingStepperMinusKey(String id) => Key("boxing-$id-minus");

Key boxingStepperPlusKey(String id) => Key("boxing-$id-plus");

Key boxingStepperValueKey(String id) => Key("boxing-$id-value");

/// Total rounds, then one card per block. The blocks always add up to the
/// total. Plus or minus on the total changes the last block.
class BoxingBlocksEditor extends StatelessWidget {
  const BoxingBlocksEditor({
    super.key,
    required this.blocks,
    required this.onChanged,
  });

  final List<BoxingBlock> blocks;
  final ValueChanged<List<BoxingBlock>> onChanged;

  List<BoxingBlock> get _blocks => blocks.isEmpty
      ? const [BoxingBlock(rounds: 1, roundSeconds: 180, breakSeconds: 60)]
      : blocks;

  void _emit(List<BoxingBlock> next) {
    if (identical(next, blocks)) return;
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final list = _blocks;
    final total = boxingBlockTotal(list);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _FieldLabel("Total rounds"),
        _Stepper(
          id: "total",
          value: "$total",
          minusEnabled: total > 1,
          plusEnabled: true,
          minusLabel: "Decrease total rounds",
          plusLabel: "Increase total rounds",
          onMinus: () => _emit(changeBoxingTotal(list, -1)),
          onPlus: () => _emit(changeBoxingTotal(list, 1)),
        ),
        const SizedBox(height: 6),
        Text(
          "Plus or minus changes the last block.",
          style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.3),
        ),
        const SizedBox(height: 14),
        for (var i = 0; i < list.length; i++) ...[
          _BlockCard(
            index: i,
            blocks: list,
            onChanged: _emit,
          ),
        ],
        BtnGhost(
          key: const Key("boxing-add-block"),
          full: true,
          onPressed: () => _emit(addBoxingBlock(list)),
          child: const Text("Add block"),
        ),
      ],
    );
  }
}

class _BlockCard extends StatelessWidget {
  const _BlockCard({
    required this.index,
    required this.blocks,
    required this.onChanged,
  });

  final int index;
  final List<BoxingBlock> blocks;
  final ValueChanged<List<BoxingBlock>> onChanged;

  @override
  Widget build(BuildContext context) {
    final block = blocks[index];
    final roundId = "block-$index-rounds";
    final workId = "block-$index-work";
    final restId = "block-$index-rest";
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: BoxDecoration(
        color: AppColors.bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  boxingBlockRangeLabel(blocks, index),
                  style: TextStyle(
                    color: AppColors.gold,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (index > 0)
                TextButton(
                  key: Key("boxing-block-$index-remove"),
                  onPressed: () => onChanged(removeBoxingBlock(blocks, index)),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.mute,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(44, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text("Remove"),
                ),
            ],
          ),
          DrillNameField(
            key: ValueKey("boxing-block-$index-name"),
            value: block.drillName ?? "",
            onChanged: (name) => onChanged(renameBoxingBlock(blocks, index, name)),
          ),
          const _FieldLabel("Rounds"),
          _Stepper(
            id: roundId,
            value: "${block.rounds}",
            minusEnabled: block.rounds > 1,
            plusEnabled: true,
            minusLabel: "Fewer rounds in this block",
            plusLabel: "More rounds in this block",
            onMinus: () => onChanged(changeBlockRounds(blocks, index, -1)),
            onPlus: () => onChanged(changeBlockRounds(blocks, index, 1)),
          ),
          _FieldLabel("Round length", needed: block.workUnset),
          _Stepper(
            id: workId,
            value: block.workUnset ? "Needed" : formatBoxingClock(block.roundSeconds),
            needed: block.workUnset,
            minusEnabled: block.workUnset || block.roundSeconds > boxingMinRoundSeconds,
            plusEnabled: block.workUnset || block.roundSeconds < boxingMaxClockSeconds,
            minusLabel: "Shorter round",
            plusLabel: "Longer round",
            onMinus: () => onChanged(commitBlockRoundLength(blocks, index, -1)),
            onPlus: () => onChanged(commitBlockRoundLength(blocks, index, 1)),
          ),
          _FieldLabel("Rest", needed: block.restUnset),
          _Stepper(
            id: restId,
            value: block.restUnset ? "Needed" : formatBoxingClock(block.breakSeconds),
            needed: block.restUnset,
            minusEnabled: block.restUnset || block.breakSeconds > boxingMinRestSeconds,
            plusEnabled: block.restUnset || block.breakSeconds < boxingMaxClockSeconds,
            minusLabel: "Shorter rest",
            plusLabel: "Longer rest",
            onMinus: () => onChanged(commitBlockRest(blocks, index, -1)),
            onPlus: () => onChanged(commitBlockRest(blocks, index, 1)),
          ),
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text, {this.needed = false});

  final String text;
  final bool needed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6, top: 8),
      child: Text(
        text,
        style: TextStyle(
          color: needed ? AppColors.gold : AppColors.mute,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({
    required this.id,
    required this.value,
    required this.minusEnabled,
    required this.plusEnabled,
    required this.minusLabel,
    required this.plusLabel,
    required this.onMinus,
    required this.onPlus,
    this.needed = false,
  });

  final String id;
  final String value;
  final bool minusEnabled;
  final bool plusEnabled;
  final bool needed;
  final String minusLabel;
  final String plusLabel;
  final VoidCallback onMinus;
  final VoidCallback onPlus;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: needed ? AppColors.gold : AppColors.line, width: needed ? 1.4 : 1),
      ),
      child: Row(
        children: [
          _StepButton(
            buttonKey: boxingStepperMinusKey(id),
            icon: LucideIcons.minus,
            label: minusLabel,
            enabled: minusEnabled,
            onPressed: onMinus,
          ),
          Expanded(
            child: Text(
              value,
              key: boxingStepperValueKey(id),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: needed ? AppColors.gold : AppColors.txt,
                fontSize: 20,
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          _StepButton(
            buttonKey: boxingStepperPlusKey(id),
            icon: LucideIcons.plus,
            label: plusLabel,
            enabled: plusEnabled,
            accent: true,
            onPressed: onPlus,
          ),
        ],
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({
    required this.buttonKey,
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onPressed,
    this.accent = false,
  });

  final Key buttonKey;
  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onPressed;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final color = !enabled
        ? AppColors.mute.withValues(alpha: 0.45)
        : accent
            ? AppColors.gold
            : AppColors.txt;
    return IconButton(
      key: buttonKey,
      tooltip: label,
      onPressed: enabled
          ? () {
              HapticFeedback.selectionClick();
              onPressed();
            }
          : null,
      icon: Icon(icon, size: 18, color: color),
      style: IconButton.styleFrom(
        foregroundColor: color,
        disabledForegroundColor: AppColors.mute.withValues(alpha: 0.45),
        minimumSize: const Size(44, 44),
        fixedSize: const Size(44, 44),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}
