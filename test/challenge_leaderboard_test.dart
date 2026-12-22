import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/core/utils/challenge_utils.dart";
import "package:onefitness/data/models/challenge.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/measurement.dart";
import "package:onefitness/features/client/challenges/challenge_leaderboard.dart";

Challenge _fatLoss() => const Challenge(
      id: "ch-fat",
      name: "Fat Loss",
      template: "fat-loss",
      metric: "Lbs lost",
      startDate: "2026-01-01",
      endDate: "2026-01-30",
      participantIds: ["a", "b"],
    );

Challenge _overload() => const Challenge(
      id: "ch-po",
      name: "Progressive Overload",
      template: "progressive-overload",
      metric: "Strength gain (lbs)",
      startDate: "2026-01-01",
      endDate: "2026-01-30",
      participantIds: ["light", "heavy"],
    );

Challenge _pr() => const Challenge(
      id: "ch-pr",
      name: "PR Challenge",
      template: "pr",
      metric: "Best lift (lbs)",
      startDate: "2026-01-01",
      endDate: "2026-01-30",
      participantIds: ["a", "b"],
    );

List<ChallengeLeaderboardRow> _rows(int count) => [
      for (var i = 1; i <= count; i++)
        ChallengeLeaderboardRow(
          clientId: "c$i",
          name: "Client $i Fullname",
          rank: i,
          score: (20 - i).toDouble(),
          statLabel: "-${20 - i}.0 lbs",
        ),
    ];

Widget _board({
  required List<ChallengeLeaderboardRow> rows,
  required String me,
  ChallengeProgressSpan? span,
}) {
  return MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: ChallengeLeaderboardView(
          key: ValueKey(me),
          challenge: _fatLoss(),
          rows: rows,
          signedInClientId: me,
          registered: true,
          progressSpan: span ??
              const ChallengeProgressSpan(
                startLabel: "182 lbs",
                finishLabel: "175.6 lbs",
                summary: "Lost 6.4 lbs",
                headline: "−6.4 LBS",
              ),
        ),
      ),
    ),
  );
}

void main() {
  group("ranking and formatting", () {
    test("fat loss ranks the largest loss first and formats with a minus", () {
      final challenge = _fatLoss();
      final records = {
        "a": const ClientRecord(
          id: "a",
          challengeProgress: {
            "ch-fat": [ChallengeProgressEntry(value: 6.4, loggedAt: "Jan 10")],
          },
        ),
        "b": const ClientRecord(
          id: "b",
          measurements: [
            Measurement(id: "m1", date: "2026-01-02", weight: "180"),
            Measurement(id: "m2", date: "2026-01-20", weight: "177.7"),
          ],
        ),
      };
      final ranked = rankChallengeParticipants(
        challenge,
        const [
          ClientInfo(id: "a", name: "Ava Stone"),
          ClientInfo(id: "b", name: "Ben Cole"),
        ],
        records,
        const [],
      );
      expect(ranked.first.clientId, "a");
      expect(ranked.first.stat?.display, "-6.4 lbs");
      expect(ranked.last.stat?.display, "-2.3 lbs");
    });

    test("progressive overload ranks by weight gained, not total weight", () {
      final challenge = _overload();
      final records = {
        "heavy": const ClientRecord(
          id: "heavy",
          challengeProgress: {
            "ch-po": [
              ChallengeProgressEntry(
                value: 10,
                loggedAt: "Jan 20",
                exercise: "Back Squat",
                startWeight: 200,
                currentWeight: 210,
              ),
            ],
          },
        ),
        "light": const ClientRecord(
          id: "light",
          challengeProgress: {
            "ch-po": [
              ChallengeProgressEntry(
                value: 25,
                loggedAt: "Jan 20",
                exercise: "Bench Press",
                startWeight: 135,
                currentWeight: 160,
              ),
            ],
          },
        ),
      };
      final ranked = rankChallengeParticipants(
        challenge,
        const [
          ClientInfo(id: "heavy", name: "Heavy Lifter"),
          ClientInfo(id: "light", name: "Light Lifter"),
        ],
        records,
        const [],
      );
      expect(ranked.first.clientId, "light");
      expect(ranked.first.score, 25);
      expect(ranked.first.stat?.display, contains("Bench Press"));
      expect(ranked.first.stat?.display, contains("+25 lbs"));
      expect(ranked.first.stat?.display, contains("135 → 160 lbs"));
      expect(ranked.last.clientId, "heavy");
      expect(ranked.last.score, 10);
    });

    test("PR challenge ranks by total weight achieved", () {
      final challenge = _pr();
      final records = {
        "a": const ClientRecord(
          id: "a",
          challengeProgress: {
            "ch-pr": [
              ChallengeProgressEntry(value: 185, loggedAt: "Jan 8", exercise: "Deadlift", startWeight: 165, currentWeight: 185),
            ],
          },
        ),
        "b": const ClientRecord(
          id: "b",
          challengeProgress: {
            "ch-pr": [
              ChallengeProgressEntry(value: 225, loggedAt: "Jan 8", exercise: "Deadlift", startWeight: 155, currentWeight: 225),
            ],
          },
        ),
      };
      final ranked = rankChallengeParticipants(
        challenge,
        const [
          ClientInfo(id: "a", name: "Ava Stone"),
          ClientInfo(id: "b", name: "Ben Cole"),
        ],
        records,
        const [],
      );
      expect(ranked.first.clientId, "b");
      expect(ranked.first.score, 225);
      expect(ranked.first.stat?.display, "Deadlift · 225 lbs");
    });
  });

  group("top 5 stats", () {
    testWidgets("ranks 1-5 show stats and rank 6+ shows only the name", (tester) async {
      await tester.pumpWidget(_board(rows: _rows(6), me: "c6"));
      await tester.pumpAndSettle();
      for (var i = 1; i <= 5; i++) {
        expect(find.byKey(Key("leaderboard-stat-$i")), findsOneWidget);
      }
      expect(find.byKey(const Key("leaderboard-stat-6")), findsNothing);
      expect(find.byKey(const Key("leaderboard-name-6")), findsOneWidget);
      expect(find.text("Client 6 Fullname (you)"), findsOneWidget);
    });
  });

  group("rank 6+ privacy", () {
    test("other #6+ stats are omitted from a client payload", () {
      final payload = [
        for (var i = 1; i <= 7; i++)
          LeaderboardEntry(
            clientId: "c$i",
            name: "Client $i Fullname",
            score: (20 - i).toDouble(),
            rank: i,
            metricLabel: "-${20 - i}.0 lbs",
            exerciseName: "Bench Press",
            startWeight: 135,
            currentWeight: 160,
            delta: 25,
          ),
      ];
      final redacted = redactLeaderboardPayload(payload, viewerId: "c6");
      expect(redacted[4].metricLabel, isNotNull);
      expect(redacted[5].clientId, "c6");
      expect(redacted[5].metricLabel, "-14.0 lbs");
      expect(redacted[6].clientId, "c7");
      expect(redacted[6].score, 0);
      expect(redacted[6].metricLabel, isNull);
      expect(redacted[6].exerciseName, isNull);
      expect(redacted[6].startWeight, isNull);
      expect(redacted[6].currentWeight, isNull);
      expect(redacted[6].delta, isNull);
    });

    testWidgets("logged-in #6+ can tap their own row to view stats", (tester) async {
      await tester.pumpWidget(_board(rows: _rows(7), me: "c6"));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key("leaderboard-self-inspect-hint")), findsOneWidget);
      expect(find.byKey(const Key("leaderboard-stat-6")), findsNothing);
      await tester.tap(find.byKey(const Key("leaderboard-self-inspect")));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key("leaderboard-self-inspect-sheet")), findsOneWidget);
      expect(find.text("182 lbs"), findsOneWidget);
      expect(find.text("175.6 lbs"), findsOneWidget);
      expect(find.text("Lost 6.4 lbs"), findsOneWidget);
    });

    testWidgets("tapping another user's #6+ row does not reveal stats", (tester) async {
      await tester.pumpWidget(_board(rows: _rows(7), me: "c6"));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key("leaderboard-row-7")));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key("leaderboard-self-inspect-sheet")), findsNothing);
      expect(find.byKey(const Key("leaderboard-stat-7")), findsNothing);
      expect(find.text("-13.0 lbs"), findsNothing);
    });
  });

  group("share tiles", () {
    testWidgets("shareable leaderboard renders only ranks 1-3", (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ChallengeLeaderboardShareCard(challenge: _fatLoss(), rows: _rows(6)),
        ),
      ));
      expect(find.byKey(const Key("share-card-rank-1")), findsOneWidget);
      expect(find.byKey(const Key("share-card-rank-2")), findsOneWidget);
      expect(find.byKey(const Key("share-card-rank-3")), findsOneWidget);
      expect(find.byKey(const Key("share-card-rank-4")), findsNothing);
      expect(find.text("Client 4 Fullname"), findsNothing);
    });

    testWidgets("#1, #2, and #3 all get the same two share options", (tester) async {
      for (final rank in [1, 2, 3]) {
        await tester.pumpWidget(_board(rows: _rows(6), me: "c$rank"));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key("share-option-podium")), findsOneWidget, reason: "rank $rank");
        expect(find.byKey(const Key("share-option-progress")), findsOneWidget, reason: "rank $rank");
        expect(find.byKey(const Key("leaderboard-share-card")), findsOneWidget, reason: "rank $rank");
        await tester.tap(find.byKey(const Key("share-option-progress")));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key("progress-share-card")), findsOneWidget, reason: "rank $rank");
        expect(find.byKey(const Key("leaderboard-share-card")), findsNothing, reason: "rank $rank");
      }
    });

    testWidgets("#4 and below only see the personal Start → Finish tile", (tester) async {
      await tester.pumpWidget(_board(rows: _rows(6), me: "c4"));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key("share-option-podium")), findsNothing);
      expect(find.byKey(const Key("share-option-progress")), findsNothing);
      expect(find.byKey(const Key("leaderboard-share-card")), findsNothing);
      expect(find.byKey(const Key("progress-share-card")), findsOneWidget);
      expect(find.byKey(const Key("progress-share-button")), findsOneWidget);
      expect(find.byKey(const Key("progress-share-complete-pill")), findsOneWidget);
      expect(find.text("CHALLENGE COMPLETE"), findsOneWidget);
      expect(find.text("−6.4 LBS"), findsOneWidget);
      expect(find.text("START: 182 lbs"), findsOneWidget);
      expect(find.text("FINISH: 175.6 lbs"), findsOneWidget);
      expect(find.byKey(const Key("progress-share-footer")), findsOneWidget);
    });

    testWidgets("Option 2 Bold Editorial Poster shows the giant headline and timeline", (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: ChallengeProgressShareCard(
                challenge: _fatLoss(),
                clientName: "Alex Morgan",
                span: const ChallengeProgressSpan(
                  startLabel: "188.4 lbs",
                  finishLabel: "181.2 lbs",
                  summary: "Lost 7.2 lbs",
                  headline: "−7.2 LBS",
                ),
              ),
            ),
          ),
        ),
      ));
      expect(find.byKey(const Key("progress-share-card")), findsOneWidget);
      expect(find.text("✦ CHALLENGE COMPLETE"), findsNothing);
      expect(find.text("CHALLENGE COMPLETE"), findsOneWidget);
      expect(find.text("−7.2 LBS"), findsOneWidget);
      expect(find.text("START: 188.4 lbs"), findsOneWidget);
      expect(find.text("FINISH: 181.2 lbs"), findsOneWidget);
      expect(find.text("Alex Morgan"), findsOneWidget);
      expect(find.text("ONE FITNESS · @onefitness.workout"), findsOneWidget);
    });
  });

  group("single-exercise PR challenge", () {
    test("PR is a built-in type and ranks only the locked lift by total weight", () {
      expect(kChallengeTemplates.containsKey("pr"), isTrue);
      expect(kChallengeTemplates["pr"]!.label, "PR Challenge");
      const challenge = Challenge(
        id: "ch-pr-dl",
        name: "Deadlift PR",
        template: "pr",
        metric: "Deadlift",
        exerciseName: "Deadlift",
        startDate: "2026-01-01",
        endDate: "2026-01-30",
        participantIds: ["a", "b"],
      );
      expect(challengeLockedExercise(challenge), "Deadlift");
      final records = {
        "a": const ClientRecord(
          id: "a",
          challengeProgress: {
            "ch-pr-dl": [
              ChallengeProgressEntry(value: 405, loggedAt: "Jan 8", exercise: "Back Squat", startWeight: 315, currentWeight: 405),
              ChallengeProgressEntry(value: 315, loggedAt: "Jan 9", exercise: "Deadlift", startWeight: 275, currentWeight: 315),
            ],
          },
        ),
        "b": const ClientRecord(
          id: "b",
          challengeProgress: {
            "ch-pr-dl": [
              ChallengeProgressEntry(value: 365, loggedAt: "Jan 8", exercise: "Deadlift", startWeight: 335, currentWeight: 365),
            ],
          },
        ),
      };
      final ranked = rankChallengeParticipants(
        challenge,
        const [
          ClientInfo(id: "a", name: "Ava Stone"),
          ClientInfo(id: "b", name: "Ben Cole"),
        ],
        records,
        const [],
      );
      expect(ranked.first.clientId, "b");
      expect(ranked.first.score, 365);
      expect(ranked.first.stat?.display, "Deadlift · 365 lbs");
      expect(ranked.first.stat?.isNewPr, isTrue);
      expect(ranked.last.clientId, "a");
      expect(ranked.last.score, 315);
    });

    test("open PR challenge ranks only the client's chosen lift", () {
      const challenge = Challenge(
        id: "ch-pr-open",
        name: "Open PR",
        template: "pr",
        metric: "Best lift (lbs)",
        startDate: "2026-01-01",
        endDate: "2026-01-30",
        participantIds: ["a"],
      );
      const record = ClientRecord(
        id: "a",
        challengeTargets: {"ch-pr-open": "Bench Press"},
        challengeProgress: {
          "ch-pr-open": [
            ChallengeProgressEntry(value: 405, loggedAt: "Jan 8", exercise: "Deadlift", currentWeight: 405),
            ChallengeProgressEntry(value: 225, loggedAt: "Jan 9", exercise: "Bench Press", startWeight: 185, currentWeight: 225),
          ],
        },
      );
      final stat = challengeLeaderboardStat("a", challenge, record, const []);
      expect(stat.exerciseName, "Bench Press");
      expect(stat.score, 225);
    });
  });
}
