import "dart:convert";
import "package:crypto/crypto.dart";
import "../../data/models/client_info.dart";
import "../../data/models/client_plan.dart";
import "../../data/models/client_record.dart";
import "../../data/models/membership_plan.dart";
import "../../data/models/signature.dart";
import "../../data/models/trainer.dart";
import "../../data/models/waiver_doc.dart";
import "../payments/membership_price.dart";
import "chat_channels.dart";
import "date_utils.dart";

/// Phrases a plan agreement uses when a date really is not known yet.
/// The server copy is supabase/functions/_shared/waiverMerge.mjs — the
/// stored signed text has to read the same as this screen.
const kNoExpirationDate = "no expiration date";
const kNoAccessEndDate = "no end date";
const kMembershipStartFallback = "the date your membership begins";
const kBillingAnchorFallback = "your billing date";
const kAccessStartFallback = "the date your access begins";

/// Variable & Signature Capture spec, §1 — app-wide merge-token variables.
/// Not waiver-specific: any screen that needs to drop live client data into
/// text (waivers, contracts, in-app messages, notifications) resolves
/// `{{token}}` occurrences through the same map this builds, so every
/// surface agrees on what each token means.
///
/// Four tokens are deliberately NOT included here — `{{initial}}`,
/// `{{signature}}`, `{{guardian_signature}}`, `{{photo_opt_out}}` — those
/// are structural (they mark where an interactive capture widget goes, not
/// where text goes) and are handled by [parseWaiverSegments] instead, after
/// this map's substitution has already run.
Map<String, String> buildMergeTokenValues({
  required ClientInfo info,
  ClientRecord? record,
  Trainer? coach,
  String? businessName,
  MembershipPlan? plan,
  DateTime? now,
}) {
  final parts = info.name.trim().split(RegExp(r"\s+"));
  final first = parts.isNotEmpty ? parts.first : info.name;
  final last = parts.length > 1 ? parts.sublist(1).join(" ") : "";
  final personalTraining = record?.intake["personalTraining"];
  final ecName = personalTraining?.answers["ecName"]?.toString();
  final ecPhone = personalTraining?.answers["ecPhone"]?.toString();
  final enrollment = plan == null ? null : enrollmentForPlan(info.plans, plan.id);
  final billed = plan == null ? null : _billedCents(info, plan);
  final purchase = pacificWallNow(now);
  final sessions = plan?.maxSessions;

  return {
    "client_first_name": first,
    "client_last_name": last,
    "client_full_name": info.name,
    "client_dob": info.birthday ?? "",
    "emergency_contact_name": ecName ?? "",
    "emergency_contact_phone": ecPhone ?? "",
    "coach_name": coach?.displayTitle ?? "",
    "signature_date": isoToday(),
    "guardian_name": record?.guardianName ?? "",

    // ── The gym, and the plan this document is attached to ──────────────
    // A plan agreement has to state what the client is actually charged.
    // Every price token is that amount: the owner's custom price for this
    // client when one is stored, otherwise the plan's list price. The
    // signing screen and sign-waiver both use this rule, and the server
    // recomputes it from the database rather than trusting the app.
    "business_name": _businessLabel(businessName),
    "plan_name": plan == null ? "" : (plan.name.trim().isEmpty ? "this plan" : plan.name.trim()),
    "sessions_per_month": sessions?.toString() ?? "",
    "billing_amount": billed == null ? "" : _money(billed),
    "package_price": billed == null ? "" : _money(billed),
    "access_price": billed == null ? "" : _money(billed),
    "program_price": billed == null ? "" : _money(billed),
    // Price divided by the session count. Blank rather than a division by
    // zero for a plan with no session count (an unlimited membership or a
    // program), so the sentence reads oddly rather than showing "\$0.00"
    // as though sessions were free.
    "session_rate": (billed == null || (sessions ?? 0) <= 0) ? "" : _money((billed / sessions!).round()),
    "purchase_date": _longDate(purchase),
    "package_expiration": _packageExpiration(plan, purchase),
    // "the 14th" — the day of the month their card is charged. The client's
    // own billing day wins; otherwise the day the plan bills everyone.
    "billing_anchor_date": _billingAnchor(info.billingAnchorDay, plan),
    "membership_start_date": _membershipStart(enrollment, plan),
    "access_start_date": _accessStart(enrollment, plan, purchase),
    "access_end_date": _accessEnd(enrollment, plan, purchase),
  };
}

String _money(int cents) => "\$${(cents / 100).toStringAsFixed(2)}";

/// What this client is charged for [plan]: their stored price when one was
/// agreed, otherwise the plan's list price. A contract has to name the
/// amount that will actually be billed.
int _billedCents(ClientInfo info, MembershipPlan plan) => priceForClientPlan(
      info: info,
      planId: plan.id,
      listPriceCents: plan.priceCents,
      useStripe: false,
    ).cents;

/// "1st", "2nd", "3rd", "11th"… — the ordinals a billing date is spoken as.
String _ordinalDay(int day) {
  if (day >= 11 && day <= 13) return "${day}th";
  return switch (day % 10) {
    1 => "${day}st",
    2 => "${day}nd",
    3 => "${day}rd",
    _ => "${day}th",
  };
}

const _longMonths = [
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December",
];

/// "December 13, 2026". [d] is a calendar date, not a zoned instant.
String _longDate(DateTime d) => "${_longMonths[d.month - 1]} ${d.day}, ${d.year}";

/// Calendar date from a stored yyyy-MM-dd (or a timestamp that starts with
/// one). Parsed as calendar fields, so "2026-09-01" stays September 1 in
/// any time zone.
DateTime? _calendarDate(String? raw) {
  if (raw == null) return null;
  final text = raw.trim();
  if (text.length < 10 || text[4] != "-" || text[7] != "-") return null;
  final year = int.tryParse(text.substring(0, 4));
  final month = int.tryParse(text.substring(5, 7));
  final day = int.tryParse(text.substring(8, 10));
  if (year == null || month == null || day == null) return null;
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  return DateTime(year, month, day);
}

String _businessLabel(String? configured) {
  final name = configured?.trim() ?? "";
  return name.isEmpty ? kMarketplaceName : name;
}

/// Purchase date plus the plan's expiration days, when that window is on.
/// Otherwise a phrase that still fits "expires on ___".
String _packageExpiration(MembershipPlan? plan, DateTime purchase) {
  final days = plan?.expirationDays ?? 0;
  if (plan == null || !plan.expirationEnabled || days <= 0) return kNoExpirationDate;
  return _longDate(DateTime(purchase.year, purchase.month, purchase.day + days));
}

/// The client's billing day, then the day the plan bills everyone. A plan
/// with neither gets a phrase; a document with no plan stays blank, which
/// is what a general waiver has always done.
String _billingAnchor(int? clientDay, MembershipPlan? plan) {
  final personal = (clientDay != null && clientDay >= 1 && clientDay <= 31) ? clientDay : null;
  final day = personal ?? plan?.renewalDay;
  if (day != null && day >= 1 && day <= 31) return _ordinalDay(day);
  return plan == null ? "" : kBillingAnchorFallback;
}

/// The day this client started the plan, when that is already on their
/// account. Signing before the purchase has no date yet — a phrase, not
/// an invented calendar day.
String _membershipStart(ClientPlanEnrollment? enrollment, MembershipPlan? plan) {
  final started = _calendarDate(enrollment?.startDate);
  if (started != null) return _longDate(started);
  return plan == null ? "" : kMembershipStartFallback;
}

/// Access begins on the enrollment start when they already hold the plan,
/// and on the purchase date when they are signing in order to buy it.
String _accessStart(ClientPlanEnrollment? enrollment, MembershipPlan? plan, DateTime purchase) {
  if (plan == null) return kAccessStartFallback;
  return _longDate(_calendarDate(enrollment?.startDate) ?? purchase);
}

DateTime _accessStartDay(ClientPlanEnrollment? enrollment, DateTime purchase) =>
    _calendarDate(enrollment?.startDate) ?? purchase;

/// The end of a 6-month (or other term) access, or the day-counted window
/// when the plan expires that way. An end already stored on the enrollment
/// is the one the client actually has.
String _accessEnd(ClientPlanEnrollment? enrollment, MembershipPlan? plan, DateTime purchase) {
  if (plan == null) return kNoAccessEndDate;
  final ended = _calendarDate(enrollment?.endsAt);
  if (ended != null) return _longDate(ended);
  final start = _accessStartDay(enrollment, purchase);
  final months = plan.termMonths ?? 0;
  if (months > 0) return _longDate(DateTime(start.year, start.month + months, start.day));
  final days = plan.expirationDays ?? 0;
  if (plan.expirationEnabled && days > 0) {
    return _longDate(DateTime(purchase.year, purchase.month, purchase.day + days));
  }
  return kNoAccessEndDate;
}

final _tokenPattern = RegExp(r"\{\{\s*([a-zA-Z_]+)\s*\}\}");

/// Replaces every `{{token}}` found in [values] — anything not in the map
/// (the four structural tokens above, or a typo) is left untouched so
/// [parseWaiverSegments] can still find the structural ones, and so a typo
/// fails loudly/visibly instead of silently vanishing.
String resolveMergeTokens(String text, Map<String, String> values) =>
    text.replaceAllMapped(_tokenPattern, (m) {
      final key = m.group(1)!;
      return values.containsKey(key) ? values[key]! : m.group(0)!;
    });

/// Age in whole years as of today — used to gate the minor/guardian flow
/// (client_dob under 18). Null if no birthday is on file.
int? ageFromBirthday(String? birthday) {
  if (birthday == null || birthday.isEmpty) return null;
  final dob = DateTime.tryParse(birthday);
  if (dob == null) return null;
  final now = DateTime.now();
  var age = now.year - dob.year;
  if (now.month < dob.month || (now.month == dob.month && now.day < dob.day)) age--;
  return age;
}

/// One piece of a parsed waiver body — either plain (already merge-token-
/// resolved) text to render, or a marker for where an interactive capture
/// widget belongs. [WaiverInitialSegment.index] is 1-based and assigned in
/// document order, matching the spec's `initial_1_image…initial_N_image`
/// naming (generalized to however many `{{initial}}` tokens the document
/// actually has, not hardcoded to 5).
sealed class WaiverSegment {
  const WaiverSegment();
}

class WaiverTextSegment extends WaiverSegment {
  const WaiverTextSegment(this.text);
  final String text;
}

class WaiverInitialSegment extends WaiverSegment {
  const WaiverInitialSegment(this.index);
  final int index;
}

class WaiverSignatureSegment extends WaiverSegment {
  const WaiverSignatureSegment();
}

class WaiverGuardianSignatureSegment extends WaiverSegment {
  const WaiverGuardianSignatureSegment();
}

class WaiverPhotoOptOutSegment extends WaiverSegment {
  const WaiverPhotoOptOutSegment();
}

final _structuralPattern = RegExp(r"\{\{\s*(initial|signature|guardian_signature|photo_opt_out)\s*\}\}");

/// Splits an already merge-token-resolved waiver body into a flat, ordered
/// list the signing screen renders straight through — text segments as
/// formatted text, structural segments as their matching capture widget.
List<WaiverSegment> parseWaiverSegments(String resolvedBody) {
  final segments = <WaiverSegment>[];
  var initialCount = 0;
  var lastEnd = 0;
  for (final m in _structuralPattern.allMatches(resolvedBody)) {
    if (m.start > lastEnd) segments.add(WaiverTextSegment(resolvedBody.substring(lastEnd, m.start)));
    switch (m.group(1)) {
      case "initial":
        initialCount++;
        segments.add(WaiverInitialSegment(initialCount));
      case "signature":
        segments.add(const WaiverSignatureSegment());
      case "guardian_signature":
        segments.add(const WaiverGuardianSignatureSegment());
      case "photo_opt_out":
        segments.add(const WaiverPhotoOptOutSegment());
    }
    lastEnd = m.end;
  }
  if (lastEnd < resolvedBody.length) segments.add(WaiverTextSegment(resolvedBody.substring(lastEnd)));
  return segments;
}

/// SHA-256 of the RAW (not merge-token-resolved) document body — same
/// value sign-waiver computes and stores as `documentVersionHash`. Hashing
/// the raw body (not the per-client-resolved text) means the hash tracks
/// changes to the *policy*, not each client's own name/date substitution.
String documentVersionHash(String rawBody) => sha256.convert(utf8.encode(rawBody)).toString();

/// One old document hash that still counts as [newHash] for [docId].
/// Recorded when the owner keeps existing signatures after a wording change.
class WaiverEquivalent {
  const WaiverEquivalent({
    required this.docId,
    required this.oldHash,
    required this.newHash,
  });

  final String docId;
  final String oldHash;
  final String newHash;
}

/// Old hashes that still satisfy [currentHash], following old->new pairs
/// backward. A chain of two wording changes still covers the first signing.
Set<String> equivalentSignedHashes({
  required String docId,
  required String currentHash,
  required Iterable<WaiverEquivalent> equivalents,
}) {
  final accepted = <String>{};
  final pending = <String>[currentHash];
  var steps = 0;
  while (pending.isNotEmpty && steps < 64) {
    steps++;
    final hash = pending.removeLast();
    for (final pair in equivalents) {
      if (pair.docId != docId || pair.newHash != hash) continue;
      if (accepted.add(pair.oldHash)) pending.add(pair.oldHash);
    }
  }
  return accepted;
}

/// True when [sig] is a currently-valid signature for [doc]. The hash has
/// to match the document's current text, or an equivalent pair the owner
/// recorded when they kept existing signatures.
bool signatureCoversDocument(
  SignedDocument sig,
  WaiverDoc doc, {
  Iterable<WaiverEquivalent> equivalents = const [],
}) {
  if (sig.docId != doc.id) return false;
  final hash = sig.documentVersionHash ?? "";
  if (hash.isEmpty) return false;
  final current = documentVersionHash(doc.body);
  if (hash == current) return true;
  return equivalentSignedHashes(
    docId: doc.id,
    currentHash: current,
    equivalents: equivalents,
  ).contains(hash);
}

bool isCurrentSignature(
  SignedDocument sig,
  WaiverDoc doc, {
  Iterable<WaiverEquivalent> equivalents = const [],
}) =>
    signatureCoversDocument(sig, doc, equivalents: equivalents);

/// Every non-archived, currently-applicable [WaiverDoc] the client hasn't
/// (currently) signed yet — "general" scope always applies; "plan" scope
/// only applies if it matches a plan the client actually holds. Used both to
/// gate booking and to build the "needs your signature" list on the
/// Signatures screen.
///
/// [clientPlanIds] is every held plan (`ClientInfo.heldPlanIds`), not just
/// the membership slot: a package bought alongside a membership never takes
/// that slot, so checking it alone silently excused that package's contract
/// from both the prompt and the booking gate.
/// Milliseconds for a signature time, or 0 when the text cannot be read.
/// Table rows store an ISO time. Older summaries use "Jun 1, 2026" or
/// "Dec 12, 2026, 1:05 PM".
int signedDocumentMillis(String raw) {
  final direct = DateTime.tryParse(raw);
  if (direct != null) return direct.millisecondsSinceEpoch;
  final cleaned = raw.replaceAll("\u202f", " ").replaceAll("\u00a0", " ").trim();
  final match = RegExp(
    r"^([A-Za-z]{3,9})\s+(\d{1,2}),\s+(\d{4})(?:,\s+(\d{1,2}):(\d{2})\s*([AP]M))?$",
  ).firstMatch(cleaned);
  if (match == null) return 0;
  const months = {
    "jan": 1,
    "feb": 2,
    "mar": 3,
    "apr": 4,
    "may": 5,
    "jun": 6,
    "jul": 7,
    "aug": 8,
    "sep": 9,
    "oct": 10,
    "nov": 11,
    "dec": 12,
  };
  final month = months[match.group(1)!.substring(0, 3).toLowerCase()];
  if (month == null) return 0;
  var hour = 0;
  var minute = 0;
  if (match.group(4) != null) {
    hour = int.parse(match.group(4)!);
    minute = int.parse(match.group(5)!);
    final pm = match.group(6) == "PM";
    if (pm && hour < 12) hour += 12;
    if (!pm && hour == 12) hour = 0;
  }
  return DateTime(
    int.parse(match.group(3)!),
    month,
    int.parse(match.group(2)!),
    hour,
    minute,
  ).millisecondsSinceEpoch;
}

bool _sameSigning(SignedDocument a, SignedDocument b) {
  if (a.id.isNotEmpty && a.id == b.id) return true;
  final docA = a.docId ?? "";
  final docB = b.docId ?? "";
  if (docA.isEmpty || docA != docB) return false;
  final hashA = a.documentVersionHash ?? "";
  final hashB = b.documentVersionHash ?? "";
  return hashA.isEmpty || hashB.isEmpty || hashA == hashB;
}

bool _preferIncoming({
  required SignedDocument incoming,
  required SignedDocument existing,
  required bool incomingFromTable,
  required bool existingFromTable,
}) {
  if (incomingFromTable != existingFromTable) {
    if (!incomingFromTable) return false;
    final incomingHash = (incoming.documentVersionHash ?? "").isNotEmpty;
    final existingHash = (existing.documentVersionHash ?? "").isNotEmpty;
    if (!incomingHash && existingHash) return false;
    return true;
  }
  return signedDocumentMillis(incoming.signedAt) >= signedDocumentMillis(existing.signedAt);
}

/// Combines signatures from `client_records.data.signatures` with the
/// `waiver_signatures` rows.
///
/// Every distinct signing is kept, so an older hash and a newer one for
/// the same document can both count. The table row wins when both copies
/// are the same signing. An older client_records copy does not replace a
/// newer table row. Newest first.
List<SignedDocument> mergeSignedDocuments(
  List<SignedDocument> fromRecord,
  List<SignedDocument> fromTable,
) {
  final kept = <SignedDocument>[];
  final fromTableFlags = <bool>[];

  void consider(SignedDocument sig, {required bool incomingFromTable}) {
    if (sig.id.isEmpty && (sig.docId == null || sig.docId!.isEmpty)) return;
    final index = kept.indexWhere((existing) => _sameSigning(existing, sig));
    if (index < 0) {
      kept.add(sig);
      fromTableFlags.add(incomingFromTable);
      return;
    }
    if (_preferIncoming(
      incoming: sig,
      existing: kept[index],
      incomingFromTable: incomingFromTable,
      existingFromTable: fromTableFlags[index],
    )) {
      kept[index] = sig;
      fromTableFlags[index] = incomingFromTable;
    }
  }

  for (final sig in fromRecord) {
    consider(sig, incomingFromTable: false);
  }
  for (final sig in fromTable) {
    consider(sig, incomingFromTable: true);
  }

  final order = [for (var i = 0; i < kept.length; i++) i];
  order.sort((a, b) {
    final byTime = signedDocumentMillis(kept[b].signedAt)
        .compareTo(signedDocumentMillis(kept[a].signedAt));
    if (byTime != 0) return byTime;
    if (fromTableFlags[a] != fromTableFlags[b]) {
      return fromTableFlags[a] ? -1 : 1;
    }
    return 0;
  });
  return [for (final i in order) kept[i]];
}

/// Documents the client still needs to sign.
///
/// A document is signed when ANY of the client's signatures for it matches
/// the current text or an equivalent hash. [signaturesKnown] false means
/// the signature list failed to load: nothing is reported as unsigned.
List<WaiverDoc> outstandingWaivers({
  required List<WaiverDoc> allDocs,
  required List<SignedDocument> signatures,
  required Set<String> clientPlanIds,
  Iterable<WaiverEquivalent> equivalents = const [],
  bool signaturesKnown = true,
}) {
  if (!signaturesKnown) return const [];
  return allDocs.where((d) {
    if (d.archived || !d.required) return false;
    if (d.scope == "plan" && !clientPlanIds.contains(d.planId)) return false;
    final signed = signatures.where((s) => s.docId == d.id);
    if (signed.isEmpty) return true;
    return !signed.any(
      (s) => signatureCoversDocument(s, d, equivalents: equivalents),
    );
  }).toList();
}

/// One clause the client initials. Order and keys must match CLAUSES in
/// supabase/functions/sign-waiver — the server rejects a submission that
/// doesn't initial every one of them.
class WaiverClause {
  const WaiverClause(this.key, this.title, this.text);
  final String key;
  final String title;
  final String text;
}

const kWaiverClauses = [
  WaiverClause("assumption_of_risk", "Assumption of Risk",
      "I understand that physical training carries an inherent risk of injury, and I voluntarily accept those risks."),
  WaiverClause("release_of_liability", "Release of Liability",
      "I release ONE Fitness, its owners, coaches and staff from liability for injury or loss arising from my participation, except where caused by gross negligence."),
  WaiverClause("medical_disclosure", "Medical Disclosure",
      "I have disclosed any medical condition that may affect my training, and I will tell my coach promptly if my health changes."),
  WaiverClause("no_refund", "No Refund Policy",
      "I understand that memberships, packages and sessions are non-refundable once purchased."),
  WaiverClause("late_cancellation", "Late Cancellation / No-Show Policy",
      "I understand that cancelling within 12 hours is a \$15 fee, cancelling within 4 hours is a \$25 fee, and that a no-show marked by my coach uses the session."),
];

/// The waiver text as the client reads it: merge tokens filled in, and the
/// old inline `{{initial}}`/`{{signature}}` markers removed — the clauses
/// and signature are now captured in their own section below the text.
String readableWaiverText(String body, Map<String, String> values) => resolveMergeTokens(
      body
          .replaceAll(RegExp(r"\{\{\s*(initial|signature|guardian_signature|photo_opt_out)\s*\}\}"), "")
          // Numbered markers ({{initial_1}}…) point at the clause boxes below.
          .replaceAllMapped(RegExp(r"\{\{\s*initial_(\d+)\s*\}\}"), (m) => "(initial box ${m.group(1)} below)"),
      values,
    ).trim();
