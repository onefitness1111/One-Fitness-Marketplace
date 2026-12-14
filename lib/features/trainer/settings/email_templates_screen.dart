import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/utils/gym_membership_notice.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/providers/trainer_providers.dart";
import "../clients/gym_membership_notice_screen.dart";

/// Owner-only. The hamburger opens this next to Customize Platform.
/// Templates, To, and CC are gym-wide. Client names and dates are typed
/// here for one send, and are not stored as the template.
class EmailTemplatesPage extends ConsumerWidget {
  const EmailTemplatesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final names = ref.watch(trainerRosterProvider).map((c) => c.name).where((n) => n.trim().isNotEmpty).toList();
    return EmailTemplatesScreen(rosterNames: names);
  }
}

class EmailTemplatesScreen extends StatefulWidget {
  const EmailTemplatesScreen({
    super.key,
    this.rosterNames = const [],
    this.initialMail,
    this.initialTemplates,
    this.initialWaiting = const [],
    this.initialSent = const [],
    this.loadMail,
    this.loadTemplates,
    this.loadWaiting,
    this.loadSent,
    this.saveMail,
    this.saveTemplates,
    this.send,
    this.dismiss,
    this.today,
  });

  final List<String> rosterNames;
  final GymMembershipMail? initialMail;
  final GymEmailTemplates? initialTemplates;
  final List<GymPendingNotice> initialWaiting;
  final List<GymMembershipNotice> initialSent;
  final Future<GymMembershipMail> Function()? loadMail;
  final Future<GymEmailTemplates> Function()? loadTemplates;
  final Future<List<GymPendingNotice>> Function()? loadWaiting;
  final Future<List<GymMembershipNotice>> Function()? loadSent;
  final Future<void> Function(String gym, String cc)? saveMail;
  final Future<void> Function(GymEmailTemplates templates)? saveTemplates;
  final Future<void> Function(GymMembershipNoticeDraft draft, String subject, String body)? send;
  final Future<void> Function(String id)? dismiss;
  final String? today;

  @override
  State<EmailTemplatesScreen> createState() => _EmailTemplatesScreenState();
}

class _EmailTemplatesScreenState extends State<EmailTemplatesScreen> {
  late final String _today = widget.today ?? isoTodayPacific();
  int _tab = 0;
  late final TextEditingController _gym = TextEditingController(text: widget.initialMail?.gymEmail ?? "");
  late final TextEditingController _cc = TextEditingController(text: widget.initialMail?.ccEmail ?? "");
  late final TextEditingController _subject = TextEditingController();
  late final TextEditingController _body = TextEditingController();
  late final TextEditingController _name = TextEditingController();
  late final TextEditingController _start = TextEditingController(text: _today);
  late final TextEditingController _end = TextEditingController();
  late final TextEditingController _cancelOn = TextEditingController(text: _today);
  GymEmailTemplates _templates = GymEmailTemplates.defaults;
  List<GymPendingNotice> _waiting = const [];
  List<GymMembershipNotice> _sent = const [];
  GymMembershipNoticeDraft? _review;
  String? _error;
  String? _note;
  bool _busy = false;

  bool get _freeze => _tab == 0;

  @override
  void initState() {
    super.initState();
    _templates = widget.initialTemplates ?? GymEmailTemplates.defaults;
    _waiting = widget.initialWaiting;
    _sent = widget.initialSent;
    _showTemplate();
    if (widget.initialMail == null && widget.initialTemplates == null) _load();
  }

  @override
  void dispose() {
    _gym.dispose();
    _cc.dispose();
    _subject.dispose();
    _body.dispose();
    _name.dispose();
    _start.dispose();
    _end.dispose();
    _cancelOn.dispose();
    super.dispose();
  }

  void _showTemplate() {
    _subject.text = _freeze ? _templates.freezeSubject : _templates.cancelSubject;
    _body.text = _freeze ? _templates.freezeBody : _templates.cancelBody;
  }

  Future<void> _load() async {
    try {
      final mail = await (widget.loadMail ?? SupabaseService.loadGymMembershipMail)();
      final templates = await (widget.loadTemplates ?? SupabaseService.loadGymEmailTemplates)();
      final waiting = await (widget.loadWaiting ?? SupabaseService.loadGymPendingNotices)();
      final sent = await (widget.loadSent ?? SupabaseService.loadGymSentLog)();
      if (!mounted) return;
      setState(() {
        _gym.text = mail.gymEmail;
        _cc.text = mail.ccEmail;
        _templates = templates;
        _waiting = waiting;
        _sent = sent;
        _showTemplate();
      });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load these templates.");
    }
  }

  Future<void> _save() async {
    final gym = _gym.text.trim();
    final cc = _cc.text.trim();
    if (gym.isNotEmpty && !looksLikeEmail(gym)) {
      setState(() => _error = "Enter a full gym email, or leave it blank.");
      return;
    }
    if (cc.isNotEmpty && !looksLikeEmail(cc)) {
      setState(() => _error = "Enter a full CC email, or leave it blank.");
      return;
    }
    final next = _freeze
        ? GymEmailTemplates(
            freezeSubject: _subject.text.trim(),
            freezeBody: _body.text.trim(),
            cancelSubject: _templates.cancelSubject,
            cancelBody: _templates.cancelBody,
          )
        : GymEmailTemplates(
            freezeSubject: _templates.freezeSubject,
            freezeBody: _templates.freezeBody,
            cancelSubject: _subject.text.trim(),
            cancelBody: _body.text.trim(),
          );
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await (widget.saveMail ??
          (String gymEmail, String ccEmail) =>
              SupabaseService.saveGymMembershipMail(gymEmail: gymEmail, ccEmail: ccEmail))(gym, cc);
      await (widget.saveTemplates ?? SupabaseService.saveGymEmailTemplates)(next);
      if (!mounted) return;
      setState(() {
        _templates = next;
        _busy = false;
        _note = "Saved.";
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString().replaceFirst("Exception: ", "");
      });
    }
  }

  GymMembershipNoticeDraft? _composed() {
    final who = _name.text.trim();
    if (who.isEmpty) return null;
    final current = _freeze
        ? GymEmailTemplates(
            freezeSubject: _subject.text,
            freezeBody: _body.text,
            cancelSubject: _templates.cancelSubject,
            cancelBody: _templates.cancelBody,
          )
        : GymEmailTemplates(
            freezeSubject: _templates.freezeSubject,
            freezeBody: _templates.freezeBody,
            cancelSubject: _subject.text,
            cancelBody: _body.text,
          );
    if (_freeze) {
      final start = _start.text.trim().isEmpty ? _today : _start.text.trim();
      final end = _end.text.trim();
      if (!isIsoDay(start) || !isIsoDay(end)) return null;
      return current.freezeNote(clientId: who, clientName: who, startOn: start, endOn: end, manual: true);
    }
    final ends = _cancelOn.text.trim().isEmpty ? _today : _cancelOn.text.trim();
    if (!isIsoDay(ends)) return null;
    return current.cancelNote(clientId: who, clientName: who, endsOn: ends, manual: true);
  }

  Future<void> _sendComposed() async {
    final draft = _composed()?.withRecipients(_gym.text, _cc.text);
    if (draft == null) {
      setState(() => _error = _freeze
          ? "Add a client name, a start date, and an end date."
          : "Add a client name and the cancellation date.");
      return;
    }
    if (!draft.canSend) {
      setState(() => _error = "Add the gym email above before sending.");
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await (widget.send ??
          (GymMembershipNoticeDraft d, String subject, String body) => SupabaseService.sendGymMembershipNotice(
                clientId: d.clientId,
                kind: d.kind,
                startOn: d.startOn,
                endOn: d.endOn,
                resumeOn: d.resumeOn,
                pendingId: d.pendingId,
                manual: d.manual,
                subject: subject,
                text: body,
              ))(draft, draft.subject, draft.body);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _note = "Sent.";
      });
      if (widget.initialSent.isEmpty && widget.loadSent == null) {
        try {
          final sent = await SupabaseService.loadGymSentLog();
          if (mounted) setState(() => _sent = sent);
        } catch (_) {}
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString().replaceFirst("Exception: ", "");
      });
    }
  }

  void _openWaiting(GymPendingNotice notice) {
    final draft = _templates
        .cancelNote(
          clientId: notice.clientId,
          clientName: notice.clientName,
          endsOn: notice.endsOn,
          pendingId: notice.id,
        )
        .withRecipients(_gym.text, _cc.text);
    setState(() => _review = draft);
  }

  @override
  Widget build(BuildContext context) {
    final review = _review;
    if (review != null) {
      return GymMembershipNoticeScreen(
        draft: review,
        onClose: () => setState(() => _review = null),
        onSkip: () async {
          final id = review.pendingId;
          setState(() => _review = null);
          if (id == null) return;
          try {
            await (widget.dismiss ?? SupabaseService.dismissGymPendingNotice)(id);
            if (mounted) setState(() => _waiting = [for (final row in _waiting) if (row.id != id) row]);
          } catch (_) {}
        },
        onSend: (subject, body) async {
          await (widget.send ??
              (GymMembershipNoticeDraft d, String s, String b) => SupabaseService.sendGymMembershipNotice(
                    clientId: d.clientId,
                    kind: d.kind,
                    startOn: d.startOn,
                    endOn: d.endOn,
                    pendingId: d.pendingId,
                    manual: d.manual,
                    subject: s,
                    text: b,
                  ))(review, subject, body);
          if (mounted) {
            setState(() => _waiting = [for (final row in _waiting) if (row.id != review.pendingId) row]);
          }
        },
      );
    }

    final preview = _composed();
    return ColoredBox(
      color: AppColors.bg,
      child: ListView(
        key: const Key("email-templates-list"),
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 32),
        children: [
          Text("Email templates", style: TextStyle(color: AppColors.txt, fontSize: 22, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(
            "These two notes are for the whole gym, not for one client. Nothing is sent until you tap Send.",
            style: TextStyle(color: AppColors.mute, fontSize: 13, height: 1.4),
          ),
          const SizedBox(height: 16),
          const SectionLabel("To and CC"),
          const HintBox(
            text: "Every EnrichFit email uses these addresses. To is the gym. CC is you. They are not part of a client's profile.",
          ),
          const SizedBox(height: 10),
          FieldLabeled(
            label: "Gym email (EnrichFit)",
            child: AppField(controller: _gym, kind: FieldKind.email, placeholder: "Gym address"),
          ),
          const SizedBox(height: 8),
          FieldLabeled(
            label: "CC email",
            child: AppField(controller: _cc, kind: FieldKind.email, placeholder: "Copy this owner"),
          ),
          const SizedBox(height: 16),
          SegmentedToggle(
            labels: const ["Freeze", "Cancellation"],
            index: _tab,
            onChanged: (i) => setState(() {
              _tab = i;
              _showTemplate();
              _error = null;
            }),
          ),
          const SizedBox(height: 12),
          FieldLabeled(label: "Subject", child: AppField(controller: _subject)),
          const SizedBox(height: 8),
          FieldLabeled(
            label: "Body",
            child: AppField(controller: _body, minLines: 6, maxLines: 12),
          ),
          const SizedBox(height: 6),
          Text(
            _freeze
                ? "Placeholders: {{client_name}}, {{freeze_start}}, {{freeze_end}}"
                : "Placeholders: {{client_name}}, {{cancellation_date}}",
            style: TextStyle(color: AppColors.mute, fontSize: 12, height: 1.4),
          ),
          const SizedBox(height: 10),
          BtnGold(full: true, onPressed: _busy ? null : _save, child: Text(_busy ? "Saving…" : "Save")),
          const SizedBox(height: 18),
          const SectionLabel("Compose"),
          if (widget.rosterNames.isNotEmpty)
            FieldLabeled(
              label: "Pick a client",
              child: DropdownButton<String>(
                isExpanded: true,
                value: widget.rosterNames.contains(_name.text) ? _name.text : null,
                hint: const Text("Choose a name"),
                items: [
                  for (final name in widget.rosterNames) DropdownMenuItem(value: name, child: Text(name)),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _name.text = value);
                },
              ),
            ),
          const SizedBox(height: 8),
          FieldLabeled(
            label: "Client name",
            child: AppField(controller: _name, kind: FieldKind.name, onChanged: (_) => setState(() {})),
          ),
          const SizedBox(height: 8),
          if (_freeze) ...[
            FieldLabeled(label: "Freeze starts", child: AppField(controller: _start, kind: FieldKind.date, onChanged: (_) => setState(() {}))),
            const SizedBox(height: 8),
            FieldLabeled(label: "Freeze ends", child: AppField(controller: _end, kind: FieldKind.date, onChanged: (_) => setState(() {}))),
          ] else
            FieldLabeled(
              label: "Cancellation date",
              child: AppField(controller: _cancelOn, kind: FieldKind.date, onChanged: (_) => setState(() {})),
            ),
          const SizedBox(height: 12),
          const SectionLabel("Preview"),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.card,
              border: Border.all(color: AppColors.line),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              preview == null ? "Add a name and the dates to see the email." : "${preview.subject}\n\n${preview.body}",
              style: TextStyle(color: AppColors.txt, fontSize: 13, height: 1.45),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: AppColors.errorText, fontSize: 13, height: 1.4)),
          ],
          if (_note != null) ...[
            const SizedBox(height: 10),
            Text(_note!, style: TextStyle(color: AppColors.gold, fontSize: 13, fontWeight: FontWeight.w700)),
          ],
          const SizedBox(height: 12),
          BtnGold(full: true, onPressed: _busy ? null : _sendComposed, child: Text(_busy ? "Sending…" : "Send")),
          const SizedBox(height: 22),
          const SectionLabel("Waiting"),
          if (_waiting.isEmpty)
            Text("No cancel notes waiting.", style: TextStyle(color: AppColors.mute, fontSize: 13))
          else
            for (final row in _waiting)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: AppCard(
                  margin: EdgeInsets.zero,
                  onTap: () => _openWaiting(row),
                  child: Text(
                    "${row.clientName} · Canceled",
                    style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
          const SizedBox(height: 16),
          const SectionLabel("Sent"),
          if (_sent.isEmpty)
            Text("No EnrichFit emails sent yet.", style: TextStyle(color: AppColors.mute, fontSize: 13))
          else
            for (final row in _sent)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(enrichFitSentLine(row), style: TextStyle(color: AppColors.txt, fontSize: 13)),
              ),
        ],
      ),
    );
  }
}
