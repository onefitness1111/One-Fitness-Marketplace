import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/core/coach/review_prompt.dart";
import "package:onefitness/core/motion/client_foreground.dart";
import "package:onefitness/core/motion/workout_complete_gate.dart";
import "package:onefitness/core/session/login_prompts.dart";
import "package:onefitness/core/utils/booking_utils.dart";
import "package:onefitness/core/utils/merge_token_utils.dart";
import "package:onefitness/core/utils/tour_seen.dart";
import "package:onefitness/data/models/booking.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/signature.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/models/waiver_doc.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/client/shell/client_shell.dart";
import "package:onefitness/features/client/shell/session_rating_card.dart";
import "package:onefitness/features/client/shell/session_rating_host.dart";

void main() {
  tearDown(() {
    LoginPrompts.reset();
    ClientForeground.blockers.value = 0;
  });

  group("tour seen flags", () {
    test("read the column or blob shape, and OR the two sources", () {
      expect(tourSeenFromJson(null), emptyTourSeen);
      expect(tourSeenFromJson({"dashboard": true}), (
        dashboard: true,
        drawer: false,
      ));
      final merged = mergeTourSeen(
        tourSeenFromJson({"dashboard": true}),
        tourSeenFromJson({"drawer": true}),
      );
      expect(merged.dashboard, isTrue);
      expect(merged.drawer, isTrue);
    });
  });

  group("waiver signed detection", () {
    const doc = WaiverDoc(
      id: "waiver-1",
      title: "Liability Waiver",
      body: "I understand the risks.",
    );

    test("a table signature with a matching hash counts as signed", () {
      final sig = SignedDocument(
        id: "row-1",
        docId: "waiver-1",
        title: "Liability Waiver",
        signedAt: "2026-11-01",
        documentVersionHash: documentVersionHash(doc.body),
      );
      final fromBlob = mergeSignedDocuments(const [], [sig]);
      expect(
        outstandingWaivers(
          allDocs: const [doc],
          signatures: fromBlob,
          clientPlanIds: const {},
        ),
        isEmpty,
      );
    });

    test("a blob entry missing a hash is repaired by the table row", () {
      const blob = SignedDocument(
        id: "sig-waiver",
        docId: "waiver-1",
        title: "Liability Waiver",
        signedAt: "Jun 1, 2026",
      );
      final table = SignedDocument(
        id: "row-1",
        docId: "waiver-1",
        title: "Liability Waiver",
        signedAt: "2026-11-01",
        documentVersionHash: documentVersionHash(doc.body),
      );
      final merged = mergeSignedDocuments([blob], [table]);
      expect(merged, hasLength(1));
      expect(merged.first.documentVersionHash, documentVersionHash(doc.body));
      expect(
        outstandingWaivers(
          allDocs: const [doc],
          signatures: merged,
          clientPlanIds: const {},
        ),
        isEmpty,
      );
    });

    test(
      "booking stays blocked until the current waiver is signed, then works",
      () {
        const info = ClientInfo(id: "c1", name: "Client");
        const record = ClientRecord(id: "c1");
        final unsigned = waiverGateCheck(
          info: info,
          record: record,
          waiverDocs: const [doc],
        );
        expect(unsigned, isNotNull);
        expect(unsigned!.reason, "waiver-required");

        final signed = record.copyWith(
          signatures: [
            SignedDocument(
              id: "row-1",
              docId: "waiver-1",
              title: "Liability Waiver",
              signedAt: "2026-11-01",
              documentVersionHash: documentVersionHash(doc.body),
            ),
          ],
        );
        expect(
          waiverGateCheck(info: info, record: signed, waiverDocs: const [doc]),
          isNull,
        );
      },
    );
  });

  group("workout complete", () {
    test("app open baselines existing workouts and shows nothing", () {
      final first = baselineWorkoutComplete(
        logs: const [
          LoggedWorkout(id: "a", loggedAt: "2026-01-01", didWork: true),
        ],
        storedSeen: null,
      );
      expect(first.showId, isNull);
      expect(first.seen, ["a"]);

      final reopen = baselineWorkoutComplete(
        logs: const [
          LoggedWorkout(id: "a", loggedAt: "2026-01-01", didWork: true),
          LoggedWorkout(id: "b", loggedAt: "2026-02-01", didWork: true),
        ],
        storedSeen: first.seen,
      );
      expect(reopen.showId, isNull);
      expect(reopen.seen, containsAll(["a", "b"]));
    });

    test("a workout logged after the baseline shows once", () {
      final shown = nextWorkoutComplete(
        logs: const [
          LoggedWorkout(id: "a", loggedAt: "2026-01-01", didWork: true),
          LoggedWorkout(id: "b", loggedAt: "2026-02-01", didWork: true),
        ],
        storedSeen: ["a"],
      );
      expect(shown.showId, "b");
    });
  });

  group("review prompt on open", () {
    // 10:30 AM PT on 2026-11-24 (PST = UTC-8).
    final morning = DateTime.utc(2026, 11, 24, 18, 30);
    // 2:00 PM PT, after a 10:00-11:00 AM session.
    final afternoon = DateTime.utc(2026, 11, 24, 22, 0);
    const session = CheckedInSession(
      bookingId: "b1",
      trainerId: "t1",
      date: "2026-11-24",
      slot: 600,
      clientId: "c1",
      attendanceStatus: "checked-in",
    );

    test(
      "first launch after this update skips already-ended sessions "
      "(store-update time is unknown, so the first open of the new code "
      "is the seed moment)",
      () {
        final decision = reviewPromptOnOpen(
          checkedIn: const [session],
          reviewedBookingIds: const {},
          deferrals: const [],
          storedConsidered: null,
          currentClientId: "c1",
          now: afternoon,
        );
        expect(decision.firstOpenAfterUpdate, isTrue);
        expect(decision.askId, isNull);
        expect(decision.considered, {"b1"});
      },
    );

    test(
      "a later open asks once for a session that ended while the app was closed",
      () {
        // A previous open during the session seeded an empty considered set.
        final decision = reviewPromptOnOpen(
          checkedIn: const [session],
          reviewedBookingIds: const {},
          deferrals: const [],
          storedConsidered: const {},
          currentClientId: "c1",
          now: afternoon,
        );
        expect(decision.firstOpenAfterUpdate, isFalse);
        expect(decision.askId, "b1");
        expect(decision.considered, {"b1"});
      },
    );

    test("a further open does not ask again for that session", () {
      final decision = reviewPromptOnOpen(
        checkedIn: const [session],
        reviewedBookingIds: const {},
        deferrals: const [],
        storedConsidered: const {"b1"},
        currentClientId: "c1",
        now: afternoon,
      );
      expect(decision.askId, isNull);
    });

    test(
      "a reviewed session, or one dismissed with Not today, is never asked",
      () {
        expect(
          reviewPromptOnOpen(
            checkedIn: const [session],
            reviewedBookingIds: const {"b1"},
            deferrals: const [],
            storedConsidered: const {},
            currentClientId: "c1",
            now: afternoon,
          ).askId,
          isNull,
        );
        expect(
          reviewPromptOnOpen(
            checkedIn: const [session],
            reviewedBookingIds: const {},
            deferrals: const [ReviewDeferral(bookingId: "b1", deferredOn: "2026-11-24")],
            storedConsidered: const {},
            currentClientId: "c1",
            now: afternoon,
          ).askId,
          isNull,
        );
      },
    );

    test("an in-progress session is not asked and not seeded as ended", () {
      final decision = reviewPromptOnOpen(
        checkedIn: const [session],
        reviewedBookingIds: const {},
        deferrals: const [],
        storedConsidered: const {},
        currentClientId: "c1",
        now: morning,
      );
      expect(decision.askId, isNull);
      expect(decision.considered, isEmpty);
    });
  });

  group("review prompt host", () {
    // 10:30 AM PT on 2026-11-24 (PST = UTC-8).
    final morning = DateTime.utc(2026, 11, 24, 18, 30);
    // 2:00 PM PT, after a 10:00-11:00 AM session.
    final afternoon = DateTime.utc(2026, 11, 24, 22, 0);

    Booking endedSession() => const Booking(
      id: "b1",
      clientId: "c1",
      trainerId: "t1",
      date: "2026-11-24",
      slot: 600,
      sessionType: "personal",
      discipline: "strength",
      attendanceStatus: "checked-in",
    );

    Future<({ProviderContainer container, ChangeNotifier tick, Set<String> saved})> boot(
      WidgetTester tester, {
      required DateTime Function() now,
      List<Booking>? bookings,
      Set<String>? storedConsidered,
      Set<String> reviewed = const {},
      List<ReviewDeferral> deferred = const [],
    }) async {
      final container = ProviderContainer();
      final tick = ChangeNotifier();
      final saved = <String>{};
      addTearDown(container.dispose);
      addTearDown(tick.dispose);
      container.read(trainersProvider.notifier).setAll(const [
        Trainer(id: "t1", name: "Coach Chris", coachName: "Coach Chris"),
      ]);
      container
          .read(clientBookingsProvider.notifier)
          .setAll(bookings ?? [endedSession()]);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: SessionRatingHost(
              key: UniqueKey(),
              currentClientId: "c1",
              now: now,
              recheck: tick,
              loadState: () async =>
                  (reviewed: reviewed, deferred: deferred),
              loadConsidered: () async => storedConsidered,
              saveConsidered: (ids) async {
                saved
                  ..clear()
                  ..addAll(ids);
              },
              deferReview: (bookingId, trainerId) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (container: container, tick: tick, saved: saved);
    }

    testWidgets(
      "first launch after this update does not ask about already-ended sessions", (
      tester,
    ) async {
      await boot(tester, now: () => afternoon);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.byType(SessionRatingCard), findsNothing);
    });

    testWidgets(
      "the card appears only after the booked session's end time passes",
      (tester) async {
        var now = morning;
        final launched = await boot(tester, now: () => now);
        expect(find.byType(SessionRatingCard), findsNothing);

        now = afternoon;
        launched.tick.notifyListeners();
        await tester.pumpAndSettle();
        expect(find.byType(SessionRatingCard), findsOneWidget);
        expect(
          find.text("How was your session with Coach Chris?"),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      "dismissing a workout-complete overlay does not raise the review",
      (tester) async {
        await boot(tester, now: () => afternoon);
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(find.byType(SessionRatingCard), findsNothing);

        ClientForeground.pushBlock();
        await tester.pump();
        ClientForeground.popBlock();
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(find.byType(SessionRatingCard), findsNothing);
      },
    );

    testWidgets(
      "a session that ended while the app was closed is asked once on the next open, then never again",
      (tester) async {
        // Prior open, during the session: seed with nothing ended yet.
        var now = morning;
        final first = await boot(
          tester,
          now: () => now,
          storedConsidered: null,
        );
        expect(find.byType(SessionRatingCard), findsNothing);
        expect(first.saved, isEmpty);

        // Next open, after the booked session ended while the app was closed.
        await boot(
          tester,
          now: () => afternoon,
          storedConsidered: first.saved,
        );
        expect(find.byType(SessionRatingCard), findsOneWidget);
        expect(
          find.text("How was your session with Coach Chris?"),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      "after that next-open prompt is recorded, a later open does not ask again",
      (tester) async {
        final second = await boot(
          tester,
          now: () => afternoon,
          storedConsidered: const {},
        );
        expect(find.byType(SessionRatingCard), findsOneWidget);
        expect(second.saved, contains("b1"));

        await boot(
          tester,
          now: () => afternoon,
          storedConsidered: second.saved,
        );
        expect(find.byType(SessionRatingCard), findsNothing);
      },
    );
  });

  group("waiver prompt after a real signature", () {
    Finder inDialog(String text) => find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text(text),
    );

    testWidgets("a client who already signed is not asked again", (
      tester,
    ) async {
      final original = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains("overflowed by")) return;
        original?.call(details);
      };
      addTearDown(() => FlutterError.onError = original);

      final container = ProviderContainer();
      addTearDown(container.dispose);
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      final docs = container.read(waiversProvider);
      expect(docs, isNotEmpty);
      final doc = docs.first;
      container
          .read(clientRecordProvider.notifier)
          .update(
            (r) => r.copyWith(
              tourSeenDashboard: true,
              tourSeenDrawer: true,
              signatures: [
                SignedDocument(
                  id: "sig-1",
                  docId: doc.id,
                  title: doc.title,
                  signedAt: "2026-11-01",
                  documentVersionHash: documentVersionHash(doc.body),
                ),
              ],
            ),
          );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: ClientShell()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text("Sign your waiver"), findsNothing);
      expect(inDialog("Sign now"), findsNothing);
    });
  });
}
