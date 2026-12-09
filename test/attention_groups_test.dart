import "dart:convert";
import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "package:onefitness/core/session/login_prompts.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/attention_utils.dart";
import "package:onefitness/core/widgets/app_card.dart";
import "package:onefitness/core/widgets/section_label.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/providers/client_balances_provider.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/trainer/dashboard/attention_group_section.dart";
import "package:onefitness/features/trainer/dashboard/trainer_home_screen.dart";

void main() {
  setUp(LoginPrompts.reset);
  tearDown(LoginPrompts.reset);

  testWidgets(
    "attention groups start collapsed, open on tap, and close on a second tap",
    (tester) async {
      await _loadUiFont();
      await tester.binding.setSurfaceSize(const Size(390, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(_demoGroups());
      await tester.pump();

      expect(
        find.text(AttentionGroupSection.header("No workout program", 3)),
        findsOneWidget,
      );
      expect(
        find.text(AttentionGroupSection.header("No nutrition program", 1)),
        findsOneWidget,
      );
      expect(
        find.text(AttentionGroupSection.header("No attendance logged", 2)),
        findsOneWidget,
      );
      expect(
        find.text(AttentionGroupSection.header("Hasn't logged lately", 1)),
        findsOneWidget,
      );
      expect(find.byIcon(LucideIcons.chevronDown), findsNWidgets(4));
      expect(find.byIcon(LucideIcons.chevronUp), findsNothing);
      expect(_headerTurns(tester, "No workout program"), 0);
      for (final name in const ["Jordan", "Taylor", "Sam", "Alex", "Riley"]) {
        expect(find.text(name), findsNothing);
      }

      await _saveShot(tester, "groups-collapsed.png");

      await tester.tap(
        find.byKey(const Key("attention-header-No workout program")),
      );
      await tester.pumpAndSettle();

      expect(find.text("Jordan"), findsOneWidget);
      expect(find.text("Taylor"), findsOneWidget);
      expect(find.text("Sam"), findsOneWidget);
      expect(find.text("Alex"), findsNothing);
      expect(find.text("Riley"), findsNothing);
      expect(find.byIcon(LucideIcons.chevronUp), findsNothing);
      expect(find.byIcon(LucideIcons.chevronDown), findsNWidgets(4));
      expect(_headerTurns(tester, "No workout program"), 0.5);
      expect(_headerTurns(tester, "No nutrition program"), 0);

      await _saveShot(tester, "groups-expanded.png");

      await tester.tap(
        find.byKey(const Key("attention-header-No workout program")),
      );
      await tester.pumpAndSettle();

      expect(find.text("Jordan"), findsNothing);
      expect(find.text("Taylor"), findsNothing);
      expect(find.text("Sam"), findsNothing);
      expect(find.byIcon(LucideIcons.chevronUp), findsNothing);
      expect(_headerTurns(tester, "No workout program"), 0);

      await tester.tap(
        find.byKey(const Key("attention-header-No nutrition program")),
      );
      await tester.pumpAndSettle();
      expect(find.text("Alex"), findsOneWidget);
      expect(find.text("Jordan"), findsNothing);
      expect(_headerTurns(tester, "No nutrition program"), 0.5);
      expect(_headerTurns(tester, "No workout program"), 0);

      await tester.tap(
        find.byKey(const Key("attention-header-No nutrition program")),
      );
      await tester.pumpAndSettle();
      expect(find.text("Alex"), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(_demoGroups());
      await tester.pump();
      expect(find.text("Jordan"), findsNothing);
      expect(find.byIcon(LucideIcons.chevronDown), findsNWidgets(4));
      expect(_headerTurns(tester, "No workout program"), 0);
      expect(_headerTurns(tester, "No nutrition program"), 0);
    },
  );

  testWidgets("a group header tap does not toggle a card wrapped around it", (
    tester,
  ) async {
    var cardTaps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppCard(
            onTap: () => cardTaps++,
            child: AttentionGroupSection(
              label: "No workout program",
              items: const [
                AttentionItem(
                  clientId: "jordan",
                  key: "no-program",
                  label: "No workout program",
                ),
              ],
              roster: const [ClientInfo(id: "jordan", name: "Jordan")],
              onOpen: (_, _) {},
            ),
          ),
        ),
      ),
    );

    await tester.tap(
      find.byKey(const Key("attention-header-No workout program")),
    );
    await tester.pumpAndSettle();

    expect(cardTaps, 0);
    expect(find.text("Jordan"), findsOneWidget);
  });

  testWidgets(
    "the coach and owner dashboard groups start collapsed and toggle",
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(clientBalancesProvider.notifier).seed(const {});
      container.read(trainerAuthProvider.notifier).signIn("owner");

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: TrainerHomeScreen())),
        ),
      );
      await tester.pump();

      final groups = find.byKey(const Key("needs-attention-groups"));
      expect(groups, findsOneWidget);
      final workout = find.byKey(
        const Key("attention-header-No workout program"),
      );
      expect(workout, findsOneWidget);
      expect(
        find.text(AttentionGroupSection.header("No workout program", 1)),
        findsOneWidget,
      );
      expect(
        find.text(AttentionGroupSection.header("No nutrition program", 2)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: groups, matching: find.text("Taylor Brooks")),
        findsNothing,
      );
      expect(
        find.descendant(of: groups, matching: find.text("Jordan Casey")),
        findsNothing,
      );

      await tester.ensureVisible(workout);
      await tester.tap(workout);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: groups, matching: find.text("Taylor Brooks")),
        findsOneWidget,
      );
      expect(
        find.descendant(of: groups, matching: find.text("Jordan Casey")),
        findsNothing,
      );

      await tester.ensureVisible(workout);
      await tester.tap(workout);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: groups, matching: find.text("Taylor Brooks")),
        findsNothing,
      );
      expect(
        find.descendant(of: groups, matching: find.text("Jordan Casey")),
        findsNothing,
      );

      container.read(trainerAuthProvider.notifier).signIn("demo-marcus");
      await tester.pumpAndSettle();
      expect(find.byKey(const Key("needs-attention-groups")), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key("needs-attention-groups")),
          matching: find.text("Taylor Brooks"),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key("needs-attention-groups")),
          matching: find.text("Jordan Casey"),
        ),
        findsNothing,
      );
    },
  );
}

double _headerTurns(WidgetTester tester, String label) {
  final rotation = tester.widget<AnimatedRotation>(
    find.descendant(
      of: find.byKey(Key("attention-header-$label")),
      matching: find.byType(AnimatedRotation),
    ),
  );
  return rotation.turns;
}

const _roster = [
  ClientInfo(id: "jordan", name: "Jordan"),
  ClientInfo(id: "taylor", name: "Taylor"),
  ClientInfo(id: "sam", name: "Sam"),
  ClientInfo(id: "alex", name: "Alex"),
  ClientInfo(id: "riley", name: "Riley"),
];

Widget _demoGroups() {
  AppColors.apply(AppPalette.dark);
  final base = AppTheme.current;
  final theme = base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: "Inter"),
    primaryTextTheme: base.primaryTextTheme.apply(fontFamily: "Inter"),
  );
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: theme,
    home: Scaffold(
      backgroundColor: AppColors.bg,
      body: Align(
        alignment: Alignment.topCenter,
        child: RepaintBoundary(
          key: const Key("attention-groups-shot"),
          child: SizedBox(
            width: 390,
            child: ColoredBox(
              color: AppColors.bg,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SectionLabel("Needs Attention"),
                    AttentionGroupSection(
                      label: "No workout program",
                      items: const [
                        AttentionItem(
                          clientId: "jordan",
                          key: "no-program",
                          label: "No workout program",
                        ),
                        AttentionItem(
                          clientId: "taylor",
                          key: "no-program",
                          label: "No workout program",
                        ),
                        AttentionItem(
                          clientId: "sam",
                          key: "no-program",
                          label: "No workout program",
                        ),
                      ],
                      roster: _roster,
                      onOpen: (_, _) {},
                    ),
                    AttentionGroupSection(
                      label: "No nutrition program",
                      items: const [
                        AttentionItem(
                          clientId: "alex",
                          key: "no-nutrition",
                          label: "No nutrition program",
                        ),
                      ],
                      roster: _roster,
                      onOpen: (_, _) {},
                    ),
                    AttentionGroupSection(
                      label: "No attendance logged",
                      items: const [
                        AttentionItem(
                          clientId: "riley",
                          key: "no-attendance",
                          label: "No attendance logged",
                          bookingId: "bk-riley",
                          date: "2026-12-02",
                          slot: 540,
                        ),
                        AttentionItem(
                          clientId: "jordan",
                          key: "no-attendance",
                          label: "No attendance logged",
                          bookingId: "bk-jordan",
                          date: "2026-12-01",
                          slot: 600,
                        ),
                      ],
                      roster: _roster,
                      onOpen: (_, _) {},
                    ),
                    AttentionGroupSection(
                      label: "Hasn't logged lately",
                      items: const [
                        AttentionItem(
                          clientId: "taylor",
                          key: "quiet-3-days",
                          label: "Hasn't logged lately",
                        ),
                      ],
                      roster: _roster,
                      onOpen: (_, _) {},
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
}

Future<void> _saveShot(WidgetTester tester, String filename) async {
  await tester.pump();
  final boundary =
      tester.renderObject(find.byKey(const Key("attention-groups-shot")))
          as RenderRepaintBoundary;
  final bytes = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  final file = File("/opt/cursor/artifacts/$filename");
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes!);
}

const _interRegular = "/usr/share/fonts/truetype/macos/Inter-Regular.ttf";
const _interBold = "/usr/share/fonts/truetype/macos/Inter-Bold.ttf";

Future<void> _loadUiFont() async {
  if (!File(_interRegular).existsSync()) return;
  final inter = FontLoader("Inter");
  inter.addFont(
    Future.value(
      ByteData.sublistView(
        Uint8List.fromList(File(_interRegular).readAsBytesSync()),
      ),
    ),
  );
  inter.addFont(
    Future.value(
      ByteData.sublistView(
        Uint8List.fromList(File(_interBold).readAsBytesSync()),
      ),
    ),
  );
  await inter.load();
  final iconPath = _lucideFontPath();
  if (iconPath == null) return;
  final icons = FontLoader("packages/lucide_flutter/LucideIcons");
  final iconBytes = File(iconPath).readAsBytesSync();
  icons.addFont(
    Future.value(ByteData.sublistView(Uint8List.fromList(iconBytes))),
  );
  await icons.load();
}

String? _lucideFontPath() {
  final config = File(".dart_tool/package_config.json");
  if (!config.existsSync()) return null;
  final json = jsonDecode(config.readAsStringSync());
  final packages = json["packages"];
  if (packages is! List) return null;
  for (final pkg in packages) {
    if (pkg is! Map || pkg["name"] != "lucide_flutter") continue;
    final root = pkg["rootUri"];
    if (root is! String) return null;
    final dir = Directory.fromUri(config.parent.uri.resolve(root));
    final font = File("${dir.path}/assets/lucide.ttf");
    if (font.existsSync()) return font.path;
  }
  return null;
}
