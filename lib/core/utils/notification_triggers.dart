import "../../data/models/measurement.dart";
import "../../data/models/nutrition_plan.dart";
import "../notifications/notification_router.dart";
import "../supabase/supabase_service.dart";

export "../notifications/notification_router.dart" show notificationFields;

/// Notifications spec — event-triggered emails. Each function is
/// deliberately fire-and-forget (best-effort, swallows its own errors) so a
/// notification failure can never block or roll back the real action it's
/// attached to (a plan getting assigned, an attendance mark landing) — same
/// principle stripe-webhook's `sendReferralEmail` already follows.
///
/// The client's "your program is ready" email is not sent from here. That
/// note goes out once per newly published program, from notify-program-ready.
/// This still pings the client and the owner, including by text when the
/// client has opted in.
Future<void> notifyPlanAssigned({
  required String toEmail,
  required String toName,
  required String kind, // "workout" | "nutrition"
  String? profileId,
}) async {
  final label = kind == "workout" ? "workout" : "nutrition";
  if (profileId != null) {
    notifyPush(
      profileId: profileId,
      title: "New $label plan",
      body: "Your coach just assigned you a new $label plan. Open the app to check it out.",
      sms: true,
      data: notificationFields(kind == "workout" ? "program-assigned" : "nutrition-plan", {"program": kind, "client_id": profileId}),
    );
    notifyOwnerInternal(
      title: "Program updated",
      body: "$toName has a new $label plan.",
      data: notificationFields("program-updated", {"program": kind, "client_id": profileId}),
    );
  }
  // [toEmail] is unused. The server reads the client's own address.
  if (toEmail.isEmpty) return;
}

/// True when a nutrition plan has calorie targets or at least one meal.
/// An empty shell, or a later tweak of a plan that already has those, is
/// not a newly built plan.
bool nutritionPlanIsBuilt(NutritionPlan? plan) {
  if (plan == null) return false;
  bool cals(String? value) {
    final text = (value ?? "").trim();
    return text.isNotEmpty && text != "0";
  }
  if (cals(plan.trainingTargets.calories) || cals(plan.restTargets.calories)) return true;
  return plan.breakfast.isNotEmpty ||
      plan.lunch.isNotEmpty ||
      plan.dinner.isNotEmpty ||
      plan.snacks.isNotEmpty ||
      plan.smoothies.isNotEmpty;
}

/// The first word of [name], which is what the copy's `{First Name}` wants
/// when only a combined name was recorded.
String firstNameFrom(String name) {
  final parts = name.trim().split(RegExp(r"\s+")).where((p) => p.isNotEmpty);
  return parts.isEmpty ? "" : parts.first;
}

/// Sent once, when a client's profile is created — from their own signup and
/// from a coach creating the account at the desk, which is why it lives here
/// rather than in either screen.
///
/// Clients only. The copy is written to someone who is going to book
/// sessions and follow a plan, so it would read strangely to a new coach.
Future<void> notifyWelcome({
  required String toEmail,
  required String firstName,
}) async {
  if (toEmail.isEmpty) return;
  try {
    // The wording is the owner-editable "Welcome" template in the database;
    // the server renders and sends it (and skips it if the owner turned it off).
    await SupabaseService.sendWelcomeEmail(toEmail: toEmail);
  } catch (_) {}
}

const kSessionMilestones = [10, 25, 50, 100];

/// Push counterpart to every email trigger above/below that also appears on
/// the PUSH NOTIFICATION list — deliberately generic (one function, not a
/// wrapper per event) since a push is just a short title/body, unlike the
/// longer per-event email copy. Silently a no-op end-to-end until the
/// recipient has a registered device token (see SupabaseService.
/// sendPushNotification's own doc comment).
///
/// [sms] also texts a client who opted in to texts — set for alerts about
/// their bookings, plans and progress; left off for chat, which has its own
/// SMS channel choice.
/// A confirmation for the client, and the same news for the one coach it
/// affects. Other coaches are not included.
Future<void> notifyClientAndCoach({
  required String clientId,
  required String? coachId,
  required String clientTitle,
  required String clientBody,
  required String coachTitle,
  required String coachBody,
  Map<String, String>? clientData,
  Map<String, String>? coachData,
}) async {
  if (clientId.isNotEmpty) {
    await notifyPush(profileId: clientId, title: clientTitle, body: clientBody, sms: true, data: clientData);
  }
  if (coachId != null && coachId.isNotEmpty && coachId != clientId) {
    await notifyPush(profileId: coachId, title: coachTitle, body: coachBody, data: coachData);
  }
}

/// Every coach hears this. Used when there is no single session coach,
/// because a client is not assigned to one coach.
Future<void> notifyAllCoaches({required String title, required String body, Map<String, String>? data}) async {
  try {
    final people = await SupabaseService.loadProfileDirectory();
    for (final person in people) {
      if (person["role"] == "coach" && person["id"] is String) {
        await notifyPush(profileId: person["id"] as String, title: title, body: body, data: data);
      }
    }
  } catch (_) {}
}

/// Photos, measurements, programs and intake go to the business, not to
/// every coach. Fails quietly if the directory is not available yet.
Future<void> notifyOwnerInternal({required String title, required String body, Map<String, String>? data}) async {
  try {
    final people = await SupabaseService.loadProfileDirectory();
    for (final person in people) {
      if (person["role"] == "owner" && person["id"] is String) {
        await notifyPush(profileId: person["id"] as String, title: title, body: body, data: data);
      }
    }
  } catch (_) {}
}

Future<void> notifyPush({
  required String profileId,
  required String title,
  required String body,
  Map<String, String>? data,
  bool sms = false,
}) async {
  if (profileId.isEmpty) return;
  try {
    await SupabaseService.sendPushNotification(profileId: profileId, title: title, body: body, data: data, sms: sms);
  } catch (_) {}
}

/// Tells the coach, as the booking lands, that this client is coming in with
/// unanswered intake questions.
///
/// Sent at booking rather than before the session because this is the moment
/// the coach can still act on it — there's time to chase the forms, and the
/// answers are what the session should be built from. Only for clients who
/// hold a plan: someone who hasn't bought anything is still being asked for
/// the same forms on their own dashboard, and a coach can't chase a client
/// who isn't theirs yet.
///
/// Push only, never SMS. A coach may take several bookings a day, and a
/// text per booking for a form that isn't urgent is how people turn
/// notifications off.
Future<void> notifyCoachIncompleteIntake({
  required String trainerId,
  required String clientName,
  required List<String> missingTitles,
  required String sessionDate,
  String? clientId,
}) async {
  if (trainerId.isEmpty || missingTitles.isEmpty) return;
  final what = missingTitles.length == 1
      ? missingTitles.first
      : "${missingTitles.length} intake forms";
  await notifyPush(
    profileId: trainerId,
    title: "Incomplete intake",
    body: "$clientName booked $sessionDate and hasn't finished $what.",
    data: notificationFields("incomplete-intake", {"client_id": clientId, "session_date": sessionDate}),
  );
}

/// Fires once when [totalCheckedIn] (this client's total checked-in session
/// count, AFTER the attendance mark that triggered this call) lands exactly
/// on one of [kSessionMilestones] — called right after a booking is marked
/// checked-in, with the freshly-recounted total, so it only ever fires on
/// the one booking that actually crosses the line. Sends both the email and
/// (if [profileId] is given) the matching push in one call, since they
/// share the exact same "did we just cross a milestone" gate.
Future<void> notifySessionMilestoneIfCrossed({
  required String toEmail,
  required String toName,
  required int totalCheckedIn,
  String? profileId,
}) async {
  if (!kSessionMilestones.contains(totalCheckedIn)) return;
  if (toEmail.isNotEmpty) {
    try {
      await SupabaseService.sendEmail(
        profileId: profileId,
        to: toEmail,
        subject: "You just hit $totalCheckedIn sessions!",
        text: "Hi $toName,\n\nCongratulations — you've completed $totalCheckedIn sessions at ONE Fitness. Keep up the great work!\n\n— ONE Fitness",
      );
    } catch (_) {}
  }
  if (profileId != null) {
    notifyPush(
      profileId: profileId,
      title: "Milestone reached! 🎉",
      body: "You've completed $totalCheckedIn sessions at ONE Fitness.",
      sms: true,
      data: notificationFields("milestone", {"count": "$totalCheckedIn"}),
    );
  }
}

/// "Coach comments on a workout, progress photo, or measurement" — fires to
/// the client whenever a coach saves a comment on one of their entries.
/// [kind] is purely for the email wording ("workout session" | "progress
/// photo" | "measurement entry").
Future<void> notifyCoachComment({
  required String toEmail,
  required String toName,
  required String kind,
  String? profileId,
}) async {
  if (profileId != null) {
    notifyPush(
      profileId: profileId,
      title: "Your coach left you a comment",
      body: "Your coach commented on your $kind. Open the app to see it.",
      sms: true,
      data: notificationFields("comment", {"comment_kind": kind}),
    );
  }
  if (toEmail.isEmpty) return;
  try {
    await SupabaseService.sendEmail(
      profileId: profileId,
      to: toEmail,
      subject: "Your coach left you a comment",
      text: "Hi $toName,\n\nYour coach just left a comment on one of your $kind entries. Open the ONE Fitness app to see it.\n\n— ONE Fitness",
    );
  } catch (_) {}
}

/// Mirrors helpers.js `parseLeadingNum` — measurement fields are free text
/// (e.g. "185" or "185 lbs"), so this pulls the leading numeric portion.
double? parseLeadingNum(String? s) {
  if (s == null || s.isEmpty) return null;
  final m = RegExp(r"\d+(\.\d+)?").firstMatch(s);
  return m == null ? null : double.tryParse(m.group(0)!);
}

/// "Goal reached" — fires once, the first time a client's logged weight
/// lands within half a pound of their stated goal weight (intake's
/// `goalWeight` — nutritional intake takes precedence, same fallback order
/// challenge scoring already uses). [priorMeasurements] is the list BEFORE
/// [latest] was added, so this can tell "just crossed" from "was already
/// there" and never re-fire on every measurement after the first.
Future<void> notifyGoalReachedIfCrossed({
  required String toEmail,
  required String toName,
  required List<Measurement> priorMeasurements,
  required Measurement latest,
  required double? goalWeight,
  String? profileId,
}) async {
  if (goalWeight == null) return;
  final latestWeight = parseLeadingNum(latest.weight);
  if (latestWeight == null || (latestWeight - goalWeight).abs() > 0.5) return;
  final alreadyThereBefore = priorMeasurements
      .map((m) => parseLeadingNum(m.weight))
      .whereType<double>()
      .any((w) => (w - goalWeight).abs() <= 0.5);
  if (alreadyThereBefore) return;
  // The client is the one logging the measurement. The server writes the
  // notice and sends it only to that client.
  await SupabaseService.clientNotify("goal-reached", {});
}
