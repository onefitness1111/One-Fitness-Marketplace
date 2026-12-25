import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/weight_logging_prefs.dart";
import "package:onefitness/features/client/plans/load_breakdown_sheet.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppColors.apply(AppPalette.dark);
    WeightLoggingStore.instance.debugReset();
  });

  testWidgets("185 lb barbell shows the bar, matching plates, and exact load", (tester) async {
    await _openSheet(tester, kind: LoadKind.barbell, totalLbs: 185);

    expect(find.text("Plate Math"), findsOneWidget);
    expect(find.text("45 lb barbell · Per side: 45 + 25"), findsOneWidget);
    expect(find.text("185 lbs"), findsOneWidget);
    expect(find.text("45 lb bar"), findsOneWidget);
    expect(find.text("45"), findsNWidgets(2));
    expect(find.text("25"), findsNWidgets(2));
    expect(find.text("Per side: 45 + 25"), findsOneWidget);
    expect(find.text("Exact load"), findsOneWidget);
    expect(find.byKey(const Key("load-breakdown-close")), findsOneWidget);
    expect(find.byKey(const Key("load-breakdown-progress")), findsOneWidget);

    final centers = find.text("45").evaluate().map((e) => tester.getCenter(find.byWidget(e.widget))).toList()
      ..sort((a, b) => a.dx.compareTo(b.dx));
    final bar = tester.getCenter(find.text("45 lb bar"));
    expect(centers.first.dx, lessThan(bar.dx));
    expect(centers.last.dx, greaterThan(bar.dx));
  });

  testWidgets("45 lb empty bar and a lighter load render cleanly", (tester) async {
    await _openSheet(tester, kind: LoadKind.barbell, totalLbs: 45);
    expect(find.text("Plate Math"), findsOneWidget);
    expect(find.text("45 lb bar"), findsOneWidget);
    expect(find.text("Just the 45 lb bar"), findsOneWidget);
    expect(find.text("Exact load"), findsOneWidget);
    expect(find.text("45"), findsNothing);
    expect(find.text("25"), findsNothing);

    await tester.tap(find.byKey(const Key("load-breakdown-close")));
    await tester.pumpAndSettle();

    await _openSheet(tester, kind: LoadKind.barbell, totalLbs: 25, openOnly: true);
    expect(find.text("Lighter than 45 lb bar"), findsWidgets);
    expect(find.text("45 lb bar"), findsOneWidget);
    expect(find.byKey(const Key("barbell-diagram")), findsOneWidget);
  });

  testWidgets("tapping the X button dismisses the sheet immediately", (tester) async {
    await _openSheet(tester, kind: LoadKind.barbell, totalLbs: 185);
    expect(find.text("Plate Math"), findsOneWidget);

    await tester.tap(find.byKey(const Key("load-breakdown-close")));
    await tester.pumpAndSettle();
    expect(find.text("Plate Math"), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets("tapping outside the sheet dismisses it immediately", (tester) async {
    await _openSheet(tester, kind: LoadKind.barbell, totalLbs: 135);
    expect(find.text("Plate Math"), findsOneWidget);

    await tester.tapAt(const Offset(12, 12));
    await tester.pumpAndSettle();
    expect(find.text("Plate Math"), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    expect(tester.takeException(), isNull);
  });

  testWidgets("the sheet auto-dismisses after 5 seconds", (tester) async {
    await _openSheet(tester, kind: LoadKind.barbell, totalLbs: 185);
    expect(find.text("Plate Math"), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text("Plate Math"), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets("closing before 5 seconds cancels auto-dismiss safely", (tester) async {
    await _openSheet(tester, kind: LoadKind.barbell, totalLbs: 185);
    await tester.tap(find.byKey(const Key("load-breakdown-close")));
    await tester.pumpAndSettle();
    expect(find.text("Plate Math"), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text("Open"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets("standard dumbbell pairs render both bells", (tester) async {
    await _openSheet(tester, kind: LoadKind.bilateralDumbbell, totalLbs: 15);
    expect(find.text("Dumbbells"), findsOneWidget);
    expect(find.text("Pair of dumbbells · Per hand: 7.5 lb"), findsOneWidget);
    expect(find.text("15 lbs"), findsOneWidget);
    expect(find.text("7.5"), findsNWidgets(2));
    expect(find.text("Per hand: 7.5 lb"), findsOneWidget);
    expect(find.text("Exact pair"), findsOneWidget);
    expect(find.byKey(const Key("dumbbell-diagram")), findsOneWidget);

    await tester.tap(find.byKey(const Key("load-breakdown-close")));
    await tester.pumpAndSettle();

    await _openSheet(tester, kind: LoadKind.bilateralDumbbell, totalLbs: 70, openOnly: true);
    expect(find.text("Pair of dumbbells · Per hand: 35 lb"), findsOneWidget);
    expect(find.text("35"), findsNWidgets(2));
    expect(find.text("Per hand: 35 lb"), findsOneWidget);
    expect(find.text("Exact pair"), findsOneWidget);
    expect(find.text("70 lbs"), findsOneWidget);

    await tester.tap(find.byKey(const Key("load-breakdown-close")));
    await tester.pumpAndSettle();

    await _openSheet(tester, kind: LoadKind.bilateralDumbbell, totalLbs: 400, openOnly: true);
    expect(find.text("Pair of dumbbells · Per hand: 200 lb"), findsOneWidget);
    expect(find.text("200"), findsNWidgets(2));
    expect(find.text("Exact pair"), findsOneWidget);
    expect(find.text("400 lbs"), findsOneWidget);
  });

  testWidgets("non-standard and out-of-range dumbbell weights show a gold rack note", (tester) async {
    await _openSheet(tester, kind: LoadKind.bilateralDumbbell, totalLbs: 45);
    expect(find.text("22.5"), findsNWidgets(2));
    expect(find.text("Per hand: 22.5 lb"), findsOneWidget);
    expect(find.text("Closest rack: 20 or 25 lb"), findsWidgets);
    expect(find.text("Exact pair"), findsNothing);

    await tester.tap(find.byKey(const Key("load-breakdown-close")));
    await tester.pumpAndSettle();

    await _openSheet(tester, kind: LoadKind.bilateralDumbbell, totalLbs: 8, openOnly: true);
    expect(find.text("4"), findsNWidgets(2));
    expect(find.text("Below 5 lb min"), findsWidgets);

    await tester.tap(find.byKey(const Key("load-breakdown-close")));
    await tester.pumpAndSettle();

    await _openSheet(tester, kind: LoadKind.bilateralDumbbell, totalLbs: 410, openOnly: true);
    expect(find.text("205"), findsNWidgets(2));
    expect(find.text("Above 200 lb max"), findsWidgets);
  });

  testWidgets("dumbbell LoadKind still dismisses from X, outside tap, and 5 seconds", (tester) async {
    await _openSheet(tester, kind: LoadKind.bilateralDumbbell, totalLbs: 70);
    await tester.tap(find.byKey(const Key("load-breakdown-close")));
    await tester.pumpAndSettle();
    expect(find.text("Dumbbells"), findsNothing);

    await _openSheet(tester, kind: LoadKind.bilateralDumbbell, totalLbs: 70, openOnly: true);
    await tester.tapAt(const Offset(12, 12));
    await tester.pumpAndSettle();
    expect(find.text("Dumbbells"), findsNothing);

    await _openSheet(tester, kind: LoadKind.bilateralDumbbell, totalLbs: 70, openOnly: true);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text("Dumbbells"), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets("35 lb single dumbbell renders one centered bell on the rack", (tester) async {
    await _openSheet(tester, kind: LoadKind.singleDumbbell, totalLbs: 35);
    expect(find.text("Dumbbell"), findsOneWidget);
    expect(find.text("One dumbbell · 35 lb"), findsOneWidget);
    expect(find.text("35 lbs"), findsOneWidget);
    expect(find.text("35"), findsOneWidget);
    expect(find.text("Left"), findsNothing);
    expect(find.text("Right"), findsNothing);
    expect(find.text("Dumbbell: 35 lb"), findsOneWidget);
    expect(find.text("Exact dumbbell"), findsOneWidget);
    expect(find.text("Exact pair"), findsNothing);
    expect(find.byKey(const Key("single-dumbbell-diagram")), findsOneWidget);
    expect(find.byKey(const Key("dumbbell-diagram")), findsNothing);
    expect(find.byKey(const Key("load-breakdown-bell-toggle")), findsOneWidget);
    expect(find.byKey(const Key("load-breakdown-close")), findsOneWidget);

    final bell = tester.getCenter(find.byKey(const Key("dumbbell-label-Single")));
    final diagram = tester.getCenter(find.byKey(const Key("single-dumbbell-diagram")));
    expect((bell.dx - diagram.dx).abs(), lessThan(8));
  });

  testWidgets("22.5 lb single dumbbell shows a gold closest-rack note", (tester) async {
    await _openSheet(tester, kind: LoadKind.singleDumbbell, totalLbs: 22.5);
    expect(find.text("One dumbbell · 22.5 lb"), findsOneWidget);
    expect(find.text("22.5"), findsOneWidget);
    expect(find.text("Dumbbell: 22.5 lb"), findsOneWidget);
    expect(find.text("Closest rack: 20 or 25 lb"), findsWidgets);
    expect(find.text("Exact dumbbell"), findsNothing);
    expect(find.text("Left"), findsNothing);
    expect(find.byKey(const Key("single-dumbbell-diagram")), findsOneWidget);
  });

  testWidgets("Pair and Single toggle switches the dumbbell diagram", (tester) async {
    await _openSheet(tester, kind: LoadKind.bilateralDumbbell, totalLbs: 70);
    expect(find.text("Dumbbells"), findsOneWidget);
    expect(find.text("Pair of dumbbells · Per hand: 35 lb"), findsOneWidget);
    expect(find.text("35"), findsNWidgets(2));
    expect(find.text("Left"), findsOneWidget);
    expect(find.text("Right"), findsOneWidget);
    expect(find.text("Exact pair"), findsOneWidget);
    expect(find.byKey(const Key("dumbbell-diagram")), findsOneWidget);

    await tester.tap(find.byKey(const Key("load-breakdown-bell-single")));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text("Dumbbell"), findsOneWidget);
    expect(find.text("One dumbbell · 35 lb"), findsOneWidget);
    expect(find.text("35 lbs"), findsOneWidget);
    expect(find.text("35"), findsOneWidget);
    expect(find.text("Left"), findsNothing);
    expect(find.text("Right"), findsNothing);
    expect(find.text("Exact dumbbell"), findsOneWidget);
    expect(find.byKey(const Key("single-dumbbell-diagram")), findsOneWidget);

    await tester.tap(find.byKey(const Key("load-breakdown-bell-pair")));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text("Dumbbells"), findsOneWidget);
    expect(find.text("Pair of dumbbells · Per hand: 35 lb"), findsOneWidget);
    expect(find.text("70 lbs"), findsOneWidget);
    expect(find.text("35"), findsNWidgets(2));
    expect(find.text("Exact pair"), findsOneWidget);
    expect(find.byKey(const Key("dumbbell-diagram")), findsOneWidget);
  });

  testWidgets("tapping Pair or Single resets the 5-second auto-dismiss", (tester) async {
    await _openSheet(tester, kind: LoadKind.bilateralDumbbell, totalLbs: 70);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text("Dumbbells"), findsOneWidget);

    await tester.tap(find.byKey(const Key("load-breakdown-bell-single")));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 3));
    expect(find.text("One dumbbell · 35 lb"), findsOneWidget);

    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text("Dumbbell"), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _openSheet(
  WidgetTester tester, {
  required LoadKind kind,
  required double? totalLbs,
  bool openOnly = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.current,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showLoadBreakdownSheet(
              context,
              kind: kind,
              totalLbs: totalLbs,
              prefs: const WeightLoggingPrefs(),
            ),
            child: const Text("Open"),
          ),
        ),
      ),
    ),
  );
  if (openOnly) {
    await tester.pump();
  }
  await tester.tap(find.text("Open"));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}
