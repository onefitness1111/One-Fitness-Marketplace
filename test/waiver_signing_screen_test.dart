import "dart:io";
import "dart:typed_data";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/merge_token_utils.dart";
import "package:onefitness/data/models/client_info.dart";
import "package:onefitness/data/models/client_plan.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/membership_plan.dart";
import "package:onefitness/data/models/waiver_doc.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/platform_settings_provider.dart";
import "package:onefitness/features/client/drawer_screens/waiver_signing_screen.dart";

/// 10:30pm Pacific on December 13, 2026.
final _signingAt = DateTime.utc(2026, 12, 14, 6, 30);

const _agreement = """
8-Session One-on-One Package Agreement

This agreement is between {{business_name}} and {{client_full_name}}.

The package price is {{package_price}}, which is {{session_rate}} per session. This package is purchased on {{purchase_date}} and expires on {{package_expiration}}.
""";

const _plan = MembershipPlan(
  id: "pkg-8",
  name: "8-Session One-on-One",
  kind: PlanKind.package,
  priceCents: 64000,
  maxSessions: 8,
  allowedTypes: ["one-on-one"],
  expirationEnabled: true,
  expirationDays: 90,
);

const _doc = WaiverDoc(
  id: "waiver-pkg-8",
  title: "Package agreement",
  body: _agreement,
  scope: "plan",
  planId: "pkg-8",
);

void main() {
  testWidgets("signing screen shows the filled 8-session package agreement", (tester) async {
    await _open(tester, client: const ClientInfo(id: "client-jordan", name: "Jordan Hale"));

    expect(find.textContaining("ONE Fitness Marketplace"), findsWidgets);
    expect(find.textContaining("Jordan Hale"), findsWidgets);
    expect(find.textContaining(r"$640.00"), findsOneWidget);
    expect(find.textContaining(r"$80.00"), findsOneWidget);
    expect(find.textContaining("December 13, 2026"), findsOneWidget);
    expect(find.textContaining("March 13, 2027"), findsOneWidget);
    expect(find.textContaining("{{"), findsNothing);

    await _saveShot(tester, "package-agreement-signing.png");
  });

  testWidgets("signing screen shows an owner-set custom price", (tester) async {
    await _open(
      tester,
      client: const ClientInfo(
        id: "client-riley",
        name: "Riley Chen",
        plans: [
          ClientPlanEnrollment(
            planId: "pkg-8",
            status: "active",
            startDate: "2026-11-02",
            priceCents: 56000,
            isCustomPrice: true,
          ),
        ],
      ),
    );

    expect(find.textContaining("Riley Chen"), findsWidgets);
    expect(find.textContaining(r"$560.00"), findsOneWidget);
    expect(find.textContaining(r"$70.00"), findsOneWidget);
    expect(find.textContaining(r"$640.00"), findsNothing);
    expect(find.textContaining("December 13, 2026"), findsOneWidget);
    expect(find.textContaining("March 13, 2027"), findsOneWidget);
    expect(find.textContaining("{{"), findsNothing);

    await _saveShot(tester, "package-agreement-custom-price.png");
  });
}

Future<void> _open(WidgetTester tester, {required ClientInfo client}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final values = buildMergeTokenValues(
    info: client,
    businessName: "ONE Fitness Marketplace",
    plan: _plan,
    now: _signingAt,
  );
  expect(values["purchase_date"], "December 13, 2026");
  expect(values["package_expiration"], "March 13, 2027");

  await _loadFonts(tester);
  final theme = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        clientInfoProvider.overrideWith(() => _Info(client)),
        clientRecordProvider.overrideWith(() => _Record(ClientRecord(id: client.id))),
        membershipPlansProvider.overrideWith(() => _Plans(const [_plan])),
        platformSettingsProvider.overrideWith(
          () => _Settings(const PlatformSettings(businessName: "ONE Fitness Marketplace")),
        ),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme.copyWith(
          textTheme: theme.textTheme.apply(fontFamily: "Inter"),
          primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: "Inter"),
        ),
        home: Scaffold(
          body: RepaintBoundary(
            key: const Key("signing-capture"),
            child: WaiverSigningScreen(
              doc: _doc,
              onBack: () {},
              agreementNow: _signingAt,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

var _fontsLoaded = false;

Future<void> _loadFamily(String family, List<String> paths) async {
  final files = paths.map(File.new).where((file) => file.existsSync()).toList();
  if (files.isEmpty) return;
  final loader = FontLoader(family);
  for (final file in files) {
    final bytes = file.readAsBytesSync();
    loader.addFont(Future.value(ByteData.sublistView(Uint8List.fromList(bytes))));
  }
  await loader.load();
}

Future<void> _loadFonts(WidgetTester tester) async {
  if (_fontsLoaded) return;
  await tester.runAsync(() async {
    await _loadFamily("Inter", const [
      "/usr/share/fonts/truetype/macos/Inter-Regular.ttf",
      "/usr/share/fonts/truetype/macos/Inter-Medium.ttf",
      "/usr/share/fonts/truetype/macos/Inter-Bold.ttf",
    ]);
    await _loadFamily("MaterialIcons", const [
      "/home/ubuntu/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf",
    ]);
  });
  _fontsLoaded = true;
}

Future<void> _saveShot(WidgetTester tester, String filename) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key("signing-capture")));
  // toImage completes outside the test's fake async zone.
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory("/opt/cursor/artifacts");
    await dir.create(recursive: true);
    await File("${dir.path}/$filename").writeAsBytes(bytes!.buffer.asUint8List());
  });
}

class _Info extends ClientInfoNotifier {
  _Info(this.value);
  final ClientInfo value;
  @override
  ClientInfo build() => value;
}

class _Record extends ClientRecordNotifier {
  _Record(this.value);
  final ClientRecord value;
  @override
  ClientRecord build() => value;
}

class _Plans extends MembershipPlansNotifier {
  _Plans(this.value);
  final List<MembershipPlan> value;
  @override
  List<MembershipPlan> build() => value;
}

class _Settings extends PlatformSettingsNotifier {
  _Settings(this.value);
  final PlatformSettings value;
  @override
  PlatformSettings build() => value;
}
