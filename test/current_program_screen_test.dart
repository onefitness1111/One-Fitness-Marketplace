import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/trainer/clients/plans_tab.dart";

Future<void> _loadFont() async {
  const candidates = [
    "/home/ubuntu/flutter/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf",
    "/opt/flutter/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf",
  ];
  for (final path in candidates) {
    final file = File(path);
    if (!file.existsSync()) continue;
    final bytes = file.readAsBytesSync();
    final loader = FontLoader("Roboto")..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
    return;
  }
}

void main() {
  setUp(() async {
    AppColors.apply(AppPalette.dark);
    await _loadFont();
  });

  Future<void> pumpPlans(WidgetTester tester, ProviderContainer container, {required String sub}) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: RepaintBoundary(
          key: const Key("shot"),
          child: MaterialApp(
            theme: AppTheme.current.copyWith(
            textTheme: AppTheme.current.textTheme.apply(fontFamily: "Roboto"),
            primaryTextTheme: AppTheme.current.primaryTextTheme.apply(fontFamily: "Roboto"),
          ),
            home: Scaffold(
              backgroundColor: AppColors.bg,
              body: PlansTab(clientId: "demo-alex", sub: sub, onSubChanged: (_) {}),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets("training shows one current program and keeps past programs", (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(trainerAuthProvider.notifier).signIn("owner");
    container.read(trainerClientRecordsProvider.notifier).update("demo-alex", (r) {
      return r.copyWith(
        programDays: const [],
        savedPrograms: [
          ...r.savedPrograms,
          const SavedProgram(
            id: "old",
            name: "Old hypertrophy",
            status: "archived",
            programDays: [ProgramDay(id: "old-1", title: "Chest")],
          ),
        ],
      );
    });

    await pumpPlans(tester, container, sub: "training");

    expect(find.text("CURRENT PROGRAM"), findsOneWidget);
    expect(find.text("Assigned"), findsOneWidget);
    expect(find.text("Push / Pull"), findsOneWidget);
    expect(find.text("Push Day"), findsOneWidget);
    expect(find.text("Pull Day"), findsOneWidget);
    expect(find.text("Edit"), findsOneWidget);
    expect(find.text("PAST PROGRAMS"), findsOneWidget);
    expect(find.text("Old hypertrophy"), findsOneWidget);
    expect(find.text("No days yet. Add Day 1 to start building this client's split (e.g. Push / Pull / Legs)."), findsNothing);
    expect(find.text("THIS CLIENT'S WORKOUT PROGRAMS"), findsNothing);
    expect(find.text("Assign"), findsNothing);
    await _saveShot(tester, "current-program");

    await tester.tap(find.byKey(const Key("current-program-menu")));
    await tester.pumpAndSettle();
    expect(find.text("Duplicate"), findsOneWidget);
    expect(find.text("Archive"), findsOneWidget);
    expect(find.text("Copy to another client"), findsOneWidget);
    expect(find.text("Delete"), findsOneWidget);
    expect(find.text("Save as new program"), findsNothing);
    await _saveShot(tester, "current-program-menu");

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.tap(find.text("Edit"));
    await tester.pumpAndSettle();
    expect(find.text("Save"), findsOneWidget);
    expect(find.text("Save program"), findsNothing);
    expect(find.text("Save as new program"), findsNothing);
    expect(find.text("Push Day"), findsOneWidget);
    await _saveShot(tester, "current-program-edit");

    await tester.tap(find.byKey(const Key("builder-program-menu")));
    await tester.pumpAndSettle();
    expect(find.text("Save as new program"), findsOneWidget);
    await _saveShot(tester, "save-as-new-menu");
  });

  testWidgets("the programs tab keeps the library", (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(trainerAuthProvider.notifier).signIn("owner");
    container.read(programsLibraryProvider.notifier).add(
          const SavedProgram(id: "lib-1", name: "Library Push Pull", programDays: [ProgramDay(id: "l1", title: "Push")]),
        );
    await pumpPlans(tester, container, sub: "programs");
    expect(find.text("PROGRAMS LIBRARY"), findsOneWidget);
    expect(find.text("Library Push Pull"), findsOneWidget);
    expect(find.text("THIS CLIENT'S WORKOUT PROGRAMS"), findsNothing);
    expect(find.text("THIS CLIENT'S TRAINING PROGRAMS"), findsOneWidget);
    expect(find.text("Assigned · current"), findsOneWidget);
    expect(find.text("THIS CLIENT'S NUTRITION PROGRAMS"), findsOneWidget);
    await _saveShot(tester, "programs-library");
  });
}

Future<void> _saveShot(WidgetTester tester, String name) async {
  try {
    await tester.pump();
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key("shot")));
    final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 1));
    final data = await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
    final bytes = data!.buffer.asUint8List();
    final dir = Directory("/opt/cursor/artifacts");
    if (!dir.existsSync()) dir.createSync(recursive: true);
    File("${dir.path}/$name.png").writeAsBytesSync(bytes);
  } catch (_) {}
}
