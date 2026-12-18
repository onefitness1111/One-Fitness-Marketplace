import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/motion/morph_detail.dart";
import "package:onefitness/core/motion/morph_origin.dart";
import "package:onefitness/core/motion/morph_page_route.dart";
import "package:onefitness/core/motion/morph_sheet.dart";
import "package:onefitness/core/motion/origin_menu.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/widgets/animated_screen_switcher.dart";

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));

  test("an off-screen rect is not used as a morph source", () {
    const origin = MorphOrigin(rect: Rect.fromLTWH(-400, -400, 40, 40));
    expect(origin.usableWithin(const Size(400, 800)), isFalse);
    const visible = MorphOrigin(rect: Rect.fromLTWH(20, 40, 120, 80));
    expect(visible.usableWithin(const Size(400, 800)), isTrue);
    const tiny = MorphOrigin(rect: Rect.fromLTWH(10, 10, 2, 2));
    expect(tiny.usableWithin(const Size(400, 800)), isFalse);
  });

  testWidgets("a card expands into a page and back does not throw", (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: _CardPage()));
    await tester.tap(find.text("Workout"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text("Detail"), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text("Close"));
    await tester.pumpAndSettle();
    expect(find.text("Workout"), findsOneWidget);
    expect(find.text("Detail"), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets("a duplicate card still opens without a hero crash", (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: _CardPage(duplicates: true)),
    );
    await tester.tap(find.text("Workout").first);
    await tester.pumpAndSettle();
    expect(find.text("Detail"), findsOneWidget);
    expect(tester.takeException(), isNull);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.pop();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets("reduced motion still opens and closes the page", (tester) async {
    await tester.pumpWidget(
      const MaterialApp(builder: _reduceMotion, home: _CardPage()),
    );
    await tester.tap(find.text("Workout"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text("Detail"), findsOneWidget);
    await tester.tap(find.text("Close"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text("Workout"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets("a card that has scrolled off falls back and still navigates", (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: _OffscreenOpen()));
    await tester.tap(find.text("Open"));
    await tester.pumpAndSettle();
    expect(find.text("Arrived"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets("a left-edge drag pops the morphed page", (tester) async {
    await tester.pumpWidget(const MaterialApp(home: _CardPage()));
    await tester.tap(find.text("Workout"));
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(const Offset(8, 300));
    await gesture.moveBy(const Offset(280, 0));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.text("Workout"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets("an in-place detail grows from the card and shrinks back", (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: _DetailHost())),
    );
    expect(find.text("Program"), findsOneWidget);
    await tester.tap(find.text("Program"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text("Program detail"), findsOneWidget);
    await tester.tap(find.text("Back"));
    await tester.pumpAndSettle();
    expect(find.text("Program"), findsOneWidget);
    expect(find.text("Program detail"), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets("reduced motion swaps the in-place detail without throwing", (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        builder: _reduceMotion,
        home: Scaffold(body: _DetailHost()),
      ),
    );
    await tester.tap(find.text("Program"));
    await tester.pump();
    expect(find.text("Program detail"), findsOneWidget);
    await tester.tap(find.text("Back"));
    await tester.pump();
    expect(find.text("Program"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets("a menu grows from its button and returns the choice", (
    tester,
  ) async {
    String? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: OriginPopupMenuButton<String>(
              tooltip: "More",
              onSelected: (value) => picked = value,
              itemBuilder: (context) => const [
                PopupMenuItem(value: "archive", child: Text("Archive")),
                PopupMenuItem(value: "delete", child: Text("Delete")),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip("More"));
    await tester.pumpAndSettle();
    expect(find.text("Archive"), findsOneWidget);
    expect(find.text("Delete"), findsOneWidget);
    await tester.tap(find.text("Archive"));
    await tester.pumpAndSettle();
    expect(picked, "archive");
    expect(find.text("Delete"), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets("tapping outside dismisses the menu", (tester) async {
    var picked = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: OriginPopupMenuButton<String>(
              onSelected: (_) => picked = true,
              itemBuilder: (context) => const [
                PopupMenuItem(value: "one", child: Text("One")),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(OriginPopupMenuButton<String>));
    await tester.pumpAndSettle();
    expect(find.text("One"), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text("One"), findsNothing);
    expect(picked, isFalse);
  });

  testWidgets("reduced motion still opens a menu and selects", (tester) async {
    String? picked;
    await tester.pumpWidget(
      MaterialApp(
        builder: _reduceMotion,
        home: Scaffold(
          body: OriginPopupMenuButton<String>(
            tooltip: "Filter",
            onSelected: (value) => picked = value,
            itemBuilder: (context) => const [
              PopupMenuItem(value: "new", child: Text("Newest")),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip("Filter"));
    await tester.pump();
    expect(find.text("Newest"), findsOneWidget);
    await tester.tap(find.text("Newest"));
    await tester.pump();
    expect(picked, "new");
    expect(tester.takeException(), isNull);
  });

  testWidgets("a shell screen expands from an armed card and returns", (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: _Shell()));
    expect(find.text("Home card"), findsOneWidget);
    await tester.tap(find.text("Home card"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text("Plans"), findsOneWidget);
    await tester.tap(find.text("Back home"));
    await tester.pumpAndSettle();
    expect(find.text("Home card"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets("switching clients replays the morph from the tapped chip", (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: _ClientSwitch())),
    );
    await tester.tap(find.text("Alex"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text("Alex workout"), findsOneWidget);

    await tester.tap(find.text("Jordan"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text("Jordan workout"), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text("Back"));
    await tester.pumpAndSettle();
    expect(find.text("Alex"), findsOneWidget);
    expect(find.text("Jordan workout"), findsNothing);
  });

  testWidgets("a session chip reveals the next client without resetting the log", (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: _SessionFlip())),
    );
    await tester.tap(find.text("Log set"));
    await tester.pump();
    expect(find.text("Sets 1"), findsOneWidget);

    await tester.tap(find.text("Jordan"));
    await tester.pump();
    expect(find.text("Showing Jordan"), findsOneWidget);
    await tester.pumpAndSettle();
    await tester.tap(find.text("Log set"));
    await tester.pump();
    expect(find.text("Sets 2"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets("reduced motion flips clients without an animation", (tester) async {
    await tester.pumpWidget(
      const MaterialApp(builder: _reduceMotion, home: Scaffold(body: _SessionFlip())),
    );
    await tester.tap(find.text("Jordan"));
    await tester.pump();
    expect(find.text("Showing Jordan"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets("a schedule card opens a sheet and dismisses back into it", (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: _SheetOpener())),
    );
    await tester.tap(find.text("10:00 session"));
    await tester.pumpAndSettle();
    expect(find.text("Session detail"), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text("Close sheet"));
    await tester.pumpAndSettle();
    expect(find.text("10:00 session"), findsOneWidget);
    expect(find.text("Session detail"), findsNothing);
  });

  testWidgets("reduced motion still opens a schedule sheet", (tester) async {
    await tester.pumpWidget(
      const MaterialApp(builder: _reduceMotion, home: Scaffold(body: _SheetOpener())),
    );
    await tester.tap(find.text("10:00 session"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text("Session detail"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets("a tab-style switch with no armed card does not throw", (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: _Shell(arm: false)));
    await tester.tap(find.text("Home card"));
    await tester.pumpAndSettle();
    expect(find.text("Plans"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _CardPage extends StatelessWidget {
  const _CardPage({this.duplicates = false});

  final bool duplicates;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          const SizedBox(height: 80),
          _OpenCard(label: "Workout"),
          if (duplicates) const _OpenCard(label: "Workout"),
        ],
      ),
    );
  }
}

class _OpenCard extends StatelessWidget {
  const _OpenCard({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: () => pushMorph<void>(
            context,
            (_) => Scaffold(
              backgroundColor: AppColors.bg,
              body: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text("Detail"),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text("Close"),
                    ),
                  ],
                ),
              ),
            ),
          ),
          child: SizedBox(
            width: 180,
            height: 72,
            child: Center(child: Text(label)),
          ),
        ),
      ),
    );
  }
}

class _OffscreenOpen extends StatelessWidget {
  const _OffscreenOpen();

  @override
  Widget build(BuildContext context) {
    final source = GlobalKey();
    return Scaffold(
      body: Stack(
        children: [
          Positioned(
            left: -500,
            top: 40,
            width: 80,
            height: 36,
            child: SizedBox(key: source),
          ),
          Center(
            child: TextButton(
              onPressed: () {
                final card = source.currentContext;
                if (card == null) return;
                pushMorph<void>(
                  card,
                  (_) => const Scaffold(body: Center(child: Text("Arrived"))),
                );
              },
              child: const Text("Open"),
            ),
          ),
        ],
      ),
    );
  }
}

Widget _reduceMotion(BuildContext context, Widget? child) {
  return MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: true),
    child: child ?? const SizedBox.shrink(),
  );
}

class _DetailHost extends StatefulWidget {
  const _DetailHost();

  @override
  State<_DetailHost> createState() => _DetailHostState();
}

class _DetailHostState extends State<_DetailHost> {
  MorphOrigin? _origin;
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return MorphDetailSwitch(
      origin: _origin,
      detail: !_open
          ? null
          : ColoredBox(
              color: AppColors.bg,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text("Program detail"),
                    TextButton(
                      onPressed: () => setState(() => _open = false),
                      child: const Text("Back"),
                    ),
                  ],
                ),
              ),
            ),
      child: Center(
        child: Builder(
          builder: (card) => TextButton(
            onPressed: () => setState(() {
              _origin = MorphOrigin.capture(card);
              _open = true;
            }),
            child: const Text("Program"),
          ),
        ),
      ),
    );
  }
}

class _Shell extends StatefulWidget {
  const _Shell({this.arm = true});

  final bool arm;

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  String _screen = "home";

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: AnimatedScreenSwitcher(
        screenKey: _screen,
        child: _screen == "home"
            ? Center(
                child: Builder(
                  builder: (card) => TextButton(
                    onPressed: () {
                      if (widget.arm) {
                        armMorph(card, () => setState(() => _screen = "plans"));
                      } else {
                        setState(() => _screen = "plans");
                      }
                    },
                    child: const SizedBox(
                      width: 140,
                      height: 48,
                      child: Center(child: Text("Home card")),
                    ),
                  ),
                ),
              )
            : Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text("Plans"),
                    TextButton(
                      onPressed: () => setState(() => _screen = "home"),
                      child: const Text("Back home"),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

/// Clients-tab stand-in: a row of cards, and the chosen profile on top.
class _ClientSwitch extends StatefulWidget {
  const _ClientSwitch();

  @override
  State<_ClientSwitch> createState() => _ClientSwitchState();
}

class _ClientSwitchState extends State<_ClientSwitch> {
  String? _id;
  MorphOrigin? _origin;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            for (final name in const ["Alex", "Jordan"])
              Builder(
                builder: (card) => TextButton(
                  onPressed: () => setState(() {
                    _origin = MorphOrigin.capture(card);
                    _id = name;
                  }),
                  child: SizedBox(width: 90, height: 44, child: Center(child: Text(name))),
                ),
              ),
          ],
        ),
        Expanded(
          child: MorphDetailSwitch(
            origin: _origin,
            token: _id,
            detail: _id == null
                ? null
                : Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text("$_id workout"),
                        TextButton(
                          onPressed: () => setState(() => _id = null),
                          child: const Text("Back"),
                        ),
                      ],
                    ),
                  ),
            child: const SizedBox.expand(),
          ),
        ),
      ],
    );
  }
}

/// Live-session stand-in. The logger state has to survive a client flip.
class _SessionFlip extends StatefulWidget {
  const _SessionFlip();

  @override
  State<_SessionFlip> createState() => _SessionFlipState();
}

class _SessionFlipState extends State<_SessionFlip> {
  String _who = "Alex";
  MorphOrigin? _origin;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            for (final name in const ["Alex", "Jordan"])
              Builder(
                builder: (chip) => TextButton(
                  onPressed: () => setState(() {
                    _origin = MorphOrigin.capture(chip);
                    _who = name;
                  }),
                  child: Text(name),
                ),
              ),
          ],
        ),
        Expanded(
          child: MorphFrom(
            token: _who,
            origin: _origin,
            child: _Logger(who: _who),
          ),
        ),
      ],
    );
  }
}

class _Logger extends StatefulWidget {
  const _Logger({required this.who});

  final String who;

  @override
  State<_Logger> createState() => _LoggerState();
}

class _LoggerState extends State<_Logger> {
  int _sets = 0;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text("Showing ${widget.who}"),
        Text("Sets $_sets"),
        TextButton(
          onPressed: () => setState(() => _sets++),
          child: const Text("Log set"),
        ),
      ],
    );
  }
}

class _SheetOpener extends StatelessWidget {
  const _SheetOpener();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Builder(
        builder: (card) => TextButton(
          onPressed: () => showMorphSheet(
            context: card,
            builder: (ctx) => Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text("Session detail"),
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text("Close sheet"),
                  ),
                ],
              ),
            ),
          ),
          child: const SizedBox(
            width: 160,
            height: 48,
            child: Center(child: Text("10:00 session")),
          ),
        ),
      ),
    );
  }
}
