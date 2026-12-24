/// Maps a push payload to the screen it should open.
///
/// Payloads arrive as string maps (FCM). Older sends often have only a
/// title, so a missing type is inferred from that title. A type this build
/// does not know, or a payload with nothing usable, opens the home screen.
/// Nothing here throws.
class NotificationTarget {
  const NotificationTarget({
    required this.screen,
    this.clientId,
    this.threadId,
    this.bookingId,
    this.date,
    this.slot,
    this.trainerId,
    this.formKey,
    this.challengeId,
    this.badgeKey,
    this.planId,
    this.messageId,
    this.openSmsPrompt = false,
    this.openAppUpdateNotice = false,
    this.announcementId,
    this.announcementUrl,
    this.announcementBody,
    this.teamChat = false,
    this.fallback = false,
  });

  /// Client screen key or staff mode key. Always one the shell already shows.
  final String screen;
  final String? clientId;
  final String? threadId;
  final String? bookingId;
  final String? date;
  final int? slot;
  final String? trainerId;
  final String? formKey;
  final String? challengeId;
  final String? badgeKey;
  final String? planId;
  final String? messageId;
  final bool openSmsPrompt;
  final bool openAppUpdateNotice;
  final String? announcementId;
  final String? announcementUrl;
  final String? announcementBody;
  final bool teamChat;
  final bool fallback;

  static const home = NotificationTarget(screen: "dashboard", fallback: true);
}

/// Fills a title or body the OS carried on the notification block when the
/// data map left them out. Existing keys win.
Map<String, dynamic> enrichNotificationData(
  Map<String, dynamic> data, {
  String? title,
  String? body,
}) {
  final out = Map<String, dynamic>.from(data);
  void fill(String key, String? value) {
    final existing = out[key]?.toString().trim() ?? "";
    final next = value?.trim() ?? "";
    if (existing.isEmpty && next.isNotEmpty) out[key] = next;
  }

  fill("title", title);
  fill("body", body);
  return out;
}

/// String map for [send-push]. Null and blank values are dropped.
Map<String, String> notificationFields(String type, [Map<String, String?> extra = const {}]) {
  final out = <String, String>{"type": type};
  extra.forEach((key, value) {
    final text = value?.trim() ?? "";
    if (text.isNotEmpty) out[key] = text;
  });
  return out;
}

/// [role] is the signed-in role: "client", "coach", or "owner".
NotificationTarget routeNotification(Map<String, dynamic> raw, {required String? role}) {
  try {
    return _route(raw, role);
  } catch (_) {
    return NotificationTarget.home;
  }
}

NotificationTarget _route(Map<String, dynamic> raw, String? role) {
  final staff = role == "coach" || role == "owner";
  final client = role == "client";
  if (!staff && !client) return NotificationTarget.home;

  final type = _canonicalType(raw);
  final clientId = _field(raw, const ["client_id", "clientId"]);
  final threadId = _field(raw, const ["thread_id", "threadId", "trainer_id", "trainerId", "coach_id", "coachId"]);
  final bookingId = _field(raw, const ["booking_id", "bookingId"]);
  final date = _field(raw, const ["date", "session_date", "sessionDate"]);
  final trainerId = _field(raw, const ["trainer_id", "trainerId", "coach_id", "coachId"]);
  final formKey = _field(raw, const ["form_key", "formKey"]);
  final challengeId = _field(raw, const ["challenge_id", "challengeId"]);
  final badgeKey = _field(raw, const ["badge_key", "badgeKey"]);
  final planId = _field(raw, const ["plan_id", "planId"]);
  final messageId = _field(raw, const ["message_id", "messageId"]);
  final slot = _slot(raw);
  final program = (_field(raw, const ["program", "program_kind", "programKind"]) ?? type ?? "").toLowerCase();

  NotificationTarget target({
    required String screen,
    String? useClient,
    String? useThread,
    bool sms = false,
    bool updateNotice = false,
    bool team = false,
    bool fallback = false,
  }) {
    return NotificationTarget(
      screen: screen,
      clientId: useClient ?? clientId,
      threadId: useThread ?? threadId,
      bookingId: bookingId,
      date: date,
      slot: slot,
      trainerId: trainerId,
      formKey: formKey,
      challengeId: challengeId,
      badgeKey: badgeKey,
      planId: planId,
      messageId: messageId,
      openSmsPrompt: sms,
      openAppUpdateNotice: updateNotice,
      announcementId: updateNotice ? _field(raw, const ["announcement_id", "announcementId"]) : null,
      announcementUrl: updateNotice ? _field(raw, const ["url", "announcement_url", "announcementUrl"]) : null,
      announcementBody: updateNotice ? _field(raw, const ["body", "text", "message"]) : null,
      teamChat: team,
      fallback: fallback,
    );
  }

  if (type == null) return target(screen: "dashboard", fallback: true);

  if (type == "broadcast") {
    if (staff) return target(screen: "chat");
    return target(screen: "chat", useThread: threadId ?? "business");
  }
  if (_chat.contains(type)) {
    if (staff) return target(screen: "chat", useClient: clientId);
    return target(screen: "chat");
  }
  if (_team.contains(type)) {
    if (!staff) return target(screen: "dashboard", fallback: true);
    return target(screen: "chat", team: true, useThread: threadId);
  }
  if (_booking.contains(type)) {
    if (staff) return target(screen: "schedule");
    return target(screen: date != null || bookingId != null ? "day" : "booking");
  }
  if (_waitlist.contains(type)) {
    return target(screen: staff ? "waitlist" : "booking");
  }
  if (_intake.contains(type)) {
    if (staff) return target(screen: clientId != null ? "clients" : "dashboard", useClient: clientId);
    return target(screen: "forms");
  }
  if (_program.contains(type)) {
    if (staff) return target(screen: clientId != null ? "clients" : "dashboard", useClient: clientId);
    final nutrition = program.contains("nutrition") || type.contains("nutrition");
    return target(screen: nutrition ? "nutrition" : "plans");
  }
  if (_badges.contains(type)) {
    if (staff) return target(screen: clientId != null ? "clients" : "dashboard", useClient: clientId);
    return target(screen: "badges");
  }
  if (_progress.contains(type)) {
    if (staff) return target(screen: clientId != null ? "clients" : "dashboard", useClient: clientId);
    return target(screen: "progress");
  }
  if (type == "sessions-low" || type == "sessions-used-up") {
    if (staff) return target(screen: clientId != null ? "clients" : "dashboard", useClient: clientId);
    return target(screen: "memberships");
  }
  if (type == "quiet-nudge" || type == "quiet") {
    if (staff) return target(screen: clientId != null ? "clients" : "dashboard", useClient: clientId);
    return target(screen: "habits");
  }
  if (_habits.contains(type)) {
    return target(screen: staff ? "dashboard" : "habits", fallback: staff);
  }
  if (_challenges.contains(type)) {
    return target(screen: "challenges");
  }
  if (_squad.contains(type)) {
    return target(screen: staff ? "dashboard" : "squad", fallback: staff);
  }
  if (_money.contains(type)) {
    if (role == "owner") return target(screen: "collect");
    if (role == "coach") return target(screen: clientId != null ? "clients" : "dashboard", useClient: clientId);
    return target(screen: "memberships");
  }
  if (_requests.contains(type)) {
    if (client && (type.contains("freeze") || type.contains("membership"))) {
      return target(screen: "memberships");
    }
    return target(screen: staff ? "requests" : "dashboard");
  }
  if (_payout.contains(type)) {
    if (role == "coach") return target(screen: "mypay");
    if (role == "owner") return target(screen: "reports");
    return target(screen: "dashboard");
  }
  if (type == "sms-opt-in" || type == "sms-optin") {
    return target(screen: "dashboard", sms: client);
  }
  if (type == "beep") return target(screen: "dashboard");
  if (type == "signup") {
    if (staff) return target(screen: clientId != null ? "clients" : "dashboard", useClient: clientId);
    return target(screen: "dashboard");
  }
  if (type == "app-update") {
    return target(screen: "dashboard", updateNotice: client);
  }
  if (_home.contains(type) || type == "announcement") {
    return target(screen: "dashboard");
  }
  if (type == "moderation" || type == "report" || type == "block") {
    return target(screen: "dashboard");
  }
  return target(screen: "dashboard", fallback: true);
}

const _chat = {"chat", "message", "new-message", "broadcast", "staff-message"};
const _team = {"team-chat", "team-message", "staff-chat"};
const _booking = {
  "booking",
  "booking-confirmed",
  "session-booked",
  "session",
  "session-reminder",
  "rescheduled",
  "session-moved",
  "session-updated",
  "appointment-canceled",
  "appointment-cancelled",
  "cancel",
  "cancelled",
  "canceled",
  "late-cancel",
  "early-cancel",
  "no-show",
  "noshow",
  "noshow-fee",
  "unmarked",
  "unmarked-session",
  "unmarked-36h",
  "session-filled",
  "coach-unavailable",
  "session-cancelled",
  "session-canceled",
};
const _waitlist = {"waitlist", "waitlist-joined", "waitlist-offer", "waitlist-expired", "waitlist-taken"};
const _intake = {"incomplete-intake", "intake", "intake-gap"};
const _program = {"program", "plan", "program-assigned", "program-updated", "workout-plan", "nutrition-plan"};
const _badges = {"badge", "merit-badge", "milestone", "achievement"};
const _progress = {"progress", "measurement", "photo", "comment", "coach-comment", "goal-reached", "pr", "personal-record", "monthly-progress", "progress-report"};
const _habits = {"habit", "habit-reminder"};
const _challenges = {"challenge", "challenge-created", "challenge-weekly", "challenge-closing"};
const _squad = {"squad", "squad-invite", "squad-activity", "squad-like"};
const _money = {
  "fee",
  "fee-charged",
  "outstanding-balance",
  "balance-due",
  "late-fee",
  "payment",
  "payment-received",
  "payment-failed",
  "package",
  "package-purchased",
  "membership",
  "membership-renewed",
  "card-expiring",
  "package-discount",
  "package-full",
  "package-confirmed",
  "low-sessions",
  "membership-freeze",
};
const _requests = {"coach-request", "request", "request-approved", "request-denied", "coach-application", "coach-approval"};
const _payout = {"payout", "my-pay", "payroll"};
const _home = {"welcome", "announcement"};

String? _canonicalType(Map<String, dynamic> raw) {
  var type = _norm(_field(raw, const ["type"]));
  final kind = _norm(_field(raw, const ["kind"]));
  if (type == "client-event" && kind != null) type = kind;
  type ??= kind;
  if (type == "sms-opt-in" || type == "app-update" || type == "broadcast" || type == "coach-unavailable") {
    return type;
  }
  // `screen: dashboard` is a hint on the text opt-in push, not a type.
  if (type == null) {
    final screen = _norm(_field(raw, const ["screen"]));
    if (screen == "sms-opt-in") type = screen;
  }
  type ??= _typeFromTitle(_field(raw, const ["title"]));
  return type;
}

String? _typeFromTitle(String? title) {
  final t = (title ?? "").trim().toLowerCase();
  if (t.isEmpty) return null;
  if (t.startsWith("new message from") || t.startsWith("you were tagged")) return "chat";
  if (t.startsWith("message from")) return "team-chat";
  if (t == "session reminder" || t == "booking confirmed" || t == "session booked") return "session-reminder";
  if (t == "session rescheduled" || t == "session moved") return "rescheduled";
  if (t == "session updated" || t == "session cancelled" || t == "session canceled" || t == "appointment canceled") {
    return "session-updated";
  }
  if (t == "new booking") return "booking";
  if (t == "late cancel" || t == "early cancel") return "cancel";
  if (t == "no-show fee") return "no-show";
  if (t == "session filled") return "session-filled";
  if (t == "habit reminder" || t == "nice work") return "habit";
  if (t == "new challenge" || t == "new week of your challenge" || t == "2 days left") return "challenge";
  if (t.startsWith("new workout")) return "program-assigned";
  if (t.startsWith("new nutrition plan")) return "nutrition-plan";
  if (t == "program updated" || t == "new training program needed" || t == "new nutrition program needed") {
    return t.contains("nutrition") ? "nutrition-plan" : "program-updated";
  }
  if (t == "incomplete intake") return "incomplete-intake";
  if (t.startsWith("milestone")) return "milestone";
  if (t.startsWith("merit badge")) return "merit-badge";
  if (t.startsWith("goal reached")) return "goal-reached";
  if (t == "measurement saved" || t == "measurement logged") return "measurement";
  if (t.contains("progress photo") || t == "your coach left you a comment") return t.contains("photo") ? "photo" : "comment";
  if (t.contains("waitlist") || t == "a spot just opened up" || t == "that spot's been taken") return "waitlist";
  if (t.startsWith("tap to get texts")) return "sms-opt-in";
  if (t == "new client") return "signup";
  if (t == "exercise swap") return "program-updated";
  if (t == "fee charged" || t == "outstanding balance") return t == "fee charged" ? "fee-charged" : "outstanding-balance";
  if (t == "payment received" || t == "package purchased" || t == "membership renewed" || t == "renewal confirmed") {
    return "payment-received";
  }
  if (t.startsWith("renew now")) return "package-discount";
  if (t == "low session balance" || t == "sessions running low" || t == "sessions used up") return t == "low session balance" ? "low-sessions" : "sessions-low";
  if (t == "checking in" || t == "a client has gone quiet") return "quiet-nudge";
  if (t.endsWith("progress")) return "monthly-progress";
  if (t.contains("request")) return "coach-request";
  if (t.contains("coach application") || t.contains("applied to coach")) return "coach-application";
  if (t.contains("freeze")) return "membership-freeze";
  if (t == "a report needs review" || t == "a member blocked someone") return "moderation";
  if (t.contains("liked your message")) return "squad-like";
  if (t.startsWith("welcome")) return "welcome";
  if (t == "account deleted" || t == "client deleted") return "session-cancelled";
  return null;
}

String? _field(Map<String, dynamic> raw, List<String> keys) {
  for (final key in keys) {
    final value = raw[key]?.toString().trim() ?? "";
    if (value.isNotEmpty) return value;
  }
  return null;
}

int? _slot(Map<String, dynamic> raw) {
  for (final key in const ["slot", "slot_min", "slotMin"]) {
    final parsed = int.tryParse(raw[key]?.toString() ?? "");
    if (parsed != null) return parsed;
  }
  return null;
}

String? _norm(String? value) {
  final text = (value ?? "").trim().toLowerCase().replaceAll("_", "-");
  if (text.isEmpty) return null;
  return text;
}
