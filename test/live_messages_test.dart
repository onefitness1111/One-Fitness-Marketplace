import "package:fake_async/fake_async.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/chat/live_messages.dart";
import "package:onefitness/core/chat/unread_chat.dart";
import "package:onefitness/core/utils/chat_channels.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/comm_message.dart";
import "package:onefitness/data/providers/trainer_providers.dart";

CommMessage msg(
  String id,
  String who, {
  String? trainerId,
  String? routedTo,
  DateTime? at,
  String text = "hello",
}) {
  return CommMessage(
    id: id,
    who: who,
    text: text,
    at: "",
    trainerId: trainerId,
    routedTo: routedTo,
    createdAt: at,
  );
}

void main() {
  final older = DateTime.utc(2026, 12, 1, 12);
  final newer = older.add(const Duration(minutes: 5));

  test("a saved record keeps a message that arrived while the chat was open", () {
    final stored = [msg("old", "trainer", text: "yesterday", at: older, trainerId: "coach-1")];
    final live = [
      ...stored,
      msg("new", "trainer", text: "I'll put you in at 5 PM today", at: newer, trainerId: "coach-1"),
    ];
    final kept = commsKeepingLive(stored, live);
    expect(kept.map((m) => m.id), ["new", "old"]);
    expect(kept.first.text, "I'll put you in at 5 PM today");
  });

  test("the open thread stays pinned only while it is on the newest message", () {
    expect(threadIsPinnedToLatest(hasScroll: false, pixels: 0, maxScrollExtent: 900), isTrue);
    expect(threadIsPinnedToLatest(hasScroll: true, pixels: 840, maxScrollExtent: 900), isTrue);
    expect(threadIsPinnedToLatest(hasScroll: true, pixels: 0, maxScrollExtent: 900), isFalse);
    expect(newestMessageId([
      msg("a", "trainer", at: older),
      msg("b", "trainer", at: newer),
    ]), "b");
  });

  test("merge keeps one copy of a message id and the later copy wins", () {
    final first = msg("1", "client", text: "first", at: older);
    final edited = msg("1", "client", text: "edited", at: older);
    final second = msg("2", "trainer", text: "reply", at: newer, trainerId: "coach-1");
    final merged = mergeMessagesById([first], [edited, second]);
    expect(merged.map((m) => m.id), ["2", "1"]);
    expect(merged.singleWhere((m) => m.id == "1").text, "edited");
  });

  test("mergeComms does not show the same message twice", () {
    clearLoadedComms();
    final container = ProviderContainer();
    addTearDown(() {
      clearLoadedComms();
      container.dispose();
    });
    final notifier = container.read(trainerClientRecordsProvider.notifier);
    notifier.setAll(const {"alex": ClientRecord(id: "alex")});
    final hello = msg("m1", "client", text: "Hello", at: older, trainerId: "coach-1");
    notifier.mergeComms({"alex": [hello]});
    notifier.mergeComms({
      "alex": [hello, msg("m1", "client", text: "Hello again", at: newer, trainerId: "coach-1")],
    });
    final comms = container.read(trainerClientRecordsProvider)["alex"]!.comms;
    expect(comms, hasLength(1));
    expect(comms.single.text, "Hello again");
  });

  test("a missing client record asks for a reload instead of throwing", () async {
    final logged = <Object>[];
    var patched = false;
    var reloaded = false;
    await deliverRealtimeMessage(
      clientId: "alex",
      recordLoaded: false,
      patch: () async => patched = true,
      reload: () async => reloaded = true,
      log: logged.add,
    );
    expect(patched, isFalse);
    expect(reloaded, isTrue);
    expect(logged.single.toString(), contains("alex"));
  });

  test("a loaded record is patched, and a throw falls back to a reload", () async {
    var patched = false;
    var reloaded = false;
    await deliverRealtimeMessage(
      clientId: "alex",
      recordLoaded: true,
      patch: () async => patched = true,
      reload: () async => reloaded = true,
      log: (error) => fail("$error"),
    );
    expect(patched, isTrue);
    expect(reloaded, isFalse);

    final logged = <Object>[];
    reloaded = false;
    await deliverRealtimeMessage(
      clientId: "alex",
      recordLoaded: true,
      patch: () async => throw StateError("no client record for alex"),
      reload: () async => reloaded = true,
      log: logged.add,
    );
    expect(reloaded, isTrue);
    expect(logged.single.toString(), contains("no client record"));
  });

  test("tryUpdate leaves the map alone when that client is not loaded", () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(trainerClientRecordsProvider.notifier);
    expect(notifier.tryUpdate("not-loaded", (record) => record), isFalse);
    expect(container.read(trainerClientRecordsProvider).containsKey("not-loaded"), isFalse);
  });

  test("resume reads every message and the foreground timer reads only newer ones", () {
    fakeAsync((async) {
      var resumed = true;
      var signedIn = true;
      var armed = false;
      final fullLoads = <int>[];
      final incremental = <DateTime>[];
      final announced = <bool>[];
      final held = DateTime.utc(2026, 12, 1, 15);
      final controller = LiveMessageController(
        loadAll: () async {
          fullLoads.add(1);
          return {};
        },
        loadSince: (since) async {
          incremental.add(since);
          return {};
        },
        latestHeldAt: () => held,
        onLoaded: (_, {required announce}) => announced.add(announce),
        isResumed: () => resumed,
        hasSession: () => signedIn,
        announcementsArmed: () => armed,
        markArmed: () => armed = true,
        interval: const Duration(seconds: 30),
      );
      addTearDown(controller.dispose);

      controller.start();
      async.elapse(const Duration(seconds: 30));
      async.flushMicrotasks();
      expect(fullLoads, isEmpty);
      expect(incremental, [held]);
      expect(announced, [false]);
      expect(armed, isTrue);

      resumed = false;
      controller.pause();
      async.elapse(const Duration(seconds: 90));
      expect(incremental, [held]);

      resumed = true;
      controller.onResume();
      async.flushMicrotasks();
      expect(fullLoads, [1]);
      expect(announced, [false, true]);

      async.elapse(const Duration(seconds: 30));
      async.flushMicrotasks();
      expect(incremental, [held, held]);

      signedIn = false;
      controller.tick();
      async.flushMicrotasks();
      expect(incremental, [held, held]);
    });
  });

  test("a dead realtime channel is subscribed again, a live one is not", () {
    expect(shouldResubscribeLiveChannel(LiveChannelSignal.error), isTrue);
    expect(shouldResubscribeLiveChannel(LiveChannelSignal.closed), isTrue);
    expect(shouldResubscribeLiveChannel(LiveChannelSignal.timedOut), isTrue);
    expect(shouldResubscribeLiveChannel(LiveChannelSignal.subscribed), isFalse);
    expect(resubscribeDelay(0), const Duration(seconds: 1));
    expect(resubscribeDelay(4), const Duration(seconds: 16));
    expect(resubscribeDelay(9), const Duration(seconds: 16));
  });

  test("staff banners use the client first name and clients see the coach name", () {
    expect(messageBannerTitle(staffFacingSenderLabel("Alex Rivera")), "New message from Alex");
    expect(messageBannerTitle(staffFacingSenderLabel("  ")), "New message from a client");
    expect(
      messageBannerTitle(clientFacingSenderLabel(businessThread: false, coachName: "Coach Chris")),
      "New message from Coach Chris",
    );
    expect(
      messageBannerTitle(clientFacingSenderLabel(businessThread: true, coachName: "Chris Legal")),
      "New message from $kMarketplaceName",
    );
    expect(clientFacingSenderLabel(businessThread: false, coachName: null), "your coach");
  });

  test("an incoming message banners unless that exact thread is already open", () {
    final clientReply = msg("sms-1", "client", trainerId: "coach-1", at: newer, text: "On my way");
    final ownSend = msg("out-1", "trainer", trainerId: "coach-1", at: newer);
    final loaded = {"alex": [clientReply, ownSend]};

    IncomingPlan planFor(String? open) => planIncomingMessages(
          alreadyHeld: const {},
          alreadyClaimed: const {},
          loaded: loaded,
          viewer: ChatViewerKind.coach,
          trainerAuth: "coach-1",
          openThreadKey: open,
          titleFor: (clientId, message) => "New message from Alex",
        );

    final closed = planFor(null);
    expect(closed.banner?.threadKey, "alex");
    expect(closed.banner?.title, "New message from Alex");
    expect(closed.banner?.body, "On my way");
    expect(closed.claimIds, containsAll(["sms-1", "out-1"]));
    expect(closed.markReadKeys, isEmpty);

    final open = planFor("alex");
    expect(open.banner, isNull);
    expect(open.markReadKeys, ["alex"]);
  });

  test("owner, coach, and client each name their own thread", () {
    final reply = msg("sms-1", "client", trainerId: "coach-1", at: newer);
    final fromCoach = msg("in-1", "trainer", trainerId: "coach-1", at: newer, text: "See you at 6");
    final business = msg("biz-1", "client", routedTo: "business", at: newer);

    expect(
      incomingThreadKey(reply, kind: ChatViewerKind.coach, clientId: "alex"),
      "alex",
    );
    expect(
      incomingThreadKey(reply, kind: ChatViewerKind.owner, clientId: "alex"),
      "owner:alex:coach-1",
    );
    expect(
      incomingThreadKey(business, kind: ChatViewerKind.owner, clientId: "alex"),
      "owner:alex:business",
    );
    expect(
      incomingThreadKey(fromCoach, kind: ChatViewerKind.client, clientId: "alex"),
      "coach-1",
    );
    expect(isIncomingForViewer(reply, kind: ChatViewerKind.coach, trainerAuth: "coach-2"), isFalse);
    expect(isIncomingForViewer(fromCoach, kind: ChatViewerKind.client, trainerAuth: null), isTrue);
    expect(isIncomingForViewer(fromCoach, kind: ChatViewerKind.owner, trainerAuth: "owner"), isFalse);

    final ownerOpen = planIncomingMessages(
      alreadyHeld: const {},
      alreadyClaimed: const {},
      loaded: {"alex": [reply]},
      viewer: ChatViewerKind.owner,
      trainerAuth: "owner",
      openThreadKey: "owner:alex:coach-1",
      titleFor: (clientId, message) => "New message from Alex",
    );
    expect(ownerOpen.banner, isNull);
    expect(ownerOpen.markReadKeys, ["owner:alex:coach-1"]);

    final clientOpen = planIncomingMessages(
      alreadyHeld: const {},
      alreadyClaimed: const {},
      loaded: {"alex": [fromCoach]},
      viewer: ChatViewerKind.client,
      trainerAuth: null,
      openThreadKey: "business",
      titleFor: (clientId, message) => "New message from Coach Chris",
    );
    expect(clientOpen.banner?.threadKey, "coach-1");
    expect(clientOpen.banner?.title, "New message from Coach Chris");
  });

  test("a push for the open thread is recognized for every role", () {
    expect(pushTargetsOpenThread({"client_id": "alex"}, "alex"), isTrue);
    expect(pushTargetsOpenThread({"client_id": "alex", "coach_key": "coach-1"}, "owner:alex:coach-1"), isTrue);
    expect(pushTargetsOpenThread({"client_id": "alex"}, "owner:alex:business"), isFalse);
    expect(pushTargetsOpenThread({"thread_id": "coach-1"}, "coach-1"), isTrue);
    expect(pushTargetsOpenThread({"thread_id": "market"}, "staff:market"), isTrue);
    expect(pushTargetsOpenThread({"open_key": "owner:alex:business"}, "owner:alex:business"), isTrue);
    expect(pushTargetsOpenThread({"type": "chat"}, null), isFalse);
    expect(isLiveChatPush({"type": "chat"}), isTrue);
    expect(isLiveChatPush({"type": "team-chat"}), isTrue);
    expect(isLiveChatPush({"title": "New message from Alex"}), isTrue);
    expect(isLiveChatPush({"type": "booking"}), isFalse);
  });

  test("switching accounts drops the previous unread keys", () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(unreadChatKeysProvider.notifier);
    notifier.debugSeed({"owner:alex:business", "staff:market"});
    expect(container.read(unreadChatKeysProvider), contains("owner:alex:business"));
    notifier.noteUnread("alex");
    expect(container.read(unreadChatKeysProvider), contains("alex"));
    notifier.clear("alex");
    expect(container.read(unreadChatKeysProvider), isNot(contains("alex")));
    notifier.resetForSession();
    expect(container.read(unreadChatKeysProvider), isEmpty);
  });
}
