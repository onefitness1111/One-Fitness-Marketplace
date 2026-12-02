import "package:flutter/material.dart";

import "../../../core/theme/app_colors.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/boxing_program.dart";

/// One clock for the whole session. The coach can change the numbers
/// that were filled in from the first client's boxing day.
Future<BoxingProgram?> showSessionTimerSetup(
  BuildContext context, {
  required BoxingProgram initial,
}) {
  return showModalBottomSheet<BoxingProgram>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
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
  late final TextEditingController _rounds = TextEditingController(text: "${widget.initial.totalRounds}");
  late final TextEditingController _roundLength = TextEditingController(text: formatBoxingClock(widget.initial.roundSeconds));
  late final TextEditingController _breakLength = TextEditingController(text: formatBoxingClock(widget.initial.breakSeconds));
  String? _error;

  @override
  void dispose() {
    _rounds.dispose();
    _roundLength.dispose();
    _breakLength.dispose();
    super.dispose();
  }

  void _start() {
    final total = int.tryParse(_rounds.text.trim());
    final roundSeconds = parseBoxingClock(_roundLength.text);
    final breakSeconds = parseBoxingClock(_breakLength.text);
    if (total == null || total < 1) {
      setState(() => _error = "Enter the total rounds, like 8.");
      return;
    }
    if (roundSeconds == null || roundSeconds < 1) {
      setState(() => _error = "Enter the round length, like 3:00.");
      return;
    }
    if (breakSeconds == null) {
      setState(() => _error = "Enter the break, like 1:00. Use 0:00 for no break.");
      return;
    }
    Navigator.of(context).pop(BoxingProgram(
      totalRounds: total,
      roundSeconds: roundSeconds,
      breakSeconds: breakSeconds,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.line,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            "Session timer",
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.txt),
          ),
          const SizedBox(height: 6),
          Text(
            "One clock for everyone in this session. Each person keeps their own drills.",
            style: TextStyle(fontSize: 13, color: AppColors.mute, height: 1.35),
          ),
          const SizedBox(height: 16),
          FieldLabeled(
            label: "Total rounds",
            child: AppField(
              kind: FieldKind.integer,
              controller: _rounds,
              placeholder: "8",
              onChanged: (_) => setState(() => _error = null),
            ),
          ),
          const SizedBox(height: 10),
          FieldLabeled(
            label: "Round length",
            child: AppField(
              kind: FieldKind.measure,
              controller: _roundLength,
              placeholder: "3:00",
              onChanged: (_) => setState(() => _error = null),
            ),
          ),
          const SizedBox(height: 10),
          FieldLabeled(
            label: "Break between rounds",
            child: AppField(
              kind: FieldKind.measure,
              controller: _breakLength,
              placeholder: "1:00",
              onChanged: (_) => setState(() => _error = null),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: TextStyle(color: AppColors.danger, fontSize: 13, fontWeight: FontWeight.w700, height: 1.35),
            ),
          ],
          const SizedBox(height: 16),
          BtnGold(full: true, onPressed: _start, child: const Text("Start timer")),
        ],
      ),
    );
  }
}
