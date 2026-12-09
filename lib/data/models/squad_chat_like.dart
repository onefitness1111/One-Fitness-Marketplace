/// A heart on one squad chat message.
///
/// [label] is the only name the chat is allowed to show: a member's first
/// name, a coach title, or "ONE Fitness". Emails, phone numbers, and legal
/// names are never stored here.
class SquadChatLike {
  const SquadChatLike({
    required this.id,
    required this.squadId,
    required this.messageId,
    required this.userId,
    required this.label,
    required this.createdAt,
  });

  final String id;
  final String squadId;
  final String messageId;
  final String userId;
  final String label;
  final DateTime createdAt;
}

/// The in-app notice for a heart, when one should be sent.
///
/// [sms] is always false. A heart is not a text.
class SquadLikeNotice {
  const SquadLikeNotice({
    required this.authorId,
    required this.title,
    required this.body,
    required this.squadId,
    this.sms = false,
    this.type = "squad-like",
  });

  final String authorId;
  final String title;
  final String body;
  final String squadId;
  final bool sms;
  final String type;
}

/// First word of a member's name. A blank name becomes "Member".
String squadMemberLikeLabel(String? name) {
  final parts = (name ?? "")
      .trim()
      .split(RegExp(r"\s+"))
      .where((part) => part.isNotEmpty);
  final first = parts.isEmpty ? "" : parts.first;
  return safeLikeLabel(first.isEmpty ? "Member" : first);
}

/// A name safe to paint on a heart or under a message.
///
/// Coach titles stay whole ("Coach Chris"). The business name stays
/// "ONE Fitness". Anything else keeps the first word, so a full name
/// does not land on the message. An email or a phone number becomes
/// "Member".
String safeLikeLabel(String raw) {
  final text = raw.trim();
  if (text.isEmpty || text.contains("@") || _looksLikePhone(text)) return "Member";
  final lower = text.toLowerCase();
  if (lower == "one fitness" || lower == "one fitness marketplace") return "ONE Fitness";
  if (lower == "your coach") return "your coach";
  if (lower.startsWith("coach ")) return text;
  final first = text.split(RegExp(r"\s+")).first;
  if (first.contains("@") || _looksLikePhone(first)) return "Member";
  return first;
}

bool _looksLikePhone(String text) {
  final digits = text.replaceAll(RegExp(r"\D"), "");
  return digits.length >= 7 && RegExp(r"^[\d\s()+.\-]+$").hasMatch(text);
}

/// Hearts in one burst. Reduce Motion uses two still hearts. Otherwise
/// four, five, or six, picked from [salt] so a burst is not identical
/// every time.
int heartCountForLike({required bool reduceMotion, required int salt}) {
  if (reduceMotion) return 2;
  final n = salt < 0 ? 0 : salt;
  return 4 + (n % 3);
}

/// How long one heart stays up, in milliseconds. Reduce Motion is a
/// short fade. A normal heart is between 1.5s and 2.3s.
int heartDurationMs({required bool reduceMotion, required int salt}) {
  if (reduceMotion) return 900;
  final n = salt < 0 ? 0 : salt;
  return 1500 + (n % 5) * 200;
}

/// Likes the message author has not seen yet.
///
/// A missing [lastSeenAt] replays nothing. The first open records "now"
/// so old hearts do not all play at once. After that, a heart on the
/// viewer's own message, from someone else, created after [lastSeenAt],
/// is replayed. Hearts on other people's messages stay on the count
/// only. The viewer's own hearts are not replayed.
List<SquadChatLike> likesToReplay({
  required String viewerId,
  required Map<String, String> authorsByMessageId,
  required Iterable<SquadChatLike> likes,
  required DateTime? lastSeenAt,
}) {
  if (viewerId.isEmpty || lastSeenAt == null) return const [];
  final out = <SquadChatLike>[];
  for (final like in likes) {
    if (authorsByMessageId[like.messageId] != viewerId) continue;
    if (like.userId == viewerId) continue;
    if (!like.createdAt.isAfter(lastSeenAt)) continue;
    out.add(like);
  }
  out.sort((a, b) => a.createdAt.compareTo(b.createdAt));
  return out;
}

/// The newest few hearts, so a long absence does not fill the screen.
/// [likes] is oldest first.
List<SquadChatLike> capMissedReplay(List<SquadChatLike> likes, {int max = 6}) {
  if (max < 1 || likes.isEmpty) return const [];
  if (likes.length <= max) return likes;
  return likes.sublist(likes.length - max);
}

/// The cursor to store after the chat has shown [shownAt].
///
/// Moves forward only. A heart created in the future (clock skew) is
/// included so it is not played again on the next open.
DateTime nextLikeSeenAt({
  DateTime? previous,
  Iterable<DateTime> shownAt = const [],
  required DateTime now,
}) {
  var cursor = previous ?? now;
  if (now.isAfter(cursor)) cursor = now;
  for (final at in shownAt) {
    if (at.isAfter(cursor)) cursor = at;
  }
  return cursor;
}

/// Names under a message. The first three, then a count for the rest.
String likedBySummary(List<String> labels) {
  final names = [for (final label in labels) safeLikeLabel(label)]
      .where((name) => name.isNotEmpty)
      .toList();
  if (names.isEmpty) return "";
  if (names.length <= 3) return names.join(", ");
  final extra = names.length - 3;
  return "${names.take(3).join(", ")} +$extra";
}

/// Push for the author when staff leaves a heart. Members do not send
/// one: a client cannot push another client through the existing notice
/// path, and a heart is never a text.
SquadLikeNotice? squadLikeNotice({
  required bool staff,
  required String authorId,
  required String likerId,
  required String label,
  required String squadId,
}) {
  if (!staff) return null;
  if (authorId.isEmpty || authorId == likerId) return null;
  if (squadId.isEmpty) return null;
  final name = safeLikeLabel(label);
  return SquadLikeNotice(
    authorId: authorId,
    title: "Squad chat",
    body: "$name liked your message.",
    squadId: squadId,
    sms: false,
  );
}
