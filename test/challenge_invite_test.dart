import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";

import "package:onefitness/core/utils/challenge_invite.dart";
import "package:onefitness/core/utils/challenge_utils.dart";
import "package:onefitness/data/models/challenge.dart";
import "package:onefitness/features/client/challenges/challenge_invite_card.dart";

Challenge _challenge(String id, {String name = "30-Day New Year Shred", List<String> participants = const []}) => Challenge(
      id: id,
      name: name,
      template: "30-day",
      metric: "20 workouts in 30 days",
      startDate: "2026-01-01",
      endDate: "2026-01-30",
      participantIds: participants,
    );

Widget _app(Widget child) => MaterialApp(
      home: Scaffold(
        body: Center(
          child: SingleChildScrollView(child: child),
        ),
      ),
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ChallengeInviteSession.reset();
  });

  group("single challenge pop-up", () {
    testWidgets("Accept navigates to that challenge", (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      String? accepted;
      await tester.pumpWidget(_app(ChallengeInviteCard(
        challenges: [_challenge("ch-1")],
        hostNameFor: (_) => "Coach Chris",
        onAccept: (c) => accepted = c.id,
        onSkip: (_) {},
        onSkipAll: () {},
        onDeny: (_) {},
        onDenyAll: () {},
      )));
      await tester.pumpAndSettle();
      expect(find.text("Accept Challenge  →"), findsOneWidget);
      expect(find.text("NEW CHALLENGE"), findsOneWidget);
      await tester.tap(find.byKey(const Key("challenge-invite-accept")));
      expect(accepted, "ch-1");
    });

    test("Skip re-shows the invite next session", () async {
      final challenge = _challenge("ch-skip");
      ChallengeInviteSession.skip(challenge.id);
      final thisSession = await loadChallengeInviteQueue(
        challenges: [challenge],
        clientId: "c1",
        today: "2026-01-10",
      );
      expect(thisSession, isEmpty);

      ChallengeInviteSession.reset();
      final nextSession = await loadChallengeInviteQueue(
        challenges: [challenge],
        clientId: "c1",
        today: "2026-01-10",
      );
      expect(nextSession.map((c) => c.id), ["ch-skip"]);
    });

    test("Deny persists permanently for that user and challenge", () async {
      final store = ChallengeInviteStore();
      await store.deny("c1", "ch-deny");
      ChallengeInviteSession.reset();
      final queue = await loadChallengeInviteQueue(
        challenges: [_challenge("ch-deny")],
        clientId: "c1",
        today: "2026-01-10",
        store: store,
      );
      expect(queue, isEmpty);

      final otherUser = await loadChallengeInviteQueue(
        challenges: [_challenge("ch-deny")],
        clientId: "c2",
        today: "2026-01-10",
        store: store,
      );
      expect(otherUser.map((c) => c.id), ["ch-deny"]);
    });
  });

  group("multi-challenge 1 of N stepper", () {
    final two = [
      _challenge("ch-a", name: "Alpha Challenge"),
      _challenge("ch-b", name: "Beta Challenge"),
    ];

    testWidgets("shows the 1 of N stepper and the one-active-challenge note", (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(_app(ChallengeInviteCard(
        challenges: two,
        hostNameFor: (_) => "Coach Chris",
        onAccept: (_) {},
        onSkip: (_) {},
        onSkipAll: () {},
        onDeny: (_) {},
        onDenyAll: () {},
      )));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key("challenge-invite-stepper")), findsOneWidget);
      expect(find.textContaining("1 of 2"), findsOneWidget);
      expect(find.byKey(const Key("challenge-invite-one-active-note")), findsOneWidget);
      expect(find.text(kOneActiveChallengeMessage), findsOneWidget);
      expect(find.text("NEW CHALLENGE"), findsNothing);
      expect(find.text("NEW CHALLENGES"), findsOneWidget);
    });

    testWidgets("Skip steps to the next challenge", (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final skipped = <String>[];
      await tester.pumpWidget(_app(ChallengeInviteCard(
        challenges: two,
        hostNameFor: (_) => "Coach Chris",
        onAccept: (_) {},
        onSkip: (c) => skipped.add(c.id),
        onSkipAll: () {},
        onDeny: (_) {},
        onDenyAll: () {},
      )));
      await tester.pumpAndSettle();
      expect(find.text("Alpha Challenge"), findsOneWidget);
      await tester.tap(find.byKey(const Key("challenge-invite-skip")));
      await tester.pumpAndSettle();
      expect(skipped, ["ch-a"]);
      expect(find.text("Beta Challenge"), findsOneWidget);
    });

    testWidgets("Skip All dismisses the remaining queue", (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var skipAll = false;
      await tester.pumpWidget(_app(ChallengeInviteCard(
        challenges: two,
        hostNameFor: (_) => "Coach Chris",
        onAccept: (_) {},
        onSkip: (_) {},
        onSkipAll: () => skipAll = true,
        onDeny: (_) {},
        onDenyAll: () {},
      )));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key("challenge-invite-skip-all")));
      expect(skipAll, isTrue);
    });

    testWidgets("Deny steps to the next challenge", (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final denied = <String>[];
      await tester.pumpWidget(_app(ChallengeInviteCard(
        challenges: two,
        hostNameFor: (_) => "Coach Chris",
        onAccept: (_) {},
        onSkip: (_) {},
        onSkipAll: () {},
        onDeny: (c) => denied.add(c.id),
        onDenyAll: () {},
      )));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key("challenge-invite-deny")));
      await tester.pumpAndSettle();
      expect(denied, ["ch-a"]);
      expect(find.text("Beta Challenge"), findsOneWidget);
    });

    testWidgets("Deny All permanently dismisses every queued challenge", (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var denyAll = false;
      await tester.pumpWidget(_app(ChallengeInviteCard(
        challenges: two,
        hostNameFor: (_) => "Coach Chris",
        onAccept: (_) {},
        onSkip: (_) {},
        onSkipAll: () {},
        onDeny: (_) {},
        onDenyAll: () => denyAll = true,
      )));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key("challenge-invite-deny-all")));
      expect(denyAll, isTrue);
    });

    testWidgets("Accept opens one challenge at a time", (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final accepted = <String>[];
      await tester.pumpWidget(_app(ChallengeInviteCard(
        challenges: two,
        hostNameFor: (_) => "Coach Chris",
        onAccept: (c) => accepted.add(c.id),
        onSkip: (_) {},
        onSkipAll: () {},
        onDeny: (_) {},
        onDenyAll: () {},
      )));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key("challenge-invite-accept")));
      expect(accepted, ["ch-a"]);
    });
  });

  group("one active challenge at a time", () {
    test("an active participant sees zero invite pop-ups", () {
      final active = _challenge("ch-active", participants: ["c1"]);
      final other = _challenge("ch-new");
      final queue = challengeInviteQueue(
        challenges: [active, other],
        clientId: "c1",
        today: "2026-01-10",
        deniedIds: {},
        skippedIds: {},
        handledIds: {},
      );
      expect(queue, isEmpty);
      expect(occupyingChallenge([active, other], "c1", "2026-01-10")?.id, "ch-active");
    });
  });
}
