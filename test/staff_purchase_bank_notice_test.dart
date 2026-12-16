import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/widgets/app_buttons.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_plan.dart";
import "package:onefitness/data/models/membership_plan.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/trainer/clients/purchase_for_client_section.dart";

Future<void> loadReadableFont() async {
  const regular = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf";
  const bold = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf";
  if (!File(regular).existsSync() || !File(bold).existsSync()) return;
  final loader = FontLoader("DejaVuSans")
    ..addFont(Future.value(ByteData.sublistView(File(regular).readAsBytesSync())))
    ..addFont(Future.value(ByteData.sublistView(File(bold).readAsBytesSync())));
  await loader.load();
}

void main() {
  testWidgets("staff can still take payment while a bank payment is processing", (tester) async {
    await loadReadableFont();
    final base = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    final theme = base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: "DejaVuSans"),
      primaryTextTheme: base.primaryTextTheme.apply(fontFamily: "DejaVuSans"),
    );
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(trainerAuthProvider.notifier).signIn("owner");
    container.read(membershipPlansProvider.notifier).setAll(const [
      MembershipPlan(
        id: "pkg",
        name: "8 Semi-Private Package",
        kind: PlanKind.package,
        priceCents: 36000,
        maxSessions: 8,
        category: "Packages",
      ),
    ]);
    container.read(packageCategoriesProvider.notifier).setAll(const ["Packages"]);
    const client = ClientInfo(
      id: "sample",
      name: "Sample Client",
      plans: [
        ClientPlanEnrollment(
          planId: "pkg",
          status: "active",
          startDate: "2026-12-01",
          paymentIntentId: "pi_bank",
          bankPaymentStatus: "processing",
        ),
      ],
    );

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: theme,
        home: Scaffold(
          backgroundColor: AppColors.bg,
          body: RepaintBoundary(
            key: const Key("staff-purchase"),
            child: PurchaseForClientSection(
            info: client,
            onBack: () {},
            onPlanAssigned: (_) {},
            ),
          ),
        ),
      ),
    ));
    await tester.pump();

    await tester.tap(find.text("8 Semi-Private Package"));
    await tester.pump();

    const notice = "Heads up: a bank payment for 8 Semi-Private Package is still processing. You can still buy it again. That purchase is its own membership.";
    expect(find.text(notice), findsOneWidget);
    final noticeWidget = tester.widget<Text>(find.text(notice));
    expect(noticeWidget.style?.color, AppColors.gold);
    expect(noticeWidget.style?.color, isNot(AppColors.errorText));

    final button = tester.widget<ElevatedButton>(find.descendant(
      of: find.widgetWithText(BtnGold, "Take payment"),
      matching: find.byType(ElevatedButton),
    ));
    expect(button.onPressed, isNotNull);

    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -1400));
    await tester.pump();

    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key("staff-purchase")));
    expect(boundary.debugNeedsPaint, isFalse);
    await tester.runAsync(() async {
      final image = boundary.toImageSync(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File("/opt/cursor/artifacts/staff-purchase-bank-notice.png");
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
    });
  });
}
