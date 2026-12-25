import "dart:ui" show Tristate;

import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/motion/elastic_glide.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/widgets/elastic_switch.dart";
import "package:onefitness/core/widgets/segmented_toggle.dart";

Widget _app(Widget child, {bool reduceMotion = false}) {
  return MaterialApp(
    theme: AppTheme.current,
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: Scaffold(body: Center(child: child)),
    ),
  );
}

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));
  tearDown(() => AppColors.apply(AppPalette.dark));

  test("leading edge reaches the destination before the trailing edge", () {
    expect(ElasticGlide.leadProgress(0.35), greaterThan(ElasticGlide.trailProgress(0.35)));
    final mid = ElasticGlide.pillRect(
      t: 0.35,
      fromLeft: 0,
      fromWidth: 100,
      toLeft: 100,
      toWidth: 100,
    );
    expect(mid.width, greaterThan(100));
    expect(mid.left + mid.width, greaterThan(100));
  });

  test("pill glide never overshoots the destination", () {
    for (var i = 0; i <= 100; i++) {
      final t = i / 100;
      final rightward = ElasticGlide.pillRect(
        t: t,
        fromLeft: 0,
        fromWidth: 100,
        toLeft: 100,
        toWidth: 100,
      );
      expect(rightward.left, greaterThanOrEqualTo(-0.01));
      expect(rightward.left + rightward.width, lessThanOrEqualTo(200.01));

      final leftward = ElasticGlide.pillRect(
        t: t,
        fromLeft: 100,
        fromWidth: 100,
        toLeft: 0,
        toWidth: 100,
      );
      expect(leftward.left, greaterThanOrEqualTo(-0.01));
      expect(leftward.left + leftward.width, lessThanOrEqualTo(200.01));
    }
  });

  testWidgets("segmented pill stretches mid-glide and settles on the target", (tester) async {
    var index = 0;
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, setState) => SizedBox(
            width: 320,
            child: SegmentedToggle(
              labels: const ["One", "Two", "Three"],
              index: index,
              onChanged: (i) => setState(() => index = i),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final rest = tester.getRect(find.byKey(const Key("segment-pill")));
    expect(rest.width, greaterThan(80));

    await tester.tap(find.text("Three"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));

    final mid = tester.getRect(find.byKey(const Key("segment-pill")));
    expect(mid.width, greaterThan(rest.width + 8), reason: "leading edge should race ahead of the trailing edge");
    expect(mid.right, greaterThan(rest.right + 8));

    await tester.pumpAndSettle();
    final settled = tester.getRect(find.byKey(const Key("segment-pill")));
    final target = tester.getRect(find.text("Three"));
    expect(settled.width, closeTo(rest.width, 1.5));
    expect(settled.overlaps(target), isTrue);
    expect(index, 2);
    expect(tester.widget<Text>(find.text("Three")).style?.color, AppColors.onGold);
  });

  testWidgets("segmented pill glides back and stretches the other way", (tester) async {
    var index = 2;
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, setState) => SizedBox(
            width: 320,
            child: SegmentedToggle(
              labels: const ["One", "Two", "Three"],
              index: index,
              onChanged: (i) => setState(() => index = i),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final rest = tester.getRect(find.byKey(const Key("segment-pill")));

    await tester.tap(find.text("One"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final mid = tester.getRect(find.byKey(const Key("segment-pill")));
    expect(mid.width, greaterThan(rest.width + 8));
    expect(mid.left, lessThan(rest.left - 4));

    await tester.pumpAndSettle();
    final settled = tester.getRect(find.byKey(const Key("segment-pill")));
    expect(settled.width, closeTo(rest.width, 1.5));
    expect(settled.overlaps(tester.getRect(find.text("One"))), isTrue);
  });

  testWidgets("reduced motion jumps the segmented pill without stretching", (tester) async {
    var index = 0;
    await tester.pumpWidget(
      _app(
        reduceMotion: true,
        StatefulBuilder(
          builder: (context, setState) => SizedBox(
            width: 320,
            child: SegmentedToggle(
              labels: const ["One", "Two"],
              index: index,
              onChanged: (i) => setState(() => index = i),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final rest = tester.getRect(find.byKey(const Key("segment-pill")));

    await tester.tap(find.text("Two"));
    await tester.pump();
    final jumped = tester.getRect(find.byKey(const Key("segment-pill")));
    expect(jumped.width, closeTo(rest.width, 1.5));
    expect(jumped.left, greaterThan(rest.left + 20));
    expect(index, 1);
  });

  testWidgets("elastic switch thumb stretches both ways, then settles, and reports semantics", (tester) async {
    final semantics = tester.ensureSemantics();
    var value = false;
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, setState) => ElasticSwitch(
            value: value,
            onChanged: (v) => setState(() => value = v),
          ),
        ),
      ),
    );
    await tester.pump();

    final rest = tester.getRect(find.byKey(const Key("elastic-switch-thumb")));
    expect(rest.width, closeTo(24, 0.5));

    final offSemantics = tester.getSemantics(find.byType(ElasticSwitch));
    expect(offSemantics.flagsCollection.isToggled, Tristate.isFalse);

    await tester.tap(find.byType(ElasticSwitch));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final midOn = tester.getRect(find.byKey(const Key("elastic-switch-thumb")));
    expect(midOn.width, greaterThan(rest.width + 3), reason: "thumb should stretch toward ON");
    expect(value, isTrue);

    await tester.pumpAndSettle();
    final onRest = tester.getRect(find.byKey(const Key("elastic-switch-thumb")));
    expect(onRest.width, closeTo(24, 0.8));
    expect(onRest.left, greaterThan(rest.left + 8));
    final onSemantics = tester.getSemantics(find.byType(ElasticSwitch));
    expect(onSemantics.flagsCollection.isToggled, Tristate.isTrue);

    await tester.tap(find.byType(ElasticSwitch));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final midOff = tester.getRect(find.byKey(const Key("elastic-switch-thumb")));
    expect(midOff.width, greaterThan(24 + 3), reason: "thumb should stretch toward OFF");
    expect(value, isFalse);

    await tester.pumpAndSettle();
    final offRest = tester.getRect(find.byKey(const Key("elastic-switch-thumb")));
    expect(offRest.width, closeTo(24, 0.8));
    expect(offRest.left, closeTo(rest.left, 1.5));
    semantics.dispose();
  });

  testWidgets("reduced motion jumps the elastic switch without stretching", (tester) async {
    var value = false;
    await tester.pumpWidget(
      _app(
        reduceMotion: true,
        StatefulBuilder(
          builder: (context, setState) => ElasticSwitch(
            value: value,
            onChanged: (v) => setState(() => value = v),
          ),
        ),
      ),
    );
    await tester.pump();
    final rest = tester.getRect(find.byKey(const Key("elastic-switch-thumb")));

    await tester.tap(find.byType(ElasticSwitch));
    await tester.pump();
    final jumped = tester.getRect(find.byKey(const Key("elastic-switch-thumb")));
    expect(jumped.width, closeTo(rest.width, 0.8));
    expect(jumped.left, greaterThan(rest.left + 8));
    expect(value, isTrue);
  });

  testWidgets("disabled elastic switch ignores taps", (tester) async {
    await tester.pumpWidget(
      _app(const ElasticSwitch(value: false, onChanged: null)),
    );
    await tester.tap(find.byType(ElasticSwitch));
    await tester.pump();
    expect(tester.widget<ElasticSwitch>(find.byType(ElasticSwitch)).value, isFalse);
  });

  testWidgets("elastic switch list tile toggles from the title", (tester) async {
    var value = false;
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, setState) => ElasticSwitchListTile(
            title: const Text("Send this email"),
            value: value,
            onChanged: (v) => setState(() => value = v),
          ),
        ),
      ),
    );
    await tester.tap(find.text("Send this email"));
    await tester.pumpAndSettle();
    expect(value, isTrue);
  });
}
