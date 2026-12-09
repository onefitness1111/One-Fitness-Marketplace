import "package:flutter_test/flutter_test.dart";
import "package:onefitness/data/models/squad_chat_like.dart";

void main() {
  final seen = DateTime.utc(2026, 12, 8, 12);

  SquadChatLike like({
    required String id,
    required String messageId,
    required String userId,
    required String label,
    required DateTime at,
  }) {
    return SquadChatLike(
      id: id,
      squadId: "morning",
      messageId: messageId,
      userId: userId,
      label: label,
      createdAt: at,
    );
  }

  const authors = {"m-alex": "alex", "m-jordan": "jordan"};

  test("missed hearts are only likes on the viewer's own messages after they last looked", () {
    final likes = [
      like(
        id: "old",
        messageId: "m-alex",
        userId: "marcus",
        label: "Marcus",
        at: seen.subtract(const Duration(minutes: 5)),
      ),
      like(
        id: "same-time",
        messageId: "m-alex",
        userId: "jordan",
        label: "Jordan",
        at: seen,
      ),
      like(
        id: "new-mine",
        messageId: "m-alex",
        userId: "marcus",
        label: "Marcus",
        at: seen.add(const Duration(minutes: 10)),
      ),
      like(
        id: "new-coach",
        messageId: "m-alex",
        userId: "coach",
        label: "Coach Chris",
        at: seen.add(const Duration(minutes: 20)),
      ),
      like(
        id: "self",
        messageId: "m-alex",
        userId: "alex",
        label: "Alex",
        at: seen.add(const Duration(minutes: 30)),
      ),
      like(
        id: "other-post",
        messageId: "m-jordan",
        userId: "marcus",
        label: "Marcus",
        at: seen.add(const Duration(minutes: 40)),
      ),
    ];

    final replay = likesToReplay(
      viewerId: "alex",
      authorsByMessageId: authors,
      likes: likes,
      lastSeenAt: seen,
    );
    expect(replay.map((row) => row.id).toList(), ["new-mine", "new-coach"]);

    expect(
      likesToReplay(
        viewerId: "alex",
        authorsByMessageId: authors,
        likes: likes,
        lastSeenAt: null,
      ),
      isEmpty,
    );
    expect(
      likesToReplay(
        viewerId: "",
        authorsByMessageId: authors,
        likes: likes,
        lastSeenAt: seen,
      ),
      isEmpty,
    );
  });

  test("a long gap replays only the newest hearts, and the cursor only moves forward", () {
    final likes = [
      for (var i = 0; i < 8; i++)
        like(
          id: "h$i",
          messageId: "m-alex",
          userId: "marcus",
          label: "Marcus",
          at: seen.add(Duration(minutes: i + 1)),
        ),
    ];
    final replay = likesToReplay(
      viewerId: "alex",
      authorsByMessageId: authors,
      likes: likes,
      lastSeenAt: seen,
    );
    expect(replay.map((row) => row.id).toList(), [
      "h0",
      "h1",
      "h2",
      "h3",
      "h4",
      "h5",
      "h6",
      "h7",
    ]);
    expect(capMissedReplay(replay).map((row) => row.id).toList(), [
      "h2",
      "h3",
      "h4",
      "h5",
      "h6",
      "h7",
    ]);

    final now = seen.add(const Duration(hours: 1));
    final next = nextLikeSeenAt(
      previous: seen,
      shownAt: replay.map((row) => row.createdAt),
      now: now,
    );
    expect(next, now);
    final laterHeart = seen.add(const Duration(hours: 2));
    expect(
      nextLikeSeenAt(previous: next, shownAt: [laterHeart], now: now),
      laterHeart,
    );
    expect(
      nextLikeSeenAt(previous: laterHeart, shownAt: const [], now: now),
      laterHeart,
    );
    expect(nextLikeSeenAt(previous: null, now: now), now);
  });

  test("names on a heart stay first names and coach titles", () {
    expect(safeLikeLabel("Marcus"), "Marcus");
    expect(safeLikeLabel("Alex Morgan"), "Alex");
    expect(squadMemberLikeLabel("Alex Morgan"), "Alex");
    expect(safeLikeLabel("Coach Chris"), "Coach Chris");
    expect(safeLikeLabel("your coach"), "your coach");
    expect(safeLikeLabel("ONE Fitness Marketplace"), "ONE Fitness");
    expect(safeLikeLabel("alex@example.com"), "Member");
    expect(safeLikeLabel("Alex alex@example.com"), "Member");
    expect(safeLikeLabel("(818) 555-0199"), "Member");
    expect(safeLikeLabel(""), "Member");
    expect(
      likedBySummary(["Marcus", "Coach Chris", "Jordan", "Alex Morgan"]),
      "Marcus, Coach Chris, Jordan +1",
    );
  });

  test("a heart from staff can notify in the app and never by text", () {
    final notice = squadLikeNotice(
      staff: true,
      authorId: "alex",
      likerId: "owner",
      label: "Coach Chris",
      squadId: "morning",
    );
    expect(notice, isNotNull);
    expect(notice!.sms, isFalse);
    expect(notice.type, "squad-like");
    expect(notice.body, "Coach Chris liked your message.");
    expect(notice.body.contains("@"), isFalse);

    expect(
      squadLikeNotice(
        staff: false,
        authorId: "alex",
        likerId: "jordan",
        label: "Jordan",
        squadId: "morning",
      ),
      isNull,
    );
    expect(
      squadLikeNotice(
        staff: true,
        authorId: "alex",
        likerId: "alex",
        label: "Alex",
        squadId: "morning",
      ),
      isNull,
    );
    final hidden = squadLikeNotice(
      staff: true,
      authorId: "alex",
      likerId: "owner",
      label: "secret@example.com",
      squadId: "morning",
    );
    expect(hidden!.body, "Member liked your message.");
  });

  test("reduce motion uses fewer, shorter hearts", () {
    expect(heartCountForLike(reduceMotion: true, salt: 4), 2);
    expect(heartCountForLike(reduceMotion: false, salt: 0), 4);
    expect(heartCountForLike(reduceMotion: false, salt: 1), 5);
    expect(heartCountForLike(reduceMotion: false, salt: 2), 6);
    expect(heartDurationMs(reduceMotion: true, salt: 3), 900);
    expect(heartDurationMs(reduceMotion: false, salt: 0), 1500);
    expect(heartDurationMs(reduceMotion: false, salt: 4), 2300);
  });
}
