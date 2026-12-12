import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/booking_utils.dart" as booking;
import "package:onefitness/core/utils/domain_labels.dart";
import "package:onefitness/core/utils/offered_catalog.dart";
import "package:onefitness/core/utils/scheduling_utils.dart" as scheduling;
import "package:onefitness/data/models/availability_block.dart";
import "package:onefitness/data/models/booking.dart";
import "package:onefitness/data/models/trainer.dart";
import "package:onefitness/data/providers/platform_settings_provider.dart";
import "package:onefitness/features/trainer/staff/availability_block_editor.dart";

/// Intake availability: custom session types get a full day of time buttons,
/// Intake saves with no discipline, and the retired assessment session types
/// stay out of pickers while old keys still have a label.
Future<void> _loadInter() async {
  final loader = FontLoader("Inter");
  for (final name in [
    "Inter-Regular.ttf",
    "Inter-Medium.ttf",
    "Inter-SemiBold.ttf",
    "Inter-Bold.ttf",
  ]) {
    final file = File("/usr/share/fonts/truetype/macos/$name");
    if (!file.existsSync()) continue;
    final bytes = await file.readAsBytes();
    loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
  }
  final lucide = File("/home/ubuntu/.pub-cache/hosted/pub.dev/lucide_flutter-1.25.0/assets/lucide.ttf");
  if (lucide.existsSync()) {
    final icons = FontLoader("packages/lucide_flutter/LucideIcons");
    final bytes = await lucide.readAsBytes();
    icons.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
    await icons.load();
  }
  await loader.load();
}

ThemeData _darkTheme() {
  final base = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
  return base.copyWith(textTheme: base.textTheme.apply(fontFamily: "Inter"));
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final inter = File("/usr/share/fonts/truetype/macos/Inter-Regular.ttf");
    if (inter.existsSync()) await _loadInter();
  });

  tearDown(() {
    LiveCatalog.sessionTypes = null;
    LiveCatalog.disciplines = null;
    LiveCatalog.caps = const {};
  });

  group("time slots", () {
    test("a custom type uses the full 6am–10pm window", () {
      final hour = slotsForSessionType("bootcamp", "hour");
      final half = slotsForSessionType("bootcamp", "half");
      // 6:00 AM, 2:00 PM (inside the gap semi-private leaves), 9:00 PM.
      expect(hour, containsAll([360, 840, 1260]));
      expect(half, contains(390)); // 6:30 AM
      expect(slotsForSessionType("semi-private", "hour"), isNot(contains(840)));
      // Retired keys are not in the window table. They still resolve, so an
      // old block opened in the editor does not come up blank.
      expect(slotsForSessionType("assessment-call", "hour"), contains(360));
    });
  });

  group("capacity", () {
    test("intake is one client unless the owner set a class size", () {
      LiveCatalog.sessionTypes = {"intake", "bootcamp", "semi-private"};
      expect(booking.capFor("intake"), 1);
      expect(scheduling.capFor("intake"), 1);
      // Other custom types with no class size stay a group class.
      expect(booking.capFor("bootcamp"), 4);
      expect(scheduling.capFor("bootcamp"), 4);
      LiveCatalog.caps = {"intake": 3};
      expect(booking.capFor("intake"), 3);
      expect(scheduling.capFor("intake"), 3);
      // Old assessment rows stay one client so a past booking does not
      // suddenly look like it has open seats.
      expect(booking.capFor("assessment-call"), 1);
      expect(scheduling.capFor("assessment-in-person"), 1);
    });
  });

  group("clients can find an intake slot with no discipline", () {
    test("offerings, labels, and conflict checks accept a blank discipline", () {
      LiveCatalog.sessionTypes = {"intake"};
      LiveCatalog.disciplines = {"boxing"};
      final trainer = Trainer(
        id: "t",
        name: "Chris",
        availability: const [
          AvailabilityBlock(sessionType: "intake", discipline: "", byDay: {1: [540]}),
        ],
      );
      final offered = booking.trainerOfferings(trainer, 1);
      expect(offered, hasLength(1));
      expect(offered.single.sessionType, "intake");
      expect(offered.single.discipline, isEmpty);
      expect(offered.single.slot, 540);

      final same = Booking(
        id: "b",
        clientId: "c",
        trainerId: "t",
        date: "2026-12-07",
        slot: 540,
        sessionType: "intake",
        discipline: "",
      );
      expect(
        scheduling.findTrainerConflict([same], "t", "2026-12-07", 540, "intake", ""),
        isNull,
      );
      // A different session in the same hour is a conflict. An hour apart is not.
      expect(
        scheduling.findTrainerConflict([same], "t", "2026-12-07", 540, "one-on-one", "boxing"),
        same,
      );
      expect(typeDisciplineLine("intake", ""), "Intake");
      expect(typeDisciplineLine("intake", null), "Intake");
      expect(sessionTypeLabel("semi-private"), "Semi-Private Coaching");
      expect(sessionTypeLabel("one-on-one"), "One-on-One");
      expect(disciplineLabel("personal-training"), "Personal Training");
      expect(typeDisciplineLine("semi-private", "personal-training"), "Semi-Private Coaching");
      expect(typeDisciplineLine("semi-private", "personal training"), "Semi-Private Coaching");
      expect(typeDisciplineLine("semi-private", "boxing"), "Semi-Private Coaching · Boxing");
      expect(typeDisciplineLine("one-on-one", "personal-training"), "One-on-One · Personal Training");
      expect(disciplineCoachLine("", "Coach Chris"), "Coach Chris");
    });
  });

  group("retired assessment session types", () {
    test("legacy keys still render and are not offered", () {
      expect(sessionTypeLabel("assessment-call"), "Intake Call");
      expect(sessionTypeLabel("assessment-in-person"), "Intake In-Person");
      expect(kSessionTypeLabels.containsKey("assessment-call"), isFalse);
      expect(kSessionTypeLabels.containsKey("assessment-in-person"), isFalse);
      expect(isRetiredSessionType("assessment-call"), isTrue);
      expect(isRetiredSessionType("intake"), isFalse);

      const settings = PlatformSettings(
        offeredSessionTypes: [
          "semi-private",
          "one-on-one",
          "intake",
          "assessment-call",
          "assessment-in-person",
        ],
      );
      expect(settings.activeSessionTypes, ["semi-private", "one-on-one", "intake"]);
      expect(settings.offersSessionType("assessment-call"), isFalse);
      expect(settings.offersSessionType("intake"), isTrue);
      expect(settings.offersDiscipline(""), isTrue);
    });

    testWidgets("pickers built from the active list omit the retired types", (tester) async {
      const settings = PlatformSettings(
        offeredSessionTypes: [
          "semi-private",
          "intake",
          "assessment-call",
          "assessment-in-person",
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Wrap(
              children: [for (final t in settings.activeSessionTypes) Text(sessionTypeLabel(t))],
            ),
          ),
        ),
      );
      expect(find.text("Intake Call"), findsNothing);
      expect(find.text("Intake In-Person"), findsNothing);
      expect(find.text("Intake"), findsOneWidget);
      expect(find.text("Semi-Private Coaching"), findsOneWidget);
    });
  });

  group("availability editor", () {
    Future<AvailabilityBlock?> pump(
      WidgetTester tester, {
      required String sessionType,
      required List<String> disciplines,
      bool shoot = false,
    }) async {
      AvailabilityBlock? saved;
      final theme = _darkTheme();
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: RepaintBoundary(
              key: const Key("shot"),
              child: AvailabilityBlockEditor(
                sessionType: sessionType,
                disciplineOptions: disciplines,
                onCancel: () {},
                onSave: (block) => saved = block,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return saved;
    }

    testWidgets("a custom type shows time buttons once a discipline is chosen", (tester) async {
      tester.view.physicalSize = const Size(390 * 2, 900 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await pump(tester, sessionType: "bootcamp", disciplines: const ["boxing"]);
      await tester.tap(find.text("Mon"));
      await tester.pump();

      expect(find.text("6a"), findsOneWidget);
      expect(find.text("2p"), findsOneWidget);
      expect(find.text("9p"), findsOneWidget);
    });

    testWidgets("intake shows times with no discipline and saves a blank one", (tester) async {
      tester.view.physicalSize = const Size(390 * 2, 1400 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      AvailabilityBlock? saved;
      final theme = _darkTheme();
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: RepaintBoundary(
              key: const Key("shot"),
              child: AvailabilityBlockEditor(
                sessionType: "intake",
                disciplineOptions: const ["personal-training", "boxing"],
                onCancel: () {},
                onSave: (block) => saved = block,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text("Intake — Availability"), findsOneWidget);
      expect(find.text("Discipline *"), findsNothing);

      for (final day in ["Mon", "Tue", "Wed", "Thu", "Fri"]) {
        await tester.tap(find.text(day));
        await tester.pump();
      }
      expect(find.text("2. Tap times for Mon/Tue/Wed/Thu/Fri"), findsOneWidget);
      expect(find.text("6a"), findsOneWidget);
      expect(find.text("2p"), findsOneWidget);

      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key("shot")));
      final dir = Directory("/opt/cursor/artifacts");
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final path = "${dir.path}/intake-availability.png";
      await tester.runAsync(() async {
        final rendered = await boundary.toImage(pixelRatio: 2);
        final data = await rendered.toByteData(format: ui.ImageByteFormat.png);
        rendered.dispose();
        await File(path).writeAsBytes(data!.buffer.asUint8List());
      });
      expect(File(path).lengthSync(), greaterThan(1000));

      await tester.tap(find.text("6a"));
      await tester.pump();
      await tester.tap(find.text("Save block"));
      await tester.pump();

      expect(saved, isNotNull);
      expect(saved!.sessionType, "intake");
      expect(saved!.discipline, isEmpty);
      expect(saved!.byDay[1], [360]);
      expect(saved!.byDay.keys, containsAll([1, 2, 3, 4, 5]));
    });
  });
}
