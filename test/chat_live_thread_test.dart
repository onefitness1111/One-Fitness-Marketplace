import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";

import "package:onefitness/core/chat/message_sync.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/comm_message.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/client/chat/chat_screen.dart";
import "package:onefitness/features/trainer/chat/coach_chat_screen.dart";

const _coachId = "coach-chris";
const _clientId = "client-alex";
const _arrived = "I'll put you in at 5 PM today";
const _oldest = "Oldest note in the thread";
const _smsReply = "On my way";

CommMessage _note(
  String id,
  String who,
  DateTime at, {
  String text = "Earlier note",
}) {
  return CommMessage(
    id: id,
    who: who,
    text: text,
    at: "",
    trainerId: _coachId,
    channel: "inapp,sms",
    createdAt: at,
  );
}

List<CommMessage> _history() {
  final start = DateTime.utc(2026, 12, 16, 15);
  return [
    for (var i = 0; i < 18; i++)
      _note(
        "m$i",
        i.isEven ? "client" : "trainer",
        start.add(Duration(minutes: i)),
        text: i == 0 ? _oldest : "Note $i",
      ),
  ];
}

void _expectInsideList(WidgetTester tester, String text) {
  final message = tester.getRect(find.text(text));
  final list = tester.getRect(
    find.ancestor(of: find.text(text), matching: find.byType(ListView)),
  );
  expect(
    message.top,
    greaterThanOrEqualTo(list.top - 1),
    reason: "$text is above the thread",
  );
  expect(
    message.bottom,
    lessThanOrEqualTo(list.bottom + 1),
    reason: "$text is below the thread",
  );
}

Future<void> _pumpClientThread(
  WidgetTester tester,
  ProviderContainer container,
) async {
  container
      .read(clientInfoProvider.notifier)
      .update(
        (_) => const ClientInfo(
          id: _clientId,
          name: "Alex Morgan",
          phone: "5550100199",
          smsOptIn: true,
        ),
      );
  container
      .read(clientRecordProvider.notifier)
      .update((_) => ClientRecord(id: _clientId, comms: _history()));
  container.read(trainersProvider.notifier).setAll(const [
    Trainer(id: _coachId, name: "Chris", coachName: "Coach Chris"),
  ]);
  container.read(clientChatOpenRequestProvider.notifier).open(_coachId);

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
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
    clearLoadedComms();
  });

  tearDown(() {
    liveMessageRefresh = null;
    clearLoadedComms();
  });

  testWidgets("a coach message shows in the open client thread", (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final container = ProviderContainer();
    addTearDown(container.dispose);
    await _pumpClientThread(tester, container);

    _expectInsideList(tester, "Note 17");
    final oldest = find.text(_oldest);
    if (oldest.evaluate().isNotEmpty) {
      final message = tester.getRect(oldest);
      final list = tester.getRect(find.byType(ListView));
      expect(message.bottom, lessThan(list.top));
    }

    final arrivedAt = DateTime.utc(2026, 12, 16, 16, 38, 7);
    container.read(clientRecordProvider.notifier).update((record) {
      return record.copyWith(
        comms: [
          ...record.comms,
          _note("arrived", "trainer", arrivedAt, text: _arrived),
        ],
      );
    });
    await tester.pump();
    await tester.pump();

    expect(find.text(_arrived), findsOneWidget);
    _expectInsideList(tester, _arrived);
  });

  testWidgets(
    "the conversation list shows a coach message as soon as it arrives",
    (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container
          .read(clientInfoProvider.notifier)
          .update(
            (_) => const ClientInfo(
              id: _clientId,
              name: "Alex Morgan",
              phone: "5550100199",
              smsOptIn: true,
            ),
          );
      container
          .read(clientRecordProvider.notifier)
          .update(
            (_) => ClientRecord(
              id: _clientId,
              comms: [
                _note(
                  "m0",
                  "trainer",
                  DateTime.utc(2026, 12, 16, 15),
                  text: "See you at four",
                ),
              ],
            ),
          );
      container.read(trainersProvider.notifier).setAll(const [
        Trainer(id: _coachId, name: "Chris", coachName: "Coach Chris"),
      ]);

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

      expect(find.text("See you at four"), findsOneWidget);
      container.read(clientRecordProvider.notifier).update((record) {
        return record.copyWith(
          comms: [
            ...record.comms,
            _note(
              "arrived",
              "trainer",
              DateTime.utc(2026, 12, 16, 16, 38),
              text: _arrived,
            ),
          ],
        );
      });
      await tester.pump();

      expect(find.text(_arrived), findsOneWidget);
      expect(find.text("See you at four"), findsNothing);
      expect(find.byType(RefreshIndicator), findsOneWidget);
    },
  );

  testWidgets("pulling down on the open thread reloads messages", (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container
        .read(clientInfoProvider.notifier)
        .update(
          (_) => const ClientInfo(
            id: _clientId,
            name: "Alex Morgan",
            phone: "5550100199",
            smsOptIn: true,
          ),
        );
    container
        .read(clientRecordProvider.notifier)
        .update(
          (_) => ClientRecord(
            id: _clientId,
            comms: [
              _note(
                "m0",
                "trainer",
                DateTime.utc(2026, 12, 16, 15),
                text: "All good..",
              ),
            ],
          ),
        );
    container.read(trainersProvider.notifier).setAll(const [
      Trainer(id: _coachId, name: "Chris", coachName: "Coach Chris"),
    ]);
    container.read(clientChatOpenRequestProvider.notifier).open(_coachId);

    final pending = Completer<void>();
    var reloads = 0;
    liveMessageRefresh = ({bool incremental = false}) {
      reloads += 1;
      return pending.future;
    };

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

    expect(find.text("All good.."), findsOneWidget);
    final list = find.byType(ListView);
    final gesture = await tester.startGesture(tester.getCenter(list));
    await gesture.moveBy(const Offset(0, 300));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(reloads, 1);
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);

    pending.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets("a client text shows in the open coach thread", (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final container = ProviderContainer();
    addTearDown(container.dispose);
    clearLoadedComms();
    container.read(trainerAuthProvider.notifier).signIn(_coachId);
    container.read(trainerRosterProvider.notifier).setAll(const [
      ClientInfo(id: _clientId, name: "Alex Morgan", phone: "5550100199"),
    ]);
    container.read(trainerClientRecordsProvider.notifier).setAll({
      _clientId: ClientRecord(id: _clientId, comms: _history()),
    });
    container
        .read(clientInfoProvider.notifier)
        .update(
          (_) => const ClientInfo(
            id: _clientId,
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

    _expectInsideList(tester, "Note 17");

    container.read(trainerClientRecordsProvider.notifier).update(_clientId, (
      record,
    ) {
      return record.copyWith(
        comms: [
          ...record.comms,
          _note(
            "sms",
            "client",
            DateTime.utc(2026, 12, 16, 16, 40),
            text: _smsReply,
          ),
        ],
      );
    });
    await tester.pump();
    await tester.pump();

    expect(find.text(_smsReply), findsOneWidget);
    _expectInsideList(tester, _smsReply);
  });
}
