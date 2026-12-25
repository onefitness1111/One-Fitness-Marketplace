import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/motion/button_to_progress.dart";
import "package:onefitness/core/motion/program_generation_handoff.dart";
import "package:onefitness/core/motion/skeleton_handoff.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";

Widget _app(Widget child, {bool reduceMotion = false}) {
  return MaterialApp(
    theme: AppTheme.current,
    builder: (context, appChild) {
      final media = MediaQuery.of(context);
      return MediaQuery(
        data: media.copyWith(disableAnimations: reduceMotion),
        child: appChild ?? const SizedBox.shrink(),
      );
    },
    home: Scaffold(
      backgroundColor: AppColors.bg,
      body: Padding(padding: const EdgeInsets.all(16), child: child),
    ),
  );
}

class _Harness extends StatefulWidget {
  const _Harness();

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  bool running = false;
  bool failed = false;
  bool ready = false;
  DateTime? startedAt;

  void start() {
    setState(() {
      running = true;
      failed = false;
      ready = false;
      startedAt = DateTime.now();
    });
  }

  void succeed() {
    setState(() {
      running = false;
      failed = false;
      ready = true;
    });
  }

  void fail() {
    setState(() {
      running = false;
      failed = true;
      ready = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ProgramGenerationHandoff(
      running: running,
      failed: failed,
      startedAt: startedAt,
      onPressed: start,
      label: const Text("Draft a workout"),
      skeletonKind: ProgramSkeletonKind.workout,
      result: ready
          ? const Text("Push / Pull / Legs", key: Key("loaded-program"))
          : null,
    );
  }
}

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));

  test("asymptotic progress stays under 92% and rises with time", () {
    expect(programBuildAsymptoticProgress(Duration.zero), 0);
    final early = programBuildAsymptoticProgress(const Duration(seconds: 4));
    final later = programBuildAsymptoticProgress(const Duration(seconds: 20));
    expect(early, greaterThan(0));
    expect(later, greaterThan(early));
    expect(later, lessThan(0.92));
    expect(
      programBuildAsymptoticProgress(const Duration(minutes: 10)),
      closeTo(0.92, 0.001),
    );
  });

  testWidgets(
    "tapping Draft a workout morphs into a progress bar with a moving percentage",
    (tester) async {
      await tester.pumpWidget(_app(const _Harness()));
      expect(find.text("Draft a workout"), findsOneWidget);
      expect(find.byKey(const Key("button-to-progress-percent")), findsNothing);

      await tester.tap(find.text("Draft a workout"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 380));

      expect(find.byKey(const Key("button-to-progress")), findsOneWidget);
      expect(find.byKey(const Key("button-to-progress-fill")), findsOneWidget);
      expect(
        find.byKey(const Key("button-to-progress-percent")),
        findsOneWidget,
      );
      expect(find.text("Draft a workout"), findsNothing);

      final first = tester
          .widget<Text>(find.byKey(const Key("button-to-progress-percent")))
          .data!;
      await tester.pump(const Duration(seconds: 3));
      final second = tester
          .widget<Text>(find.byKey(const Key("button-to-progress-percent")))
          .data!;
      expect(
        int.parse(second.replaceAll("%", "")),
        greaterThanOrEqualTo(int.parse(first.replaceAll("%", ""))),
      );
      expect(second.endsWith("%"), isTrue);

      final firstLeft = tester
          .getTopLeft(find.byKey(const Key("button-to-progress-percent")))
          .dx;
      await tester.pump(const Duration(seconds: 4));
      final laterLeft = tester
          .getTopLeft(find.byKey(const Key("button-to-progress-percent")))
          .dx;
      expect(laterLeft, greaterThanOrEqualTo(firstLeft));
    },
  );

  testWidgets(
    "skeleton shimmer shows while loading and hands off to the loaded program",
    (tester) async {
      await tester.pumpWidget(_app(const _Harness()));
      await tester.tap(find.text("Draft a workout"));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 380));

      expect(find.byKey(const Key("program-skeleton")), findsOneWidget);
      expect(find.byKey(const Key("skeleton-shimmer")), findsOneWidget);
      expect(find.byKey(const Key("loaded-program")), findsNothing);

      tester.state<_HarnessState>(find.byType(_Harness)).succeed();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 460));
      await tester.pump(const Duration(milliseconds: 180));
      await tester.pump(const Duration(milliseconds: 380));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(const Key("loaded-program")), findsOneWidget);
      expect(find.text("Push / Pull / Legs"), findsOneWidget);
    },
  );

  testWidgets("an error morphs the progress bar back into a tappable button", (
    tester,
  ) async {
    await tester.pumpWidget(_app(const _Harness()));
    await tester.tap(find.text("Draft a workout"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 380));
    expect(find.byKey(const Key("button-to-progress-percent")), findsOneWidget);

    tester.state<_HarnessState>(find.byType(_Harness)).fail();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 380));

    expect(find.text("Draft a workout"), findsOneWidget);
    expect(find.byKey(const Key("button-to-progress-percent")), findsNothing);

    await tester.tap(find.text("Draft a workout"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 380));
    expect(find.byKey(const Key("button-to-progress-percent")), findsOneWidget);
  });

  testWidgets("reduced motion skips the morph and still hands off", (
    tester,
  ) async {
    await tester.pumpWidget(_app(const _Harness(), reduceMotion: true));
    await tester.tap(find.text("Draft a workout"));
    await tester.pump();

    expect(find.byKey(const Key("button-to-progress-percent")), findsOneWidget);
    expect(find.byKey(const Key("program-skeleton")), findsOneWidget);
    expect(find.text("Draft a workout"), findsNothing);

    tester.state<_HarnessState>(find.byType(_Harness)).succeed();
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key("loaded-program")), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets("reduced motion error recovery restores the button immediately", (
    tester,
  ) async {
    await tester.pumpWidget(_app(const _Harness(), reduceMotion: true));
    await tester.tap(find.text("Draft a workout"));
    await tester.pump();
    expect(find.byKey(const Key("program-skeleton")), findsOneWidget);

    tester.state<_HarnessState>(find.byType(_Harness)).fail();
    await tester.pump();

    expect(find.text("Draft a workout"), findsOneWidget);
    expect(find.byKey(const Key("program-skeleton")), findsNothing);
  });
}
