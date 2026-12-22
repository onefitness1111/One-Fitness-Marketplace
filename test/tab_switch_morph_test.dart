import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/core/motion/morph_clip.dart";
import "package:onefitness/core/motion/morph_origin.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/widgets/kept_tab_stack.dart";

/// Bottom-bar tab taps stay instant. Card morphs still play for a real
/// card open and for Back from that card-opened tab.
void main() {
  setUp(() {
    AppColors.apply(AppPalette.dark);
    MorphFlights.resetForTest();
  });

  test("a tab switch drops a remembered card return", () {
    const origin = MorphOrigin(rect: Rect.fromLTWH(20, 40, 120, 80));
    MorphFlights.remember("clients", origin, from: "dashboard");
    expect(MorphFlights.matchReturn(from: "clients", to: "dashboard"), isNotNull);
    MorphFlights.markTabSwitch();
    expect(MorphFlights.takeTabSwitch(), isTrue);
    MorphFlights.forgetAllReturns();
    expect(MorphFlights.matchReturn(from: "clients", to: "dashboard"), isNull);
  });

  testWidgets("a card still morphs into a kept tab, and Back shrinks home", (tester) async {
    await tester.pumpWidget(const MaterialApp(home: _KeptHost()));
    await tester.tap(find.text("Open clients"));
    await tester.pump();
    expect(find.byType(MorphingClip), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text("Clients tab"), findsOneWidget);
    expect(find.byType(MorphingClip), findsNothing);

    await tester.tap(find.text("Back"));
    await tester.pump();
    expect(find.byType(MorphingClip), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text("Dashboard tab"), findsOneWidget);
  });

  testWidgets("a bottom-bar tap never replays a leftover card return", (tester) async {
    await tester.pumpWidget(const MaterialApp(home: _KeptHost()));
    await tester.tap(find.text("Open clients"));
    await tester.pumpAndSettle();
    expect(find.text("Clients tab"), findsOneWidget);

    await tester.tap(find.text("Tab dashboard"));
    await tester.pump();
    expect(find.byType(MorphingClip), findsNothing);
    expect(find.text("Dashboard tab"), findsOneWidget);

    await tester.tap(find.text("Tab clients"));
    await tester.pump();
    expect(find.byType(MorphingClip), findsNothing);
    expect(find.text("Clients tab"), findsOneWidget);
  });
}

class _KeptHost extends StatefulWidget {
  const _KeptHost();

  @override
  State<_KeptHost> createState() => _KeptHostState();
}

class _KeptHostState extends State<_KeptHost> {
  String _mode = "dashboard";
  final List<String> _history = [];

  void _go(String mode) {
    if (mode == _mode) return;
    _history.add(_mode);
    setState(() => _mode = mode);
  }

  void _goTab(String mode) {
    MorphFlights.markTabSwitch();
    _go(mode);
  }

  void _back() {
    if (_history.isEmpty) return;
    setState(() => _mode = _history.removeLast());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          Expanded(
            child: KeptTabStack(
              mode: _mode,
              tabIds: const ["dashboard", "clients"],
              tabBuilder: (id) => id == "dashboard"
                  ? Center(
                      child: Builder(
                        builder: (card) => TextButton(
                          onPressed: () => armMorph(card, () => _go("clients")),
                          child: const SizedBox(
                            width: 160,
                            height: 48,
                            child: Center(child: Text("Open clients")),
                          ),
                        ),
                      ),
                    )
                  : const Center(child: Text("Clients tab")),
              other: const SizedBox.expand(),
            ),
          ),
          if (_mode == "dashboard") const Text("Dashboard tab"),
          TextButton(onPressed: _back, child: const Text("Back")),
          TextButton(onPressed: () => _goTab("dashboard"), child: const Text("Tab dashboard")),
          TextButton(onPressed: () => _goTab("clients"), child: const Text("Tab clients")),
        ],
      ),
    );
  }
}
