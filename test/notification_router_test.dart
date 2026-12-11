import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/notifications/notification_handoff.dart";
import "package:onefitness/core/notifications/notification_navigation.dart";
import "package:onefitness/core/notifications/notification_router.dart";
import "package:onefitness/features/client/chat/chat_screen.dart";
import "package:onefitness/features/client/shell/client_shell_state.dart";

void main() {
  NotificationTarget go(Map<String, dynamic> data, String? role) => routeNotification(data, role: role);

  test("each known type opens the matching screen for the signed-in role", () {
    final cases = <_Case>[
      _Case("chat", client: "chat", coach: "chat", owner: "chat"),
      _Case("broadcast", client: "chat", coach: "chat", owner: "chat"),
      _Case("team-chat", client: "dashboard", coach: "chat", owner: "chat", clientFallback: true),
      _Case("session-reminder", client: "booking", coach: "schedule", owner: "schedule"),
      _Case("booking-confirmed", client: "booking", coach: "schedule", owner: "schedule"),
      _Case("rescheduled", client: "booking", coach: "schedule", owner: "schedule"),
      _Case("appointment-canceled", client: "booking", coach: "schedule", owner: "schedule"),
      _Case("no-show", client: "booking", coach: "schedule", owner: "schedule"),
      _Case("session-filled", client: "booking", coach: "schedule", owner: "schedule"),
      _Case("coach-unavailable", client: "booking", coach: "schedule", owner: "schedule"),
      _Case("unmarked-session", client: "booking", coach: "schedule", owner: "schedule"),
      _Case("waitlist", client: "booking", coach: "waitlist", owner: "waitlist"),
      _Case("waitlist-offer", client: "booking", coach: "waitlist", owner: "waitlist"),
      _Case("incomplete-intake", client: "forms", coach: "dashboard", owner: "dashboard"),
      _Case("program-assigned", client: "plans", coach: "dashboard", owner: "dashboard"),
      _Case("nutrition-plan", client: "nutrition", coach: "dashboard", owner: "dashboard"),
      _Case("merit-badge", client: "badges", coach: "dashboard", owner: "dashboard"),
      _Case("milestone", client: "badges", coach: "dashboard", owner: "dashboard"),
      _Case("goal-reached", client: "progress", coach: "dashboard", owner: "dashboard"),
      _Case("measurement", client: "progress", coach: "dashboard", owner: "dashboard"),
      _Case("photo", client: "progress", coach: "dashboard", owner: "dashboard"),
      _Case("comment", client: "progress", coach: "dashboard", owner: "dashboard"),
      _Case("pr", client: "progress", coach: "dashboard", owner: "dashboard"),
      _Case("monthly-progress", client: "progress", coach: "dashboard", owner: "dashboard"),
      _Case("habit-reminder", client: "habits", coach: "dashboard", owner: "dashboard"),
      _Case("challenge", client: "challenges", coach: "challenges", owner: "challenges"),
      _Case("squad-invite", client: "squad", coach: "dashboard", owner: "dashboard"),
      _Case("squad-like", client: "squad", coach: "dashboard", owner: "dashboard"),
      _Case("app-update", client: "dashboard", coach: "dashboard", owner: "dashboard"),
      _Case("announcement", client: "dashboard", coach: "dashboard", owner: "dashboard"),
      _Case("coach-request", client: "dashboard", coach: "requests", owner: "requests"),
      _Case("coach-application", client: "dashboard", coach: "requests", owner: "requests"),
      _Case("payout", client: "dashboard", coach: "mypay", owner: "reports"),
      _Case("fee-charged", client: "memberships", coach: "dashboard", owner: "collect"),
      _Case("outstanding-balance", client: "memberships", coach: "dashboard", owner: "collect"),
      _Case("payment-received", client: "memberships", coach: "dashboard", owner: "collect"),
      _Case("membership-renewed", client: "memberships", coach: "dashboard", owner: "collect"),
      _Case("low-sessions", client: "memberships", coach: "dashboard", owner: "collect"),
      _Case("sessions-low", client: "memberships", coach: "dashboard", owner: "dashboard"),
      _Case("sessions-used-up", client: "memberships", coach: "dashboard", owner: "dashboard"),
      _Case("package-used-up", client: "memberships", coach: "dashboard", owner: "dashboard"),
      _Case("package-discount", client: "memberships", coach: "dashboard", owner: "collect"),
      _Case("membership-freeze", client: "memberships", coach: "dashboard", owner: "collect"),
      _Case("sms-opt-in", client: "dashboard", coach: "dashboard", owner: "dashboard"),
      _Case("welcome", client: "dashboard", coach: "dashboard", owner: "dashboard"),
      _Case("signup", client: "dashboard", coach: "dashboard", owner: "dashboard"),
      _Case("moderation", client: "dashboard", coach: "dashboard", owner: "dashboard"),
      _Case("quiet-nudge", client: "habits", coach: "dashboard", owner: "dashboard"),
    ];

    for (final item in cases) {
      final client = go({"type": item.type}, "client");
      final coach = go({"type": item.type}, "coach");
      final owner = go({"type": item.type}, "owner");
      expect(client.screen, item.client, reason: "client ${item.type}");
      expect(coach.screen, item.coach, reason: "coach ${item.type}");
      expect(owner.screen, item.owner, reason: "owner ${item.type}");
      expect(client.fallback, item.clientFallback, reason: "client fallback ${item.type}");
    }
  });

  test("a used-up alert opens that client for the owner and the coach", () {
    final owner = go({"type": "sessions-used-up", "client_id": "client-1"}, "owner");
    final coach = go({"type": "sessions-low", "client_id": "client-1"}, "coach");
    expect(owner.screen, "clients");
    expect(owner.clientId, "client-1");
    expect(coach.screen, "clients");
    expect(coach.clientId, "client-1");
  });

  test("ids ride along, and a date opens the booking day", () {
    final client = go({
      "type": "session-reminder",
      "booking_id": "bk-1",
      "date": "2026-12-06",
      "slot": "540",
      "trainer_id": "coach-1",
    }, "client");
    expect(client.screen, "day");
    expect(client.bookingId, "bk-1");
    expect(client.date, "2026-12-06");
    expect(client.slot, 540);
    expect(client.trainerId, "coach-1");

    final coach = go({
      "type": "client-event",
      "kind": "booking",
      "booking_id": "bk-2",
      "client_id": "alex",
      "date": "2026-12-06",
    }, "coach");
    expect(coach.screen, "schedule");
    expect(coach.clientId, "alex");
    expect(coach.bookingId, "bk-2");

    final chat = go({"type": "chat", "thread_id": "demo-marcus", "message_id": "m1"}, "client");
    expect(chat.screen, "chat");
    expect(chat.threadId, "demo-marcus");
    expect(chat.messageId, "m1");

    final staffChat = go({"type": "chat", "clientId": "alex"}, "owner");
    expect(staffChat.screen, "chat");
    expect(staffChat.clientId, "alex");

    final intake = go({"type": "incomplete-intake", "client_id": "alex"}, "coach");
    expect(intake.screen, "clients");
    expect(intake.clientId, "alex");

    final fee = go({"type": "fee-charged", "client_id": "alex", "booking_id": "bk-3"}, "coach");
    expect(fee.screen, "clients");
    expect(fee.clientId, "alex");

    final quiet = go({"type": "quiet-nudge", "client_id": "alex"}, "owner");
    expect(quiet.screen, "clients");
    expect(quiet.clientId, "alex");

    final signup = go({"type": "signup", "client_id": "alex"}, "owner");
    expect(signup.screen, "clients");
  });

  test("old payloads that only have a title still open a screen", () {
    expect(go({"title": "Session reminder"}, "client").screen, "booking");
    expect(go({"title": "New message from Marcus"}, "client").screen, "chat");
    expect(go({"title": "New message from Alex"}, "coach").screen, "chat");
    expect(go({"title": "Message from Chris"}, "coach").screen, "chat");
    expect(go({"title": "Message from Chris"}, "coach").teamChat, isTrue);
    expect(go({"title": "Habit reminder"}, "client").screen, "habits");
    expect(go({"title": "New challenge"}, "client").screen, "challenges");
    expect(go({"title": "Merit Badge earned!"}, "client").screen, "badges");
    expect(go({"title": "New workout plan"}, "client").screen, "plans");
    expect(go({"title": "New nutrition plan"}, "client").screen, "nutrition");
    expect(go({"title": "You're on the waitlist"}, "client").screen, "booking");
    expect(go({"title": "A spot just opened up"}, "client").screen, "booking");
    expect(go({"title": "Fee charged"}, "client").screen, "memberships");
    expect(go({"title": "Outstanding balance"}, "owner").screen, "collect");
    expect(go({"title": "A coach request is waiting"}, "owner").screen, "requests");
    expect(go({"title": "Tap to get texts from your coach"}, "client").openSmsPrompt, isTrue);
    expect(go({"kind": "app-update"}, "client").screen, "dashboard");
    expect(go({"kind": "sms-opt-in", "screen": "dashboard"}, "client").openSmsPrompt, isTrue);
    expect(go({"kind": "coach_unavailable"}, "client").screen, "booking");
    expect(go({"type": "client-event", "kind": "cancel"}, "coach").screen, "schedule");
  });

  test("unknown, empty, and signed-out payloads fall home and do not throw", () {
    expect(go({}, "client").screen, "dashboard");
    expect(go({}, "client").fallback, isTrue);
    expect(go({"type": "made-up"}, "coach").fallback, isTrue);
    expect(go({"type": "chat"}, null).fallback, isTrue);
    expect(go({"type": "chat"}, "stranger").screen, "dashboard");
    expect(go({"slot": "nope", "type": "session-reminder"}, "client").slot, isNull);
    final weird = <String, dynamic>{"type": Object()};
    expect(routeNotification(weird, role: "client").screen, "dashboard");
  });

  test("a title on the notification block fills a data map that omitted it", () {
    final data = enrichNotificationData({"type": "chat"}, title: "New message from Marcus", body: "See you at 6");
    expect(data["title"], "New message from Marcus");
    expect(data["body"], "See you at 6");
    final kept = enrichNotificationData({"title": "Kept"}, title: "Ignored");
    expect(kept["title"], "Kept");
  });

  testWidgets("a cold start waits until the navigator is ready, then opens chat", (tester) async {
    NotificationHandoff.reset();
    addTearDown(NotificationHandoff.reset);
    NotificationHandoff.receive({"type": "chat", "thread_id": "demo-marcus"});
    expect(NotificationHandoff.pending, isNotNull);
    expect(NotificationHandoff.navigatorReady, isFalse);

    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Consumer(builder: (context, ref, _) {
          final screen = ref.watch(clientScreenProvider);
          final thread = ref.watch(clientChatOpenRequestProvider);
          return Scaffold(
            body: Column(
              children: [
                Text(screen, key: const Key("screen")),
                Text(thread ?? "", key: const Key("thread")),
                TextButton(
                  onPressed: () {
                    NotificationHandoff.markNavigatorReady(
                      role: "client",
                      apply: (target) => applyClientNotification(ref, target),
                    );
                  },
                  child: const Text("ready"),
                ),
              ],
            ),
          );
        }),
      ),
    ));

    expect(find.text("dashboard"), findsOneWidget);
    expect(NotificationHandoff.pending?["thread_id"], "demo-marcus");

    await tester.tap(find.text("ready"));
    await tester.pump();

    expect(find.text("chat"), findsOneWidget);
    expect(find.text("demo-marcus"), findsOneWidget);
    expect(NotificationHandoff.pending, isNull);
    expect(NotificationHandoff.navigatorReady, isTrue);
  });

  testWidgets("a tap before sign-in is delivered with the role that signs in", (tester) async {
    NotificationHandoff.reset();
    addTearDown(NotificationHandoff.reset);
    NotificationHandoff.receive({"title": "Session reminder", "booking_id": "bk-1", "date": "2026-12-06"});

    late NotificationTarget landed;
    await tester.pumpWidget(const SizedBox.shrink());
    expect(NotificationHandoff.pending, isNotNull);

    NotificationHandoff.markNavigatorReady(
      role: "client",
      apply: (target) => landed = target,
    );
    expect(landed.screen, "day");
    expect(landed.bookingId, "bk-1");
    expect(landed.date, "2026-12-06");
  });
}

class _Case {
  const _Case(
    this.type, {
    required this.client,
    required this.coach,
    required this.owner,
    this.clientFallback = false,
  });
  final String type;
  final String client;
  final String coach;
  final String owner;
  final bool clientFallback;
}
