import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/membership_entries.dart";
import "package:onefitness/core/widgets/widgets.dart";
import "package:onefitness/data/models/booking.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_plan.dart";
import "package:onefitness/data/models/membership_plan.dart";
import "package:onefitness/features/shared/membership_access_view.dart";

/// SAMPLE previews of the approved Option A layout. Not a live client.
Future<void> _font() async {
  const regular = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf";
  const bold = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf";
  if (!File(regular).existsSync()) return;
  final loader = FontLoader("DejaVuSans")
    ..addFont(Future.value(ByteData.sublistView(File(regular).readAsBytesSync())));
  if (File(bold).existsSync()) {
    loader.addFont(Future.value(ByteData.sublistView(File(bold).readAsBytesSync())));
  }
  await loader.load();
  const icons = "/home/ubuntu/.pub-cache/hosted/pub.dev/lucide_flutter-1.25.0/assets/lucide.ttf";
  if (File(icons).existsSync()) {
    final iconLoader = FontLoader("LucideIcons")
      ..addFont(Future.value(ByteData.sublistView(File(icons).readAsBytesSync())));
    await iconLoader.load();
  }
}

MembershipPlan _plan() => const MembershipPlan(
      id: "pkg",
      name: "8 Semi-Private Package",
      kind: PlanKind.package,
      maxSessions: 8,
      priceCents: 36000,
    );

ClientInfo _info({required bool newerPrimary}) => ClientInfo(
      id: "sample",
      name: "Natalia Dias",
      membershipPlanId: "pkg",
      plans: [
        ClientPlanEnrollment(
          planId: "pkg",
          status: "active",
          startDate: "2026-12-10",
          entryId: "dec10",
          primary: !newerPrimary,
          maxSessionsOverride: 8,
        ),
        const ClientPlanEnrollment(
          planId: "pkg",
          status: "active",
          startDate: "2026-12-15",
          entryId: "dec15",
          primary: false,
          paymentIntentId: "pi_sample",
          maxSessionsOverride: 8,
          priceCents: 36000,
        ),
      ].map((entry) {
        if (newerPrimary && entry.entryId == "dec15") return entry.copyWith(primary: true);
        if (newerPrimary && entry.entryId == "dec10") return entry.copyWith(primary: false);
        return entry;
      }).toList(),
    );

List<Booking> _visits() => const [
      Booking(id: "a", clientId: "sample", trainerId: "c", date: "2026-12-10", slot: 600, sessionType: "semi-private", discipline: "strength", attendanceStatus: "checked-in", planId: "pkg"),
      Booking(id: "b", clientId: "sample", trainerId: "c", date: "2026-12-11", slot: 600, sessionType: "semi-private", discipline: "strength", attendanceStatus: "checked-in", planId: "pkg"),
      Booking(id: "c", clientId: "sample", trainerId: "c", date: "2026-12-15", slot: 600, sessionType: "semi-private", discipline: "strength", attendanceStatus: "checked-in", planId: "pkg"),
    ];

class _Banner extends StatelessWidget {
  const _Banner(this.text);
  final String text;
  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: const Color(0xFF111111),
      padding: const EdgeInsets.fromLTRB(16, 28, 16, 14),
      child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.35, fontWeight: FontWeight.w700)),
    );
  }
}

class _OwnerPreview extends StatelessWidget {
  const _OwnerPreview({required this.open, required this.newerPrimary});
  final bool open;
  final bool newerPrimary;

  @override
  Widget build(BuildContext context) {
    final info = _info(newerPrimary: newerPrimary);
    final board = membershipBoard(info, [_plan()], _visits());
    final primary = board.primary!;
    final price = "\$${((primary.entry.priceCents ?? primary.plan.priceCents) / 100).toStringAsFixed(2)}";
    return ColoredBox(
      color: AppColors.bg,
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          _Banner(
            newerPrimary
                ? "Option A · Owner view · SAMPLE layout\nPrimary: Dec 15 package (8 of 8 left). Other memberships open."
                : "Option A · Owner view · SAMPLE layout\nPrimary: Dec 10 package (5 of 8 left). Other memberships ${open ? "open" : "closed"}.",
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    CircleAvatar(backgroundColor: AppColors.card, child: Text("ND", style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w800))),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(info.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                        Text("ONE Fitness client", style: TextStyle(fontSize: 12, color: AppColors.mute)),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text("MEMBERSHIP", style: TextStyle(fontSize: 11, color: AppColors.mute, letterSpacing: 1, fontWeight: FontWeight.w700)),
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(LucideIcons.creditCard, size: 15, color: AppColors.mute),
                          const SizedBox(width: 6),
                          Text("PACKAGE", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1, fontWeight: FontWeight.w700)),
                          const SizedBox(width: 8),
                          const PrimaryTag(),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text("${primary.plan.name} · $price", style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 2),
                      Text(membershipWhenLine(primary.entry), style: TextStyle(fontSize: 12, color: AppColors.mute)),
                      SessionsLeftBlock(membership: primary),
                      const SizedBox(height: 12),
                      BtnGhost(full: true, onPressed: () {}, child: const Text("Freeze membership")),
                      SizedBox(
                        width: double.infinity,
                        child: TextButton.icon(
                          onPressed: () {},
                          style: TextButton.styleFrom(foregroundColor: AppColors.errorText),
                          icon: const Icon(LucideIcons.circleX, size: 14),
                          label: const Text("Cancel membership"),
                        ),
                      ),
                    ],
                  ),
                ),
                OtherMembershipsFolder(
                  memberships: board.others,
                  open: open,
                  onToggle: () {},
                  onOpen: (_, _) {},
                ),
                BtnGold(full: true, onPressed: () {}, child: const Text("Purchase for client")),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ClientPreview extends StatelessWidget {
  const _ClientPreview();

  @override
  Widget build(BuildContext context) {
    final info = _info(newerPrimary: false);
    final board = membershipBoard(info, [_plan()], _visits());
    final primary = board.primary!;
    return ColoredBox(
      color: AppColors.bg,
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          const _Banner("Option A · Client's own view · SAMPLE layout\nPrimary: Dec 10 package (5 of 8 left). Other memberships open."),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text("Your Membership", style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text("PACKAGE", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1, fontWeight: FontWeight.w700)),
                          const SizedBox(width: 8),
                          const PrimaryTag(),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(primary.plan.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                      Text(membershipWhenLine(primary.entry), style: TextStyle(fontSize: 12, color: AppColors.mute)),
                      SessionsLeftBlock(membership: primary, showNote: false),
                      const SizedBox(height: 8),
                      Text("PLAN DETAILS", style: TextStyle(fontSize: 10, color: AppColors.mute, letterSpacing: 1, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      Text("Plan    ${primary.plan.name}", style: const TextStyle(fontSize: 13)),
                      Text("Price    \$360.00", style: const TextStyle(fontSize: 13)),
                      const Text("Type    Package", style: TextStyle(fontSize: 13)),
                      const Text("Sessions    8 total", style: TextStyle(fontSize: 13)),
                    ],
                  ),
                ),
                OtherMembershipsFolder(
                  memberships: board.others,
                  open: true,
                  onToggle: () {},
                  onOpen: (_, _) {},
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailsPreview extends StatelessWidget {
  const _DetailsPreview();

  @override
  Widget build(BuildContext context) {
    final info = _info(newerPrimary: false);
    final board = membershipBoard(info, [_plan()], _visits());
    return ColoredBox(
      color: AppColors.bg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Banner("Option A · Owner view · SAMPLE layout\nTapped the Dec 15 package in Other memberships (Dec 10 is primary)."),
          Expanded(
            child: MembershipDetailsView(
              membership: board.others.single,
              onBack: () {},
              onMakePrimary: () {},
              onCancel: () {},
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _save(WidgetTester tester, String name) async {
  await tester.pump();
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
  final bytes = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    return image.toByteData(format: ui.ImageByteFormat.png);
  });
  final dir = Directory("/opt/cursor/artifacts");
  if (!dir.existsSync() || bytes == null) return;
  File("${dir.path}/$name.png").writeAsBytesSync(bytes.buffer.asUint8List());
}

void main() {
  testWidgets("sample owner and client membership layouts", (tester) async {
    await _font();
    AppColors.apply(AppPalette.dark);
    final base = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    final theme = base.copyWith(textTheme: base.textTheme.apply(fontFamily: "DejaVuSans"));
    tester.view.physicalSize = const Size(400, 980);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);

    Future<void> show(Widget child, String file) async {
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          backgroundColor: AppColors.bg,
          body: RepaintBoundary(child: child),
        ),
      ));
      await _save(tester, file);
    }

    await show(const _OwnerPreview(open: false, newerPrimary: false), "sample-owner-other-closed");
    expect(find.text("Other memberships (1)"), findsOneWidget);
    expect(find.text("5 of 8 left"), findsOneWidget);
    expect(find.text("PRIMARY"), findsOneWidget);

    await show(const _OwnerPreview(open: true, newerPrimary: false), "sample-owner-other-open");
    expect(find.text("8 of 8 left"), findsOneWidget);
    expect(find.text("Purchased Dec 15, 2026"), findsOneWidget);

    await show(const _OwnerPreview(open: true, newerPrimary: true), "sample-owner-newer-primary");
    expect(find.text("Started Dec 10, 2026"), findsWidgets);

    tester.view.physicalSize = const Size(400, 860);
    await show(const _DetailsPreview(), "sample-other-membership-details");
    expect(find.text("Make this the primary membership"), findsOneWidget);
    expect(find.text("Cancel membership"), findsOneWidget);
    expect(find.text("Sessions used"), findsOneWidget);

    await show(const _ClientPreview(), "sample-client-your-membership");
    expect(find.text("Your Membership"), findsOneWidget);
    expect(find.text("PLAN DETAILS"), findsOneWidget);
    expect(find.text("Other memberships (1)"), findsOneWidget);
  });
}
