import "dart:async";
import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/intake_resubmit.dart";
import "package:onefitness/core/widgets/app_buttons.dart";
import "package:onefitness/data/providers/program_build.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/trainer/clients/program_build_banner.dart";

class _OwnerAuth extends TrainerAuthNotifier {
  @override
  String? build() => "owner";
}

Future<void> _savePng(WidgetTester tester, String name) async {
  final dir = Directory("/opt/cursor/artifacts");
  if (!dir.existsSync()) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key("program-build-shot")));
  // toImage completes on the real raster thread, which the test zone blocks.
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File("${dir.path}/$name.png").writeAsBytes(bytes!.buffer.asUint8List());
  });
}

Future<void> _loadInter() async {
  const dir = "/usr/share/fonts/truetype/macos";
  if (!File("$dir/Inter-Regular.ttf").existsSync()) return;
  final loader = FontLoader("Inter");
  for (final name in ["Inter-Regular.ttf", "Inter-SemiBold.ttf", "Inter-Bold.ttf"]) {
    final bytes = await File("$dir/$name").readAsBytes();
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets("the in-progress line stays after leaving the client and coming back", (tester) async {
    await tester.runAsync(_loadInter);
    AppColors.apply(AppPalette.dark);
    final pending = Completer<Map<String, dynamic>>();
    final container = ProviderContainer(overrides: [
      trainerAuthProvider.overrideWith(_OwnerAuth.new),
      programBuildInvokeProvider.overrideWith((ref) {
        return ({
          required String clientId,
          required String kind,
          required bool forceRegenerate,
          required String mode,
        }) => pending.future;
      }),
      programBuildRefreshProvider.overrideWith((ref) => (id) async {}),
      programBuildClearRefreshProvider.overrideWith((ref) => (id, kind) async {}),
    ]);
    addTearDown(container.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.physicalSize = const Size(390, 640);
    tester.view.devicePixelRatio = 1;

    container.read(programBuildProvider.notifier).start(
          clientId: "c1",
          kind: "training",
          forceRegenerate: true,
          clearRefresh: true,
        );

    Widget screen(Widget body) => UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(fontFamily: "Inter", brightness: Brightness.dark),
            home: Scaffold(backgroundColor: AppColors.bg, body: body),
          ),
        );

    const inProgress = Align(
      alignment: Alignment.topCenter,
      child: RepaintBoundary(
        key: Key("program-build-shot"),
        child: _BuildPreview(),
      ),
    );

    await tester.pumpWidget(screen(inProgress));
    await tester.pump();

    expect(find.text(programBuildInProgressText), findsOneWidget);
    expect(find.text(programBuildButtonLabel), findsOneWidget);
    expect(tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed, isNull);
    await _savePng(tester, "program-build-in-progress");

    await tester.pumpWidget(screen(const Center(child: Text("Clients"))));
    await tester.pump();
    expect(find.text(programBuildInProgressText), findsNothing);
    expect(container.read(programBuildProvider)["c1"]!.running, isTrue);

    await tester.pumpWidget(screen(inProgress));
    await tester.pump();
    expect(find.text(programBuildInProgressText), findsOneWidget);
    expect(tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed, isNull);

    pending.complete({"ok": true, "programId": "p1"});
    await tester.pump();
    await tester.pump();

    expect(find.text(programBuildReadyText), findsOneWidget);
    expect(find.text(programBuildInProgressText), findsNothing);
    expect(find.text(rebuildProgramLabel("training")), findsOneWidget);
    expect(container.read(programBuildProvider)["c1"]!.running, isFalse);
    expect(tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed, isNotNull);
    await _savePng(tester, "program-build-ready");
  });
}

class _BuildPreview extends ConsumerWidget {
  const _BuildPreview();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = ref.watch(programBuildProvider)["c1"]?.running == true;
    return ColoredBox(
      color: AppColors.bg,
      child: SizedBox(
        width: 390,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 20, 4, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const ProgramBuildBanner(clientId: "c1"),
              const SizedBox(height: 12),
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 12),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.card,
                  border: Border.all(color: AppColors.line),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      programRefreshLabel("training", forOwner: true),
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: Colors.white),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      rebuildProgramHint("Dec 14, 8:47 AM"),
                      style: TextStyle(fontSize: 12, color: AppColors.mute, height: 1.35),
                    ),
                    const SizedBox(height: 10),
                    BtnGold(
                      full: true,
                      onPressed: running ? null : () {},
                      child: Text(running ? programBuildButtonLabel : rebuildProgramLabel("training")),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
