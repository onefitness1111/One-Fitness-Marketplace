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
    this.gymEmail = "",
    this.ccEmail = "",
    required this.subject,
    required this.body,
  });

  final String clientId;

  /// "freeze" or "resume". Resume is an early unfreeze only.
  final String kind;
  final String clientName;
  final String startOn;
  final String endOn;
  final String? resumeOn;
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
        gymEmail: gymEmail.trim(),
        ccEmail: ccEmail.trim(),
        subject: subject,
        body: body,
      );
}

class GymMembershipNotice {
  const GymMembershipNotice({required this.kind, required this.sentAt});

  final String kind;
  final DateTime sentAt;

  static GymMembershipNotice? fromJson(Map<String, dynamic> json) {
    final kind = json["kind"] as String?;
    final sent = DateTime.tryParse((json["sent_at"] as String?) ?? "");
    if ((kind != "freeze" && kind != "resume") || sent == null) return null;
    return GymMembershipNotice(kind: kind!, sentAt: sent.toUtc());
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

/// "EnrichFit notified Dec 14", with a short tag when it was the early
/// unfreeze so two notes on the same membership can be told apart.
String enrichFitNotifiedLabel(GymMembershipNotice notice) {
  final wall = _pacificWall(notice.sentAt);
  final stamp = "${_shortMonths[wall.month - 1]} ${wall.day}";
  if (notice.kind == "resume") {
    return "EnrichFit notified $stamp · unfrozen early";
  }
  return "EnrichFit notified $stamp";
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
