import "dart:io";
import "dart:typed_data";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/core/health/health_stats.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/data/models/food_log.dart";
import "package:onefitness/data/models/health_display.dart";
import "package:onefitness/data/models/nutrition_display.dart";
import "package:onefitness/data/models/widget_board.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/features/client/hidden_widgets.dart";
import "package:onefitness/features/client/log_progress/health_section.dart";
import "package:onefitness/features/client/plans/nutrition_tab.dart";
import "package:onefitness/features/trainer/clients/coach_health_section.dart";
import "package:onefitness/core/health/health_sync.dart";

void main() {
  setUp(() async {
    AppColors.apply(AppPalette.dark);
    await _loadFont();
  });

  test("a missing layout is today's order, and a shared row round-trips", () {
    const fresh = HealthDisplay();
    expect(fresh.widgetOrder, HealthWidgets.defaultOrder);
    expect(fresh.hiddenWidgets, isEmpty);
    expect(fresh.rowPairs, isEmpty);
    expect(fresh.toJson(), isEmpty);

    final messy = HealthDisplay.fromJson({
      "layout": {
        "order": ["workouts", "steps", "steps", "nope"],
        "hidden": ["hrv", "nope", "hrv"],
        "pairs": [
          ["steps", "activeCal"],
          ["steps", "sleep"],
          ["nope", "hrv"],
        ],
      },
    });
    expect(messy.widgetOrder.first, "workouts");
    expect(messy.widgetOrder, containsAll(HealthWidgets.defaultOrder));
    expect(messy.hiddenWidgets, ["hrv"]);
    expect(messy.rowPairs, [
      ["steps", "activeCal"],
    ]);
    final back = HealthDisplay.fromJson(messy.toJson());
    expect(back.rowPairs, messy.rowPairs);
    expect(back.hiddenWidgets, ["hrv"]);
  });

  test("a stat with no data is left out, and dropping shares a row", () {
    const display = HealthDisplay();
    final visible = visibleHealthWidgetIds(
      order: display.widgetOrder,
      hidden: display.hiddenWidgets,
      hasContent: (id) =>
          id == HealthWidgets.steps ||
          id == HealthWidgets.heartRate ||
          id == HealthWidgets.trends,
    );
    expect(visible, [
      HealthWidgets.steps,
      HealthWidgets.heartRate,
      HealthWidgets.trends,
    ]);

    final units = boardUnits(visible: visible, pairs: const []);
    final moved = dropWidgetOnto(
      order: display.widgetOrder,
      visible: visible,
      pairs: const [],
      units: units,
      dragged: HealthWidgets.heartRate,
      onto: HealthWidgets.steps,
      canShare: HealthWidgets.canShareRow,
    );
    expect(moved.pairs, [
      [HealthWidgets.steps, HealthWidgets.heartRate],
    ]);
    expect(
      visibleHealthWidgetIds(
        order: moved.order,
        hidden: const [],
        hasContent: (id) => visible.contains(id),
      ).take(2),
      [HealthWidgets.steps, HealthWidgets.heartRate],
    );
    final split = unpairWidget(
      order: moved.order,
      pairs: moved.pairs,
      id: HealthWidgets.steps,
    );
    expect(split.pairs, isEmpty);
  });

  test(
    "the health layout migration is in the repo and was not applied here",
    () {
      final sql = File(
        "supabase/migrations/20261202150000_client_health_display.sql",
      ).readAsStringSync();
      expect(sql, contains("'healthDisplay'"));
      expect(sql, contains("nutritionDisplay"));
      expect(sql.toLowerCase(), contains("not applied"));
    },
  );

  testWidgets("each stat is its own block, and a missing one leaves no gap", (
    tester,
  ) async {
    final container = await _pumpClient(tester, reading: _reading(hrv: false));
    expect(find.text(WidgetLayoutHint.text), findsOneWidget);
    expect(find.text("TODAY"), findsNothing);
    expect(find.byKey(const Key("health-widget-steps")), findsOneWidget);
    expect(find.byKey(const Key("health-widget-activeCal")), findsOneWidget);
    expect(find.byKey(const Key("health-widget-hrv")), findsNothing);
    expect(find.text("HRV"), findsNothing);
    expect(
      tester.getTopLeft(find.byKey(const Key("health-widget-heartRate"))).dy,
      greaterThan(
        tester.getTopLeft(find.byKey(const Key("health-widget-sleep"))).dy,
      ),
    );
    expect(find.text("Strength"), findsOneWidget);
    expect(find.byIcon(Icons.drag_handle), findsNothing);
    expect(
      find.text(
        "Press and hold a tile to drag it. Triple tap a tile to hide it. Drop one on another to share a row.",
      ),
      findsOneWidget,
    );
    expect(
      container.read(clientRecordProvider).healthDisplay.layoutIsDefault,
      isTrue,
    );
  });

  testWidgets("single and double tap do not hide a stat", (tester) async {
    final container = await _pumpClient(tester);
    await tester.ensureVisible(find.text("STEPS"));
    await tester.tap(find.text("STEPS"));
    await tester.pump();
    expect(
      container.read(clientRecordProvider).healthDisplay.hiddenWidgets,
      isEmpty,
    );
    await tester.tap(find.text("STEPS"));
    await tester.pump();
    expect(find.byKey(const Key("health-widget-steps")), findsOneWidget);
    expect(find.text("Show Steps"), findsNothing);
    expect(
      container.read(clientRecordProvider).healthDisplay.hiddenWidgets,
      isEmpty,
    );
  });

  testWidgets("triple tap hides a stat, and Add a widget brings one back", (
    tester,
  ) async {
    final container = await _pumpClient(tester);
    await tester.ensureVisible(find.text("STEPS"));
    await _tapTimes(tester, find.text("STEPS"), 3);
    expect(container.read(clientRecordProvider).healthDisplay.hiddenWidgets, [
      "steps",
    ]);
    expect(find.byKey(const Key("health-widget-steps")), findsNothing);
    expect(find.text("Show Steps"), findsOneWidget);
    expect(find.text("HIDDEN WIDGETS"), findsOneWidget);
    _expectHiddenListAtBottom(tester, const [
      "Connected devices",
      "Share health stats with my coach",
    ], const [
      "health-widget-heartRate",
      "health-widget-workouts",
    ]);

    await tester.ensureVisible(find.byKey(const Key("health-show-steps")));
    await tester.tap(find.byKey(const Key("health-show-steps")));
    await tester.pump();
    expect(find.byKey(const Key("health-widget-steps")), findsOneWidget);

    container
        .read(clientRecordProvider.notifier)
        .update(
          (r) => r.copyWith(
            healthDisplay: HealthDisplay(
              hiddenWidgets: HealthWidgets.defaultOrder,
            ),
          ),
        );
    await tester.pump();
    expect(find.byKey(const Key("health-widget-steps")), findsNothing);
    expect(find.text("Add a widget"), findsOneWidget);
    expect(find.text("Share health stats with my coach"), findsOneWidget);
    await tester.tap(find.text("Add a widget"));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key("hidden-widgets-sheet")), findsOneWidget);
    await tester.tap(find.byKey(const Key("health-sheet-show-steps")));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key("health-widget-steps")), findsOneWidget);
  });

  testWidgets("two stats can share a row, and Full width splits them", (
    tester,
  ) async {
    final container = await _pumpClient(tester);
    container
        .read(clientRecordProvider.notifier)
        .update(
          (r) => r.copyWith(
            healthDisplay: const HealthDisplay(
              rowPairs: [
                ["steps", "activeCal"],
              ],
            ),
          ),
        );
    await tester.pump();
    expect(find.byKey(const Key("shared-row-steps-activeCal")), findsOneWidget);
    expect(find.text("Full width"), findsNWidgets(2));
    await _saveShot(
      tester,
      find.byKey(const Key("shared-row-steps-activeCal")),
      "/opt/cursor/artifacts/health-shared-row.png",
    );

    await tester.tap(find.byKey(const Key("health-full-steps")));
    await tester.pump();
    expect(
      container.read(clientRecordProvider).healthDisplay.rowPairs,
      isEmpty,
    );
    expect(find.byKey(const Key("shared-row-steps-activeCal")), findsNothing);
    expect(
      tester.getTopLeft(find.byKey(const Key("health-widget-activeCal"))).dy,
      greaterThan(
        tester.getTopLeft(find.byKey(const Key("health-widget-steps"))).dy,
      ),
    );
  });

  testWidgets("a nutrition row can be shared", (tester) async {
    tester.view.physicalSize = const Size(420, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(fontFamily: "Inter", brightness: Brightness.dark),
          home: const Scaffold(body: NutritionTab()),
        ),
      ),
    );
    await tester.pump();
    container
        .read(clientRecordProvider.notifier)
        .update(
          (r) => r.copyWith(
            nutritionDisplay: const NutritionDisplay(
              rowPairs: [
                ["targets", "budget"],
              ],
            ),
          ),
        );
    await tester.pump();
    expect(find.byKey(const Key("shared-row-targets-budget")), findsOneWidget);
    expect(find.text("CAL"), findsOneWidget);
    expect(find.textContaining("CALORIE BUDGET"), findsOneWidget);
    await _saveShot(
      tester,
      find.byKey(const Key("shared-row-targets-budget")),
      "/opt/cursor/artifacts/nutrition-shared-row.png",
    );
  });

  testWidgets("the meal log can share a row", (tester) async {
    tester.view.physicalSize = const Size(360, 2800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(fontFamily: "Inter", brightness: Brightness.dark),
          home: const Scaffold(body: NutritionTab()),
        ),
      ),
    );
    await tester.pump();
    final today = foodLogDate(DateTime.now());
    container.read(clientRecordProvider.notifier).update(
      (r) => r.copyWith(
        nutritionDisplay: const NutritionDisplay(
          rowPairs: [
            ["ring", "meals"],
          ],
        ),
        foodLog: r.foodLog.add(
          today,
          "breakfast",
          const FoodLogItem(
            id: "oats",
            name: "Oats",
            qty: 1,
            unit: "bowl",
            calories: 420,
            protein: 15,
            carbs: 60,
            fats: 8,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key("shared-row-ring-meals")), findsOneWidget);
    expect(find.text("420/550"), findsOneWidget);
    expect(find.byKey(const Key("meal-slot-breakfast")), findsOneWidget);
    await _saveShot(
      tester,
      find.byKey(const Key("shared-row-ring-meals")),
      "/opt/cursor/artifacts/meal-log-shared-row.png",
    );
  });

  testWidgets("the coach overview is unchanged", (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: CoachHealthSection(
              clientId: "demo-alex",
              load: (_) async =>
                  HealthCoachPayload(reading: _reading(), shareWithCoach: true),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text("TODAY"), findsOneWidget);
    expect(find.textContaining("8,432"), findsWidgets);
    expect(find.text("Strength"), findsOneWidget);
    expect(find.text("Trends vs. goals"), findsOneWidget);
    expect(find.byIcon(Icons.drag_handle), findsNothing);
    expect(find.text(WidgetLayoutHint.text), findsNothing);
    expect(find.text("Add a widget"), findsNothing);
    expect(find.text("HIDDEN WIDGETS"), findsNothing);
    expect(find.text("Full width"), findsNothing);
  });
}

Future<ProviderContainer> _pumpClient(
  WidgetTester tester, {
  HealthReading? reading,
}) async {
  final container = ProviderContainer();
  addTearDown(container.dispose);
  tester.view.physicalSize = const Size(400, 2200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ThemeData(fontFamily: "Inter", brightness: Brightness.dark),
        home: Scaffold(
          body: HealthSection(
            platform: HealthPlatform.ios,
            resolveAccount: false,
            accountId: "client-1",
            loadShare: (_) async => false,
            loadConnected: (_) async => false,
            saveConnected: (_, _) async {},
            read: () async => reading ?? _reading(),
            save: (reading, share) async =>
                persistOutcome(requestedShare: share),
          ),
        ),
      ),
    ),
  );
    await tester.pump();
  await tester.tap(find.text("Connect a device"));
  await tester.pumpAndSettle();
  await tester.tap(find.text("Continue with Apple Health"));
  await tester.pumpAndSettle();
  return container;
}

HealthReading _reading({bool hrv = true}) {
  final now = DateTime.now();
  return HealthReading(
    days: [
      HealthDay(
        day: dateOnly(now),
        steps: 8432,
        activeKcal: 612,
        restingHr: 58,
        heartRate: 72,
        sleepMinutes: 372,
        hrvMs: hrv ? 42 : null,
        weightLb: 172.4,
      ),
    ],
    workouts: [
      HealthWorkout(
        externalId: "w1",
        startedAt: now.subtract(const Duration(minutes: 48)),
        endedAt: now,
        activity: "Strength",
        energyKcal: 320,
      ),
    ],
    syncedAt: now,
    sourceId: "apple_health",
    sourceLabel: "Apple Health",
  );
}

Future<void> _tapTimes(WidgetTester tester, Finder finder, int times) async {
  await tester.ensureVisible(finder);
  for (var i = 0; i < times; i++) {
    await tester.tap(finder);
    await tester.pump(const Duration(milliseconds: 30));
  }
}

/// The Hidden widgets heading sits under every named label and tile.
void _expectHiddenListAtBottom(
  WidgetTester tester,
  List<String> labels,
  List<String> keys,
) {
  final top = tester.getTopLeft(find.text("HIDDEN WIDGETS")).dy;
  for (final label in labels) {
    expect(
      top,
      greaterThan(tester.getBottomLeft(find.text(label)).dy),
      reason: label,
    );
  }
  for (final key in keys) {
    final finder = find.byKey(Key(key));
    expect(finder, findsOneWidget, reason: key);
    expect(top, greaterThan(tester.getBottomLeft(finder).dy), reason: key);
  }
}

Future<void> _loadFont() async {
  const files = [
    "/usr/share/fonts/truetype/macos/Inter-Regular.ttf",
    "/usr/share/fonts/truetype/macos/Inter-Medium.ttf",
    "/usr/share/fonts/truetype/macos/Inter-SemiBold.ttf",
    "/usr/share/fonts/truetype/macos/Inter-Bold.ttf",
  ];
  final loader = FontLoader("Inter");
  var any = false;
  for (final path in files) {
    final file = File(path);
    if (!file.existsSync()) continue;
    any = true;
    final bytes = file.readAsBytesSync();
    loader.addFont(
      Future.value(ByteData.sublistView(Uint8List.fromList(bytes))),
    );
  }
  if (any) await loader.load();
}

Future<void> _saveShot(WidgetTester tester, Finder finder, String path) async {
  try {
    await tester.ensureVisible(finder);
    final boundary = tester.renderObject<RenderRepaintBoundary>(finder);
    final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 3));
    if (image == null) return;
    final bytes = await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.png),
    );
    if (bytes == null) return;
    final file = File(path);
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes.buffer.asUint8List());
  } catch (_) {}
}
