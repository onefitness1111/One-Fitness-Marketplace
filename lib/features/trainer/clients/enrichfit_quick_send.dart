import "package:flutter/material.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/utils/gym_membership_notice.dart";
import "../../../core/widgets/widgets.dart";

/// Owner-only. Pick pause, resume, or cancel, then the review screen.
class EnrichFitQuickSend extends StatefulWidget {
  const EnrichFitQuickSend({
    super.key,
    required this.clientId,
    required this.clientName,
    required this.onDraft,
    required this.onCancel,
    this.today,
  });

  final String clientId;
  final String clientName;
  final ValueChanged<GymMembershipNoticeDraft> onDraft;
  final VoidCallback onCancel;
  final String? today;

  @override
  State<EnrichFitQuickSend> createState() => _EnrichFitQuickSendState();
}

class _EnrichFitQuickSendState extends State<EnrichFitQuickSend> {
  String _choice = "pause";
  late final String _today = widget.today ?? isoTodayPacific();
  late final TextEditingController _start = TextEditingController(text: _today);
  late final TextEditingController _end = TextEditingController();
  late final TextEditingController _one = TextEditingController(text: _today);
  String? _error;

  @override
  void dispose() {
    _start.dispose();
    _end.dispose();
    _one.dispose();
    super.dispose();
  }

  void _continue() {
    try {
      final draft = switch (_choice) {
        "resume" => gymResumeDraft(
            clientId: widget.clientId,
            clientName: widget.clientName,
            resumeOn: _one.text.trim().isEmpty ? _today : _one.text.trim(),
          ),
        "cancel" => gymCancelDraft(
            clientId: widget.clientId,
            clientName: widget.clientName,
            endsOn: _one.text.trim().isEmpty ? _today : _one.text.trim(),
          ),
        _ => gymPauseDraft(
            clientId: widget.clientId,
            clientName: widget.clientName,
            startOn: _start.text.trim().isEmpty ? _today : _start.text.trim(),
            endOn: _end.text.trim(),
          ),
      };
      if (_choice == "pause" && !isIsoDay(_end.text.trim())) {
        setState(() => _error = "Add the date the pause should end.");
        return;
      }
      widget.onDraft(draft);
    } on FormatException {
      setState(() => _error = "Use dates like YYYY-MM-DD.");
    }
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.bg,
      child: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Text(
            "Email EnrichFit",
            style: TextStyle(color: AppColors.txt, fontSize: 22, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            "Nothing is sent until you tap Send on the next screen.",
            style: TextStyle(color: AppColors.mute, fontSize: 13, height: 1.4),
          ),
          const SizedBox(height: 16),
          _Choice(
            label: "Pause",
            detail: "Ask them to pause the \$40 membership between two dates.",
            selected: _choice == "pause",
            onTap: () => setState(() => _choice = "pause"),
          ),
          _Choice(
            label: "Resume",
            detail: "Ask them to resume the \$40 membership.",
            selected: _choice == "resume",
            onTap: () => setState(() => _choice = "resume"),
          ),
          _Choice(
            label: "Cancel membership",
            detail: "Ask them to cancel the \$40 membership as of a date.",
            selected: _choice == "cancel",
            onTap: () => setState(() => _choice = "cancel"),
          ),
          const SizedBox(height: 8),
          if (_choice == "pause") ...[
            FieldLabeled(label: "Pause starts", child: AppField(kind: FieldKind.date, controller: _start)),
            const SizedBox(height: 8),
            FieldLabeled(label: "Resume on", child: AppField(kind: FieldKind.date, controller: _end)),
          ] else
            FieldLabeled(
              label: _choice == "cancel" ? "Cancel as of" : "Resume as of",
              child: AppField(kind: FieldKind.date, controller: _one),
            ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: AppColors.errorText, fontSize: 13)),
          ],
          const SizedBox(height: 16),
          BtnGold(full: true, onPressed: _continue, child: const Text("Review email")),
          const SizedBox(height: 8),
          BtnGhost(full: true, onPressed: widget.onCancel, child: const Text("Back")),
        ],
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.detail,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String detail;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TapHighlight(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.card,
            border: Border.all(color: selected ? AppColors.gold : AppColors.line, width: selected ? 1.5 : 1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w800, fontSize: 15)),
              const SizedBox(height: 2),
              Text(detail, style: TextStyle(color: AppColors.mute, fontSize: 12, height: 1.4)),
            ],
          ),
        ),
      ),
    );
  }
}
