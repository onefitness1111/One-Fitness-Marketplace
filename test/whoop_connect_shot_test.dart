import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

import "package:onefitness/core/health/health_stats.dart";
import "package:onefitness/core/health/whoop_link.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/features/client/hidden_widgets.dart";
import "package:onefitness/features/client/log_progress/connect_device_sheet.dart";
import "package:onefitness/features/client/log_progress/health_panel.dart";

void main() {
  setUp(() async {
    AppColors.apply(AppPalette.dark);
    await _loadFont();
  });

  testWidgets("Connect WHOOP sheet, connected state, and the new blocks", (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final now = DateTime(2026, 12, 14, 8);

    await tester.pumpWidget(
      _frame(
        phase: "connect",
        name: "Jordan Hale",
        body: ConnectDeviceSheet(platform: HealthPlatform.ios, now: now),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key("whoop-tile")));
    await tester.pumpAndSettle();
    expect(find.text("Jordan Hale"), findsOneWidget);
    expect(find.text("Connect WHOOP"), findsOneWidget);
    expect(find.textContaining("only if you turn sharing on"), findsWidgets);
    await _save(tester, "/opt/cursor/artifacts/whoop-connect-sheet.png");

    await tester.pumpWidget(
      _frame(
        phase: "connected",
        name: "Jordan Hale",
        body: ConnectDeviceSheet(
          platform: HealthPlatform.ios,
          now: now,
          whoop: WhoopLinkStatus(connected: true, lastSyncedAt: DateTime(2026, 12, 14, 6, 2)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key("whoop-tile")));
    await tester.pumpAndSettle();
    expect(find.text("Jordan Hale"), findsOneWidget);
    expect(find.text("Connected · Last synced today at 6:02 AM"), findsOneWidget);
    expect(find.byKey(const Key("disconnect-whoop")), findsOneWidget);
    await _save(tester, "/opt/cursor/artifacts/whoop-connected.png");

    await tester.pumpWidget(
      _frame(
        phase: "blocks",
        name: "Jordan Hale",
        body: ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
          children: const [
            WidgetLayoutHint(),
            HealthStatTile("RECOVERY", "67%", "WHOOP", accent: true),
            SizedBox(height: 8),
            HealthStatTile("STRAIN", "12.4", "Day strain", accent: true),
            SizedBox(height: 8),
            HealthStatTile("SLEEP PERFORMANCE", "86%", "WHOOP", accent: true),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text("RECOVERY"), findsOneWidget);
    expect(find.text("STRAIN"), findsOneWidget);
    expect(find.text("SLEEP PERFORMANCE"), findsOneWidget);
    expect(find.text(WidgetLayoutHint.text), findsOneWidget);
    await _save(tester, "/opt/cursor/artifacts/whoop-overview-blocks.png");
  });
}

Widget _frame({required String phase, required String name, required Widget body}) {
  final base = AppTheme.current;
  return MaterialApp(
    key: ValueKey(phase),
    theme: base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: "Inter"),
      primaryTextTheme: base.primaryTextTheme.apply(fontFamily: "Inter"),
      appBarTheme: base.appBarTheme.copyWith(
        titleTextStyle: TextStyle(fontFamily: "Inter", fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.txt),
      ),
    ),
    builder: (context, child) => RepaintBoundary(key: const Key("shot"), child: child),
    home: Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(title: Text(name)),
      body: body,
    ),
  );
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
    loader.addFont(Future.value(ByteData.sublistView(Uint8List.fromList(file.readAsBytesSync()))));
  }
  if (any) await loader.load();
}

Future<void> _save(WidgetTester tester, String path) async {
  await tester.pump();
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key("shot")));
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 3));
  if (image == null) return;
  final bytes = await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.png));
  if (bytes == null) return;
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes.buffer.asUint8List());
}
