// Wording for the gym membership note. Keep it in step with
// supabase/functions/_shared/gymMembershipNotice.mjs.
//
// The note names the client and the dates. It does not include a phone,
// an email address, a card, or a health detail.

const _longMonths = [
  "January",
  "February",
  "March",
  "April",
  "May",
  "June",
  "July",
  "August",
  "September",
  "October",
  "November",
  "December",
];

const _shortMonths = [
  "Jan",
  "Feb",
  "Mar",
  "Apr",
  "May",
  "Jun",
  "Jul",
  "Aug",
  "Sep",
  "Oct",
  "Nov",
  "Dec",
];

final _isoDay = RegExp(r"^(\d{4})-(\d{2})-(\d{2})$");
final _emailAddress = RegExp(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}");
final _emailShape = RegExp(r"^[^@\s]+@[^@\s]+\.[^@\s]+$");

const gymEmailSignoff =
    "Coach Chris\nOne body, One life\n@onefitness.workout\nonefitnessworkout.com";

const gymFreezeSubjectDefault = "Membership freeze: {{client_name}}";
const gymCancelSubjectDefault = "Membership canceled: {{client_name}}";

const gymFreezeBodyDefault = "Hello,\n\n"
    "Please pause the \$40 a month gym membership for {{client_name}}.\n\n"
    "The freeze starts {{freeze_start}}. Please resume it on {{freeze_end}}.\n\n"
    "Thank you,\n\n"
    "$gymEmailSignoff";

const gymCancelBodyDefault = "Hello,\n\n"
    "Please cancel the \$40 a month gym membership for {{client_name}} as of {{cancellation_date}}.\n\n"
    "Thank you,\n\n"
    "$gymEmailSignoff";

/// Fills {{client_name}}, {{freeze_start}}, {{freeze_end}}, and
/// {{cancellation_date}}. Dates are written out in full. The signature
/// stays on the note when the template does not already include it.
String fillGymTemplate(
  String text, {
  required String clientName,
  String? freezeStart,
  String? freezeEnd,
  String? cancellationDate,
}) {
  final filled = text
      .replaceAll("{{client_name}}", noticeClientName(clientName))
      .replaceAll("{{freeze_start}}", freezeStart == null || !isIsoDay(freezeStart) ? "" : longDate(freezeStart))
      .replaceAll("{{freeze_end}}", freezeEnd == null || !isIsoDay(freezeEnd) ? "" : longDate(freezeEnd))
      .replaceAll(
        "{{cancellation_date}}",
        cancellationDate == null || !isIsoDay(cancellationDate) ? "" : longDate(cancellationDate),
      );
  if (filled.contains("One body, One life")) return filled.trim();
  return "${filled.trim()}\n\n$gymEmailSignoff";
}

class GymEmailTemplates {
  const GymEmailTemplates({
    required this.freezeSubject,
    required this.freezeBody,
    required this.cancelSubject,
    required this.cancelBody,
  });

  final String freezeSubject;
  final String freezeBody;
  final String cancelSubject;
  final String cancelBody;

  static const defaults = GymEmailTemplates(
    freezeSubject: gymFreezeSubjectDefault,
    freezeBody: gymFreezeBodyDefault,
    cancelSubject: gymCancelSubjectDefault,
    cancelBody: gymCancelBodyDefault,
  );

  factory GymEmailTemplates.fromMail(Map<String, dynamic>? row) {
    String pick(String key, String fallback) {
      final value = (row?[key] as String?)?.trim() ?? "";
      return value.isEmpty ? fallback : value;
    }

    return GymEmailTemplates(
      freezeSubject: pick("freeze_subject", gymFreezeSubjectDefault),
      freezeBody: pick("freeze_body", gymFreezeBodyDefault),
      cancelSubject: pick("cancel_subject", gymCancelSubjectDefault),
      cancelBody: pick("cancel_body", gymCancelBodyDefault),
    );
  }

  GymMembershipNoticeDraft freezeNote({
    required String clientId,
    required String clientName,
    required String startOn,
    required String endOn,
    bool manual = false,
  }) {
    final who = noticeClientName(clientName);
    return GymMembershipNoticeDraft(
      clientId: clientId,
      kind: "freeze",
      clientName: who,
      startOn: startOn,
      endOn: endOn,
      manual: manual,
      subject: fillGymTemplate(freezeSubject, clientName: who, freezeStart: startOn, freezeEnd: endOn),
      body: fillGymTemplate(freezeBody, clientName: who, freezeStart: startOn, freezeEnd: endOn),
    );
  }

  GymMembershipNoticeDraft cancelNote({
    required String clientId,
    required String clientName,
    required String endsOn,
    String? pendingId,
    bool manual = false,
  }) {
    final who = noticeClientName(clientName);
    return GymMembershipNoticeDraft(
      clientId: clientId,
      kind: "cancel",
      clientName: who,
      startOn: endsOn,
      endOn: endsOn,
      pendingId: pendingId,
      manual: manual,
      subject: fillGymTemplate(cancelSubject, clientName: who, cancellationDate: endsOn),
      body: fillGymTemplate(cancelBody, clientName: who, cancellationDate: endsOn),
    );
  }
}

const gymNoticePrivateError =
    "Take out any email address or phone number. EnrichFit only needs the client's name and the dates.";

class GymMembershipMail {
  const GymMembershipMail({required this.gymEmail, required this.ccEmail});

  final String gymEmail;
  final String ccEmail;

  bool get canSend => looksLikeEmail(gymEmail);
}

class GymMembershipNoticeDraft {
  const GymMembershipNoticeDraft({
    required this.clientId,
    required this.kind,
    required this.clientName,
    required this.startOn,
    required this.endOn,
    this.resumeOn,
    this.pendingId,
    this.manual = false,
    this.gymEmail = "",
    this.ccEmail = "",
    required this.subject,
    required this.body,
  });

  final String clientId;

  /// freeze, resume, pause, or cancel.
  final String kind;
  final String clientName;
  final String startOn;
  final String endOn;
  final String? resumeOn;
  final String? pendingId;

  /// A note the owner composed from Email EnrichFit, not from a freeze.
  final bool manual;
  final String gymEmail;
  final String ccEmail;
  final String subject;
  final String body;

  bool get canSend => looksLikeEmail(gymEmail);

  GymMembershipNoticeDraft withRecipients(String gymEmail, String ccEmail) =>
      GymMembershipNoticeDraft(
        clientId: clientId,
        kind: kind,
        clientName: clientName,
        startOn: startOn,
        endOn: endOn,
        resumeOn: resumeOn,
        pendingId: pendingId,
        manual: manual,
        gymEmail: gymEmail.trim(),
        ccEmail: ccEmail.trim(),
        subject: subject,
        body: body,
      );
}

class GymMembershipNotice {
  const GymMembershipNotice({
    required this.kind,
    required this.sentAt,
    this.clientName,
    this.resumeOn,
    this.endOn,
  });

  final String kind;
  final DateTime sentAt;
  final String? clientName;
  final String? resumeOn;
  final String? endOn;

  static const kinds = {"freeze", "resume", "pause", "cancel"};

  static GymMembershipNotice? fromJson(Map<String, dynamic> json) {
    final kind = json["kind"] as String?;
    final sent = DateTime.tryParse((json["sent_at"] as String?) ?? "");
    if (kind == null || !kinds.contains(kind) || sent == null) return null;
    return GymMembershipNotice(
      kind: kind,
      sentAt: sent.toUtc(),
      clientName: (json["client_name"] as String?)?.trim(),
      resumeOn: json["resume_on"] as String?,
      endOn: json["end_on"] as String?,
    );
  }
}

class GymPendingNotice {
  const GymPendingNotice({
    required this.id,
    required this.clientId,
    required this.clientName,
    required this.endsOn,
  });

  final String id;
  final String clientId;
  final String clientName;
  final String endsOn;

  static GymPendingNotice? fromJson(Map<String, dynamic> json) {
    final id = json["id"]?.toString() ?? "";
    final clientId = json["client_id"]?.toString() ?? "";
    final name = noticeClientName(json["client_name"]?.toString() ?? "");
    final ends = calendarDay(json["ends_on"]?.toString());
    if (id.isEmpty || clientId.isEmpty || ends.isEmpty) return null;
    if (json["kind"] != null && json["kind"] != "cancel") return null;
    return GymPendingNotice(id: id, clientId: clientId, clientName: name, endsOn: ends);
  }
}

bool looksLikeEmail(String value) {
  final text = value.trim();
  return text.isNotEmpty && text.length <= 200 && _emailShape.hasMatch(text);
}

/// The calendar day at the start of a stored freeze timestamp, or "" when
/// it is not a day. Freeze columns are saved as YYYY-MM-DD.
String calendarDay(String? value) {
  final text = (value ?? "").trim();
  if (text.length >= 10 && isIsoDay(text.substring(0, 10))) {
    return text.substring(0, 10);
  }
  return "";
}

bool isIsoDay(String value) {
  final match = _isoDay.firstMatch(value.trim());
  if (match == null) return false;
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  if (month < 1 || month > 12 || day < 1 || day > 31) return false;
  final date = DateTime.utc(year, month, day);
  return date.year == year && date.month == month && date.day == day;
}

String longDate(String iso) {
  final text = iso.trim();
  if (!isIsoDay(text)) throw FormatException("Dates must be YYYY-MM-DD.");
  final match = _isoDay.firstMatch(text)!;
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  return "${_longMonths[month - 1]} $day, ${match.group(1)}";
}

String noticeClientName(String name) {
  final clean = name.replaceAll(RegExp(r"\s+"), " ").trim();
  if (clean.isEmpty || clean.contains("@")) return "this client";
  return clean;
}

/// True when [resumeOn] is before the scheduled end day. The end day
/// itself is already in the freeze note, so it does not get another one.
bool unfreezeIsEarly({required String resumeOn, required String endOn}) {
  final resume = resumeOn.trim();
  final end = endOn.trim();
  if (!isIsoDay(resume) || !isIsoDay(end)) return false;
  return resume.compareTo(end) < 0;
}

String? noticePrivacyProblem(String text) {
  if (_emailAddress.hasMatch(text)) return gymNoticePrivateError;
  return null;
}

GymMembershipNoticeDraft gymFreezeDraft({
  required String clientId,
  required String clientName,
  required String startOn,
  required String endOn,
}) {
  final who = noticeClientName(clientName);
  return GymMembershipNoticeDraft(
    clientId: clientId,
    kind: "freeze",
    clientName: who,
    startOn: startOn,
    endOn: endOn,
    subject: "Membership freeze: $who",
    body: [
      "Hello,",
      "",
      "Please pause the \$40 a month gym membership for $who.",
      "",
      "The freeze starts ${longDate(startOn)}. Please resume it on ${longDate(endOn)}.",
      "",
      "Thank you,",
      "",
      gymEmailSignoff,
    ].join("\n"),
  );
}

GymMembershipNoticeDraft gymEarlyUnfreezeDraft({
  required String clientId,
  required String clientName,
  required String startOn,
  required String endOn,
  required String resumeOn,
}) {
  final who = noticeClientName(clientName);
  return GymMembershipNoticeDraft(
    clientId: clientId,
    kind: "resume",
    clientName: who,
    startOn: startOn,
    endOn: endOn,
    resumeOn: resumeOn,
    subject: "Membership unfrozen early: $who",
    body: [
      "Hello,",
      "",
      "$who's membership freeze was ended early. Please resume their gym membership from ${longDate(resumeOn)}, instead of the original end date of ${longDate(endOn)}.",
      "",
      "Thank you,",
      "",
      gymEmailSignoff,
    ].join("\n"),
  );
}

/// Type and date, for example "Freeze · Dec 14" or "Canceled · Dec 20".
String enrichFitHistoryLabel(GymMembershipNotice notice) {
  final wall = _pacificWall(notice.sentAt);
  final stamp = "${_shortMonths[wall.month - 1]} ${wall.day}";
  final early = notice.kind == "resume" &&
      notice.resumeOn != null &&
      notice.endOn != null &&
      notice.resumeOn!.compareTo(notice.endOn!) < 0;
  final type = switch (notice.kind) {
    "freeze" => "Freeze",
    "pause" => "Pause",
    "cancel" => "Canceled",
    "resume" => early ? "Unfrozen early" : "Resume",
    _ => "Note",
  };
  return "$type · $stamp";
}

/// Sent log line: type, client name, and date.
String enrichFitSentLine(GymMembershipNotice notice) {
  final wall = _pacificWall(notice.sentAt);
  final stamp = "${_shortMonths[wall.month - 1]} ${wall.day}";
  final early = notice.kind == "resume" &&
      notice.resumeOn != null &&
      notice.endOn != null &&
      notice.resumeOn!.compareTo(notice.endOn!) < 0;
  final type = switch (notice.kind) {
    "freeze" => "Freeze",
    "pause" => "Pause",
    "cancel" => "Canceled",
    "resume" => early ? "Unfrozen early" : "Resume",
    _ => "Note",
  };
  final who = noticeClientName(notice.clientName ?? "");
  return "$type · $who · $stamp";
}

/// Kept for the freeze line the profile used to show on its own.
String enrichFitNotifiedLabel(GymMembershipNotice notice) => enrichFitHistoryLabel(notice);

GymMembershipNoticeDraft gymPauseDraft({
  required String clientId,
  required String clientName,
  required String startOn,
  required String endOn,
}) {
  final who = noticeClientName(clientName);
  return GymMembershipNoticeDraft(
    clientId: clientId,
    kind: "pause",
    clientName: who,
    startOn: startOn,
    endOn: endOn,
    manual: true,
    subject: "Membership pause: $who",
    body: [
      "Hello,",
      "",
      "Please pause the \$40 a month gym membership for $who.",
      "",
      "The pause starts ${longDate(startOn)}. Please resume it on ${longDate(endOn)}.",
      "",
      "Thank you,",
      "",
      gymEmailSignoff,
    ].join("\n"),
  );
}

GymMembershipNoticeDraft gymResumeDraft({
  required String clientId,
  required String clientName,
  required String resumeOn,
}) {
  final who = noticeClientName(clientName);
  return GymMembershipNoticeDraft(
    clientId: clientId,
    kind: "resume",
    clientName: who,
    startOn: resumeOn,
    endOn: resumeOn,
    resumeOn: resumeOn,
    manual: true,
    subject: "Membership resume: $who",
    body: [
      "Hello,",
      "",
      "Please resume the \$40 a month gym membership for $who as of ${longDate(resumeOn)}.",
      "",
      "Thank you,",
      "",
      gymEmailSignoff,
    ].join("\n"),
  );
}

GymMembershipNoticeDraft gymCancelDraft({
  required String clientId,
  required String clientName,
  required String endsOn,
  String? pendingId,
}) {
  final who = noticeClientName(clientName);
  return GymMembershipNoticeDraft(
    clientId: clientId,
    kind: "cancel",
    clientName: who,
    startOn: endsOn,
    endOn: endsOn,
    pendingId: pendingId,
    manual: pendingId == null,
    subject: "Membership canceled: $who",
    body: [
      "Hello,",
      "",
      "Please cancel the \$40 a month gym membership for $who as of ${longDate(endsOn)}.",
      "",
      "Thank you,",
      "",
      gymEmailSignoff,
    ].join("\n"),
  );
}

/// What a plan change should do with a waiting cancel note.
/// A package never queues one. Undoing a scheduled membership cancel clears it.
String membershipCancelAction({
  required String oldPlanKind,
  required String newPlanKind,
  required String oldCancelsAt,
  required String newCancelsAt,
  required bool hasPending,
  bool deleted = false,
}) {
  if (deleted) return "queue";
  final wasMembership = oldPlanKind == "membership";
  final isMembership = newPlanKind == "membership";
  if (wasMembership && isMembership && oldCancelsAt.isNotEmpty && newCancelsAt.isEmpty) return "clear";
  if (isMembership && newCancelsAt.isNotEmpty && oldCancelsAt != newCancelsAt) return "queue";
  if (wasMembership && !isMembership) return hasPending ? "keep" : "queue";
  return "none";
}

DateTime _pacificWall(DateTime instant) {
  final utc = instant.toUtc();
  final start = DateTime.utc(utc.year, 3, _nthSunday(utc.year, 3, 2), 10);
  final end = DateTime.utc(utc.year, 11, _nthSunday(utc.year, 11, 1), 9);
  final daylight = !utc.isBefore(start) && utc.isBefore(end);
  final wall = utc.subtract(Duration(hours: daylight ? 7 : 8));
  return DateTime(wall.year, wall.month, wall.day);
}

int _nthSunday(int year, int month, int n) {
  final first = DateTime.utc(year, month, 1);
  final offset = (DateTime.sunday - first.weekday) % 7;
  return 1 + offset + (n - 1) * 7;
}
