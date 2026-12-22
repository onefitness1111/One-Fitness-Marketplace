import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";

import "package:onefitness/core/chat/chat_formatting.dart";
import "package:onefitness/core/chat/owner_inbox.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/widgets/conversation_list.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/comm_message.dart";
import "package:onefitness/data/models/roster_client.dart";
import "package:onefitness/data/models/squad.dart";
import "package:onefitness/data/models/squad_chat_like.dart";
import "package:onefitness/data/models/squad_chat_message.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/client/chat/chat_screen.dart";
import "package:onefitness/features/client/squad/squad_chat_like_store.dart";
import "package:onefitness/features/client/squad/squad_chat_tab.dart";
import "package:onefitness/features/trainer/chat/coach_chat_screen.dart";
import "package:onefitness/features/trainer/chat/coach_message_bubble.dart";
import "package:onefitness/features/trainer/chat/team_chat_screen.dart";

ChatFormatRun _run(
  String text, {
  bool bold = false,
  bool italic = false,
  bool underline = false,
}) {
  return ChatFormatRun(
    text,
    bold: bold,
    italic: italic,
    underline: underline,
  );
}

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

Future<void> _pumpScaffold(WidgetTester tester, Widget child) async {
  AppColors.apply(AppPalette.dark);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.current,
      home: Scaffold(body: child),
    ),
  );
}

TextStyle? _spanStyle(WidgetTester tester, String text) {
  final rich = tester.widgetList<RichText>(find.byType(RichText));
  for (final widget in rich) {
    TextStyle? found;
    widget.text.visitChildren((span) {
      if (span is TextSpan && span.text == text) {
        found = span.style;
        return false;
      }
      return true;
    });
    if (found != null) return found;
    if (widget.text is TextSpan) {
      final root = widget.text as TextSpan;
      if (root.text == text) return root.style;
    }
  }
  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
  });

  group("parseChatFormatting", () {
    test("bold, italic, and underline each style their inner text", () {
      expect(parseChatFormatting("**Go**"), [_run("Go", bold: true)]);
      expect(parseChatFormatting("*Go*"), [_run("Go", italic: true)]);
      expect(parseChatFormatting("__Go__"), [_run("Go", underline: true)]);
    });

    test("nested combinations keep every flag", () {
      expect(
        parseChatFormatting("***Go***"),
        [_run("Go", bold: true, italic: true)],
      );
      expect(
        parseChatFormatting("__**Go**__"),
        [_run("Go", bold: true, underline: true)],
      );
      expect(
        parseChatFormatting("**__Go__**"),
        [_run("Go", bold: true, underline: true)],
      );
      expect(
        parseChatFormatting("*__Go__*"),
        [_run("Go", italic: true, underline: true)],
      );
      expect(
        parseChatFormatting("**See *this* now**"),
        [
          _run("See ", bold: true),
          _run("this", bold: true, italic: true),
          _run(" now", bold: true),
        ],
      );
    });

    test("plain sentences stay one unstyled run", () {
      expect(parseChatFormatting("See you at 6."), [_run("See you at 6.")]);
    });

    test("stray asterisks and snake_case stay literal", () {
      expect(stripChatFormatting("5 * 3"), "5 * 3");
      expect(parseChatFormatting("5 * 3"), [_run("5 * 3")]);
      expect(stripChatFormatting("one_fitness_app"), "one_fitness_app");
      expect(stripChatFormatting("a_b_c"), "a_b_c");
      expect(
        stripChatFormatting("https://one.fitness/foo_bar_baz"),
        "https://one.fitness/foo_bar_baz",
      );
      expect(stripChatFormatting("**unclosed"), "**unclosed");
      expect(stripChatFormatting("*unclosed"), "*unclosed");
      expect(stripChatFormatting("__unclosed"), "__unclosed");
      expect(stripChatFormatting("2 ** 3"), "2 ** 3");
    });

    test("mixed formatted and literal text keeps every character", () {
      expect(
        stripChatFormatting("Use **3x5** then one_fitness_app"),
        "Use 3x5 then one_fitness_app",
      );
      expect(
        parseChatFormatting("Use **3x5** then one_fitness_app"),
        [
          _run("Use "),
          _run("3x5", bold: true),
          _run(" then one_fitness_app"),
        ],
      );
    });
  });

  group("stripChatFormatting", () {
    test("previews and SMS drop markers and keep the words", () {
      expect(stripChatFormatting("**See you** at *6*"), "See you at 6");
      expect(
        stripChatFormatting("Coach: __Bring shoes__"),
        "Coach: Bring shoes",
      );
      expect(
        chatOutboundPlainText("***PR*** on __squat__"),
        "PR on squat",
      );
      expect(chatOutboundPlainText("5 * 3"), "5 * 3");
    });
  });

  group("applyChatFormat", () {
    test("wraps a selection and keeps it selected", () {
      const value = TextEditingValue(
        text: "hello world",
        selection: TextSelection(baseOffset: 0, extentOffset: 5),
      );
      final bold = applyChatFormat(value, ChatInlineFormat.bold);
      expect(bold.text, "**hello** world");
      expect(bold.selection, const TextSelection(baseOffset: 2, extentOffset: 7));

      final italic = applyChatFormat(value, ChatInlineFormat.italic);
      expect(italic.text, "*hello* world");
      expect(
        italic.selection,
        const TextSelection(baseOffset: 1, extentOffset: 6),
      );

      final underline = applyChatFormat(value, ChatInlineFormat.underline);
      expect(underline.text, "__hello__ world");
      expect(
        underline.selection,
        const TextSelection(baseOffset: 2, extentOffset: 7),
      );
    });

    test("unwraps a selection that already carries the markers", () {
      expect(
        applyChatFormat(
          const TextEditingValue(
            text: "**hello**",
            selection: TextSelection(baseOffset: 0, extentOffset: 9),
          ),
          ChatInlineFormat.bold,
        ).text,
        "hello",
      );
      expect(
        applyChatFormat(
          const TextEditingValue(
            text: "Say **hello**",
            selection: TextSelection(baseOffset: 6, extentOffset: 11),
          ),
          ChatInlineFormat.bold,
        ).text,
        "Say hello",
      );
      expect(
        applyChatFormat(
          const TextEditingValue(
            text: "*hello*",
            selection: TextSelection(baseOffset: 1, extentOffset: 6),
          ),
          ChatInlineFormat.italic,
        ).text,
        "hello",
      );
      expect(
        applyChatFormat(
          const TextEditingValue(
            text: "__hello__",
            selection: TextSelection(baseOffset: 2, extentOffset: 7),
          ),
          ChatInlineFormat.underline,
        ).text,
        "hello",
      );
    });

    test("empty selection inserts a pair and parks the cursor in the middle", () {
      const empty = TextEditingValue(
        text: "Hi ",
        selection: TextSelection.collapsed(offset: 3),
      );
      final bold = applyChatFormat(empty, ChatInlineFormat.bold);
      expect(bold.text, "Hi ****");
      expect(bold.selection, const TextSelection.collapsed(offset: 5));

      final italic = applyChatFormat(empty, ChatInlineFormat.italic);
      expect(italic.text, "Hi **");
      expect(italic.selection, const TextSelection.collapsed(offset: 4));

      final underline = applyChatFormat(empty, ChatInlineFormat.underline);
      expect(underline.text, "Hi ____");
      expect(underline.selection, const TextSelection.collapsed(offset: 5));
    });
  });

  testWidgets("FormattedChatText paints bold italic and underline", (
    tester,
  ) async {
    await _pumpScaffold(
      tester,
      const FormattedChatText(
        "Go **hard** *now* __today__",
        style: TextStyle(fontSize: 14, height: 1.35, color: Colors.white),
      ),
    );

    expect(find.text("Go hard now today"), findsOneWidget);
    expect(_spanStyle(tester, "hard")?.fontWeight, FontWeight.w700);
    expect(_spanStyle(tester, "now")?.fontStyle, FontStyle.italic);
    expect(_spanStyle(tester, "today")?.decoration, TextDecoration.underline);
  });

  testWidgets("B I U toolbar wraps, unwraps, and places the cursor", (
    tester,
  ) async {
    final controller = TextEditingController(text: "hello");
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);

    await _pumpScaffold(
      tester,
      Column(
        children: [
          ChatFormatToolbar(controller: controller, focusNode: focus),
          TextField(controller: controller, focusNode: focus),
        ],
      ),
    );

    controller.selection = const TextSelection(baseOffset: 0, extentOffset: 5);
    await tester.tap(find.byKey(const Key("chat-format-bold")));
    await tester.pump();
    expect(controller.text, "**hello**");
    expect(
      controller.selection,
      const TextSelection(baseOffset: 2, extentOffset: 7),
    );

    await tester.tap(find.byKey(const Key("chat-format-bold")));
    await tester.pump();
    expect(controller.text, "hello");

    controller.selection = const TextSelection.collapsed(offset: 5);
    await tester.tap(find.byKey(const Key("chat-format-italic")));
    await tester.pump();
    expect(controller.text, "hello**");
    expect(controller.selection, const TextSelection.collapsed(offset: 6));

    controller.value = const TextEditingValue(
      text: "",
      selection: TextSelection.collapsed(offset: 0),
    );
    await tester.tap(find.byKey(const Key("chat-format-underline")));
    await tester.pump();
    expect(controller.text, "____");
    expect(controller.selection, const TextSelection.collapsed(offset: 2));
  });

  testWidgets("client chat bubbles render pasted markers and keep the composer", (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(clientInfoProvider.notifier).update(
          (_) => const ClientInfo(
            id: "client-alex",
            name: "Alex Morgan",
            phone: "5550100199",
            smsOptIn: true,
          ),
        );
    container.read(clientRecordProvider.notifier).update(
          (_) => ClientRecord(
            id: "client-alex",
            comms: [
              _msg(id: "in-1", who: "trainer", text: "Do **this** *now*"),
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

    expect(find.text("Do this now"), findsOneWidget);
    expect(find.text("Do **this** *now*"), findsNothing);
    expect(_spanStyle(tester, "this")?.fontWeight, FontWeight.w700);
    expect(_spanStyle(tester, "now")?.fontStyle, FontStyle.italic);
    expect(find.byKey(const Key("chat-format-bold")), findsOneWidget);
    expect(find.byKey(const Key("chat-format-italic")), findsOneWidget);
    expect(find.byKey(const Key("chat-format-underline")), findsOneWidget);
  });

  testWidgets("coach bubbles render formatted text", (tester) async {
    await _pumpScaffold(
      tester,
      CoachMessageBubble(
        message: _msg(id: "c-1", who: "client", text: "__Hold__ **tight**"),
        isPending: false,
      ),
    );
    expect(find.text("Hold tight"), findsOneWidget);
    expect(_spanStyle(tester, "Hold")?.decoration, TextDecoration.underline);
    expect(_spanStyle(tester, "tight")?.fontWeight, FontWeight.w700);
  });

  testWidgets("owner staff bubbles render formatted text", (tester) async {
    await _pumpScaffold(
      tester,
      const StaffChatBubble(
        text: "***Team*** __note__",
        mine: true,
        senderName: null,
      ),
    );
    expect(find.text("Team note"), findsOneWidget);
    expect(_spanStyle(tester, "Team")?.fontWeight, FontWeight.w700);
    expect(_spanStyle(tester, "Team")?.fontStyle, FontStyle.italic);
    expect(_spanStyle(tester, "note")?.decoration, TextDecoration.underline);
  });

  testWidgets("squad chat renders formatted bubbles and the B I U toolbar", (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(clientInfoProvider.notifier).update(
          (_) => const ClientInfo(id: "m1", name: "Alex Morgan"),
        );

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
                    text: "See **you** at 6",
                  ),
                ],
              ),
              members: const [
                RosterClient(id: "m1", name: "Alex Morgan"),
                RosterClient(id: "m2", name: "Marcus"),
              ],
              likeStore: _MemoryLikes(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text("See you at 6"), findsOneWidget);
    expect(_spanStyle(tester, "you")?.fontWeight, FontWeight.w700);
    expect(find.byKey(const Key("chat-format-bold")), findsOneWidget);
  });

  testWidgets("conversation previews hide raw markers", (tester) async {
    await _pumpScaffold(
      tester,
      ConversationList(
        conversations: [
          ChatConversation(
            id: "coach-chris",
            name: "Coach Chris",
            preview: "Do **this** now",
            at: DateTime.utc(2026, 12, 16, 16),
          ),
        ],
        onOpen: (_) {},
        onNewChat: () {},
      ),
    );
    expect(find.text("Do this now"), findsOneWidget);
    expect(find.text("Do **this** now"), findsNothing);
  });

  testWidgets("coach and owner threads show the B I U composer", (tester) async {
    Future<void> openAs(String auth) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(trainerAuthProvider.notifier).signIn(auth);
      container.read(trainerRosterProvider.notifier).setAll(const [
        ClientInfo(id: "client-alex", name: "Alex Morgan", phone: "5550100199"),
      ]);
      container.read(trainerClientRecordsProvider.notifier).setAll({
        "client-alex": ClientRecord(
          id: "client-alex",
          comms: [
            _msg(id: "c-1", who: "client", text: "Need **help** today"),
          ],
        ),
      });
      container.read(clientInfoProvider.notifier).update(
            (_) => const ClientInfo(
              id: "client-alex",
              name: "Alex Morgan",
              phone: "5550100199",
              smsOptIn: true,
            ),
          );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.current,
            home: const Scaffold(body: CoachChatScreen()),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text("Alex Morgan"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    await openAs("coach-chris");
    expect(find.text("Need help today"), findsOneWidget);
    expect(find.byKey(const Key("chat-format-bold")), findsOneWidget);
    expect(find.byKey(const Key("chat-format-italic")), findsOneWidget);
    expect(find.byKey(const Key("chat-format-underline")), findsOneWidget);

    await openAs("owner");
    expect(find.byKey(const Key("chat-format-bold")), findsOneWidget);
    expect(find.byKey(const Key("chat-format-italic")), findsOneWidget);
    expect(find.byKey(const Key("chat-format-underline")), findsOneWidget);
  });

  test("owner inbox previews strip formatting markers", () {
    final rows = ownerClientThreads(
      roster: const [ClientInfo(id: "alex", name: "Alex Rivera")],
      commsByClient: {
        "alex": [
          CommMessage(
            id: "1",
            who: "client",
            text: "**See you** at 6.",
            at: "",
            trainerId: "chris",
            createdAt: DateTime(2026, 11, 21, 15, 40),
          ),
        ],
      },
      coaches: const [
        Trainer(id: "chris", name: "Christina Legal", coachName: "Coach Chris"),
      ],
      ownerIds: {"owner-1"},
      unreadKeys: {},
    );
    expect(rows.single.preview, "See you at 6.");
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
