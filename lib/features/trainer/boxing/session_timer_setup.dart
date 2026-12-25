import "package:flutter/material.dart";

import "../../../core/theme/app_colors.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/boxing_program.dart";
import "boxing_blocks_editor.dart";

/// One clock for the whole session. The coach can change the blocks
/// that were filled in from the first client's boxing day.
Future<BoxingProgram?> showSessionTimerSetup(
  BuildContext context, {
  required BoxingProgram initial,
}) {
  return showFluidSheet<BoxingProgram>(
    context: context,
    background: AppColors.card,
    builder: (ctx) => SizedBox(
      height: keyboardSheetHeight(ctx, preferred: 720),
      child: SessionTimerSetupView(initial: initial),
    ),
  );
}

/// The session clock form. Shown as a sheet before a shared boxing timer.
class SessionTimerSetupView extends StatefulWidget {
  const SessionTimerSetupView({super.key, required this.initial});

  final BoxingProgram initial;

  @override
  State<SessionTimerSetupView> createState() => _SessionTimerSetupState();
}

class _SessionTimerSetupState extends State<SessionTimerSetupView> {
  late List<BoxingBlock> _blocks = List<BoxingBlock>.of(
    widget.initial.effectiveBlocks,
  );

  void _start() {
    Navigator.of(context).pop(BoxingProgram.fromBlocks(_blocks));
  }

  @override
  Widget build(BuildContext context) {
    final gold = AppColors.statusYellow;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "SESSION TIMER",
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: gold,
              letterSpacing: 1.5,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            "Session timer",
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: AppColors.txt,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            "One clock for everyone in this session. Each person keeps their own drills. The clock follows each block, round by round.",
            style: TextStyle(fontSize: 13, color: AppColors.mute, height: 1.35),
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            decoration: BoxDecoration(
              color: AppColors.bg,
              border: Border.all(color: AppColors.line),
              borderRadius: BorderRadius.circular(12),
            ),
            child: BoxingBlocksEditor(
              blocks: _blocks,
              onChanged: (next) => setState(() => _blocks = next),
            ),
          ),
          const SizedBox(height: 16),
          BtnGold(
            full: true,
            onPressed: _start,
            child: const Text("Start timer"),
          ),
        ],
      ),
    );
  }
}
