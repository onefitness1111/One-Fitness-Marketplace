import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/live_log/live_log_store.dart";
import "package:onefitness/core/navigation/local_back_stack.dart";
import "package:onefitness/core/session/login_prompts.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/date_utils.dart";
import "package:onefitness/core/widgets/slide_to_confirm_tile.dart";
import "package:onefitness/data/models/booking.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/comm_message.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/live_session.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/providers/beep_providers.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/trainer/shell/trainer_shell.dart";
import "package:onefitness/features/trainer/shell/trainer_shell_state.dart";
import "package:shared_preferences/shared_preferences.dart";

const _coachId = "coach-chris";
const _clientId = "alex";
const _clientName = "Alex Morgan";
const _chatPreview = "See you at the gym";

class _Auth extends TrainerAuthNotifier {
  @override
  String? build() => _coachId;
}

class _Trainers extends TrainersNotifier {
  @override
  List<Trainer> build() => const [
        Trainer(id: _coachId, name: "Chris", coachName: "Coach Chris"),
      ];
}

class _Roster extends TrainerRosterNotifier {
  @override
  List<ClientInfo> build() => const [
        ClientInfo(id: _clientId, name: _clientName, phone: "5550100199"),
      ];
}

class _Records extends TrainerClientRecordsNotifier {
  @override
  Map<String, ClientRecord> build() => {
        _clientId: ClientRecord(
          id: _clientId,
          savedPrograms: [
            SavedProgram(
              id: "prog-alex",
              name: "Alex - (4) per week",
              status: "active",
              programDays: [
                ProgramDay(
                  id: "upper-alex",
                  title: "Upper alex",
                  exercises: [
                    ExercisePrescription(
                      id: "e0-alex",
                      name: "Move 1 alex",
                      sets: 3,
                      reps: 8,
                    ),
                  ],
                ),
              ],
            ),
          ],
          comms: [
            CommMessage(
              id: "m1",
              who: "client",
              text: _chatPreview,
              at: "",
              trainerId: _coachId,
              createdAt: DateTime.utc(2026, 12, 22, 16),
            ),
          ],
        ),
      };
}

class _Bookings extends AllBookingsNotifier {
  @override
  List<Booking> build() => [
        Booking(
          id: "b-am",
          clientId: _clientId,
          trainerId: _coachId,
          date: isoToday(),
          slot: 8 * 60,
          sessionType: "semi-private",
          discipline: "personal-training",
        ),
      ];
}

class _Live extends LiveSessionsNotifier {
  @override
  List<LiveSession> build() => [
        LiveSession(
          id: "run-am",
          trainerId: _coachId,
          date: isoToday(),
          slotMin: 8 * 60,
          sessionType: "semi-private",
          durationMin: 60,
          startedAt: DateTime.now()
              .toUtc()
              .subtract(const Duration(minutes: 12))
              .toIso8601String(),
        ),
      ];
}

void main() {
  late ProviderContainer container;

  setUp(() async {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
    LoginPrompts.reset();
    LiveLogStore.instance.rememberPlace(clear: true);
    LiveLogStore.instance.dropSessionPlaces(prefix: isoToday());
    await LiveLogStore.instance.flush().timeout(
      const Duration(seconds: 2),
      onTimeout: () {},
    );
  });

  Future<void> boot(WidgetTester tester) async {
    container = ProviderContainer(
      overrides: [
        trainerAuthProvider.overrideWith(() => _Auth()),
        trainersProvider.overrideWith(() => _Trainers()),
        trainerRosterProvider.overrideWith(() => _Roster()),
        trainerClientRecordsProvider.overrideWith(() => _Records()),
        allBookingsProvider.overrideWith(() => _Bookings()),
        liveSessionsProvider.overrideWith(() => _Live()),
      ],
    );
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    container.read(trainerModeProvider.notifier).reset();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: TrainerShell()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> hideSnackBars(WidgetTester tester) async {
    final shell = find.byType(TrainerShell);
    if (shell.evaluate().isEmpty) return;
    ScaffoldMessenger.of(tester.element(shell)).clearSnackBars();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> goMode(WidgetTester tester, String mode) async {
    await hideSnackBars(tester);
    container.read(trainerModeProvider.notifier).go(mode);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> tapShellBack(WidgetTester tester) async {
    await hideSnackBars(tester);
    final back = find.byTooltip("Back");
    if (back.evaluate().isNotEmpty) {
      await tester.tap(back.first, warnIfMissed: false);
    } else {
      await tester.binding.handlePopRoute();
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> startWorkoutWithUnsavedSet(WidgetTester tester) async {
    if (find.text("Move 1 alex").evaluate().isEmpty) {
      final rejoin = find.text("● Live — rejoin");
      if (rejoin.evaluate().isNotEmpty) {
        await tester.scrollUntilVisible(rejoin.first, 200);
        await tester.tap(rejoin.first);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }
      if (find.text("Move 1 alex").evaluate().isEmpty) {
        final title = find.text("Upper alex");
        await tester.ensureVisible(title.first);
        await tester.pump();
        await tester.tap(find.text("Start workout").first, warnIfMissed: false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }
    }
    expect(find.text("Move 1 alex"), findsOneWidget);

    final fields = find.descendant(
      of: find.byType(SlideToConfirmTile),
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.first, "12");
    await tester.pump();
  }

  testWidgets(
    "backing out of a chat thread while a workout has unsaved sets returns to the chat list",
    (tester) async {
      await boot(tester);
      await startWorkoutWithUnsavedSet(tester);
      expect(container.read(localBackStackProvider), isNotEmpty);

      await goMode(tester, "chat");
      expect(find.text(_clientName), findsWidgets);
      await tester.tap(find.text(_clientName).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(_chatPreview), findsOneWidget);

      await tapShellBack(tester);

      expect(find.text("Save this workout?"), findsNothing);
      expect(find.text("All chats"), findsOneWidget);
      expect(find.text(_chatPreview), findsOneWidget);
      expect(container.read(trainerModeProvider), "chat");

      await goMode(tester, "dashboard");
      expect(find.text("Move 1 alex"), findsOneWidget);
      expect(find.text("12"), findsWidgets);
    },
  );

  testWidgets(
    "backing out of the active workout screen with unsaved sets still asks to save",
    (tester) async {
      await boot(tester);
      await startWorkoutWithUnsavedSet(tester);
      expect(find.text("12"), findsWidgets);

      await hideSnackBars(tester);
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text("Save this workout?"), findsOneWidget);
      expect(
        find.text(
          "You have sets that are not saved to the workout yet. They stay on this phone as a draft either way.",
        ),
        findsOneWidget,
      );

      Navigator.of(tester.element(find.text("Keep going"))).pop("stay");
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text("Save this workout?"), findsNothing);
      expect(find.text("Move 1 alex"), findsOneWidget);
      expect(find.text("12"), findsWidgets);
    },
  );

  testWidgets(
    "backing out of Schedule while a workout has unsaved sets does not ask to save",
    (tester) async {
      await boot(tester);
      await startWorkoutWithUnsavedSet(tester);

      await goMode(tester, "schedule");
      expect(container.read(trainerModeProvider), "schedule");
      await tapShellBack(tester);

      expect(find.text("Save this workout?"), findsNothing);
      expect(container.read(trainerModeProvider), isNot("schedule"));

      await goMode(tester, "dashboard");
      expect(find.text("Move 1 alex"), findsOneWidget);
      expect(find.text("12"), findsWidgets);
    },
  );
}
