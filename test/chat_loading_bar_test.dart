import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";

import "package:onefitness/core/motion/app_loading_bar.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/widgets/chat_gate.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/comm_message.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/client/chat/chat_screen.dart";
import "package:onefitness/features/trainer/chat/coach_chat_screen.dart";

const _phone = "5550100199";

Future<void> _pump(WidgetTester tester, Widget home, {ProviderContainer? container}) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container ?? ProviderContainer(),
      child: MaterialApp(
        theme: AppTheme.current,
        home: Scaffold(body: home),
      ),
    ),
  );
}

void _expectLoadingBar() {
  expect(find.byType(AppLoadingBar), findsOneWidget);
  expect(find.byKey(const Key("app-loading-bar")), findsOneWidget);
  expect(find.text("Loading your chats…"), findsOneWidget);
}

void _expectLoadingGone() {
  expect(find.byType(AppLoadingBar), findsNothing);
  expect(find.text("Loading your chats…"), findsNothing);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets("the shared loading bar paints the chats label", (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.current,
        home: const Scaffold(body: ChatLoading()),
      ),
    );

    _expectLoadingBar();
    await tester.pump(const Duration(milliseconds: 200));
    _expectLoadingBar();
  });

  testWidgets("Reduce Motion holds a still loading bar", (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.current,
        home: const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Scaffold(body: ChatLoading()),
        ),
      ),
    );

    _expectLoadingBar();
    expect(find.byKey(const Key("app-loading-bar-fill")), findsOneWidget);
  });

  testWidgets("the phone gate shows the loading bar, then the child", (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(clientInfoProvider.notifier).update(
          (_) => const ClientInfo(id: "client-alex", name: "Alex Morgan", phone: _phone),
        );

    await _pump(
      tester,
      const ChatEntryGate(child: Text("Chats ready")),
      container: container,
    );
    await tester.pump();
    await tester.pump();

    _expectLoadingGone();
    expect(find.text("Chats ready"), findsOneWidget);
  });

  testWidgets("client Chat shows the loading bar, then the conversation list", (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(clientInfoProvider.notifier).update(
          (_) => const ClientInfo(id: "client-alex", name: "Alex Morgan", phone: _phone, smsOptIn: true),
        );
    container.read(clientRecordProvider.notifier).update(
          (_) => ClientRecord(
            id: "client-alex",
            comms: [
              CommMessage(
                id: "m1",
                who: "trainer",
                text: "See you at 6.",
                at: "",
                trainerId: "coach-chris",
                createdAt: DateTime.utc(2026, 12, 16, 16),
              ),
            ],
          ),
        );
    container.read(trainersProvider.notifier).setAll(const [
      Trainer(id: "coach-chris", name: "Chris", coachName: "Coach Chris"),
    ]);

    await _pump(tester, const ChatScreen(), container: container);

    _expectLoadingBar();
    expect(find.text("New message"), findsNothing);

    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    _expectLoadingGone();
    expect(find.text("New message"), findsOneWidget);
    expect(find.text("Coach Chris"), findsOneWidget);
  });

  testWidgets("coach Chat shows the loading bar, then the conversation list", (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(trainerAuthProvider.notifier).signIn("coach-chris");
    container.read(clientInfoProvider.notifier).update(
          (_) => const ClientInfo(id: "client-alex", name: "Alex Morgan", phone: _phone),
        );
    container.read(trainerRosterProvider.notifier).setAll(const [
      ClientInfo(id: "client-alex", name: "Alex Morgan", phone: _phone),
    ]);
    container.read(trainerClientRecordsProvider.notifier).setAll({
      "client-alex": ClientRecord(
        id: "client-alex",
        comms: [
          CommMessage(
            id: "c1",
            who: "client",
            text: "Need help today",
            at: "",
            trainerId: "coach-chris",
            createdAt: DateTime.utc(2026, 12, 16, 16),
          ),
        ],
      ),
    });

    await _pump(tester, const CoachChatScreen(), container: container);

    _expectLoadingBar();
    expect(find.text("Alex Morgan"), findsNothing);

    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    _expectLoadingGone();
    expect(find.text("Alex Morgan"), findsOneWidget);
    expect(find.text("New message"), findsOneWidget);
  });

  testWidgets("owner Chat shows the loading bar, then the inbox", (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(trainerAuthProvider.notifier).signIn("owner");
    container.read(clientInfoProvider.notifier).update(
          (_) => const ClientInfo(id: "owner-1", name: "Owner", phone: _phone),
        );
    container.read(trainerRosterProvider.notifier).setAll(const [
      ClientInfo(id: "client-alex", name: "Alex Morgan", phone: _phone),
    ]);
    container.read(trainersProvider.notifier).setAll(const [
      Trainer(id: "coach-chris", name: "Chris", coachName: "Coach Chris"),
    ]);
    container.read(trainerClientRecordsProvider.notifier).setAll({
      "client-alex": ClientRecord(
        id: "client-alex",
        comms: [
          CommMessage(
            id: "o1",
            who: "client",
            text: "See you at 6.",
            at: "",
            trainerId: "coach-chris",
            createdAt: DateTime.utc(2026, 12, 16, 16),
          ),
        ],
      ),
    });

    await _pump(tester, const CoachChatScreen(), container: container);

    _expectLoadingBar();
    expect(find.text("New broadcast"), findsNothing);

    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    _expectLoadingGone();
    expect(find.text("New message"), findsOneWidget);
    expect(find.text("New broadcast"), findsOneWidget);
    expect(find.text("Alex Morgan"), findsOneWidget);
  });
}
