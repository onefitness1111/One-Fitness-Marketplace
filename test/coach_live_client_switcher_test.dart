import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/core/feature_flags.dart";
import "package:onefitness/core/live_log/live_log_store.dart";
import "package:onefitness/core/session/login_prompts.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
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
import "package:onefitness/features/trainer/dashboard/coach_live_client_switcher.dart";
import "package:onefitness/features/trainer/dashboard/trainer_home_screen.dart";
import "package:shared_preferences/shared_preferences.dart";

const _clients = [
  CoachLiveClient(id: "alex", name: "Alex Morgan"),
  CoachLiveClient(id: "blair", name: "Blair Chen"),
  CoachLiveClient(id: "casey", name: "Casey Ng"),
];

Beep _beep({
  required String id,
  required String clientId,
  BeepKind kind = BeepKind.spot,
  String trainerId = "coach-chris",
  String? acknowledgedAt,
  String? cancelledAt,
}) =>
    Beep(
      id: id,
      sessionRunId: "run-semi",
      clientId: clientId,
      trainerId: trainerId,
      kind: kind,
      createdAt: "2026-12-25T18:00:00Z",
      exercise: "Bench Press",
      acknowledgedAt: acknowledgedAt,
      cancelledAt: cancelledAt,
    );

class _Selected extends StatefulWidget {
  const _Selected({required this.trainerId});
  final String trainerId;

  @override
  State<_Selected> createState() => _SelectedState();
}

class _SelectedState extends State<_Selected> {
  String selected = "alex";

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CoachLiveClientSwitcher(
          clients: _clients,
          selectedClientId: selected,
          trainerId: widget.trainerId,
          onSelect: (id, _) => setState(() => selected = id),
        ),
        const SizedBox(height: 12),
        Text("program:$selected", key: const Key("open-program")),
      ],
    );
  }
}

Widget _switcherApp(ProviderContainer container, {String trainerId = "coach-chris"}) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: AppTheme.current,
      home: Scaffold(
        backgroundColor: AppColors.bg,
        body: Padding(
          padding: const EdgeInsets.all(18),
          child: _Selected(trainerId: trainerId),
        ),
      ),
    ),
  );
}

Finder _tile(String id) => find.byKey(ValueKey("live-client-tile-$id"));
Finder _badge(String id) => find.byKey(ValueKey("live-client-spot-badge-$id"));

Future<void> _pumpMotion(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 420));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppColors.apply(AppPalette.dark);
    LoginPrompts.reset();
    SharedPreferences.setMockInitialValues({});
    LiveLogStore.instance.rememberPlace(clear: true);
    LiveLogStore.instance.dropSessionPlaces(prefix: isoToday());
  });

  test("openBeepForLiveClient lights only that client and trainer", () {
    final beeps = [
      _beep(id: "spot-blair", clientId: "blair"),
      _beep(id: "other-coach", clientId: "alex", trainerId: "coach-other"),
      _beep(id: "acked", clientId: "casey", acknowledgedAt: "2026-12-25T18:01:00Z"),
      _beep(id: "cancelled", clientId: "alex", cancelledAt: "2026-12-25T18:00:30Z"),
    ];
    expect(
      openBeepForLiveClient(beeps: beeps, clientId: "blair", trainerId: "coach-chris")?.id,
      "spot-blair",
    );
    expect(openBeepForLiveClient(beeps: beeps, clientId: "alex", trainerId: "coach-chris"), isNull);
    expect(openBeepForLiveClient(beeps: beeps, clientId: "casey", trainerId: "coach-chris"), isNull);
  });

  testWidgets("SPOT badge appears only on the client who beeped", (tester) async {
    expect(kBeepYourCoachEnabled, isTrue);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(beepsProvider.notifier).setAll([
      _beep(id: "spot-blair", clientId: "blair"),
    ]);

    await tester.pumpWidget(_switcherApp(container));
    await _pumpMotion(tester);

    expect(_badge("blair"), findsOneWidget);
    expect(find.descendant(of: _tile("blair"), matching: find.text("SPOT")), findsOneWidget);
    expect(_badge("alex"), findsNothing);
    expect(_badge("casey"), findsNothing);
    expect(find.descendant(of: _tile("alex"), matching: find.text("SPOT")), findsNothing);
    expect(find.descendant(of: _tile("casey"), matching: find.text("SPOT")), findsNothing);
  });

  testWidgets("badge clears when the coach acknowledges the Spot", (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final spot = _beep(id: "spot-blair", clientId: "blair");
    container.read(beepsProvider.notifier).setAll([spot]);

    await tester.pumpWidget(_switcherApp(container));
    await _pumpMotion(tester);
    expect(_badge("blair"), findsOneWidget);

    container.read(beepsProvider.notifier).apply(
          spot.copyWith(acknowledgedAt: "2026-12-25T18:01:00Z"),
        );
    await _pumpMotion(tester);
    expect(_badge("blair"), findsNothing);
    expect(find.text("SPOT"), findsNothing);
  });

  testWidgets("badge clears when the client cancels the Spot", (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final spot = _beep(id: "spot-blair", clientId: "blair");
    container.read(beepsProvider.notifier).setAll([spot]);

    await tester.pumpWidget(_switcherApp(container));
    await _pumpMotion(tester);
    expect(_badge("blair"), findsOneWidget);

    container.read(beepsProvider.notifier).apply(
          spot.copyWith(cancelledAt: "2026-12-25T18:00:30Z"),
        );
    await _pumpMotion(tester);
    expect(_badge("blair"), findsNothing);
    expect(find.text("SPOT"), findsNothing);
  });

  testWidgets("tapping the alerted tile still switches to that client's program", (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(beepsProvider.notifier).setAll([
      _beep(id: "spot-blair", clientId: "blair"),
    ]);

    await tester.pumpWidget(_switcherApp(container));
    await _pumpMotion(tester);
    expect(find.text("program:alex"), findsOneWidget);
    expect(_badge("blair"), findsOneWidget);

    await tester.tap(_tile("blair"));
    await _pumpMotion(tester);

    expect(find.text("program:blair"), findsOneWidget);
    expect(find.text("program:alex"), findsNothing);
    expect(_badge("blair"), findsOneWidget);
  });

  testWidgets("tapping the SPOT badge itself still switches clients", (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(beepsProvider.notifier).setAll([
      _beep(id: "spot-blair", clientId: "blair"),
    ]);

    await tester.pumpWidget(_switcherApp(container));
    await _pumpMotion(tester);

    await tester.tapAt(tester.getCenter(_badge("blair")));
    await _pumpMotion(tester);
    expect(find.text("program:blair"), findsOneWidget);
  });

  testWidgets("coach live session strip badges the spotting client and still switches programs", (tester) async {
    await _size(tester, const Size(800, 1000));
    final container = ProviderContainer(
      overrides: [
        trainerAuthProvider.overrideWith(() => _Auth()),
        trainerRosterProvider.overrideWith(() => _Roster()),
        trainerClientRecordsProvider.overrideWith(() => _Records()),
        allBookingsProvider.overrideWith(() => _Bookings()),
        liveSessionsProvider.overrideWith(() => _Live()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: TrainerHomeScreen())),
      ),
    );
    await tester.pump();

    final rejoin = find.text("● Live — rejoin");
    await tester.scrollUntilVisible(rejoin.first, 200);
    await tester.tap(rejoin.first);
    await tester.pump();
    await tester.pump();

    expect(find.text("CHOOSE A CLIENT"), findsOneWidget);
    await tester.tap(find.text("Alex Morgan"));
    await tester.pump();
    await tester.pump();

    expect(_tile("alex"), findsOneWidget);
    expect(_tile("blair"), findsOneWidget);

    container.read(beepsProvider.notifier).setAll([
      _beep(id: "spot-blair", clientId: "blair"),
    ]);
    await _pumpMotion(tester);

    expect(_badge("blair"), findsOneWidget);
    expect(_badge("alex"), findsNothing);
    expect(find.textContaining("needs a spot"), findsOneWidget);
    expect(find.text("On my way"), findsOneWidget);

    await tester.tap(_tile("blair"));
    await tester.pump();
    await tester.pump();
    await _pumpMotion(tester);

    expect(find.text("Blair Chen"), findsWidgets);
    await _startDay(tester, "Upper blair");
    expect(find.text("EXERCISE 1 OF 7"), findsOneWidget);
    expect(find.text("Move 1 blair"), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets("dark and light previews of the spotting client strip", (tester) async {
    await tester.runAsync(_loadShotFonts);
    tester.view.physicalSize = const Size(1170, 720);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    Future<void> shoot(AppPalette palette, String path) async {
      AppColors.apply(palette);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(beepsProvider.notifier).setAll([
        _beep(id: "spot-blair", clientId: "blair"),
      ]);
      final theme = AppTheme.current.copyWith(
        textTheme: AppTheme.current.textTheme.apply(fontFamily: "Montserrat"),
        primaryTextTheme: AppTheme.current.primaryTextTheme.apply(fontFamily: "Montserrat"),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: theme,
            home: Scaffold(
              backgroundColor: AppColors.bg,
              body: RepaintBoundary(
                key: const Key("shot"),
                child: ColoredBox(
                  color: AppColors.bg,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 28, 18, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "Semi-private · 6:00 PM",
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: AppColors.gold,
                            letterSpacing: 0.6,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          "Alex Morgan",
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: AppColors.txt,
                          ),
                        ),
                        const SizedBox(height: 12),
                        const _PreviewStrip(),
                        const SizedBox(height: 16),
                        Text(
                          "Sample data · Blair Chen needs a spot",
                          style: TextStyle(fontSize: 12, color: AppColors.mute),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await _pumpMotion(tester);
      expect(_badge("blair"), findsOneWidget);
      await _saveShot(tester, path);
    }

    await shoot(AppPalette.dark, "/opt/cursor/artifacts/coach_spot_tile_badge_dark.png");
    await shoot(AppPalette.light, "/opt/cursor/artifacts/coach_spot_tile_badge_light.png");
  });
}

class _PreviewStrip extends StatelessWidget {
  const _PreviewStrip();

  @override
  Widget build(BuildContext context) {
    return const CoachLiveClientSwitcher(
      clients: _clients,
      selectedClientId: "alex",
      trainerId: "coach-chris",
      onSelect: _noop,
    );
  }
}

void _noop(String clientId, MorphOrigin? origin) {}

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
        _booking(id: "b-alex", clientId: "alex"),
        _booking(id: "b-blair", clientId: "blair"),
      ];
}

class _Live extends LiveSessionsNotifier {
  @override
  List<LiveSession> build() => [
        LiveSession(
          id: "run-semi",
          trainerId: "coach-chris",
          date: isoToday(),
          slotMin: 18 * 60,
          sessionType: "semi-private",
          durationMin: 60,
          startedAt: DateTime.now().toUtc().subtract(const Duration(minutes: 12)).toIso8601String(),
        ),
      ];
}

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
        ],
      ),
    ],
  );
}

Booking _booking({required String id, required String clientId}) {
  return Booking(
    id: id,
    clientId: clientId,
    trainerId: "coach-chris",
    date: isoToday(),
    slot: 18 * 60,
    sessionType: "semi-private",
    discipline: "personal-training",
  );
}

Future<void> _startDay(WidgetTester tester, String dayTitle) async {
  final title = find.text(dayTitle);
  await tester.ensureVisible(title.first);
  await tester.pump();
  final card = find.ancestor(of: title.first, matching: find.byType(AppCard)).first;
  await tester.tap(find.descendant(of: card, matching: find.text("Start workout")));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _size(WidgetTester tester, Size logical) async {
  tester.view.physicalSize = Size(logical.width * 3, logical.height * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _loadShotFonts() async {
  final montserrat = FontLoader("Montserrat");
  for (final name in [
    "Montserrat-Regular.ttf",
    "Montserrat-Medium.ttf",
    "Montserrat-SemiBold.ttf",
    "Montserrat-Bold.ttf",
  ]) {
    final file = File("assets/fonts/$name");
    if (!file.existsSync()) continue;
    montserrat.addFont(Future<ByteData>.value(ByteData.sublistView(await file.readAsBytes())));
  }
  await montserrat.load();
}

Future<void> _saveShot(WidgetTester tester, String path) async {
  await tester.pump();
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key("shot")));
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 3));
  if (image == null) return;
  final bytes = await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.png));
  if (bytes == null) return;
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes.buffer.asUint8List());
}
