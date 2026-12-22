import "package:flutter/material.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/gym_membership_notice.dart";
import "../../../core/widgets/widgets.dart";

/// The owner reviews the gym note, edits the wording, then taps Send or
/// Skip. Skip sends nothing. Coaches are not shown this screen.
class GymMembershipNoticeScreen extends StatefulWidget {
  const GymMembershipNoticeScreen({
    super.key,
    required this.draft,
    required this.onSend,
    required this.onClose,
    this.onSkip,
  });

  final GymMembershipNoticeDraft draft;
  final Future<void> Function(String subject, String body) onSend;
  final VoidCallback onClose;

  /// Skip. When omitted, it only closes. A waiting cancel note passes a
  /// callback that also removes that note.
  final VoidCallback? onSkip;

  @override
  State<GymMembershipNoticeScreen> createState() =>
      _GymMembershipNoticeScreenState();
}

class _GymMembershipNoticeScreenState extends State<GymMembershipNoticeScreen> {
  late final TextEditingController _subject = TextEditingController(
    text: widget.draft.subject,
  );
  late final TextEditingController _body = TextEditingController(
    text: widget.draft.body,
  );
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _subject.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy || !widget.draft.canSend) return;
    final subject = _subject.text.trim();
    final body = _body.text.trim();
    if (subject.isEmpty || body.isEmpty) {
      setState(() => _error = "Add a subject and a message.");
      return;
    }
    final leaked = noticePrivacyProblem("$subject\n$body");
    if (leaked != null) {
      setState(() => _error = leaked);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSend(subject, body);
      if (!mounted) return;
      widget.onClose();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString().replaceFirst("Exception: ", "");
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final draft = widget.draft;
    final missingGym = !draft.canSend;
    final early = draft.kind == "resume" &&
        draft.resumeOn != null &&
        draft.resumeOn!.compareTo(draft.endOn) < 0;
    final title = switch (draft.kind) {
      "pause" => "Review pause email",
      "cancel" => "Review cancel email",
      "resume" => early ? "Review unfreeze email" : "Review resume email",
      _ => "Review freeze email",
    };
    return ColoredBox(
      color: AppColors.bg,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
        children: [
          Text(
            title,
            style: TextStyle(
              color: AppColors.txt,
              fontSize: 22,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            "Nothing is sent until you tap Send.",
            style: TextStyle(color: AppColors.mute, fontSize: 13, height: 1.4),
          ),
          if (missingGym) ...[
            const SizedBox(height: 12),
            Text(
              "Add the gym email in Customize Platform. Nothing can be sent until that address is saved.",
              style: TextStyle(
                color: AppColors.errorText,
                fontSize: 13,
                height: 1.4,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          const SizedBox(height: 16),
          _AddressLine(
            label: "To",
            value: missingGym ? "Not set" : draft.gymEmail,
            missing: missingGym,
          ),
          const SizedBox(height: 8),
          _AddressLine(
            label: "CC",
            value: looksLikeEmail(draft.ccEmail) ? draft.ccEmail : "Not set",
            missing: !looksLikeEmail(draft.ccEmail),
          ),
          if (!looksLikeEmail(draft.ccEmail)) ...[
            const SizedBox(height: 6),
            Text(
              "Add a CC email in Customize Platform if you want a copy.",
              style: TextStyle(
                color: AppColors.mute,
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ],
          const SizedBox(height: 14),
          FieldLabeled(
            label: "Subject",
            child: AppField(controller: _subject, kind: FieldKind.text),
          ),
          const SizedBox(height: 10),
          FieldLabeled(
            label: "Message",
            child: AppField(
              controller: _body,
              kind: FieldKind.text,
              minLines: 8,
              maxLines: 16,
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TextStyle(
                color: AppColors.errorText,
                fontSize: 13,
                height: 1.4,
              ),
            ),
          ],
          const SizedBox(height: 16),
          SwipeToConfirmSlider(
            label: "Send",
            successLabel: "Sent",
            enabled: !missingGym && !_busy,
            busy: _busy,
            onConfirmed: missingGym || _busy ? null : _send,
          ),
          const SizedBox(height: 8),
          BtnGhost(
            full: true,
            onPressed: _busy ? null : (widget.onSkip ?? widget.onClose),
            child: const Text("Skip"),
          ),
        ],
      ),
    );
  }
}

class _AddressLine extends StatelessWidget {
  const _AddressLine({
    required this.label,
    required this.value,
    required this.missing,
  });

  final String label;
  final String value;
  final bool missing;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 36,
            child: Text(
              label,
              style: TextStyle(
                color: AppColors.mute,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                color: missing ? AppColors.mute : AppColors.txt,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The profile line, for example "EnrichFit notified Dec 14".
class EnrichFitNotifiedText extends StatelessWidget {
  const EnrichFitNotifiedText({super.key, required this.notice});

  final GymMembershipNotice notice;

  @override
  Widget build(BuildContext context) {
    return Text(
      enrichFitHistoryLabel(notice),
      style: TextStyle(
        fontSize: 11,
        color: AppColors.gold,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}
