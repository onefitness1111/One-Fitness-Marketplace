import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";

import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/widgets/chat_message_menu.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/comm_message.dart";
import "package:onefitness/data/models/roster_client.dart";
import "package:onefitness/data/models/squad.dart";
import "package:onefitness/data/models/squad_chat_like.dart";
import "package:onefitness/data/models/squad_chat_message.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/features/client/chat/chat_screen.dart";
import "package:onefitness/features/client/squad/squad_chat_like_store.dart";
import "package:onefitness/features/client/squad/squad_chat_tab.dart";
import "package:onefitness/features/trainer/chat/coach_message_bubble.dart";
import "package:onefitness/features/trainer/chat/team_chat_screen.dart";

const _incoming = "I'll put you in at 5 PM today";
const _outgoing = "Sounds good, see you then";

CommMessage _msg({
  required String id,
  required String who,
  required String text,
}) {
  return CommMessage(
    id: id,
    who: who,
    text: text,
    at: "",
    trainerId: "coach-chris",
    createdAt: DateTime.utc(2026, 12, 16, 16),
  );
}

Future<void> _pumpScaffold(
  WidgetTester tester,
  Widget child, {
  double keyboard = 0,
}) async {
  AppColors.apply(AppPalette.dark);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.current,
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(400, 800),
          viewInsets: EdgeInsets.only(bottom: keyboard),
        ),
        child: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String? clipboard;

  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
    clipboard = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          switch (call.method) {
            case "Clipboard.setData":
              clipboard = (call.arguments as Map)["text"] as String?;
              return null;
            case "Clipboard.getData":
              return <String, dynamic>{"text": clipboard};
            default:
              return null;
          }
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test("copy skips empty and non-text bodies", () async {
    expect(await copyChatMessageText(null), isFalse);
    expect(await copyChatMessageText("   "), isFalse);
    expect(clipboard, isNull);
    expect(await copyChatMessageText(_incoming), isTrue);
    expect(clipboard, _incoming);
  });

  test("squad shared cards still produce copyable text", () {
    expect(
      squadChatCopyText(type: "text", text: "See you at 6."),
      "See you at 6.",
    );
    expect(
      squadChatCopyText(type: "shared_progress", shareKind: "photo"),
      "Shared a progress photo",
    );
    expect(
      squadChatCopyText(type: "shared_progress", shareKind: "unknown"),
      "",
    );
  });

  testWidgets("long-pressing a coach bubble opens Copy and does not copy yet", (
    tester,
  ) async {
    await _pumpScaffold(
      tester,
      CoachMessageBubble(
        message: _msg(id: "in-1", who: "client", text: _incoming),
        isPending: false,
        onReact: (_) {},
      ),
    );

    await tester.longPress(find.text(_incoming));
    await tester.pumpAndSettle();

    expect(find.text("Copy"), findsOneWidget);
    expect(find.text("❤️  Heart"), findsOneWidget);
    expect(find.text("👍  Thumbs up"), findsOneWidget);
    expect(clipboard, isNull);

    await tester.tap(find.text("Copy"));
    await tester.pumpAndSettle();

    expect(clipboard, _incoming);
    expect(find.text("Copied"), findsOneWidget);
  });

  testWidgets("outgoing coach bubbles copy the full text", (tester) async {
    await _pumpScaffold(
      tester,
      CoachMessageBubble(
        message: _msg(id: "out-1", who: "trainer", text: _outgoing),
        isPending: false,
        onReact: (_) {},
      ),
    );

    await tester.longPress(find.text(_outgoing));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Copy"));
    await tester.pumpAndSettle();

    expect(clipboard, _outgoing);
    expect(find.text("Copied"), findsOneWidget);
  });

  testWidgets(
    "empty coach bubbles open Copy disabled and leave the clipboard",
    (tester) async {
      clipboard = "keep me";
      await _pumpScaffold(
        tester,
        CoachMessageBubble(
          message: _msg(id: "empty", who: "client", text: "   "),
          isPending: false,
        ),
      );

      await tester.longPress(find.byType(ChatMessageHoldTarget));
      await tester.pumpAndSettle();

      expect(find.text("Copy"), findsOneWidget);
      await tester.tap(find.text("Copy"));
      await tester.pumpAndSettle();
      expect(clipboard, "keep me");
    },
  );

  testWidgets("the copy menu still opens while the keyboard is up", (
    tester,
  ) async {
    await _pumpScaffold(
      tester,
      Align(
        alignment: Alignment.bottomCenter,
        child: CoachMessageBubble(
          message: _msg(id: "kb", who: "client", text: _incoming),
          isPending: false,
          onReact: (_) {},
        ),
      ),
      keyboard: 320,
    );

    await tester.longPress(find.text(_incoming));
    await tester.pumpAndSettle();

    expect(find.text("Copy"), findsOneWidget);
    final menu = tester.getRect(find.text("Copy"));
    expect(menu.bottom, lessThan(800 - 320 + 1));
  });

  testWidgets("client chat long-press copies an incoming message", (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container
        .read(clientInfoProvider.notifier)
        .update(
          (_) => const ClientInfo(
            id: "client-alex",
            name: "Alex Morgan",
            phone: "5550100199",
            smsOptIn: true,
          ),
        );
    container
        .read(clientRecordProvider.notifier)
        .update(
          (_) => ClientRecord(
            id: "client-alex",
            comms: [
              _msg(id: "in-1", who: "trainer", text: _incoming),
              _msg(id: "out-1", who: "client", text: _outgoing),
            ],
          ),
        );
    container.read(trainersProvider.notifier).setAll(const [
      Trainer(id: "coach-chris", name: "Chris", coachName: "Coach Chris"),
    ]);
    container.read(clientChatOpenRequestProvider.notifier).open("coach-chris");

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.current,
          home: const Scaffold(body: ChatScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text(_incoming));
    await tester.pumpAndSettle();

    expect(find.text("Copy"), findsOneWidget);
    expect(find.text("❤️  Heart"), findsOneWidget);
    expect(find.text("👍  Thumbs up"), findsOneWidget);
    expect(find.text("Report"), findsOneWidget);
    expect(clipboard, isNull);

    await tester.tap(find.text("Copy"));
    await tester.pumpAndSettle();
    expect(clipboard, _incoming);
    expect(find.text("Copied"), findsOneWidget);

    await tester.longPress(find.text(_outgoing));
    await tester.pumpAndSettle();
    expect(find.text("Copy"), findsOneWidget);
    expect(find.text("Report"), findsNothing);
    await tester.tap(find.text("Copy"));
    await tester.pumpAndSettle();
    expect(clipboard, _outgoing);
  });

  testWidgets("squad chat long-press copies a message", (tester) async {
    final store = _MemoryLikes();
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container
        .read(clientInfoProvider.notifier)
        .update((_) => const ClientInfo(id: "m1", name: "Alex Morgan"));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.current,
          home: Scaffold(
            body: SquadChatTab(
              squad: Squad(
                id: "morning",
                name: "Morning Crew",
                leadId: "m1",
                memberIds: const ["m1", "m2"],
                chat: [
                  SquadChatMessage(
                    id: "100",
                    from: "m2",
                    at: "9:00 AM",
                    text: _incoming,
                  ),
                  SquadChatMessage(
                    id: "101",
                    from: "m1",
                    at: "9:01 AM",
                    text: _outgoing,
                  ),
                ],
              ),
              members: const [
                RosterClient(id: "m1", name: "Alex Morgan"),
                RosterClient(id: "m2", name: "Marcus"),
              ],
              likeStore: store,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    await tester.longPress(find.text(_incoming));
    await tester.pumpAndSettle();
    expect(find.text("Copy"), findsOneWidget);
    expect(clipboard, isNull);
    await tester.tap(find.text("Copy"));
    await tester.pumpAndSettle();
    expect(clipboard, _incoming);
    expect(find.text("Copied"), findsOneWidget);

    await tester.longPress(find.text(_outgoing));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Copy"));
    await tester.pumpAndSettle();
    expect(clipboard, _outgoing);
  });

  testWidgets("team chat long-press copies a staff message", (tester) async {
    await _pumpScaffold(
      tester,
      const Column(
        children: [
          StaffChatBubble(
            text: _incoming,
            mine: false,
            senderName: "Coach Pat",
          ),
          StaffChatBubble(text: _outgoing, mine: true),
        ],
      ),
    );

    await tester.longPress(find.text(_incoming));
    await tester.pumpAndSettle();
    expect(find.text("Copy"), findsOneWidget);
    expect(find.text("❤️  Heart"), findsNothing);
    await tester.tap(find.text("Copy"));
    await tester.pumpAndSettle();
    expect(clipboard, _incoming);
    expect(find.text("Copied"), findsOneWidget);

    await tester.longPress(find.text(_outgoing));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Copy"));
    await tester.pumpAndSettle();
    expect(clipboard, _outgoing);
  });
}

class _MemoryLikes implements SquadChatLikeStore {
  @override
  Future<SquadChatLikeSnapshot> load(String squadId) async {
    return const SquadChatLikeSnapshot(likes: [], lastSeenAt: null);
  }

  @override
  Future<SquadChatLike> like({
    required String squadId,
    required String messageId,
    required String userId,
    required String label,
  }) async {
    return SquadChatLike(
      id: "like",
      squadId: squadId,
      messageId: messageId,
      userId: userId,
      label: label,
      createdAt: DateTime.utc(2026, 12, 16),
    );
  }

  @override
  Future<void> unlike({
    required String squadId,
    required String messageId,
    required String userId,
  }) async {}

  @override
  Future<void> markSeen({
    required String squadId,
    required String userId,
    required DateTime at,
  }) async {}

  @override
  void listen(
    String squadId,
    void Function(SquadChatLikeEvent event) onEvent,
  ) {}

  @override
  void dispose() {}
}
