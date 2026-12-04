import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/motion/skeleton.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/intake_schema.dart";
import "package:onefitness/data/providers/dashboard_extras.dart";
import "package:onefitness/data/providers/dashboard_load.dart";
import "package:onefitness/data/providers/supabase_bootstrap_provider.dart";
import "package:onefitness/features/client/dashboard/client_dashboard_screen.dart";

void main() {
  test("a failed home read is not an empty success and is logged", () async {
    final logs = <String>[];
    final previous = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) => logs.add(message ?? "");
    addTearDown(() => debugPrint = previous);
    LaunchQueryLog.reset();

    final empty = await readClientHomeRecord(
      "client-1",
      fetch: () async => const [],
      wait: (_) async {},
    );
    expect(empty.succeeded, isTrue);
    expect(empty.rows, isEmpty);
    expect(shouldPersistClientHomeSnapshot(empty), isTrue);
    expect(shouldPersistClientHomeSnapshot(null), isFalse);
    expect(logs.where((line) => line.contains("home-record fallback")), isEmpty);

    final delays = <Duration>[];
    var calls = 0;
    final failed = await readClientHomeRecord(
      "client-1",
      fetch: () async {
        calls++;
        throw Exception("offline");
      },
      wait: (delay) async => delays.add(delay),
    );
    expect(calls, homeRecordRetryDelays.length + 1);
    expect(delays, homeRecordRetryDelays);
    expect(failed.succeeded, isFalse);
    expect(failed.rows, isEmpty);
    expect(shouldPersistClientHomeSnapshot(failed), isFalse);
    expect(
      logs.where((line) => line.contains("home-record fallback")),
      isNotEmpty,
    );
  });

  test("backoff retries can still return the real home record", () async {
    var calls = 0;
    final read = await readClientHomeRecord(
      "client-1",
      fetch: () async {
        calls++;
        if (calls < 3) throw Exception("slow");
        return const [
          {
            "profile_id": "client-1",
            "intake": {
              "personalTraining": {"completed": true},
              "nutritional": {"completed": true},
            },
          },
        ];
      },
      wait: (_) async {},
    );
    expect(calls, 3);
    expect(read.succeeded, isTrue);
    expect(read.rows.single["profile_id"], "client-1");
    expect(shouldPersistClientHomeSnapshot(read), isTrue);
  });

  testWidgets("the intake card waits for a successful home load", (tester) async {
    await _pump(tester, load: HomeRecordLoad.loading, detailsReady: false);
    expect(find.byType(Skeleton), findsWidgets);
    expect(find.text("COMPLETE YOUR ONBOARDING"), findsNothing);
    expect(find.text("Couldn't load your info. Tap to retry"), findsNothing);

    await _pump(tester, load: HomeRecordLoad.loading, detailsReady: true);
    expect(find.byType(Skeleton), findsNothing);
    expect(find.text("COMPLETE YOUR ONBOARDING"), findsNothing);
    expect(find.text("Couldn't load your info. Tap to retry"), findsNothing);

    await _pump(tester, load: HomeRecordLoad.failed, detailsReady: false);
    expect(find.byType(Skeleton), findsNothing);
    expect(find.text("COMPLETE YOUR ONBOARDING"), findsNothing);
    expect(find.text("Couldn't load your info. Tap to retry"), findsOneWidget);
    expect(find.text("Loading today's log"), findsNothing);

    await _pump(tester, load: HomeRecordLoad.loaded, detailsReady: true);
    expect(find.text("Couldn't load your info. Tap to retry"), findsNothing);
    expect(find.text("COMPLETE YOUR ONBOARDING"), findsOneWidget);
    expect(find.text("Personalized Training Intake"), findsOneWidget);

    await _pump(
      tester,
      load: HomeRecordLoad.loaded,
      detailsReady: true,
      client: const ClientRecord(
        id: "c1",
        intake: {
          "personalTraining": IntakeRecord(completed: true),
          "nutritional": IntakeRecord(completed: true),
          "physical": IntakeRecord(completed: true),
        },
      ),
    );
    expect(find.text("COMPLETE YOUR ONBOARDING"), findsNothing);
    expect(find.text("Couldn't load your info. Tap to retry"), findsNothing);
  });

  testWidgets("the home-load failure row retries when tapped", (tester) async {
    var taps = 0;
    await _pump(
      tester,
      load: HomeRecordLoad.failed,
      detailsReady: false,
      overrides: [
        homeRecordRetryProvider.overrideWith((ref) => () async {
          taps++;
        }),
      ],
    );
    await tester.tap(find.byKey(const Key("home-record-retry")));
    await tester.pump();
    expect(taps, 1);
  });
}

Future<void> _pump(
  WidgetTester tester, {
  required HomeRecordLoad load,
  required bool detailsReady,
  ClientRecord client = const ClientRecord(id: "c1"),
  List<Override> overrides = const [],
}) {
  return tester.pumpWidget(ProviderScope(
    key: UniqueKey(),
    overrides: [
      homeRecordLoadProvider.overrideWith(() => _FixedHomeLoad(load)),
      homeDetailsReadyProvider.overrideWith(() => _FixedDetails(detailsReady)),
      ...overrides,
    ],
    child: MaterialApp(
      home: ClientDashboardScreen(
        client: client,
        info: const ClientInfo(id: "c1", name: "Alex Johnson"),
        plan: null,
        bookings: const [],
        earnedBadges: const [],
        onGoBooking: _noop,
        onLogWorkout: _noop,
        onPickDate: _ignore,
        onGoHabits: _noop,
        onGoToForm: _ignore,
        onGoMemberships: _noop,
      ),
    ),
  ));
}

void _noop() {}

void _ignore(String _) {}

class _FixedHomeLoad extends HomeRecordLoadNotifier {
  _FixedHomeLoad(this.value);
  final HomeRecordLoad value;

  @override
  HomeRecordLoad build() => value;
}

class _FixedDetails extends HomeDetailsReady {
  _FixedDetails(this.value);
  final bool value;

  @override
  bool build() => value;
}
