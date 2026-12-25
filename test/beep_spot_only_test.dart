import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/core/feature_flags.dart";
import "package:onefitness/core/live_log/live_log_sync.dart";
import "package:onefitness/core/notifications/push_service.dart";
import "package:onefitness/core/session/login_prompts.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/date_utils.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/live_session.dart";
import "package:onefitness/data/providers/beep_providers.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/features/client/beep/beep_bar.dart";
import "package:onefitness/features/shared/live_log_widgets.dart";
import "package:onefitness/features/trainer/beep/coach_beep_alerts.dart";

LiveSession _liveRun() => LiveSession(
      id: "run-1",
      trainerId: "coach-1",
      date: isoToday(),
      slotMin: 1260,
      sessionType: "semi-private",
      startedAt: DateTime.now().toUtc().toIso8601String(),
    );

Beep _spot({
  String id = "beep-1",
  String? acknowledgedAt,
  String? exercise = "Bench Press",
}) =>
    Beep(
      id: id,
      sessionRunId: "run-1",
      clientId: "demo-alex",
      trainerId: "coach-1",
      kind: BeepKind.spot,
      createdAt: DateTime.now().toUtc().toIso8601String(),
      exercise: exercise,
      acknowledgedAt: acknowledgedAt,
    );

Future<ProviderContainer> _liveClient() async {
  final container = ProviderContainer();
  container.read(clientInfoProvider.notifier).update(
        (_) => const ClientInfo(id: "demo-alex", name: "Alex Morgan"),
      );
  container.read(coachLedDaysProvider.notifier).setAll([
    const CoachLedDay(clientId: "demo-alex", dayId: "day-1", trainerId: "coach-1"),
  ]);
  container.read(liveSessionsProvider.notifier).setAll([_liveRun()]);
  return container;
}

Widget _app(ProviderContainer container, Widget child) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: AppTheme.current,
      home: Scaffold(
        backgroundColor: AppColors.bg,
        body: Padding(
          padding: const EdgeInsets.all(18),
          child: child,
        ),
      ),
    ),
  );
}

void main() {
  setUp(() {
    AppColors.apply(AppPalette.dark);
    LoginPrompts.reset();
    LiveLogOutbox.pending.value = 0;
  });

  test("the compile-time switch is on for Spot-only Beep Your Coach", () {
    expect(kBeepYourCoachEnabled, isTrue);
    expect(
      File("lib/core/feature_flags.dart").readAsStringSync(),
      contains("Spot-only"),
    );
  });

  test("beep push payloads are handled while the feature is on", () {
    expect(PushService.shouldHandlePush({"type": "beep"}), isTrue);
    expect(PushService.shouldHandlePush({"type": "chat"}), isTrue);
  });

  test("every user-visible surface is still gated on the switch", () {
    const paths = [
      "lib/features/client/plans/workout_tab.dart",
      "lib/features/shared/session_logger_view.dart",
      "lib/features/client/beep/beep_bar.dart",
      "lib/features/client/beep/client_live_session_layer.dart",
      "lib/features/trainer/beep/coach_beep_alerts.dart",
      "lib/features/trainer/dashboard/trainer_home_screen.dart",
      "lib/features/trainer/settings/customize_platform_screen.dart",
      "lib/core/notifications/push_service.dart",
    ];
    for (final path in paths) {
      expect(
        File(path).readAsStringSync().contains("kBeepYourCoachEnabled"),
        isTrue,
        reason: "$path should check kBeepYourCoachEnabled",
      );
    }
  });

  test("the client beep UI never offers Help or Done", () {
    final src = File("lib/features/client/beep/beep_bar.dart").readAsStringSync();
    expect(src.contains("kind: BeepKind.help"), isFalse);
    expect(src.contains("kind: BeepKind.spot"), isTrue);
    expect(src.contains('"Need a spot?"'), isTrue);
    expect(src.contains('"Beep Your Coach"'), isTrue);
    expect(src.contains('"Help"'), isFalse);
    expect(src.contains('"Done"'), isFalse);
  });

  testWidgets("BeepBar stays hidden until a coach-led session is active", (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(clientInfoProvider.notifier).update(
          (_) => const ClientInfo(id: "demo-alex", name: "Alex Morgan"),
        );

    await tester.pumpWidget(
      _app(
        container,
        const BeepBar(exerciseNames: ["Bench Press"], focusIndex: 0),
      ),
    );
    await tester.pump();
    expect(find.text("Need a spot?"), findsNothing);
    expect(find.text("Beep Your Coach"), findsNothing);
    expect(tester.getSize(find.byType(BeepBar)).height, 0);
  });

  testWidgets("BeepBar is Spot-only and sends BeepKind.spot", (tester) async {
    final container = await _liveClient();
    addTearDown(container.dispose);
    BeepKind? sentKind;
    String? sentExercise;

    await tester.pumpWidget(
      _app(
        container,
        BeepBar(
          exerciseNames: const ["Bench Press"],
          focusIndex: 0,
          sendSpot: ({
            required sessionRunId,
            required trainerId,
            required kind,
            exercise,
          }) async {
            sentKind = kind;
            sentExercise = exercise;
            return _spot(exercise: exercise);
          },
        ),
      ),
    );
    await tester.pump();

    expect(find.text("Need a spot?"), findsOneWidget);
    expect(find.text("Beep Your Coach"), findsOneWidget);
    expect(find.text("Semi-Private"), findsOneWidget);
    expect(find.text("Help"), findsNothing);
    expect(find.text("Done"), findsNothing);
    expect(find.text("Spot"), findsNothing);

    await tester.tap(find.text("Beep Your Coach"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    expect(sentKind, BeepKind.spot);
    expect(sentExercise, "Bench Press");
    expect(find.text("Coach notified · Bench Press"), findsOneWidget);
    expect(find.text("Cancel"), findsOneWidget);
    expect(find.text("Beep Your Coach"), findsNothing);
  });

  testWidgets("standing Spot shows Coach is coming and can be cancelled", (tester) async {
    final container = await _liveClient();
    addTearDown(container.dispose);
    container.read(beepsProvider.notifier).setAll([
      _spot(acknowledgedAt: DateTime.now().toUtc().toIso8601String()),
    ]);
    var cancelled = false;

    await tester.pumpWidget(
      _app(
        container,
        BeepBar(
          exerciseNames: const ["Bench Press"],
          focusIndex: 0,
          cancelBeep: (id) async {
            cancelled = id == "beep-1";
          },
        ),
      ),
    );
    await tester.pump();

    expect(find.text("Coach is coming · Bench Press"), findsOneWidget);
    expect(find.text("Cancel"), findsOneWidget);

    await tester.tap(find.text("Cancel"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(cancelled, isTrue);
    expect(find.text("Beep Your Coach"), findsOneWidget);
  });

  testWidgets("Full View keeps a one-tap Spot with an exercise chip selector", (tester) async {
    final container = await _liveClient();
    addTearDown(container.dispose);
    String? sentExercise;

    await tester.pumpWidget(
      _app(
        container,
        BeepBar(
          exerciseNames: const ["Bench Press", "Squat"],
          focusIndex: 0,
          fullView: true,
          sendSpot: ({
            required sessionRunId,
            required trainerId,
            required kind,
            exercise,
          }) async {
            sentExercise = exercise;
            return _spot(exercise: exercise);
          },
        ),
      ),
    );
    await tester.pump();

    expect(find.text("Help"), findsNothing);
    expect(find.text("Done"), findsNothing);
    expect(find.text("Bench Press"), findsOneWidget);
    expect(find.text("Squat"), findsOneWidget);

    await tester.tap(find.text("Squat"));
    await tester.pump();
    await tester.tap(find.text("Beep Your Coach"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(sentExercise, "Squat");
  });

  testWidgets("CoachBeepAlerts still wraps the session while the feature is on", (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: CoachBeepAlerts(
            trainerId: "coach-1",
            child: Text("session body"),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text("session body"), findsOneWidget);
  });

  testWidgets("LiveSyncBanner renders live and gold offline states", (tester) async {
    LiveLogOutbox.pending.value = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.current,
        home: const Scaffold(
          body: LiveSyncBanner(otherParty: "your coach"),
        ),
      ),
    );
    await tester.pump();
    expect(find.text("Live sync active"), findsOneWidget);
    expect(find.text("Shared with your coach · Changes appear instantly"), findsOneWidget);
    expect(find.text("LIVE"), findsOneWidget);

    LiveLogOutbox.pending.value = 2;
    await tester.pump();
    expect(find.text("Live sync active"), findsNothing);
    expect(
      find.text("Saved on this phone — 2 changes will sync when you're back online."),
      findsOneWidget,
    );

    final offline = tester.widget<Text>(
      find.text("Saved on this phone — 2 changes will sync when you're back online."),
    );
    expect(offline.style?.color, AppColors.statusYellow);
    expect(offline.style?.color, isNot(AppColors.danger));
  });

  testWidgets("live session Spot card and sync banner screenshot", (tester) async {
    await tester.runAsync(_loadShotFonts);
    tester.view.physicalSize = const Size(1170, 1600);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final container = await _liveClient();
    addTearDown(container.dispose);
    LiveLogOutbox.pending.value = 0;
    final theme = AppTheme.current.copyWith(
      textTheme: AppTheme.current.textTheme.apply(fontFamily: "Montserrat"),
      primaryTextTheme: AppTheme.current.primaryTextTheme.apply(fontFamily: "Montserrat"),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: theme,
          builder: (context, child) => RepaintBoundary(key: const Key("shot"), child: child),
          home: Scaffold(
            backgroundColor: AppColors.bg,
            body: const Padding(
              padding: EdgeInsets.fromLTRB(18, 28, 18, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LiveSyncBanner(otherParty: "your coach"),
                  BeepBar(exerciseNames: ["Bench Press"], focusIndex: 0),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    expect(find.text("Need a spot?"), findsOneWidget);
    expect(find.text("Live sync active"), findsOneWidget);
    await _saveShot(tester, "/opt/cursor/artifacts/spot_only_beep_live_session.png");

    container.read(beepsProvider.notifier).setAll([_spot()]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    expect(find.text("Coach notified · Bench Press"), findsOneWidget);
    await _saveShot(tester, "/opt/cursor/artifacts/spot_only_beep_coach_notified.png");

    LiveLogOutbox.pending.value = 1;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    expect(
      find.text("Saved on this phone — 1 change will sync when you're back online."),
      findsOneWidget,
    );
    await _saveShot(tester, "/opt/cursor/artifacts/live_sync_banner_offline_gold.png");
  });
}

Future<void> _loadShotFonts() async {
  final montserrat = FontLoader("Montserrat");
  for (final name in [
    "Montserrat-Regular.ttf",
    "Montserrat-Medium.ttf",
    "Montserrat-SemiBold.ttf",
    "Montserrat-Bold.ttf",
  ]) {
    final bytes = await File("assets/fonts/$name").readAsBytes();
    montserrat.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
  }
  await montserrat.load();

  final lucideFile = File("/home/ubuntu/.pub-cache/hosted/pub.dev/lucide_flutter-1.25.0/assets/lucide.ttf");
  if (lucideFile.existsSync()) {
    final lucide = FontLoader("packages/lucide_flutter/LucideIcons");
    lucide.addFont(Future<ByteData>.value(ByteData.sublistView(await lucideFile.readAsBytes())));
    await lucide.load();
  }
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
