import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/live_log/live_log_store.dart";
import "package:onefitness/core/session/login_prompts.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/date_utils.dart";
import "package:onefitness/core/widgets/widgets.dart";
import "package:onefitness/data/models/booking.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/live_session.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/data/providers/beep_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/shared/session_logger_view.dart";
import "package:onefitness/features/trainer/dashboard/trainer_home_screen.dart";
import "package:shared_preferences/shared_preferences.dart";

/// Seven movements, two days, so the split picker and exercise 2 are distinct.
ClientRecord _person(String id, String programName) {
  return ClientRecord(
    id: id,
    savedPrograms: [
      SavedProgram(
        id: "prog-$id",
        name: programName,
        status: "active",
        programDays: [
          ProgramDay(
            id: "upper-$id",
            title: "Upper $id",
            exercises: [
              for (var i = 0; i < 7; i++)
                ExercisePrescription(id: "e$i-$id", name: "Move ${i + 1} $id", sets: 3, reps: 8),
            ],
          ),
          ProgramDay(
            id: "lower-$id",
            title: "Lower $id",
            exercises: [
              for (var i = 0; i < 7; i++)
                ExercisePrescription(id: "l$i-$id", name: "Lower ${i + 1} $id", sets: 3, reps: 8),
            ],
          ),
        ],
      ),
    ],
  );
}

Booking _booking({required String id, required String clientId, required int slot}) {
  return Booking(
    id: id,
    clientId: clientId,
    trainerId: "coach-chris",
    date: isoToday(),
    slot: slot,
    sessionType: "semi-private",
    discipline: "personal-training",
  );
}

LiveSession _run({required String id, required int slot}) {
  return LiveSession(
    id: id,
    trainerId: "coach-chris",
    date: isoToday(),
    slotMin: slot,
    sessionType: "semi-private",
    durationMin: 60,
    startedAt: DateTime.now().toUtc().subtract(const Duration(minutes: 12)).toIso8601String(),
  );
}

class _Auth extends TrainerAuthNotifier {
  @override
  String? build() => "owner";
}

class _Roster extends TrainerRosterNotifier {
  @override
  List<ClientInfo> build() => const [
        ClientInfo(id: "alex", name: "Alex Morgan"),
        ClientInfo(id: "blair", name: "Blair Chen"),
      ];
}

class _Records extends TrainerClientRecordsNotifier {
  @override
  Map<String, ClientRecord> build() => {
        "alex": _person("alex", "Alex - (4) per week"),
        "blair": _person("blair", "Blair - (4) per week"),
      };
}

class _Bookings extends AllBookingsNotifier {
  @override
  List<Booking> build() => [
        _booking(id: "b-am", clientId: "alex", slot: 8 * 60),
        _booking(id: "b-pm", clientId: "blair", slot: 20 * 60),
      ];
}

class _Live extends LiveSessionsNotifier {
  @override
  List<LiveSession> build() => [
        _run(id: "run-am", slot: 8 * 60),
        _run(id: "run-pm", slot: 20 * 60),
      ];
}

void main() {
  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
    LoginPrompts.reset();
    LiveLogStore.instance.rememberPlace(clear: true);
    LiveLogStore.instance.dropSessionPlaces(prefix: isoToday());
  });

  testWidgets("switching live sessions keeps each workout on its last screen", (tester) async {
    await _size(tester, const Size(390, 800));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        trainerAuthProvider.overrideWith(() => _Auth()),
        trainerRosterProvider.overrideWith(() => _Roster()),
        trainerClientRecordsProvider.overrideWith(() => _Records()),
        allBookingsProvider.overrideWith(() => _Bookings()),
        liveSessionsProvider.overrideWith(() => _Live()),
      ],
      child: const MaterialApp(home: Scaffold(body: TrainerHomeScreen())),
    ));
    await tester.pump();

    final rejoin = find.text("● Live — rejoin");
    await tester.scrollUntilVisible(rejoin.first, 200);
    await tester.tap(rejoin.first);
    await tester.pump();
    await tester.pump();

    expect(find.text("LIVE SESSIONS"), findsOneWidget);
    await _startDay(tester, "Upper alex");
    expect(find.text("EXERCISE 1 OF 7"), findsOneWidget);
    expect(find.text("Upper alex"), findsWidgets);
    await _next(tester);
    expect(find.text("EXERCISE 2 OF 7"), findsOneWidget);
    expect(find.text("Move 2 alex"), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, "135");
    await tester.pump();
    expect(find.text("135"), findsWidgets);

    final scroll = find.byKey(const ValueKey("workout-scroll-alex"));
    await tester.drag(scroll, const Offset(0, -120));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    final kept = _offset(tester, "alex");
    expect(kept, greaterThan(20));

    await tester.tap(find.text("8:00 PM"));
    await tester.pump();
    await tester.pump();
    expect(_visible(tester, find.text("Blair - (4) per week")), isTrue);
    expect(_visible(tester, find.text("EXERCISE 2 OF 7")), isFalse);

    await _startDay(tester, "Upper blair");
    expect(_visible(tester, find.text("EXERCISE 1 OF 7")), isTrue);
    expect(_visible(tester, find.text("Upper blair")), isTrue);

    await tester.tap(find.text("8:00 AM"));
    await tester.pump();
    await tester.pump();

    expect(_visible(tester, find.text("EXERCISE 2 OF 7")), isTrue);
    expect(_visible(tester, find.text("Move 2 alex")), isTrue);
    expect(_visible(tester, find.text("Upper alex")), isTrue);
    expect(_visible(tester, find.text("135")), isTrue);
    expect(_visible(tester, find.text("Alex - (4) per week")), isFalse);
    expect(_visible(tester, find.text("Start workout")), isFalse);
    expect(_offset(tester, "alex"), closeTo(kept, 1));

    final alex = LiveLogStore.instance.sessionPlace("${isoToday()}|${8 * 60}|coach-chris|alex");
    expect(alex?.started, isTrue);
    expect(alex?.dayId, "upper-alex");
    expect(alex?.exerciseIndex, 1);
    // Let the notification banner finish while the screen is still mounted.
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets("ending a live session drops its place so the split picker returns", (tester) async {
    await _size(tester, const Size(390, 800));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        trainerAuthProvider.overrideWith(() => _Auth()),
        trainerRosterProvider.overrideWith(() => _Roster()),
        trainerClientRecordsProvider.overrideWith(() => _Records()),
        allBookingsProvider.overrideWith(() => _Bookings()),
        liveSessionsProvider.overrideWith(() => _Live()),
      ],
      child: const MaterialApp(home: Scaffold(body: TrainerHomeScreen())),
    ));
    await tester.pump();
    final rejoin = find.text("● Live — rejoin");
    await tester.scrollUntilVisible(rejoin.first, 200);
    await tester.tap(rejoin.first);
    await tester.pump();
    await tester.pump();
    await _startDay(tester, "Upper alex");
    await _next(tester);
    expect(find.text("EXERCISE 2 OF 7"), findsOneWidget);

    await tester.tap(find.text("End"));
    await tester.pump();
    await tester.tap(find.text("End session"));
    await tester.pump();
    await tester.pump();

    expect(
      LiveLogStore.instance.sessionPlace("${isoToday()}|${8 * 60}|coach-chris|alex"),
      isNull,
    );

    final again = find.text("● Live — rejoin");
    expect(again, findsWidgets);
    await tester.tap(again.first);
    await tester.pump();
    await tester.pump();
    expect(_visible(tester, find.text("Alex - (4) per week")), isTrue);
    expect(_visible(tester, find.text("Start workout")), isTrue);
    expect(_visible(tester, find.text("EXERCISE 2 OF 7")), isFalse);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets("a rebuilt live session opens on the same exercise with the typed value", (tester) async {
    await _size(tester, const Size(390, 844));
    final store = LiveLogStore();
    Widget logger(Key key) {
      return SessionLoggerView(
        key: key,
        client: _person("alex", "Alex - (4) per week"),
        loggedBy: "coach",
        liveSync: false,
        offerBoxingTimer: false,
        logStore: store,
        sessionId: "2026-12-15|480|coach-chris",
        sessionPlaceKey: "2026-12-15|480|coach-chris|alex",
        onSave: (_) async {},
      );
    }

    await tester.pumpWidget(_app(logger(const ValueKey("first"))));
    await _settle(tester);
    await _startDay(tester, "Upper alex");
    await _next(tester);
    await tester.enterText(find.byType(TextField).first, "135");
    await tester.pump();
    expect(find.text("EXERCISE 2 OF 7"), findsOneWidget);

    await tester.pumpWidget(_app(logger(const ValueKey("rebuilt"))));
    await _settle(tester);
    expect(find.text("EXERCISE 2 OF 7"), findsOneWidget);
    expect(find.text("Move 2 alex"), findsOneWidget);
    expect(find.text("135"), findsWidgets);
    expect(find.text("Start workout"), findsNothing);
    expect(find.text("Alex - (4) per week"), findsNothing);
    expect(store.sessionPlace("2026-12-15|480|coach-chris|alex")?.dayId, "upper-alex");
    expect(store.sessionPlace("2026-12-15|480|coach-chris|alex")?.exerciseIndex, 1);
  });
}

Future<void> _startDay(WidgetTester tester, String dayTitle) async {
  final title = find.text(dayTitle);
  await tester.ensureVisible(title.first);
  await tester.pump();
  final card = find.ancestor(of: title.first, matching: find.byType(AppCard)).first;
  await tester.tap(find.descendant(of: card, matching: find.text("Start workout")));
  await _settle(tester);
}

Future<void> _next(WidgetTester tester) async {
  final next = find.text("Next");
  await tester.ensureVisible(next.first);
  await tester.pump();
  await tester.tap(next.first);
  await _settle(tester);
}

double _offset(WidgetTester tester, String clientId) {
  final view = tester.widget<SingleChildScrollView>(find.byKey(ValueKey("workout-scroll-$clientId")));
  return view.controller!.offset;
}

bool _visible(WidgetTester tester, Finder finder) {
  for (final element in finder.evaluate()) {
    var hidden = false;
    element.visitAncestorElements((ancestor) {
      final widget = ancestor.widget;
      if (widget is Offstage && widget.offstage) {
        hidden = true;
        return false;
      }
      return true;
    });
    if (!hidden) return true;
  }
  return false;
}

Future<void> _size(WidgetTester tester, Size logical) async {
  tester.view.physicalSize = Size(logical.width * 3, logical.height * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _app(Widget body) {
  return ProviderScope(
    child: MaterialApp(
      home: Scaffold(backgroundColor: AppColors.bg, body: body),
    ),
  );
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}
